import YueduCoreText
import AVFoundation
import Foundation
import UIKit

// MARK: - HTTP TTS Engine (chunked download + preload + rate-shifted chunk playback)

/// URL template supports placeholders: {{text}}, {{title}}, {{speakSpeed}}
@MainActor
final class HTTPTTSEngine: NSObject, TTSPlayable {

    /// Whether a failed download is one the listener is actually waiting to hear, as opposed
    /// to a preload for a segment further ahead (which the normal preload path retries on its
    /// own when playback reaches it).
    nonisolated static func shouldStopAfterCurrentChunkFailure(
        isCurrentRequest: Bool,
        isPendingPlayback: Bool
    ) -> Bool {
        isCurrentRequest || isPendingPlayback
    }

    var isPlaying: Bool = false
    var onPageFinished: (() -> TTSNextUnitOutcome)?
    var onStop: (() -> Void)?
    var onError: ((Error) -> Void)?
    var onPlaybackStarted: ((TimeInterval) -> Void)?
    var onSegmentChanged: ((TTSActiveSegment) -> Void)?
    /// Speaker → voice, scoped to the open book by the reader. Empty = single voice.
    var roleVoices: [String: String] = [:]
    var roleAliases: [String: String] = [:]

    /// Set while the host prepares the next chapter; the same keep-alive silence that covers
    /// chunk-download gaps carries the session through this longer wait.
    private(set) var isWaitingForNextUnit = false
    /// Next chapter that arrived while the listener had playback paused. Held rather than
    /// played, so content becoming ready never overrides an explicit pause; `resume` plays it.
    private var pendingUnit: TTSNarrationUnit?

    /// One reusable graph is kept across chunk boundaries. The index prevents a paused
    /// session after a seek/new chapter from accidentally resuming the previous chunk.
    private var audioPlayer: TTSChunkAudioPlayer?
    private var loadedPlayerIndex: Int? {
        // Every path that unloads the player (stop, clear, a new chunk) also empties its queue.
        didSet { if loadedPlayerIndex == nil { queuedPlayerIndex = nil } }
    }
    /// The segment queued on the player behind the one playing, so it starts with no gap.
    private var queuedPlayerIndex: Int?
    private var audioProvider: TTSAudioProvider
    private let injectedAudioProvider: TTSAudioProvider?
    private struct DownloadTask {
        let id: UUID
        let task: Task<Void, Never>
        let startedAt: Date
    }
    private var activeTasks: [Int: DownloadTask] = [:]
    /// A failed speculative request is retried only when playback actually needs it.
    private var failedPreloads: Set<Int> = []
    private var audioCache: [Int: Data] = [:]
    private var segments: [TTSSpeakableSegment] = []
    /// Ruby-substituted text actually sent to the provider, derived from `segments`
    /// in one `map` so the two can never fall out of step.
    private var speechChunks: [String] = []
    private var currentIndex = 0
    private var playbackToken = UUID()
    private var lastTitle = ""
    private var lastRate: Float = 0.5
    private var isPaused = false
    /// Whether the active template embeds `speakSpeed`, i.e. the server bakes the speed into
    /// the synthesized audio. When it doesn't (plain templates, direct chapter audio), the
    /// speed is applied client-side via `AVAudioPlayer.rate` instead.
    private var serverControlsSpeed = false
    /// Synthesized speech has its padding trimmed at both ends (FB-23); direct chapter audio
    /// is a recording and plays exactly as served.
    private var trimsSilence = true
    private var pendingPlaybackIndex: Int?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    // MARK: - Cross-chapter preload buffer
    /// The next chapter's first segment is synthesized while the current chapter still plays,
    /// so the chapter boundary does not wait on a fresh cloud request. Only the opening
    /// segment is cached — never the whole chapter — to bound memory and network load.
    private var nextSegments: [TTSSpeakableSegment] = []
    private var nextSpeechChunks: [String] = []
    private var nextCache: [Int: Data] = [:]
    private var nextActiveTasks: [Int: DownloadTask] = [:]
    private var nextProvider: TTSAudioProvider?
    private var nextFingerprint: String?
    private var currentFingerprint: String?
    /// Playback offset (seconds into the current chunk) captured at `pause`, so a resume that
    /// has to reload cached bytes can seek back instead of replaying the whole sentence.
    private var resumePlaybackTime: TimeInterval = 0
    /// Current-chunk position captured right after an interruption rebuild. The health check
    /// compares against it: a graph that resumed but never advanced means the old graph is stale.
    private var resumeAnchorTime: TimeInterval = 0
    /// True while the post-interruption health check is still pending, so it is scheduled once.
    private var resumeCheckPending = false

    /// Keeps the audio session emitting samples during the gap between one chunk finishing
    /// and the next being downloaded/ready, and across a chapter-boundary wait. Without it
    /// there is no active audio output and iOS may suspend the app while backgrounded /
    /// locked — playback stalling mid-book with the mini-player still showing "playing"
    /// until the device is unlocked.
    private let silence = TTSSilenceKeepAlive()

    /// Paragraph-boundary timing (`⏱ tts.gap`), and how the next segment got to the player.
    private(set) var gapTrace = TTSParagraphGapTrace(engine: "http")
    private var boundaryNext = "cached"

    // Buffer this many segments ahead of the audible one. Bounded below by the active
    // concurrency so every download slot still has a lookahead target.
    private var preloadWindow: Int {
        let base = GlobalSettings.shared.ttsPreloadWindow
        let desired = wifiCacheBoost
            ? min(GlobalSettings.ttsPreloadWindowRange.upperBound, base + 4)
            : base
        return max(desired, maxConcurrentDownloads + 2)
    }

    /// Wi-Fi (or wired, non-expensive, non-constrained) with the setting enabled: widen the
    /// concurrency and lookahead to cache more ahead. Cellular keeps the configured
    /// conservative values. Already-downloaded segments still persist to disk either way.
    private var wifiCacheBoost: Bool {
        GlobalSettings.shared.ttsWiFiMoreCacheEnabled
            && NetworkPathMonitor.shared.allowsBackgroundWork
    }
    // Retain the current segment and this many earlier ones so a replay of the previous
    // chunk does not have to re-download; anything further back is evicted from memory.
    private let cachedKeepBehindSegments = 2
    private var maxConcurrentDownloads = 2
    private let maxDownloadRetries = 2
    // Read by paragraph. Bounded so a single cloud-TTS request stays short: a 300-char
    // segment synthesized into a 30–50s clip, whose download lag is what leaves a gap
    // when the next segment has not arrived. Shorter clips download faster and shrink
    // the stall window, at the cost of one request per chunk.
    private let targetChunkLength = 200

    /// 段间停顿总时长（毫秒，来自设置）。拆成三段：解码器头部气口 25%、尾部气口 50%、
    /// 引擎边界额外延迟 25%。0 表示两块背靠背无缝接上。
    private var paragraphGapMilliseconds: Int {
        GlobalSettings.shared.ttsParagraphGapMs
    }
    /// 引擎在两块之间额外等待的秒数（段间停顿的 25%）。MiMo 等 HTTP 语音按固定字数
    /// 切块并「无缝排队」，这里补块与块之间的静默；系统语音在标点处自带停顿。
    private var paragraphGapSeconds: TimeInterval {
        TimeInterval(paragraphGapMilliseconds) * 0.25 / 1000
    }
    /// 解码器为合成 WAV 首尾保留的气口：头部 25%、尾部 50%。
    private var chunkLeadingSilence: TimeInterval {
        TimeInterval(paragraphGapMilliseconds) * 0.25 / 1000
    }
    private var chunkTrailingSilence: TimeInterval {
        TimeInterval(paragraphGapMilliseconds) * 0.50 / 1000
    }

    init(audioProvider: TTSAudioProvider? = nil) {
        self.injectedAudioProvider = audioProvider
        self.audioProvider = audioProvider ?? CustomHTTPProvider()
        super.init()
    }

    // MARK: - TTSPlayable

    func configureAudioSessionOwnership(_ enabled: Bool) {
        ttsLog("[TTS][HTTPEngine] configureAudioSessionOwnership ignored enabled=\(enabled)")
    }

    func speak(
        text: String,
        title: String,
        rate: Float,
        pronunciationHints: [TTSPronunciationHint],
        speakerAttributions: [TTSSpeakerAnnotator.Attribution]?
    ) {
        ttsLog("[TTS][HTTPEngine] speak requested textCount=\(text.count) title=\(title) rate=\(rate)")
        let isDirectChapterAudio = DirectChapterAudioResolver.request(from: text) != nil
        guard isDirectChapterAudio
            || !GlobalSettings.shared.httpTtsUrlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            ttsLog("[TTS][HTTPEngine] speak aborted empty template")
            return
        }

        let fingerprint = Self.fingerprint(text: text, attributions: speakerAttributions?.count ?? 0)

        // Reuse the opening segment synthesized ahead of time for this same chapter, instead
        // of dropping it in the chapter-boundary reset.
        let migrated = adoptNextChapterIfMatches(fingerprint)
        if migrated {
            resetTransientPlaybackState()
        } else {
            resetPlaybackState()
            // Snapshot per narration unit; changing settings never cancels audible work.
            let baseConcurrency = GlobalSettings.shared.ttsPreSynthesisConcurrency
            maxConcurrentDownloads = wifiCacheBoost
                ? min(GlobalSettings.ttsPreSynthesisConcurrencyRange.upperBound, baseConcurrency + 2)
                : baseConcurrency
            do {
                // Capture the voice for this narration unit so queued preloads cannot change
                // voice when the settings screen edits the selection mid-request.
                audioProvider = try injectedAudioProvider ?? TTSAudioProviderSelection.make(
                    template: GlobalSettings.shared.httpTtsUrlTemplate,
                    isDirectChapterAudio: isDirectChapterAudio
                )
            } catch {
                onError?(error)
                return
            }
            segments = splitSegments(
                text: text,
                hints: pronunciationHints,
                attributions: speakerAttributions,
                provider: audioProvider,
                isDirectChapterAudio: isDirectChapterAudio
            )
            speechChunks = segments.map {
                TTSPronunciationSpeechText(text: $0.text, hints: $0.pronunciationHints).text
            }
            guard !segments.isEmpty else {
                ttsLog("[TTS][HTTPEngine] speak aborted no chunks")
                return
            }
        }

        let family = Self.family(of: audioProvider)
        gapTrace = TTSParagraphGapTrace(engine: "http-\(family.rawValue)")
        trimsSilence = !isDirectChapterAudio
        serverControlsSpeed = !isDirectChapterAudio
            && (audioProvider is EdgeTTSAudioProvider
                || audioProvider is AzureTTSAudioProvider
                || GlobalSettings.shared.httpTtsUrlTemplate.contains("speakSpeed"))
        currentFingerprint = fingerprint
        playbackToken = UUID()
        lastTitle = title
        lastRate = rate
        currentIndex = 0
        isPaused = false
        isPlaying = true
        beginBackgroundTask()

        ttsLog("[TTS][HTTPEngine] chunked count=\(segments.count) firstCount=\(segments.first?.text.count ?? 0)")
        playChunk(at: 0, token: playbackToken)
    }

    /// Stable-ish identity for a narration unit, used only to tell the preloaded next chapter
    /// apart from the one currently playing. Collisions are harmless: a miss just re-synthesizes.
    private static func fingerprint(text: String, attributions: Int) -> String {
        "\(text.count)|\(text.prefix(16))|\(attributions)"
    }

    private func splitSegments(
        text: String,
        hints: [TTSPronunciationHint],
        attributions: [TTSSpeakerAnnotator.Attribution]?,
        provider: TTSAudioProvider,
        isDirectChapterAudio: Bool
    ) -> [TTSSpeakableSegment] {
        if isDirectChapterAudio {
            return [TTSSpeakableSegment(
                text: text,
                sourceRange: NSRange(location: 0, length: (text as NSString).length)
            )]
        }
        let family = Self.family(of: provider)
        // An imported source can only voice an emotion through its own template.
        let deliveryAudible = family != .bookSource
            || CustomHTTPProvider.templateTakesDelivery(GlobalSettings.shared.httpTtsUrlTemplate)
        let rendersDelivery = deliveryAudible
            && attributions?.contains { $0.delivery?.isNeutral == false } == true
        let voicedSpeakers = TTSRoleVoiceCast.speakersWithSpeakableVoices(in: roleVoices, family: family)
        return TTSPronunciationProjector.segments(
            text,
            targetLength: targetChunkLength,
            hints: hints,
            // Every network path can change voice between segments: 微軟線上語音 and Azure
            // by rebuilding the SSML, OpenAI and MiMo by naming another voice, an imported
            // source by using a different imported source. Direct chapter audio cannot —
            // there is no text to re-speak.
            multiRole: rendersDelivery || !voicedSpeakers.isEmpty,
            aliases: roleAliases,
            precomputed: attributions,
            needsOwnSegment: { attribution in
                TTSRoleVoiceCast.needsOwnSegment(
                    attribution,
                    voicedSpeakers: voicedSpeakers,
                    rendersDelivery: rendersDelivery
                )
            }
        )
    }

    /// Synthesize the opening segment of the next chapter ahead of time, while the current
    /// chapter still plays. Only the first segment is preloaded; the rest follow the normal
    /// in-chapter preload once the chapter starts.
    func preloadNextUnit(_ unit: TTSNarrationUnit) {
        let text = unit.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let fingerprint = Self.fingerprint(text: text, attributions: unit.speakerAttributions?.count ?? 0)
        // Never treat the chapter currently playing as the "next" one.
        guard fingerprint != currentFingerprint else { return }
        // Already preloading this same chapter.
        if nextFingerprint == fingerprint { return }

        clearNextBuffer()
        let isDirectChapterAudio = DirectChapterAudioResolver.request(from: text) != nil
        guard isDirectChapterAudio
            || !GlobalSettings.shared.httpTtsUrlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }

        let provider: TTSAudioProvider
        do {
            provider = try injectedAudioProvider ?? TTSAudioProviderSelection.make(
                template: GlobalSettings.shared.httpTtsUrlTemplate,
                isDirectChapterAudio: isDirectChapterAudio
            )
        } catch {
            ttsLog("[TTS][HTTPEngine] preloadNextUnit provider failed: \(error.localizedDescription)")
            return
        }

        let segs = splitSegments(
            text: text,
            hints: unit.pronunciationHints,
            attributions: unit.speakerAttributions,
            provider: provider,
            isDirectChapterAudio: isDirectChapterAudio
        )
        guard !segs.isEmpty else { return }

        nextSegments = segs
        nextSpeechChunks = segs.map {
            TTSPronunciationSpeechText(text: $0.text, hints: $0.pronunciationHints).text
        }
        nextProvider = provider
        nextFingerprint = fingerprint
        preloadNextChunk(at: 0)
    }

    private func preloadNextChunk(at index: Int) {
        guard nextSegments.indices.contains(index),
              nextCache[index] == nil,
              nextActiveTasks[index] == nil else { return }
        guard let provider = nextProvider else { return }
        let chunkText = nextSpeechChunks[index]
        let requestID = UUID()
        let task = Task { [weak self, provider] in
            guard let self else { return }
            do {
                let data = try await self.fetchAudioDataWithRetry(
                    provider: provider,
                    text: chunkText,
                    title: self.lastTitle,
                    rate: self.lastRate,
                    index: index
                )
                guard !Task.isCancelled else { return }
                self.storeNextDownload(data, index: index, requestID: requestID)
            } catch {
                guard !Task.isCancelled else { return }
                self.nextActiveTasks[index] = nil
            }
        }
        nextActiveTasks[index] = DownloadTask(id: requestID, task: task, startedAt: Date())
    }

    private func storeNextDownload(_ data: Data, index: Int, requestID: UUID) {
        guard nextActiveTasks[index]?.id == requestID else { return }
        nextActiveTasks[index] = nil
        nextCache[index] = data
        ttsLog("[TTS][HTTPEngine] next chapter segment cached index=\(index) bytes=\(data.count)")
    }

    func pause() {
        ttsLog("[TTS][HTTPEngine] pause requested isPlaying=\(isPlaying) index=\(currentIndex) playerPlaying=\(audioPlayer?.isPlaying ?? false)")
        guard isPlaying else { return }
        audioPlayer?.pause()
        stopSilence()
        gapTrace.cancel()
        resumePlaybackTime = audioPlayer?.currentTime ?? 0
        isPaused = true
        isPlaying = false
        endBackgroundTask()
        ttsLog("[TTS][HTTPEngine] pause done currentTime=\(resumePlaybackTime)")
    }

    func resume() {
        ttsLog("[TTS][HTTPEngine] resume requested isPlaying=\(isPlaying) isPaused=\(isPaused) index=\(currentIndex) waiting=\(isWaitingForNextUnit)")
        guard !isPlaying, isPaused else { return }
        beginBackgroundTask()
        isPaused = false
        isPlaying = true

        // Paused while waiting on the next chapter. If it arrived during the pause, play it
        // now; otherwise go back to waiting rather than replaying the finished chapter.
        if isWaitingForNextUnit {
            if let unit = pendingUnit {
                pendingUnit = nil
                isWaitingForNextUnit = false
                ttsLog("[TTS][HTTPEngine] resume plays chapter held during pause")
                speak(
                    text: unit.text,
                    title: "",
                    rate: lastRate,
                    pronunciationHints: unit.pronunciationHints,
                    speakerAttributions: unit.speakerAttributions
                )
                return
            }
            startSilence()
            ttsLog("[TTS][HTTPEngine] resume back into waiting state")
            return
        }

        // Consume the saved offset once; a later resume must re-capture it at its own pause.
        let resumeTime = resumePlaybackTime
        resumePlaybackTime = 0

        if loadedPlayerIndex == currentIndex, let audioPlayer, audioPlayer.hasLoadedAudio {
            let success = audioPlayer.play()
            isPlaying = success
            ttsLog("[TTS][HTTPEngine] resume player success=\(success) currentTime=\(audioPlayer.currentTime)")
        } else if let data = audioCache[currentIndex], resumeTime > 0.1 {
            // The player was gone but the chunk audio is still cached: rebuild and seek back to
            // where we paused instead of re-reading the sentence from the top.
            resumeCachedChunk(data, at: currentIndex, from: resumeTime, token: playbackToken)
        } else {
            playChunk(at: currentIndex, token: playbackToken)
        }
        if isPlaying {
            startPreloading(token: playbackToken)
        }
    }

    /// Rebuilds the reusable audio graph after iOS reports that its media services were
    /// reset. The HTTP bytes remain cached, so recovery does not create another network
    /// request or restart the current chunk from its beginning.
    func recoverAfterAudioSessionReset() {
        guard isPlaying, !isPaused else { return }
        if isWaitingForNextUnit {
            silence.restart()
            return
        }
        guard let data = audioCache[currentIndex] else {
            playChunk(at: currentIndex, token: playbackToken)
            return
        }
        let resumeAt = audioPlayer?.currentTime ?? resumePlaybackTime
        ttsLog("[TTS][HTTPEngine] recovering after media-services reset index=\(currentIndex) offset=\(resumeAt)")
        resumeCachedChunk(data, at: currentIndex, from: resumeAt, token: playbackToken)
    }

    /// Audio interruption (another app / route change took the session) ended. Rebuild the
    /// current chunk from cache instead of reusing the pre-interruption graph, which the
    /// interruption may have left stale. On the device the old path left the queue stuck on
    /// one chunk for minutes: the player showed "playing", but no audio played and no
    /// chunk-ended callback fired, so nothing advanced to the next segment.
    func resumeAfterInterruption() {
        ttsLog("[TTS][HTTPEngine] resume after interruption index=\(currentIndex) waiting=\(isWaitingForNextUnit) cached=\(audioCache.count)")
        beginBackgroundTask()
        isPaused = false
        isPlaying = true

        if isWaitingForNextUnit {
            if let unit = pendingUnit {
                pendingUnit = nil
                isWaitingForNextUnit = false
                speak(text: unit.text, title: "", rate: lastRate,
                      pronunciationHints: unit.pronunciationHints,
                      speakerAttributions: unit.speakerAttributions)
                return
            }
            startSilence()
            return
        }

        let resumeAt = resumePlaybackTime
        resumePlaybackTime = 0
        if let data = audioCache[currentIndex] {
            resumeCachedChunk(data, at: currentIndex, from: resumeAt, token: playbackToken)
        } else {
            playChunk(at: currentIndex, token: playbackToken)
        }
        startPreloading(token: playbackToken)
        scheduleResumeHealthCheck()
    }

    /// A few seconds after an interruption rebuild, confirm the graph actually advanced. If it
    /// resumed but the current chunk did not move (stale/stopped engine), rebuild the chunk once
    /// more instead of leaving the queue silent on it.
    private func scheduleResumeHealthCheck() {
        guard !resumeCheckPending else { return }
        resumeCheckPending = true
        resumeAnchorTime = audioPlayer?.currentTime ?? 0
        let token = playbackToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self, token == self.playbackToken else { return }
            self.resumeCheckPending = false
            self.checkResumeHealth(token: token)
        }
    }

    private func checkResumeHealth(token: UUID) {
        guard isPlaying, !isPaused, token == playbackToken else { return }
        guard let player = audioPlayer else {
            ttsDiag("[TTS][HTTPEngine] resume health: missing player, rebuilding",
                    context: diagnosticsSnapshot(), level: .warning)
            playChunk(at: currentIndex, token: token)
            return
        }
        let now = player.currentTime
        let engineRunning = player.engine.isRunning
        let advanced = now - resumeAnchorTime
        if !engineRunning || advanced < 0.05 {
            var snap = diagnosticsSnapshot()
            snap["engineRunning"] = engineRunning
            snap["anchor"] = resumeAnchorTime
            snap["now"] = now
            snap["advanced"] = advanced
            ttsDiag("[TTS][HTTPEngine] resume health: stalled, rebuilding",
                    context: snap, level: .warning)
            audioPlayer?.clear()
            audioPlayer = nil
            loadedPlayerIndex = nil
            playChunk(at: currentIndex, token: token)
        } else {
            ttsDiag("[TTS][HTTPEngine] resume health: ok advanced=\(advanced)",
                    context: ["index": currentIndex])
        }
    }

    func stop() {
        ttsLog("[TTS][HTTPEngine] stop requested")
        playbackToken = UUID()
        resetPlaybackState()
        onStop?()
    }

    func updateRate(_ rate: Float) {
        guard lastRate != rate else { return }
        lastRate = rate
        guard !segments.isEmpty else { return }
        ttsLog("[TTS][HTTPEngine] updateRate live rate=\(rate) serverControlsSpeed=\(serverControlsSpeed) index=\(currentIndex)")

        if !serverControlsSpeed {
            // The audio bytes are rate-independent; retune the live player and keep the cache.
            audioPlayer?.rate = clientPlaybackRate
            return
        }

        // Server-synthesized audio embeds the old speed, so everything downloaded so far is
        // stale: drop it and re-synthesize from the current chunk at the new speed.
        invalidateDownloads()
        clearNextBuffer()
        failedPreloads.removeAll()
        audioCache.removeAll()
        pendingPlaybackIndex = nil
        resumePlaybackTime = 0
        loadedPlayerIndex = nil
        audioPlayer?.clear()
        if isPlaying {
            playChunk(at: currentIndex, token: playbackToken)
        }
        // A paused session re-fetches naturally on resume, because the cache is now empty.
    }

    func skipForward() {
        ttsLog("[TTS][HTTPEngine] skipForward requested index=\(currentIndex) count=\(segments.count)")
        guard !segments.isEmpty else { return }
        let nextIndex = currentIndex + 1
        guard nextIndex < segments.count else {
            handlePageChunksFinished(token: playbackToken)
            return
        }
        jumpToChunk(at: nextIndex)
    }

    func skipBackward() {
        ttsLog("[TTS][HTTPEngine] skipBackward requested index=\(currentIndex) count=\(segments.count)")
        guard !segments.isEmpty else { return }
        jumpToChunk(at: max(currentIndex - 1, 0))
    }

    func seekToSegment(_ index: Int) {
        guard !segments.isEmpty else { return }
        let targetIndex = max(0, min(index, segments.count - 1))
        ttsLog("[TTS][HTTPEngine] seekToSegment requested index=\(targetIndex) current=\(currentIndex) isPlaying=\(isPlaying) isPaused=\(isPaused)")

        if isPlaying {
            jumpToChunk(at: targetIndex)
            return
        }

        invalidateDownloads()
        audioPlayer?.stop()
        loadedPlayerIndex = nil
        pendingPlaybackIndex = nil
        resumePlaybackTime = 0
        currentIndex = targetIndex
        isPaused = true
        publishSegmentChanged(index: targetIndex)

        if audioCache[targetIndex] == nil {
            downloadChunk(at: targetIndex, token: playbackToken, priority: .preload)
        }
        startPreloading(token: playbackToken)
    }

    // MARK: - Queue

    private func playChunk(at index: Int, token: UUID) {
        guard token == playbackToken else {
            ttsLog("[TTS][HTTPEngine] playChunk ignored stale token index=\(index)")
            return
        }
        guard !isPaused else {
            ttsLog("[TTS][HTTPEngine] playChunk paused index=\(index)")
            return
        }
        guard index < segments.count else {
            handlePageChunksFinished(token: token)
            return
        }

        currentIndex = index
        evictBehind(currentIndex: index)
        publishSegmentChanged(index: index)
        boundaryNext = audioCache[index] != nil ? "cached"
            : activeTasks[index] != nil ? "inflight"
            : failedPreloads.contains(index) ? "failed" : "miss"

        if let data = audioCache[index] {
            ttsLog("[TTS][HTTPEngine] playChunk cached index=\(index) bytes=\(data.count)")
            startPreloading(token: token)
            playAudioData(data, index: index, token: token)
            return
        }

        // Cache miss: real audio won't emit until the download lands. Start the silence
        // keep-alive so the audio session keeps producing samples and iOS doesn't suspend
        // the app while locked (the "locks after a while, resumes on unlock" bug).
        startSilence()

        if activeTasks[index] != nil {
            pendingPlaybackIndex = index
            ttsLog("[TTS][HTTPEngine] playChunk pending active preload index=\(index)")
            return
        }

        ttsDiag("[TTS][HTTPEngine] playChunk waiting download", context: [
            "index": index,
            "cached": audioCache.count,
            "active": activeTasks.count
        ])
        downloadChunk(at: index, token: token, priority: .current)
        startPreloading(token: token)
    }

    private func startPreloading(token: UUID) {
        guard token == playbackToken, !segments.isEmpty, !isPaused else { return }
        // Download completion does not move the playback cursor. Basing this window on
        // the completed download recursively synthesized the rest of the chapter.
        let index = currentIndex + 1
        let end = min(segments.count, index + preloadWindow)
        guard index < end else { return }

        for preloadIndex in index..<end {
            guard activeTasks.count < maxConcurrentDownloads else { return }
            guard audioCache[preloadIndex] == nil, activeTasks[preloadIndex] == nil,
                  !failedPreloads.contains(preloadIndex) else { continue }
            downloadChunk(at: preloadIndex, token: token, priority: .preload)
        }
    }

    /// Drop audio for segments well behind the audible one. Keeps the current chunk and a
    /// short look-back so replaying the previous chunk does not re-download; anything
    /// further back is re-fetched on demand if the listener seeks there.
    private func evictBehind(currentIndex: Int) {
        let cutoff = currentIndex - cachedKeepBehindSegments
        let stale = audioCache.keys.filter { $0 < cutoff }
        for idx in stale {
            audioCache.removeValue(forKey: idx)
        }
    }

    private enum DownloadPriority {
        case current
        case preload
    }

    /// Which provider synthesizes one segment.
    ///
    /// 多角色朗讀 swaps the voice per segment, which on this engine means a different
    /// provider instance per request — an Edge request carries its voice in the SSML it
    /// sends, so the voice is fixed the moment the request is built and cannot be changed
    /// for a request already in flight. Building a fresh provider per segment is therefore
    /// the only way to switch, and it is cheap: `EdgeTTSAudioProvider` is a value holding a
    /// voice and a stateless transport.
    ///
    /// An imported source switches the same way, by building a provider bound to a different
    /// imported source — one source is one voice, and a voice pack is a list of them.
    ///
    /// Direct chapter audio keeps the captured provider: it is a recording, not speech, and
    /// there is no text to re-speak in another voice.
    private func provider(forSegmentAt index: Int) -> any TTSAudioProvider {
        guard injectedAudioProvider == nil, segments.indices.contains(index) else {
            return audioProvider
        }
        let segment = segments[index]
        let voice = segment.speaker
            .flatMap { roleVoices[$0] }
            .flatMap(TTSRoleVoice.init(storageValue:))
        // Narration, and a quote nobody voiced or directed, keeps the narrator's provider.
        let delivery = segment.delivery?.isNeutral == false || segment.delivery?.persona != nil
            ? segment.delivery : nil
        guard voice != nil || delivery != nil else { return audioProvider }
        // Cast with a voice this engine cannot speak — an on-device voice while the network
        // engine is running, or a source that was deleted — reads in the narrator's voice
        // rather than failing the segment; its emotion still applies.
        switch audioProvider {
        case let edge as EdgeTTSAudioProvider:
            return EdgeTTSAudioProvider(voice: voice?.edgeVoice ?? edge.voice, delivery: delivery)
        case let azure as AzureTTSAudioProvider:
            let ref = voice?.cloudVoice(for: .azure).map(AzureTTSVoiceRef.init(storage:)) ?? azure.voice
            return AzureTTSAudioProvider(
                configuration: azure.configuration,
                voice: ref,
                delivery: delivery,
                supportedStyles: AzureTTSVoiceCatalog.shared.voice(named: ref.shortName).map { Set($0.styles) }
            )
        case let cloud as OpenAICompatibleTTSAudioProvider:
            return OpenAICompatibleTTSAudioProvider(
                configuration: cloud.configuration,
                voice: voice?.cloudVoice(for: cloud.configuration.service) ?? cloud.voice,
                delivery: delivery
            )
        case is CustomHTTPProvider:
            return CustomHTTPProvider(source: voice?.importedSource(), delivery: delivery)
        default:
            return audioProvider
        }
    }

    /// Which catalogue a narrator provider draws its cast from.
    static func family(of provider: any TTSAudioProvider) -> TTSVoiceFamily {
        switch provider {
        case is EdgeTTSAudioProvider: return .edge
        case is AzureTTSAudioProvider: return .azure
        case let cloud as OpenAICompatibleTTSAudioProvider:
            return cloud.configuration.service == .mimo ? .mimo : .openAI
        default: return .bookSource
        }
    }

    /// On-disk audio cache key for one segment: provider identity + rate + text.
    private func audioCacheKey(index: Int, provider: TTSAudioProvider, rate: Float) -> String {
        TTSAudioDiskCache.fingerprint(
            providerIdentity: provider.cacheIdentity,
            rate: rate,
            text: speechChunks[index]
        )
    }

    private func cachedAudio(index: Int, provider: TTSAudioProvider, rate: Float) -> Data? {
        guard speechChunks.indices.contains(index) else { return nil }
        return TTSAudioDiskCache.shared.data(forKey: audioCacheKey(index: index, provider: provider, rate: rate))
    }

    private func downloadChunk(at index: Int, token: UUID, priority: DownloadPriority) {
        guard token == playbackToken, index < segments.count else { return }
        if audioCache[index] != nil { return }
        if activeTasks[index] != nil {
            if priority == .current {
                pendingPlaybackIndex = index
                ttsLog("[TTS][HTTPEngine] download already active; marked pending index=\(index)")
            }
            return
        }

        // Give the audible segment a slot before speculative work, including after a
        // failed preload. Its replacement gets a new ID, so a late completion cannot
        // remove or populate the replacement request.
        if priority == .current, activeTasks.count >= maxConcurrentDownloads,
           let farthest = activeTasks.keys.filter({ $0 != currentIndex }).max() {
            activeTasks.removeValue(forKey: farthest)?.task.cancel()
        }
        guard activeTasks.count < maxConcurrentDownloads else { return }

        let requestID = UUID()
        let chunkText = speechChunks[index]
        let title = lastTitle
        let rate = lastRate
        let audioProvider = provider(forSegmentAt: index)

        // Disk cache hit: reuse persisted audio instead of re-downloading. Direct chapter
        // recordings are never stored, so a hit here is always a synthesized segment.
        if trimsSilence, let cached = cachedAudio(index: index, provider: audioProvider, rate: rate) {
            audioCache[index] = cached
            failedPreloads.remove(index)
            ttsLog("[TTS][HTTPEngine] disk cache hit index=\(index) bytes=\(cached.count)")
            if priority == .current, currentIndex == index,
               audioPlayer?.isPlaying != true, !isPaused {
                pendingPlaybackIndex = nil
                playChunk(at: index, token: token)
            } else {
                if index == currentIndex + 1 { enqueueNextIfReady() }
                startPreloading(token: token)
            }
            return
        }

        ttsLog("[TTS][HTTPEngine] provider request start index=\(index) provider=\(audioProvider.displayName) priority=\(priority) textCount=\(chunkText.count)")
        let task = Task { [weak self, audioProvider] in
            guard let self else { return }
            do {
                let data = try await self.fetchAudioDataWithRetry(
                    provider: audioProvider,
                    text: chunkText,
                    title: title,
                    rate: rate,
                    index: index
                )
                guard !Task.isCancelled else { return }
                // Back on the main actor: the task inherits it, and only the provider's request
                // runs elsewhere.
                self.handleDownloadedData(data, index: index, token: token, requestID: requestID, priority: priority)
            } catch {
                // Only our own cancellation retires a request silently. A provider can
                // independently cancel its transport; leaving that entry active forever
                // would leave playback waiting for a completion that will never arrive.
                guard !Task.isCancelled else {
                    ttsLog("[TTS][HTTPEngine] provider request cancelled index=\(index)")
                    return
                }
                self.handleDownloadFailure(error, index: index, token: token, requestID: requestID, priority: priority)
            }
        }

        activeTasks[index] = DownloadTask(id: requestID, task: task, startedAt: Date())
    }

    private func fetchAudioDataWithRetry(
        provider: TTSAudioProvider,
        text: String,
        title: String,
        rate: Float,
        index: Int
    ) async throws -> Data {
        // Edge returns explicit protocol/service failures. Surface them without the legacy
        // imported-source retry delay; retrying an incompatible handshake cannot repair it.
        if provider is EdgeTTSAudioProvider {
            return try await provider.audioData(for: text, title: title, rate: rate)
        }
        var lastError: Error?
        for attempt in 0...maxDownloadRetries {
            do {
                return try await provider.audioData(for: text, title: title, rate: rate)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw error
            } catch {
                lastError = error
                // Only transient failures recover by sending the same text again. Invalid
                // credentials, source scripts, endpoint problems and 4xx business errors
                // need correction, not repeated requests followed by an omitted paragraph.
                guard Self.isTransientRetryable(error), attempt < maxDownloadRetries else { break }
                ttsDiag("[TTS][HTTPEngine] provider retry", context: [
                    "index": index,
                    "attempt": attempt + 1,
                    "max": maxDownloadRetries,
                    "error": error.localizedDescription
                ], level: .warning)
                // Bounded, growing backoff for the transient failures above.
                try await Task.sleep(nanoseconds: 700_000_000 * UInt64(attempt + 1))
            }
        }
        throw lastError ?? TTSAudioProviderError.emptyData
    }

    /// 可靠重发同一文本恢复的瞬时失败：网络抖动、偶发空返回/解析截断、429 与 5xx。
    /// 鉴权、端点、JS 模板与 4xx 业务错误重发不会修好，直接抛出。
    nonisolated static func isTransientRetryable(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(urlError.code)
        }
        if let cloud = error as? CloudTTSError {
            switch cloud {
            case .emptyAudio, .invalidResponse, .rateLimited:
                return true
            case let .serviceStatus(status, _):
                return (500...599).contains(status)
            case .missingKey, .invalidEndpoint, .unauthorized:
                return false
            }
        }
        if let providerError = error as? TTSAudioProviderError {
            switch providerError {
            case .emptyData, .unrecognisedAudioPayload, .responsePostProcessingFailed:
                return true
            case let .badStatus(status, _):
                return (500...599).contains(status)
            case .emptyTemplate, .invalidURL, .jsTemplateProducedNothing,
                 .jsResultNotRequestable:
                return false
            }
        }
        return false
    }

    private func handleDownloadedData(
        _ data: Data,
        index: Int,
        token: UUID,
        requestID: UUID,
        priority: DownloadPriority
    ) {
        guard token == playbackToken, activeTasks[index]?.id == requestID else {
            ttsLog("[TTS][HTTPEngine] provider result ignored stale token index=\(index)")
            return
        }
        let startedAt = activeTasks[index]?.startedAt ?? Date()
        activeTasks[index] = nil

        let isPendingPlayback = pendingPlaybackIndex == index && currentIndex == index
        audioCache[index] = data
        failedPreloads.remove(index)

        // Persist synthesized audio for a later replay or reopened chapter. Direct chapter
        // recordings are fetched by link, not synthesized, and are skipped.
        if trimsSilence, speechChunks.indices.contains(index) {
            let provider = provider(forSegmentAt: index)
            TTSAudioDiskCache.shared.store(data, forKey: audioCacheKey(index: index, provider: provider, rate: lastRate), limitMB: GlobalSettings.shared.ttsAudioCacheLimitMB)
        }
        let downloadMs = Int(Date().timeIntervalSince(startedAt) * 1000)
        ttsDiag("[TTS][HTTPEngine] provider result success", context: [
            "index": index,
            "bytes": data.count,
            "textCount": segments.indices.contains(index) ? segments[index].text.count : 0,
            "downloadMs": downloadMs,
            "cached": audioCache.count,
            "active": activeTasks.count
        ])

        if (priority == .current || isPendingPlayback),
           currentIndex == index,
           audioPlayer?.isPlaying != true,
           !isPaused {
            pendingPlaybackIndex = nil
            playChunk(at: index, token: token)
        } else {
            if index == currentIndex + 1 { enqueueNextIfReady() }
            startPreloading(token: token)
        }
    }

    /// Queues the segment after the one playing on the player, so it follows with no gap.
    ///
    /// Not queued — and loaded at the boundary as before — when it has not downloaded yet,
    /// when its audio format differs from the playing one's, or when it will not decode (the
    /// boundary path then reports that failure against the right segment).
    private func enqueueNextIfReady() {
        // 需要段间停顿时不预排队：交给边界路径统一延后，避免上一块刚结束下一块已贴上来。
        guard paragraphGapSeconds <= 0 else { return }
        let next = currentIndex + 1
        guard isPlaying, !isPaused, !isWaitingForNextUnit,
              loadedPlayerIndex == currentIndex, queuedPlayerIndex == nil,
              segments.indices.contains(next),
              let player = audioPlayer, player.isPlaying,
              let data = audioCache[next] else { return }
        do {
            if try player.enqueue(data: data, trimsSilence: trimsSilence,
                                   leadingSilence: chunkLeadingSilence,
                                   trailingSilence: chunkTrailingSilence) {
                queuedPlayerIndex = next
                ttsLog("[TTS][HTTPEngine] queued gapless index=\(next)")
            }
        } catch {
            ttsLog("[TTS][HTTPEngine] queue decode failed index=\(next) error=\(error.localizedDescription)")
        }
    }

    /// The player moved on to the queued segment by itself.
    private func handleAdvancedToQueuedChunk() {
        guard let next = queuedPlayerIndex, segments.indices.contains(next), isPlaying, !isPaused else { return }
        queuedPlayerIndex = nil
        currentIndex = next
        loadedPlayerIndex = next
        resumePlaybackTime = 0
        gapTrace.segmentEnded(next - 1)
        gapTrace.segmentStarted(next, next: "queued")
        publishSegmentChanged(index: next)
        if let audioPlayer { onPlaybackStarted?(audioPlayer.effectiveDuration) }
        ttsLog("[TTS][HTTPEngine] advanced gapless index=\(next)")
        startPreloading(token: playbackToken)
        enqueueNextIfReady()
    }

    private func handleDownloadFailure(
        _ error: Error,
        index: Int,
        token: UUID,
        requestID: UUID,
        priority: DownloadPriority
    ) {
        guard token == playbackToken, activeTasks[index]?.id == requestID else {
            ttsLog("[TTS][HTTPEngine] provider failure ignored stale token index=\(index)")
            return
        }
        activeTasks[index] = nil
        failedPreloads.insert(index)

        let isPendingPlayback = pendingPlaybackIndex == index && currentIndex == index
        ttsLog("[TTS][HTTPEngine] provider request failed index=\(index) error=\(error.localizedDescription)")
        guard currentIndex == index, Self.shouldStopAfterCurrentChunkFailure(
            isCurrentRequest: priority == .current,
            isPendingPlayback: isPendingPlayback
        ) else {
            // A preload that failed for a segment further ahead: playback will request it
            // again through `playChunk` when it gets there, so nothing is lost yet.
            startPreloading(token: token)
            return
        }

        pendingPlaybackIndex = nil
        pauseForChunkFailure(index: index, token: token, error: error)
    }

    /// Keep the failed segment as the next audible one. Resume retries this exact text;
    /// neither a failed download nor invalid audio counts as having read a paragraph.
    private func pauseForChunkFailure(index: Int, token: UUID, error: Error) {
        guard token == playbackToken, currentIndex == index else { return }
        pause()
        invalidateDownloads()
        audioCache[index] = nil
        loadedPlayerIndex = nil
        resumePlaybackTime = 0
        audioPlayer?.clear()
        AppLogger.error(
            "[TTS] 段落取得失敗，保留位置並暫停",
            context: [
                "index": index,
                "reason": String(describing: error)
            ],
            level: .warning
        )
        onError?(TTSPlaybackError.chunkUnavailable(index: index, underlying: error))
    }

    /// End the session with a visible error when the audio graph itself cannot continue.
    private func failPlayback(_ error: Error, token: UUID) {
        guard token == playbackToken else { return }
        ttsDiag("[TTS][HTTPEngine] playback failed", context: [
            "error": error.localizedDescription
        ], level: .warning)
        resetPlaybackState()
        onError?(error)
        onStop?()
    }

    // MARK: - Playback

    /// Client-side playback rate: 1.0 when the source synthesizes at the requested speed
    /// itself; otherwise the UI rate (0.5 == 100%) as a plain multiplier. No 2.0 ceiling
    /// any more — `TTSChunkAudioPlayer` replaced `AVAudioPlayer`, whose documented
    /// 0.5–2.0 `rate` range silently swallowed everything above 200%.
    private var clientPlaybackRate: Float {
        serverControlsSpeed ? 1.0 : lastRate / 0.5
    }

    private func playAudioData(_ data: Data, index: Int, token: UUID) {
        guard token == playbackToken else {
            ttsLog("[TTS][HTTPEngine] play ignored stale token index=\(index)")
            return
        }

        do {
            stopSilence()   // real audio is about to play; stop the keep-alive silence

            let player = audioPlayer ?? TTSChunkAudioPlayer()
            player.delegate = self
            try player.load(data: data, trimsSilence: trimsSilence,
                            leadingSilence: chunkLeadingSilence,
                            trailingSilence: chunkTrailingSilence)
            player.rate = clientPlaybackRate
            audioPlayer = player
            loadedPlayerIndex = index
            queuedPlayerIndex = nil

            let success = player.play()
            isPlaying = success
            ttsLog("[TTS][HTTPEngine] play submitted index=\(index) success=\(success) duration=\(player.duration) rate=\(player.rate)")

            if !success {
                failPlayback(TTSPlaybackError.playbackFailed(index: index), token: token)
            } else {
                gapTrace.segmentStarted(index, next: boundaryNext)
                // Wall-clock length, so the Now Playing clock matches what is heard.
                onPlaybackStarted?(player.effectiveDuration)
                enqueueNextIfReady()
            }
        } catch {
            // The bytes, not just the error: a rate-limit page, a JSON quota notice and a
            // truncated body all surface as the same opaque `kAudioFileError_InvalidFile`
            // ('dta?', 1685348671). `TTSAudioProvider` now rejects non-audio payloads before
            // they are cached, so reaching here means something got past that — and this is
            // the only line that can say what, on a device, from a locked screen.
            ttsLog("[TTS][HTTPEngine] player init failed index=\(index) error=\(error.localizedDescription) payload=\(TTSAudioPayload.diagnosticHead(of: data))")
            audioCache[index] = nil
            pauseForChunkFailure(index: index, token: token, error: error)
        }
    }

    /// Rebuilds the chunk player for the already-cached current chunk and seeks to `time`,
    /// so a resume after the OS discarded the paused player continues mid-sentence.
    private func resumeCachedChunk(_ data: Data, at index: Int, from time: TimeInterval, token: UUID) {
        guard token == playbackToken else { return }
        do {
            stopSilence()   // real audio is about to play; stop the keep-alive silence

            let player = audioPlayer ?? TTSChunkAudioPlayer()
            player.delegate = self
            try player.load(data: data, trimsSilence: trimsSilence,
                            leadingSilence: chunkLeadingSilence,
                            trailingSilence: chunkTrailingSilence)
            player.rate = clientPlaybackRate
            player.currentTime = min(max(0, time), max(0, player.duration - 0.05))
            audioPlayer = player
            loadedPlayerIndex = index
            queuedPlayerIndex = nil
            currentIndex = index

            let success = player.play()
            isPlaying = success
            ttsLog("[TTS][HTTPEngine] resume cached chunk index=\(index) seekTo=\(time) duration=\(player.duration) success=\(success)")
            if success {
                onPlaybackStarted?(player.effectiveDuration)
                enqueueNextIfReady()
            } else {
                failPlayback(TTSPlaybackError.playbackFailed(index: index), token: token)
            }
        } catch {
            ttsLog("[TTS][HTTPEngine] resume cached chunk failed index=\(index) error=\(error.localizedDescription)")
            pauseForChunkFailure(index: index, token: token, error: error)
        }
    }

    private func jumpToChunk(at index: Int) {
        guard index >= 0, index < segments.count else { return }
        gapTrace.cancel()
        invalidateDownloads()
        audioPlayer?.stop()
        loadedPlayerIndex = nil
        pendingPlaybackIndex = nil
        resumePlaybackTime = 0
        currentIndex = index
        publishSegmentChanged(index: index)

        isPaused = false
        isPlaying = true
        beginBackgroundTask()
        playChunk(at: index, token: playbackToken)
    }

    private func publishSegmentChanged(index: Int) {
        guard segments.indices.contains(index) else { return }
        onSegmentChanged?(TTSActiveSegment(
            index: index,
            total: segments.count,
            text: segments[index].text,
            narrationRange: segments[index].sourceRange
        ))
    }

    private func handlePlaybackEnded(successfully flag: Bool) {
        let finishedIndex = currentIndex
        ttsLog("[TTS][HTTPEngine] playback ended index=\(finishedIndex) successfully=\(flag)")
        guard flag else {
            failPlayback(TTSPlaybackError.playbackFailed(index: finishedIndex), token: playbackToken)
            return
        }

        guard isPlaying, !isPaused else { return }
        gapTrace.segmentEnded(finishedIndex)

        let token = playbackToken
        let gap = paragraphGapSeconds
        guard gap > 0 else {
            playChunk(at: finishedIndex + 1, token: token)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + gap) { [weak self] in
            guard let self, self.isPlaying, !self.isPaused, self.playbackToken == token else { return }
            self.playChunk(at: finishedIndex + 1, token: token)
        }
    }

    private func handlePageChunksFinished(token: UUID) {
        guard token == playbackToken else { return }
        ttsDiag("[TTS][HTTPEngine] page chunks finished", context: ["count": segments.count])

        switch onPageFinished?() ?? .finished {
        case let .ready(next) where !next.text.isEmpty:
            speak(
                text: next.text,
                title: "",
                rate: lastRate,
                pronunciationHints: next.pronunciationHints,
                speakerAttributions: next.speakerAttributions
            )
        case .waiting:
            enterWaitingForNextUnit()
        case .ready, .finished:
            ttsDiag("[TTS][HTTPEngine] chapter end: session finishing", level: .warning)
            resetPlaybackState()
            onStop?()
        }
    }

    /// Hold the session open while the host fetches + lays out the next chapter, exactly as
    /// the chunk-gap path does: background task claimed, looped silence emitting, no stop.
    private func enterWaitingForNextUnit() {
        guard !isWaitingForNextUnit else { return }
        isWaitingForNextUnit = true
        audioPlayer?.stop()
        loadedPlayerIndex = nil
        isPlaying = true
        beginBackgroundTask()
        startSilence()
        ttsDiag("[TTS][HTTPEngine] waiting for next chapter")
    }

    func supplyPendingUnit(_ unit: TTSNarrationUnit) {
        guard isWaitingForNextUnit else {
            ttsLog("[TTS][HTTPEngine] supplyPendingUnit ignored not waiting")
            return
        }
        guard !unit.text.isEmpty else {
            ttsDiag("[TTS][HTTPEngine] supplyPendingUnit empty text; stopping", level: .warning)
            isWaitingForNextUnit = false
            resetPlaybackState()
            onStop?()
            return
        }
        guard !isPaused else {
            ttsLog("[TTS][HTTPEngine] supplyPendingUnit held; playback is paused")
            pendingUnit = unit
            return
        }
        ttsDiag("[TTS][HTTPEngine] supplyPendingUnit resuming", context: ["textCount": unit.text.count])
        isWaitingForNextUnit = false
        // `speak` resets state and mints a fresh token — the wait IS the chapter boundary.
        speak(
            text: unit.text,
            title: "",
            rate: lastRate,
            pronunciationHints: unit.pronunciationHints,
            speakerAttributions: unit.speakerAttributions
        )
    }

    private func invalidateDownloads() {
        playbackToken = UUID()
        activeTasks.values.forEach { $0.task.cancel() }
        activeTasks.removeAll()
        pendingPlaybackIndex = nil
    }

    private func resetPlaybackState() {
        invalidateDownloads()
        clearNextBuffer()
        isWaitingForNextUnit = false
        pendingUnit = nil
        failedPreloads.removeAll()
        audioCache.removeAll()
        segments.removeAll()
        speechChunks.removeAll()
        currentIndex = 0
        isPaused = false
        pendingPlaybackIndex = nil
        resumePlaybackTime = 0
        isPlaying = false
        loadedPlayerIndex = nil
        audioPlayer?.clear()
        stopSilence()
        gapTrace.reset()
        endBackgroundTask()
    }

    /// Reset only the transient playback state while keeping a migrated chapter's cached
    /// audio and segments intact (the preloaded next chapter was adopted wholesale).
    private func resetTransientPlaybackState() {
        invalidateDownloads()
        failedPreloads.removeAll()
        pendingPlaybackIndex = nil
        loadedPlayerIndex = nil
        queuedPlayerIndex = nil
        resumePlaybackTime = 0
        isPaused = false
        audioPlayer?.clear()
    }

    /// Adopt the preloaded next chapter's opening segment, if it matches the chapter about to
    /// be spoken. Returns false when there is no matching preload (the normal path then runs
    /// the full reset and synthesizes from the top).
    private func adoptNextChapterIfMatches(_ fingerprint: String) -> Bool {
        guard nextFingerprint == fingerprint,
              !nextSegments.isEmpty,
              let nextProvider,
              nextCache[0] != nil else {
            return false
        }
        segments = nextSegments
        speechChunks = nextSpeechChunks
        audioCache = nextCache
        audioProvider = nextProvider
        clearNextBuffer()
        currentFingerprint = fingerprint
        ttsLog("[TTS][HTTPEngine] adopted preloaded next chapter segments=\(segments.count) cached=\(audioCache.count)")
        return true
    }

    private func clearNextBuffer() {
        nextActiveTasks.values.forEach { $0.task.cancel() }
        nextActiveTasks.removeAll()
        nextSegments.removeAll()
        nextSpeechChunks.removeAll()
        nextCache.removeAll()
        nextProvider = nil
        nextFingerprint = nil
    }

    // MARK: - Silence keep-alive

    /// Start emitting looped silence so the audio session has active output while waiting
    /// for the next chunk to download. Idempotent and only while not paused.
    private func startSilence() {
        guard !isPaused else { return }
        silence.start()
    }

    /// Stop the keep-alive silence. Called when real chunk playback begins, on pause, stop, and reset.
    private func stopSilence() {
        silence.stop()
    }

    // MARK: - Diagnostics snapshot

    /// 后台/诊断快照：缓存段数、在途任务、失败段、等待状态、音频会话激活。
    /// 供前后台切换与后台任务过期时落盘，定位后台卡在下载、章等待还是会话被停。
    func diagnosticsSnapshot() -> [String: Any] {
        [
            "isPlaying": isPlaying,
            "isPaused": isPaused,
            "waitingNext": isWaitingForNextUnit,
            "index": currentIndex,
            "total": segments.count,
            "cached": audioCache.count,
            "nextCached": nextCache.count,
            "active": activeTasks.count,
            "nextActive": nextActiveTasks.count,
            "failed": failedPreloads.count,
            "pending": pendingPlaybackIndex ?? -1
        ]
    }

    // MARK: - Background task

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "HTTP TTS Playback") { [weak self] in
            ttsDiag("[TTS][HTTPEngine] background task expired", context: self?.diagnosticsSnapshot() ?? [:], level: .warning)
            self?.endBackgroundTask()
        }
        ttsDiag("[TTS][HTTPEngine] background task started", context: diagnosticsSnapshot())
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        ttsDiag("[TTS][HTTPEngine] background task ended", context: diagnosticsSnapshot())
        backgroundTask = .invalid
    }

    /// Ending the background task and tearing down the audio graph are main-actor work. The
    /// coordinator owns the engine and is released on main, so this runs inline; Swift 6.4
    /// back-deploys isolated deinit for the main actor, so iOS 17 has it.
    isolated deinit {
        playbackToken = UUID()
        resetPlaybackState()
    }
}

extension HTTPTTSEngine: TTSChunkAudioPlayerDelegate {
    // Decode failures surface from `TTSChunkAudioPlayer.load(data:)` before playback starts;
    // current-chunk failures are reported to the coordinator instead of being skipped.
    func chunkAudioPlayerDidFinishPlaying(_ player: TTSChunkAudioPlayer, successfully flag: Bool) {
        // The player validates its schedule token and calls us on the main queue. Another
        // async hop here allowed a seek/new chunk to land between that validation and this
        // cursor advance, turning the previous chunk's completion into a skipped new chunk.
        guard player === audioPlayer else { return }
        handlePlaybackEnded(successfully: flag)
    }

    func chunkAudioPlayerDidAdvanceToQueuedChunk(_ player: TTSChunkAudioPlayer) {
        guard player === audioPlayer else { return }
        handleAdvancedToQueuedChunk()
    }
}

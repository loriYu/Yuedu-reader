import CryptoKit
import Foundation

/// On-disk store for already-synthesized network-TTS segments.
///
/// The engine otherwise keeps active segments in memory only: a replay of the previous
/// chunk, a reopened chapter, or a backgrounded-then-foregrounded read re-downloads
/// everything. This cache persists synthesized audio between listening sessions under a
/// content fingerprint, so a second encounter reads from disk instead of the network.
///
/// Its size cap is **independent** of the global cache limit (Settings → 快取管理): the
/// TTS picker owns the MB budget here, and overflow is evicted LRU (oldest first).
///
/// Only network providers are cached here; direct chapter-audio links are not synthesized
/// and are never stored through this type.
final class TTSAudioDiskCache: Sendable {
    static let shared = TTSAudioDiskCache()

    /// Bumped when the fingerprint scheme or stored payload meaningfully changes, so an
    /// older build's entries can never be served under a new rule.
    private static let schemeRevision = "tts-audio-v1"

    private let queue = DispatchQueue(label: "com.yuedu.ttsAudioDiskCache", qos: .utility)
    private let directory: URL

    private init() {
        let dir = StorageLocations.ttsAudioCache
        directory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Self.excludeFromBackup(dir)
    }

    /// Stable filename for one synthesis request.
    ///
    /// `identity` pins the service, voice/source and delivery; `rate` matters because
    /// network TTS synthesizes the speed into the audio; `text` is the segment. Two inputs
    /// that differ in any of these resolve to a different entry, so a swapped voice, mood
    /// or speed can never reuse stale audio.
    static func fingerprint(providerIdentity: String, rate: Float, text: String) -> String {
        var hasher = SHA256()
        func feed(_ string: String) {
            hasher.update(data: Data(string.utf8))
        }
        feed(schemeRevision)
        feed("|")
        feed(providerIdentity)
        feed("|")
        feed(String(format: "%.4f", rate))
        feed("|")
        feed(text)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Read a cached segment. Nil when absent or unreadable; the engine then falls back
    /// to the network path exactly as before. A hit refreshes the entry's modification
    /// date so LRU eviction treats the just-used segment as recent.
    func data(forKey key: String) -> Data? {
        queue.sync {
            let url = fileURL(key)
            guard let data = try? Data(contentsOf: url) else { return nil }
            var touch = URLResourceValues()
            touch.contentModificationDate = Date()
            try? url.setResourceValues(touch)
            return data
        }
    }

    /// Persist a synthesized segment, then trim the store back to the budget. Disk writes
    /// are asynchronous and never block playback; a failed write only means this entry is
    /// absent next time. `limitMB` is read on the calling actor (MainActor) up front so
    /// this non-isolated store never touches the MainActor-isolated GlobalSettings itself.
    func store(_ data: Data, forKey key: String, limitMB: Int) {
        guard !key.isEmpty, !data.isEmpty else { return }
        let limitBytes = Int64(limitMB) * 1024 * 1024
        queue.async {
            do {
                try data.write(to: self.fileURL(key), options: .atomic)
                self.trimToLimit(limitBytes: limitBytes)
            } catch {
                AppLogger.error("[TTS] 音訊快取寫入失敗", error: error, context: ["key": key])
            }
        }
    }

    /// Drop every entry. Wired to 快取管理 → 清除音頻快取 and the TTS settings row.
    func removeAll() {
        queue.sync {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            Self.excludeFromBackup(directory)
        }
    }

    private func fileURL(_ key: String) -> URL {
        directory.appendingPathComponent(key)
    }

    /// Evict least-recently-used entries until the store fits four fifths of the cap, so
    /// writes right after a trim do not start another pass. Deterministic tie-break on
    /// the path, matching the global cache policy.
    private func trimToLimit(limitBytes: Int64) {
        let targetBytes = limitBytes / 5 * 4

        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        ) else { return }

        struct Entry {
            let url: URL
            let bytes: Int64
            let lastUsed: Date
        }
        var entries: [Entry] = []
        var total: Int64 = 0

        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
            ), values.isRegularFile == true else { continue }
            let bytes = Int64(values.fileSize ?? 0)
            total += bytes
            entries.append(Entry(
                url: url,
                bytes: bytes,
                lastUsed: values.contentModificationDate ?? Date.distantPast
            ))
        }

        guard total > limitBytes else { return }
        entries.sort {
            $0.lastUsed != $1.lastUsed
                ? $0.lastUsed < $1.lastUsed
                : $0.url.path < $1.url.path
        }
        for entry in entries {
            guard total > targetBytes else { break }
            do {
                try FileManager.default.removeItem(at: entry.url)
                total -= entry.bytes
            } catch {
                AppLogger.error("[TTS] 音訊快取淘汰失敗", error: error, context: ["item": entry.url.lastPathComponent])
            }
        }
    }

    private static func excludeFromBackup(_ url: URL) {
        do {
            let current = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
            guard current.isExcludedFromBackup != true else { return }
            var mutable = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try mutable.setResourceValues(values)
        } catch {
            AppLogger.error("[TTS] 音訊快取目錄無法排除備份", error: error)
        }
    }
}

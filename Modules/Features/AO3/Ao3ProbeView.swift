import SwiftUI
import WebKit

/// 待在 App 内打开的镜像站点。
private struct ProbeOpenTarget: Identifiable {
    let id: String
    let url: URL
    let title: String
}

/// AO3 镜像探测页：检测镜像可用性、从发布页抽取候选镜像、加入列表并在 App 内打开。
/// 平移自旧 AO3Mirror 仓 `ProbeScreen.swift`，复用仓内 `MirrorStore` / `MirrorSourceFetcher` / `Ao3ProbeEngine`。
struct Ao3ProbeView: View {
    @EnvironmentObject private var store: BookStore
    @StateObject private var mirrorStore = MirrorStore()
    @StateObject private var browser = BrowserState()

    @State private var results: [Ao3ProbeResult] = []
    @State private var probing = false
    @State private var openTarget: ProbeOpenTarget?
    @State private var engine: Ao3ProbeEngine?
    @State private var candidates: [MirrorCandidate] = []
    @State private var fetchingSources = false
    @State private var fetchMessage: String?

    var body: some View {
        List {
            Section("镜像可用性") {
                Button {
                    Task { await runProbe() }
                } label: {
                    HStack {
                        Text(probing ? "检测中…" : "检测全部镜像")
                        Spacer()
                        if probing { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(probing)
                Text("只检测镜像能否连上；进入站点后在站内自行搜索。")
                    .font(.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .listRowBackground(Color.clear)

            Section("发布页候选") {
                Button {
                    Task { await refreshCandidates() }
                } label: {
                    HStack {
                        Text(fetchingSources ? "更新中…" : "从发布页更新")
                        Spacer()
                        if fetchingSources { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(fetchingSources || probing)
                if let fetchMessage {
                    Text(fetchMessage)
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
                ForEach(candidates) { candidate in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.host)
                                .fontWeight(.semibold)
                                .foregroundStyle(DSColor.textPrimary)
                            Text("来自 \(candidate.sourceName)")
                                .font(.caption2)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                        Spacer()
                        if let url = URL(string: candidate.url) {
                            Button("打开") {
                                openTarget = ProbeOpenTarget(id: candidate.id, url: url, title: candidate.host)
                            }
                        }
                        Button("加入") {
                            addCandidate(candidate)
                        }
                        .fontWeight(.semibold)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listRowBackground(Color.clear)

            Section("探测结果（按可用性排序）") {
                if results.isEmpty && !probing && pendingMirrors.isEmpty {
                    Text("点「检测全部镜像」；启用的镜像才会被检测。")
                        .foregroundStyle(DSColor.textSecondary)
                }
                ForEach(results.sorted(by: Self.sort)) { result in
                    row(for: result)
                        .listRowBackground(Color.clear)
                }
                ForEach(pendingMirrors) { mirror in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(mirror.name)
                                .fontWeight(.semibold)
                                .foregroundStyle(DSColor.textPrimary)
                            Spacer()
                            Text("未检测")
                                .font(.caption)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                        Text(mirror.baseUrl)
                            .font(.caption2)
                            .foregroundStyle(DSColor.textSecondary)
                        if let url = URL(string: mirror.baseUrl) {
                            Button("在 App 内打开") {
                                openTarget = ProbeOpenTarget(id: mirror.id, url: url, title: mirror.name)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("镜像探测")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $openTarget) { target in
            NavigationStack {
                BrowserPage(browser: browser, entry: .ao3Probe(target.url.absoluteString))
            }
            .environmentObject(store)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    Ao3MirrorManageView(mirrorStore: mirrorStore)
                } label: {
                    Image(systemName: "gearshape")
                }
            }
        }
        .onDisappear {
            engine?.clear()
        }
    }

    // MARK: - 探测

    private func runProbe() async {
        probing = true
        AppLogger.info("⟐ AO3 镜像探测开始", context: ["mirrors": mirrorStore.mirrors.count])
        let engine = Ao3ProbeEngine()
        self.engine = engine
        let res = await engine.probeAll(mirrorStore.mirrors)
        results = res

        for result in res {
            guard let i = mirrorStore.mirrors.firstIndex(where: { $0.id == result.mirrorId }) else { continue }
            var m = mirrorStore.mirrors[i]
            m.lastStatus = result.status.rawValue
            m.latencyMs = result.latencyMs
            if result.status == .good {
                m.successCount += 1
                m.lastSuccessAt = Date()
            } else if result.status == .blocked || result.status == .failed {
                m.failCount += 1
            }
            // .verifying 为过渡验证页，不计成功也不计失败
            mirrorStore.mirrors[i] = m
        }
        mirrorStore.save()

        if let good = res.first(where: { $0.status == .good }) {
            mirrorStore.lastGoodMirrorId = good.mirrorId
            mirrorStore.save()
        }
        AppLogger.info("⟐ AO3 镜像探测结束", context: ["good": res.filter { $0.status == .good }.count, "total": res.count])
        probing = false
    }

    private func refreshCandidates() async {
        fetchingSources = true
        fetchMessage = nil
        let activeSources = mirrorStore.sources.filter { $0.enabled }
        if activeSources.isEmpty {
            candidates = []
            fetchMessage = "未配置发布页"
            fetchingSources = false
            return
        }
        let list = await MirrorSourceFetcher.shared.fetchCandidates(
            sources: activeSources,
            existingHosts: mirrorStore.existingHosts
        )
        candidates = list
        fetchMessage = list.isEmpty ? "未发现新镜像（发布页可能被阻断或暂无更新）" : nil
        fetchingSources = false
    }

    private func addCandidate(_ candidate: MirrorCandidate) {
        mirrorStore.add(Ao3Mirror.make(
            name: candidate.host,
            baseUrl: candidate.url,
            note: "来自发布页 \(candidate.sourceName)"
        ))
        candidates.removeAll { $0.id == candidate.id }
    }

    /// 尚未出现在检测结果里的镜像：无需检测即可直接在 App 内打开。
    private var pendingMirrors: [Ao3Mirror] {
        let done = Set(results.map { $0.mirrorId })
        return mirrorStore.mirrors.filter { !done.contains($0.id) }
    }

    private func row(for result: Ao3ProbeResult) -> some View {
        let mirror = mirrorStore.mirrors.first(where: { $0.id == result.mirrorId })
        let url = URL(string: mirror?.baseUrl ?? "")

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(mirror?.name ?? result.mirrorId)
                    .fontWeight(.semibold)
                    .foregroundStyle(DSColor.textPrimary)
                Spacer()
                Text(statusText(result.status))
                    .font(.caption)
                    .foregroundStyle(statusColor(result.status))
            }
            Text("\(result.reason) · \(result.latencyMs) ms")
                .font(.caption)
                .foregroundStyle(DSColor.textSecondary)
            if let mirror, let url {
                Button("在 App 内打开") {
                    openTarget = ProbeOpenTarget(id: mirror.id, url: url, title: mirror.name)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private static func sort(_ a: Ao3ProbeResult, _ b: Ao3ProbeResult) -> Bool {
        rank(a.status) < rank(b.status)
    }

    private static func rank(_ status: Ao3ProbeStatus) -> Int {
        switch status {
        case .good: 0
        case .verifying: 1
        case .blocked: 2
        case .failed: 3
        }
    }

    private func statusText(_ status: Ao3ProbeStatus) -> String {
        switch status {
        case .good: "可连接"
        case .verifying: "验证中"
        case .blocked: "被挑战拦截"
        case .failed: "连接失败"
        }
    }

    private func statusColor(_ status: Ao3ProbeStatus) -> Color {
        switch status {
        case .good: .green
        case .verifying: .blue
        case .blocked: .red
        case .failed: .red
        }
    }
}

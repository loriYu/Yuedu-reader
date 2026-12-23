import SwiftUI

/// 镜像站点与发布页源的管理：启停、删除、编辑、新增；镜像可在 App 内浏览器打开。
/// 平移自旧仓 `MirrorManageView.swift`，复用 fork 的 `MirrorStore` / `BrowserPage`。
struct Ao3MirrorManageView: View {
    @ObservedObject var mirrorStore: MirrorStore
    @EnvironmentObject private var bookStore: BookStore
    @StateObject private var browser = BrowserState()

    @State private var editing: Ao3Mirror?
    @State private var showAdd = false
    @State private var showAddSource = false
    @State private var sourceUrl = ""
    @State private var openMirror: Ao3Mirror?

    var body: some View {
        List {
            Section("镜像站点") {
                ForEach(mirrorStore.mirrors) { mirror in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(mirror.name)
                                .fontWeight(.semibold)
                                .foregroundStyle(DSColor.textPrimary)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { mirror.enabled },
                                set: { _ in mirrorStore.toggle(mirror) }
                            ))
                            .labelsHidden()
                        }
                        Text(mirror.baseUrl)
                            .font(.caption)
                            .foregroundStyle(DSColor.textSecondary)
                        if !mirror.note.isEmpty {
                            Text(mirror.note)
                                .font(.caption2)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                        Text("成功 \(mirror.successCount) · 失败 \(mirror.failCount) · 最近 \(mirror.latencyMs) ms")
                            .font(.caption2)
                            .foregroundStyle(DSColor.textSecondary)
                        if URL(string: mirror.baseUrl) != nil {
                            Button("在 App 内打开") {
                                openMirror = mirror
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions {
                        Button("编辑") { editing = mirror }
                            .tint(DSColor.accent)
                        Button("删除", role: .destructive) { mirrorStore.delete(mirror) }
                    }
                }
            }

            Section("发布页源") {
                if mirrorStore.sources.isEmpty {
                    Text("暂无发布页；汇总站地址填这里，探测页可从中抽取镜像。")
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
                ForEach(mirrorStore.sources) { source in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.url)
                            .font(.caption)
                            .foregroundStyle(DSColor.textPrimary)
                        if !source.note.isEmpty {
                            Text(source.note)
                                .font(.caption2)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button("删除", role: .destructive) { mirrorStore.deleteSource(source) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("镜像管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("新增镜像") { showAdd = true }
                    Button("新增源") { showAddSource = true }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            Ao3MirrorEditView(mirror: nil) { mirrorStore.add($0) }
        }
        .sheet(item: $editing) { mirror in
            Ao3MirrorEditView(mirror: mirror) { mirrorStore.update($0) }
        }
        .sheet(isPresented: $showAddSource) {
            NavigationStack {
                Form {
                    TextField("发布页网址", text: $sourceUrl)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                }
                .navigationTitle("新增发布页源")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showAddSource = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { addSource() }
                    }
                }
            }
        }
        .fullScreenCover(item: $openMirror) { mirror in
            if let target = URL(string: mirror.baseUrl) {
                BrowserPage(browser: browser, entry: .open(target.absoluteString))
                    .environmentObject(bookStore)
            }
        }
    }

    private func addSource() {
        var raw = sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if !raw.hasPrefix("http://") && !raw.hasPrefix("https://") {
            raw = "https://\(raw)"
        }
        guard let host = MirrorSourceFetcher.host(of: raw) else { return }
        if mirrorStore.sources.contains(where: { MirrorSourceFetcher.host(of: $0.url) == host }) {
            showAddSource = false
            sourceUrl = ""
            return
        }
        mirrorStore.addSource(MirrorSource.make(url: raw))
        showAddSource = false
        sourceUrl = ""
    }
}

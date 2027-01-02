import SwiftUI
import UniformTypeIdentifiers

/// 远端书库索引列表：复刻旧软件"书库"页，条目来自 WebDAV 上的索引 HTML。
/// 搜索 / 筛选 / 排序 / 分页在本地完成；右上角刷新从 WebDAV 拉最新版覆盖缓存。
struct CatalogLibraryScreen: View {
    @StateObject private var store = CatalogLibraryStore.shared
    @EnvironmentObject private var bookStore: BookStore

    @State private var expanded: Set<String> = []
    @State private var showPathAlert = false
    @State private var pathDraft = ""
    @State private var showFileImporter = false
    @State private var copiedID: String?
    @State private var showLoginSheet = false
    @State private var showDownloads = false
    @State private var loginUrlDraft = ""
    @State private var loginUserDraft = ""
    @State private var loginPasswordDraft = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DSSpacing.md) {
                statsHeader
                searchField
                filterChips
                sortMenu
                if let error = store.loadError {
                    errorBanner(error)
                }
                if store.entries.isEmpty {
                    emptyState
                } else {
                    entriesList
                }
            }
            .padding(.horizontal, DSSpacing.md)
            .padding(.bottom, DSSpacing.xl)
        }
        .navigationTitle("书库索引")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await store.refresh() }
                } label: {
                    if store.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .accessibilityLabel("刷新同步")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        openLogin()
                    } label: {
                        Label(store.isConfigured ? "WebDAV 账号（已配置）" : "WebDAV 登录",
                              systemImage: "person.badge.key")
                    }
                    Button {
                        pathDraft = store.indexPath
                        showPathAlert = true
                    } label: {
                        Label("清单路径", systemImage: "folder.badge.gearshape")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("导入本地 HTML", systemImage: "doc")
                    }
                    Button {
                        showDownloads = true
                    } label: {
                        Label("我的下载", systemImage: "tray.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.html],
            allowsMultipleSelection: false
        ) { result in
            importLocal(result)
        }
        .alert("清单路径", isPresented: $showPathAlert) {
            TextField("WebDAV 上索引 HTML 的相对路径", text: $pathDraft)
                .autocapitalization(.none)
                .disableAutocorrection(true)
            Button("取消", role: .cancel) { }
            Button("保存") {
                store.indexPath = pathDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await store.refresh() }
            }
        } message: {
            Text("小蓝云盘上索引 HTML 的 WebDAV 相对路径，保存后立即拉取最新版。")
        }
        .sheet(isPresented: $showLoginSheet) {
            loginSheet
        }
        .sheet(isPresented: $showDownloads) {
            CatalogDownloadsSheet(catalogStore: store)
                .environmentObject(bookStore)
        }
        .onChange(of: store.query) { _, _ in store.recompute() }
        .onChange(of: store.filterStatus) { _, _ in store.recompute() }
        .onChange(of: store.sortKey) { _, _ in store.recompute() }
        .onChange(of: store.sortAscending) { _, _ in store.recompute() }
        .onAppear { store.syncDownloaded(from: bookStore) }
    }

    // MARK: - 头部统计

    private var statsHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let last = store.lastSyncDate {
                Text("上次同步 \(last.formatted(date: .abbreviated, time: .shortened))")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            } else {
                Text(store.isConfigured ? "缓存索引，点右上角刷新从云盘同步" : "还没登录 WebDAV，点右上角菜单填写服务器和账号")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            if let host = store.configuredHost {
                Text("服务器 \(host)")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            HStack(spacing: DSSpacing.md) {
                stat("共 \(store.total)", DSColor.textPrimary)
                stat("完结 \(store.completedCount)", .green)
                stat("未完结 \(store.ongoingCount)", .orange)
                stat("未知 \(store.unknownCount)", .gray)
            }
            .font(DSFont.subheadline)
        }
        .padding(.top, DSSpacing.sm)
    }

    private func stat(_ text: String, _ color: Color) -> some View {
        Text(text).foregroundStyle(color)
    }

    // MARK: - 搜索 / 筛选 / 排序

    private var searchField: some View {
        TextField("搜书名、作者、标签、简介、路径", text: $store.query)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .padding(DSSpacing.sm)
            .background(DSColor.neutralControlFill, in: RoundedRectangle(cornerRadius: 9))
    }

    private var filterChips: some View {
        HStack(spacing: DSSpacing.xs) {
            ForEach(CatalogFilter.allCases) { filter in
                chip(filter.label, selected: store.filterStatus == filter) {
                    store.filterStatus = filter
                    store.resetPagination()
                }
            }
        }
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(DSFont.footnote)
                .padding(.horizontal, DSSpacing.sm)
                .padding(.vertical, DSSpacing.xs)
                .background(selected ? DSColor.accentLight : DSColor.neutralControlFill,
                            in: Capsule())
                .foregroundStyle(selected ? DSColor.accent : DSColor.textSecondary)
        }
    }

    private var sortMenu: some View {
        HStack {
            Menu {
                ForEach(CatalogSortKey.allCases) { key in
                    Button {
                        store.sortKey = key
                    } label: {
                        HStack {
                            Text(key.label)
                            Spacer()
                            if store.sortKey == key {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("按\(store.sortKey.label)")
                    Image(systemName: "chevron.down").font(DSFont.caption)
                }
                .font(DSFont.footnote)
                .foregroundStyle(DSColor.textSecondary)
            }
            Spacer()
            if !store.query.isEmpty {
                Text("命中 \(store.filteredEntries.count) 本")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
    }

    // MARK: - 条目列表

    private var entriesList: some View {
        VStack(spacing: DSSpacing.md) {
            ForEach(store.visibleEntries) { entry in
                CatalogCard(
                    entry: entry,
                    expanded: expanded.contains(entry.id),
                    copied: copiedID == entry.id,
                    isDownloading: store.downloadingRelPaths.contains(entry.relPath),
                    isDownloaded: store.isDownloaded(relPath: entry.relPath),
                    onToggle: { toggle(entry.id) },
                    onCopy: { copyPath(entry) },
                    onDownload: { download(entry) }
                )
            }
            if store.hasMore {
                Button {
                    store.loadMore()
                } label: {
                    Text("加载更多（已显示 \(store.visibleEntries.count) / \(store.filteredEntries.count)）")
                        .font(DSFont.footnote)
                        .foregroundStyle(DSColor.accent)
                }
                .padding(.top, DSSpacing.xs)
            }
        }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func copyPath(_ entry: CatalogEntry) {
        UIPasteboard.general.string = entry.relPath
        copiedID = entry.id
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if copiedID == entry.id { copiedID = nil }
        }
    }

    private func download(_ entry: CatalogEntry) {
        if entry.drive == "s3" {
            store.reportError("缤纷云 S3 暂未接入，本批仅支持小蓝网盘下载：《\(entry.title)》")
            return
        }
        Task { await store.download(entry: entry, store: bookStore) }
    }

    // MARK: - 空态 / 错误

    private var emptyState: some View {
        ContentUnavailableView {
            UnavailableLabel("还没有索引", systemImage: "books.vertical")
        } description: {
            Text(store.isConfigured
                 ? "点右上角刷新从 WebDAV 拉取书库索引，或导入一份本地索引 HTML 先离线查看。"
                 : "先点右上角菜单填写 WebDAV 服务器、账号和密码，再刷新拉取书库索引；也可导入一份本地索引 HTML 先离线查看。")
                .foregroundStyle(DSColor.textSecondary)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(DSFont.footnote)
            .foregroundStyle(.red)
            .padding(DSSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    // MARK: - 登录

    private func openLogin() {
        loginUrlDraft = store.serverUrl
        loginUserDraft = store.username
        loginPasswordDraft = store.password
        showLoginSheet = true
    }

    private var loginSheet: some View {
        NavigationStack {
            Form {
                Section(header: Text("WebDAV 服务器").foregroundStyle(DSColor.textSecondary)) {
                    HStack {
                        Text("网址").foregroundStyle(DSColor.textSecondary)
                        TextField("https://example.com/dav", text: $loginUrlDraft)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                    }
                    HStack {
                        Text("账号").foregroundStyle(DSColor.textSecondary)
                        TextField("用户名", text: $loginUserDraft)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    }
                    HStack {
                        Text("密码").foregroundStyle(DSColor.textSecondary)
                        SecureField("密码", text: $loginPasswordDraft)
                    }
                }
            }
            .navigationTitle("WebDAV 登录")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showLoginSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.serverUrl = loginUrlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.username = loginUserDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.password = loginPasswordDraft
                        showLoginSheet = false
                        Task { await store.refresh() }
                    }
                }
            }
        }
    }

    // MARK: - 导入

    private func importLocal(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            guard let url = urls.first else { return }
            try store.importLocalFile(from: url)
        } catch {
            store.reportError(error.localizedDescription)
        }
    }
}

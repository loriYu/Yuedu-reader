import Combine
import Foundation

/// 书库索引同步失败：独立于备份账号 / 远端书库连接，文案面向索引清单场景。
enum CatalogSyncError: LocalizedError {
    case notConfigured
    case invalidURL
    case authenticationFailed
    case notFound
    case connectionFailed(Int)
    case unsupportedFormat

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "还没登录 WebDAV：点右上角菜单填写服务器、账号和密码。"
        case .invalidURL:
            return "伺服器網址格式無效"
        case .authenticationFailed:
            return "認證失敗，請確認帳號和密碼"
        case .notFound:
            return "云端找不到索引清单，检查清单路径是否正确"
        case .connectionFailed(let code):
            return "連線失敗（HTTP \(code)）"
        case .unsupportedFormat:
            return "此文件格式暂不支持导入"
        }
    }
}

/// 远端书库索引：条目来自小蓝云盘 WebDAV 上的一份索引 HTML，拉回后本地解析、缓存一份可离线浏览。
///
/// 凭据独立保存：本卡片有自己的一套 WebDAV 服务器 / 账号 / 密码，与备份同步账号、远端书库连接互不影响。
/// 刷新同步：点刷新按钮 → 用本卡片凭据 GET 清单 HTML → 重新解析 → 覆盖缓存。
/// 条目浏览（搜索 / 状态筛选 / 排序 / 分页）全部在本地完成，不触达服务端。
@MainActor
final class CatalogLibraryStore: ObservableObject {
    static let shared = CatalogLibraryStore()

    @Published private(set) var entries: [CatalogEntry] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var loadError: String?

    /// 正在下载的条目 relPath 集合（用于按钮进度态）。
    @Published private(set) var downloadingRelPaths: Set<String> = []
    /// 已通过本渠道下载入库的 relPath 集合（判重与按钮"已下载"态）。
    @Published private(set) var downloadedRelPaths: Set<String> = []

    // MARK: 浏览状态
    @Published var query = ""
    @Published var filterStatus: CatalogFilter = .all
    @Published var sortKey: CatalogSortKey = .updatedAt
    @Published var sortAscending = false
    /// 分页：已展示条数，对齐前端 PAGE=100。
    @Published private(set) var shown = 0

    /// 派生（筛选 / 搜索 / 排序）后的结果，后台算好后回写，body 只读已算好的数组。
    @Published private(set) var derived: [CatalogEntry] = []
    /// 完结状态计数，加载清单时一次性算好，避免 body 反复对全量 filter。
    @Published private(set) var completedCount = 0
    @Published private(set) var ongoingCount = 0
    @Published private(set) var unknownCount = 0

    /// 本卡片独立的 WebDAV 凭据（不复用备份账号或远端书库连接）。
    @Published var serverUrl: String {
        didSet { defaults.set(serverUrl, forKey: "catalog.webdav_url") }
    }
    @Published var username: String {
        didSet { defaults.set(username, forKey: "catalog.webdav_username") }
    }
    @Published var password: String {
        didSet { defaults.set(password, forKey: "catalog.webdav_password") }
    }

    private static let pageSize = 100
    private let defaults = UserDefaults.standard
    private let defaultsIndexPathKey = "catalog.indexPath"
    private let defaultsUrlKey = "catalog.webdav_url"
    private let defaultsUserKey = "catalog.webdav_username"
    private let defaultsPasswordKey = "catalog.webdav_password"

    private nonisolated static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        return URLSession.trusting(cfg)
    }()

    /// 每条目预计算的小写搜索串，避免在 matches/score 里反复拼接 lowercased 字段。
    private var haystacks: [String: String] = [:]
    /// 派生结果指纹，相同条件下复用，避免 body 多次求值重复跑全量过滤打分。
    private var derivedFingerprint = ""
    private var deriveTask: Task<Void, Never>?

    private var cacheFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CatalogLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("entries.json")
    }

    /// 清单 HTML 在 WebDAV 的相对路径，可在卡片设置里修改。
    var indexPath: String {
        get { defaults.string(forKey: defaultsIndexPathKey) ?? "" }
        set { defaults.set(newValue, forKey: defaultsIndexPathKey) }
    }

    /// 是否已填服务器地址（账号可空，视服务器而定）。
    var isConfigured: Bool {
        !serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 已配置时用于界面展示的服务器 host。
    var configuredHost: String? {
        guard let url = URL(string: serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return url.host
    }

    init() {
        serverUrl = defaults.string(forKey: defaultsUrlKey) ?? ""
        username = defaults.string(forKey: defaultsUserKey) ?? ""
        password = defaults.string(forKey: defaultsPasswordKey) ?? ""
        loadCached()
        recompute()
    }

    /// 由视图侧上报一条提示（失败或占位），错误状态仍归 Store 所有。
    func reportError(_ message: String?) {
        loadError = message
    }

    // MARK: - 刷新

    /// 从 WebDAV 重新拉取最新版索引并覆盖本地缓存。
    func refresh() async {
        loadError = nil
        let path = indexPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured else {
            AppLogger.info("catalog: refresh 跳过 —— 未登录 WebDAV")
            loadError = CatalogSyncError.notConfigured.errorDescription
            return
        }
        guard !path.isEmpty else {
            AppLogger.info("catalog: refresh 跳过 —— 清单路径为空")
            loadError = "还没配置清单路径，先在右上角菜单填写 WebDAV 上的索引 HTML 路径。"
            return
        }
        AppLogger.info("catalog: refresh start path=\(path)")
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let data = try await fetchIndexData(path: path)
            guard let html = String(data: data, encoding: .utf8) else {
                throw CatalogIndexError.notIndex
            }
            let parsed = try CatalogIndexParser.entries(fromHTML: html)
            applyEntries(parsed)
            lastSyncDate = Date()
            persist()
            AppLogger.info("catalog: refresh ok entries=\(parsed.count) bytes=\(data.count)")
        } catch {
            AppLogger.error("catalog: refresh failed", error: error)
            loadError = error.localizedDescription
        }
    }

    /// 独立 WebDAV GET：读本卡片凭据，Basic 认证，按状态码映射错误。
    nonisolated private func fetchIndexData(path: String) async throws -> Data {
        let (server, user, pass) = await MainActor.run { (self.serverUrl, self.username, self.password) }
        let cleanBase = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleanBase.hasSuffix("/") ? String(cleanBase.dropLast()) : cleanBase
        guard !base.isEmpty, let url = URL(string: base + "/" + path) else {
            throw CatalogSyncError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "GET"
        if !user.isEmpty || !pass.isEmpty {
            let raw = "\(user):\(pass)"
            request.setValue("Basic " + Data(raw.utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CatalogSyncError.connectionFailed(0)
            }
            switch http.statusCode {
            case 401:
                AppLogger.info("catalog: GET \(path) → 401 认证失败")
                throw CatalogSyncError.authenticationFailed
            case 404, 410:
                AppLogger.info("catalog: GET \(path) → \(http.statusCode) 清单不存在")
                throw CatalogSyncError.notFound
            case 200...299: return data
            default:
                AppLogger.info("catalog: GET \(path) → \(http.statusCode) 未预期状态码")
                throw CatalogSyncError.connectionFailed(http.statusCode)
            }
        } catch let error as CatalogSyncError {
            throw error
        } catch {
            AppLogger.error("catalog: GET \(path) failed", error: error)
            throw CatalogSyncError.connectionFailed(-1)
        }
    }

    /// 本地导入一份索引 HTML 文件作为离线兜底（不经过 WebDAV）。
    func importLocalFile(from url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let html = String(data: data, encoding: .utf8) else {
            throw CatalogIndexError.notIndex
        }
        let parsed = try CatalogIndexParser.entries(fromHTML: html)
        applyEntries(parsed)
        lastSyncDate = Date()
        persist()
        AppLogger.info("catalog: 本地导入 ok entries=\(parsed.count)")
    }

    // MARK: - 下载入库（小蓝网盘 WebDAV）

    /// 从书库现状同步已下载条目 relPath，供按钮"已下载"态与判重。
    func syncDownloaded(from store: BookStore) {
        downloadedRelPaths = Set(store.readingBooks.compactMap { $0.catalogSource?.relPath })
    }

    /// 该 relPath 是否已在本设备由本渠道下载入库。
    func isDownloaded(relPath: String) -> Bool {
        downloadedRelPaths.contains(relPath)
    }

    /// 下载并导入一本小蓝网盘条目；已存在副本则跳过重复入库。
    func download(entry: CatalogEntry, store: BookStore) async {
        loadError = nil
        if store.readingBooks.first(where: { $0.catalogSource?.relPath == entry.relPath }) != nil {
            downloadedRelPaths.insert(entry.relPath)
            AppLogger.info("catalog: 已存在副本，跳过重复导入 title=\(entry.title)")
            return
        }
        guard isConfigured else {
            loadError = CatalogSyncError.notConfigured.errorDescription
            return
        }
        let ext = (entry.displayFileName as NSString).pathExtension.lowercased()
        guard BookFileFormat.localImportExtensions.contains(ext) else {
            loadError = CatalogSyncError.unsupportedFormat.errorDescription
            return
        }

        downloadingRelPaths.insert(entry.relPath)
        defer { downloadingRelPaths.remove(entry.relPath) }

        var tmpURL: URL?
        do {
            let data = try await fetchBookData(path: entry.relPath)
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("catalog-\(UUID().uuidString).\(ext)")
            try data.write(to: tmp, options: .atomic)
            tmpURL = tmp

            let book = try await LocalBookImportService.importBook(
                at: tmp, title: entry.title, author: entry.author, store: store)
            var tagged = book
            tagged.catalogSource = CatalogBookSource(
                relPath: entry.relPath, drive: entry.drive, downloadedAt: Date())
            store.saveReadingBook(tagged)
            downloadedRelPaths.insert(entry.relPath)
            AppLogger.info("catalog: 下载入库 ok title=\(entry.title) relPath=\(entry.relPath)")
        } catch {
            AppLogger.error("catalog: 下载入库失败", error: error)
            loadError = error.localizedDescription
        }
        if let tmpURL { try? FileManager.default.removeItem(at: tmpURL) }
    }

    /// 独立 WebDAV GET 书籍文件：Basic 认证，路径做 percent-encode，按状态码映射错误。
    nonisolated private func fetchBookData(path: String) async throws -> Data {
        let (server, user, pass) = await MainActor.run { (self.serverUrl, self.username, self.password) }
        let cleanBase = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleanBase.hasSuffix("/") ? String(cleanBase.dropLast()) : cleanBase
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        guard !base.isEmpty, let url = URL(string: base + "/" + encoded) else {
            throw CatalogSyncError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "GET"
        if !user.isEmpty || !pass.isEmpty {
            let raw = "\(user):\(pass)"
            request.setValue("Basic " + Data(raw.utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CatalogSyncError.connectionFailed(0)
            }
            switch http.statusCode {
            case 401:
                AppLogger.info("catalog: GET book \(path) → 401 认证失败")
                throw CatalogSyncError.authenticationFailed
            case 404, 410:
                AppLogger.info("catalog: GET book \(path) → \(http.statusCode) 不存在")
                throw CatalogSyncError.notFound
            case 200...299: return data
            default:
                AppLogger.info("catalog: GET book \(path) → \(http.statusCode) 未预期状态码")
                throw CatalogSyncError.connectionFailed(http.statusCode)
            }
        } catch let error as CatalogSyncError {
            throw error
        } catch {
            AppLogger.error("catalog: GET book \(path) failed", error: error)
            throw CatalogSyncError.connectionFailed(-1)
        }
    }

    // MARK: - 派生列表（筛选 / 搜索 / 排序，后台计算）

    var filteredEntries: [CatalogEntry] { derived }

    /// 分页后当前可见的条目。
    var visibleEntries: [CatalogEntry] {
        let end = min(shown, derived.count)
        return Array(derived.prefix(end))
    }

    var hasMore: Bool { shown < derived.count }

    func loadMore() {
        guard hasMore else { return }
        shown = min(shown + Self.pageSize, derived.count)
    }

    func resetPagination() {
        shown = min(Self.pageSize, derived.count)
    }

    /// 查询 / 筛选 / 排序变化时调用：指纹命中复用，否则后台重算后回写。
    func recompute() {
        let terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
        let fingerprint = "\(entries.count)|\(filterStatus.rawValue)|\(sortKey.rawValue)|\(sortAscending)|\(terms.joined(separator: " "))"
        guard fingerprint != derivedFingerprint else { return }
        derivedFingerprint = fingerprint
        deriveTask?.cancel()

        let base = entries
        let haystackMap = haystacks
        let filter = filterStatus
        let sortKey = sortKey
        let ascending = sortAscending

        deriveTask = Task { @MainActor in
            let result = await Task.detached {
                Self.compute(base: base, haystacks: haystackMap, filter: filter,
                             sortKey: sortKey, ascending: ascending, terms: terms)
            }.value
            if !Task.isCancelled {
                derived = result
                resetPagination()
            }
        }
    }

    private nonisolated static func compute(base: [CatalogEntry], haystacks: [String: String], filter: CatalogFilter,
                                sortKey: CatalogSortKey, ascending: Bool, terms: [String]) -> [CatalogEntry] {
        var result = base
        if filter != .all {
            result = result.filter { $0.status == filter.status }
        }
        if !terms.isEmpty {
            result = result.filter { matches($0, haystack: haystacks[$0.id], terms: terms) }
            result.sort { score($0, haystack: haystacks[$0.id], terms: terms) > score($1, haystack: haystacks[$1.id], terms: terms) }
        } else {
            result.sort { compare($0, $1, by: sortKey, ascending: ascending) }
        }
        return result
    }

    private nonisolated static func matches(_ entry: CatalogEntry, haystack: String?, terms: [String]) -> Bool {
        let hay = haystack ?? entry.searchHaystack
        return terms.allSatisfy { hay.contains($0.lowercased()) }
    }

    private nonisolated static func score(_ entry: CatalogEntry, haystack: String?, terms: [String]) -> Int {
        var total = 0
        let title = entry.title.lowercased()
        let author = entry.author.lowercased()
        let tags = entry.tags.joined(separator: " ").lowercased()
        let summary = entry.summary.lowercased()
        for term in terms {
            let t = term.lowercased()
            if title == t { total += 120 }
            else if title.hasPrefix(t) { total += 80 }
            else if title.contains(t) { total += 45 }
            if author.contains(t) { total += 22 }
            if tags.contains(t) { total += 14 }
            if summary.contains(t) { total += 8 }
        }
        return total
    }

    private nonisolated static func compare(_ a: CatalogEntry, _ b: CatalogEntry, by key: CatalogSortKey, ascending: Bool) -> Bool {
        let result: Bool
        switch key {
        case .updatedAt:
            result = a.updatedAt.compare(b.updatedAt) == .orderedAscending
        case .title:
            result = a.title.localizedStandardCompare(b.title) == .orderedAscending
        case .author:
            result = a.author.localizedStandardCompare(b.author) == .orderedAscending
        case .wordCount:
            result = a.wordCount < b.wordCount
        case .chapterCount:
            result = a.chapterCount < b.chapterCount
        }
        return ascending ? result : !result
    }

    // MARK: - 计数

    var total: Int { entries.count }

    private func recount(_ parsed: [CatalogEntry]) {
        var completed = 0, ongoing = 0, unknown = 0
        for entry in parsed {
            switch entry.status {
            case .completed: completed += 1
            case .ongoing: ongoing += 1
            case .unknown: unknown += 1
            }
        }
        completedCount = completed
        ongoingCount = ongoing
        unknownCount = unknown
    }

    // MARK: - 持久化

    private func applyEntries(_ parsed: [CatalogEntry]) {
        entries = parsed
        recount(parsed)
        var stacks: [String: String] = [:]
        for entry in parsed {
            stacks[entry.id] = entry.searchHaystack
        }
        haystacks = stacks
        recompute()
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: cacheFileURL, options: .atomic)
        } catch {
            AppLogger.error("catalog: persist failed", error: error)
        }
    }

    private func loadCached() {
        do {
            let data = try Data(contentsOf: cacheFileURL)
            let cached = try JSONDecoder().decode([CatalogEntry].self, from: data)
            entries = cached
            recount(cached)
            var stacks: [String: String] = [:]
            for entry in cached {
                stacks[entry.id] = entry.searchHaystack
            }
            haystacks = stacks
        } catch {
            entries = []
        }
    }
}

extension CatalogEntry {
    /// 预计算的小写搜索串，供匹配打分使用（不参与持久化编码）。
    fileprivate var searchHaystack: String {
        [title, author, fileName, status.rawValue, relPath, tags.joined(separator: " "), summary]
            .joined(separator: " ").lowercased()
    }
}

/// 状态筛选。
enum CatalogFilter: String, CaseIterable, Identifiable {
    case all
    case completed
    case ongoing
    case unknown

    var id: String { rawValue }
    var status: CatalogStatus {
        switch self {
        case .all: return .unknown
        case .completed: return .completed
        case .ongoing: return .ongoing
        case .unknown: return .unknown
        }
    }
    var label: String {
        switch self {
        case .all: return "全部"
        case .completed: return "已完结"
        case .ongoing: return "未完结"
        case .unknown: return "未知"
        }
    }
}

/// 排序键。
enum CatalogSortKey: String, CaseIterable, Identifiable {
    case updatedAt
    case title
    case author
    case wordCount
    case chapterCount

    var id: String { rawValue }
    var label: String {
        switch self {
        case .updatedAt: return "更新时间"
        case .title: return "书名"
        case .author: return "作者"
        case .wordCount: return "字数"
        case .chapterCount: return "章节数"
        }
    }
}

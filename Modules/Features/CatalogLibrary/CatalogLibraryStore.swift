import Combine
import Foundation

/// 远端书库索引：条目来自小蓝云盘 WebDAV 上的一份索引 HTML，拉回后本地解析、缓存一份可离线浏览。
///
/// 刷新同步：点刷新按钮 → 用现有 WebDAV 连接配置 GET 清单 HTML → 重新解析 → 覆盖缓存。
/// 条目浏览（搜索 / 状态筛选 / 排序 / 分页）全部在本地完成，不触达服务端。
@MainActor
final class CatalogLibraryStore: ObservableObject {
    static let shared = CatalogLibraryStore()

    @Published private(set) var entries: [CatalogEntry] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var loadError: String?

    // MARK: 浏览状态
    @Published var query = ""
    @Published var filterStatus: CatalogFilter = .all
    @Published var sortKey: CatalogSortKey = .updatedAt
    @Published var sortAscending = false
    /// 分页：已展示条数，对齐前端 PAGE=100。
    @Published private(set) var shown = 0

    private static let pageSize = 100
    private let defaults = UserDefaults.standard
    private let defaultsIndexPathKey = "catalog.indexPath"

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

    init() {
        loadCached()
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
        guard !path.isEmpty else {
            loadError = "还没配置清单路径，先在右上角设置里填 WebDAV 上的索引 HTML 路径。"
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let data = try await WebDAVManager.shared.fetchFile(path: path)
            guard let html = String(data: data, encoding: .utf8) else {
                throw CatalogIndexError.notIndex
            }
            let parsed = try CatalogIndexParser.entries(fromHTML: html)
            applyEntries(parsed)
            lastSyncDate = Date()
            persist()
        } catch {
            loadError = error.localizedDescription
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
    }

    // MARK: - 派生列表

    var filteredEntries: [CatalogEntry] {
        var result = entries
        if filterStatus != .all {
            result = result.filter { $0.status == filterStatus.status }
        }
        let terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            if !terms.isEmpty {
                result = result.filter { matches($0, terms: terms) }
                result.sort { score($0, terms: terms) > score($1, terms: terms) }
            } else {
                result.sort { compare($0, $1, by: sortKey, ascending: sortAscending) }
            }
        return result
    }

    /// 分页后当前可见的条目。
    var visibleEntries: [CatalogEntry] {
        let all = filteredEntries
        let end = min(shown, all.count)
        return Array(all.prefix(end))
    }

    var hasMore: Bool { shown < filteredEntries.count }

    func loadMore() {
        guard hasMore else { return }
        shown = min(shown + Self.pageSize, filteredEntries.count)
    }

    func resetPagination() {
        shown = min(Self.pageSize, filteredEntries.count)
    }

    // MARK: - 计数

    var total: Int { entries.count }
    var completedCount: Int { entries.filter { $0.status == .completed }.count }
    var ongoingCount: Int { entries.filter { $0.status == .ongoing }.count }
    var unknownCount: Int { entries.filter { $0.status == .unknown }.count }

    // MARK: - 匹配与打分（对齐前端 apply()/score()）

    private func matches(_ entry: CatalogEntry, terms: [String]) -> Bool {
        let haystack = [entry.title, entry.author, entry.fileName, entry.status.rawValue,
                        entry.relPath, entry.tags.joined(separator: " "), entry.summary]
            .joined(separator: " ").lowercased()
        return terms.allSatisfy { haystack.contains($0.lowercased()) }
    }

    private func score(_ entry: CatalogEntry, terms: [String]) -> Int {
        let title = entry.title.lowercased()
        let author = entry.author.lowercased()
        let tags = entry.tags.joined(separator: " ").lowercased()
        let summary = entry.summary.lowercased()
        var total = 0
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

    private func compare(_ a: CatalogEntry, _ b: CatalogEntry, by key: CatalogSortKey, ascending: Bool) -> Bool {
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

    // MARK: - 持久化

    private func applyEntries(_ parsed: [CatalogEntry]) {
        entries = parsed
        resetPagination()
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
            resetPagination()
        } catch {
            entries = []
        }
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

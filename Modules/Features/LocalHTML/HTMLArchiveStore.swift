import Combine
import Foundation

/// 存档流程里可直接展示给用户的错误。
enum HTMLArchiveError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        if case .message(let message) = self { return message }
        return nil
    }
}

/// 本地 HTML 存档：文件复制进 App 沙盒存成副本，条目名单独存 UserDefaults。
///
/// 刻意不接现有导入流程、书架模型和同步链路：导入的 HTML 只在这里登记，
/// 原文件删了也能打开；删除条目时只删自己落盘的副本。
@MainActor
final class HTMLArchiveStore: ObservableObject {
    @Published private(set) var items: [HTMLArchiveEntry] = []

    /// 资料库卡片与列表页共用同一份名单。
    static let shared = HTMLArchiveStore()

    private let defaults = UserDefaults.standard
    private let storageKey = "html.archive.v1"

    init() {
        load()
        removeMissingFiles()
    }

    func fileURL(for item: HTMLArchiveEntry) -> URL {
        HTMLArchiveFiles.directory.appendingPathComponent(item.fileName)
    }

    /// 读取条目对应的 HTML 文本（UTF-8）。
    func html(for item: HTMLArchiveEntry) throws -> String {
        let data = try Data(contentsOf: fileURL(for: item))
        guard let text = String(data: data, encoding: .utf8) else {
            throw HTMLArchiveError.message("这个 HTML 不是 UTF-8 编码，打不开")
        }
        return text
    }

    /// 从系统文件选择器选中的本地 URL 导入；存的是副本，原文件删了也能打开。
    @discardableResult
    func importLocalFile(from url: URL) throws -> HTMLArchiveEntry {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        guard String(data: data, encoding: .utf8) != nil else {
            throw HTMLArchiveError.message("这个 HTML 不是 UTF-8 编码，换个文件试试")
        }

        let displayName = (url.lastPathComponent as NSString).deletingPathExtension
        return try write(data: data, displayName: displayName)
    }

    /// 按网址抓回网页 HTML 存成离线副本。外链资源离线时可能取不到，属正常局限。
    @discardableResult
    func importRemoteURL(_ url: URL) async throws -> HTMLArchiveEntry {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard String(data: data, encoding: .utf8) != nil else {
            throw HTMLArchiveError.message("抓回来的网页不是 UTF-8 编码，存不了")
        }
        return try write(data: data, displayName: Self.remoteDisplayName(url: url, response: response))
    }

    func rename(_ item: HTMLArchiveEntry, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].name = String(trimmed.prefix(40))
        save()
    }

    func delete(_ item: HTMLArchiveEntry) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items.remove(at: index)
            save()
        }
        try? FileManager.default.removeItem(at: fileURL(for: item))
    }

    func fileSizeBytes(for item: HTMLArchiveEntry) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL(for: item).path)
        return Int64(attrs?[.size] as? Int ?? 0)
    }

    // MARK: - 落盘

    private func write(data: Data, displayName: String) throws -> HTMLArchiveEntry {
        let id = UUID().uuidString
        let fileName = "\(id).html"
        try FileManager.default.createDirectory(
            at: HTMLArchiveFiles.directory, withIntermediateDirectories: true)
        try data.write(
            to: HTMLArchiveFiles.directory.appendingPathComponent(fileName),
            options: .atomic)

        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = HTMLArchiveEntry(
            id: id,
            name: name.isEmpty ? "未命名网页" : name,
            fileName: fileName,
            addedAt: Date()
        )
        items.insert(item, at: 0)
        save()
        return item
    }

    private static func remoteDisplayName(url: URL, response: URLResponse) -> String {
        if let http = response as? HTTPURLResponse,
           let suggested = http.suggestedFilename,
           !suggested.isEmpty {
            return (suggested as NSString).deletingPathExtension
        }
        let host = url.host() ?? "网页"
        let last = url.lastPathComponent
        if last.isEmpty || last == "/" { return host }
        return "\(host) · \((last as NSString).deletingPathExtension)"
    }

    // MARK: - 持久化

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([HTMLArchiveEntry].self, from: data) else {
            items = []
            return
        }
        items = decoded.sorted { $0.addedAt > $1.addedAt }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: storageKey)
    }

    private func removeMissingFiles() {
        let alive = items.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
        if alive.count != items.count {
            items = alive
            save()
        }
    }
}

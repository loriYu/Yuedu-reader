import Foundation

/// 本地 HTML 存档条目：显示名 + 沙盒里的文件名。
///
/// 与现有书架/书库模型完全切开：不进 BookStore、不参与 WebDAV/iCloud 同步，
/// 只由 `HTMLArchiveStore` 自己在 UserDefaults 里维护这份名单。
struct HTMLArchiveEntry: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var fileName: String
    var addedAt: Date
}

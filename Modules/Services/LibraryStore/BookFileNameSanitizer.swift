import Foundation

/// 入库与一次性迁移时，把书名、作者整理成文件系统安全的文件名片段。
///
/// 文件名只在入库和迁移时按当时元数据定；编辑页改书名/作者不会回写重命名文件（沿用现状）。
enum BookFileNameSanitizer {
    /// 文件名片段最大长度（字符），给扩展名与冲突后缀留余量。
    private static let maxLength = 120

    /// 文件系统非法字符 + 控制字符，统一替换为空格后折叠、去首尾点号与空白。
    static func sanitizing(_ name: String) -> String {
        var illegal = CharacterSet.controlCharacters
        illegal.formUnion(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        let mapped = name.unicodeScalars.map { illegal.contains($0) ? " " : String($0) }.joined()
        let collapsed = mapped.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if trimmed.count > maxLength {
            trimmed = String(trimmed.prefix(maxLength))
        }
        return trimmed
    }

    /// AO3 文件基础名：`书名-作者`；书名或作者为空时用兜底文案。返回前再过一遍清洗。
    static func ao3BaseName(title: String, author: String) -> String {
        let titlePart = sanitizing(title).isEmpty ? "未命名" : sanitizing(title)
        let authorPart = sanitizing(author).isEmpty ? "未知作者" : sanitizing(author)
        return sanitizing("\(titlePart)-\(authorPart)")
    }
}

import Foundation

/// HTML 存档在沙盒里的固定目录与文件名清理。
enum HTMLArchiveFiles {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// 存档 HTML 副本的落盘目录。
    static var directory: URL {
        documents.appendingPathComponent("HTML 存档", isDirectory: true)
    }

    /// 把文件名里对 iOS 不友好的字符换掉，保留中文。
    static func sanitize(_ rawName: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = rawName
            .components(separatedBy: banned)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "网页" : String(cleaned.prefix(120))
    }

    /// 目录里已有同名文件时追加 (1)(2)…，不覆盖已有副本。
    static func uniqueURL(in directory: URL, name: String) -> URL {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safe = sanitize(name)
        let nsName = safe as NSString
        var base = nsName.deletingPathExtension
        if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "网页" }
        let ext = nsName.pathExtension
        func make(_ stem: String) -> URL {
            ext.isEmpty
                ? directory.appendingPathComponent(stem)
                : directory.appendingPathComponent("\(stem).\(ext)")
        }
        var candidate = make(base)
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = make("\(base) (\(counter))")
            counter += 1
        }
        return candidate
    }
}

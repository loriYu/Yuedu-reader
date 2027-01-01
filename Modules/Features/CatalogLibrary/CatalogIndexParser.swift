import Foundation

/// 解析书库索引 HTML：提取内嵌 DATA_B64（gzip + base64），解压后按二维数组映射为条目。
///
/// 解码链与前端 JS 一致：HTML → DATA_B64 → base64 decode → gzip 解压 → JSON.parse →
/// 每行按 FIELDS 下标展开为对象。解析全部走容错，类型不符或缺字段给默认值，坏行跳过。
enum CatalogIndexError: LocalizedError {
    case missingData
    case invalidBase64
    case corrupt
    case notIndex

    var errorDescription: String? {
        switch self {
        case .missingData: return "索引里没有找到内嵌数据"
        case .invalidBase64: return "索引数据编码无效"
        case .corrupt: return "索引解压失败，可能已损坏"
        case .notIndex: return "这份文件不是书库索引"
        }
    }
}

enum CatalogIndexParser {
    /// 清单字段顺序（对应前端 FIELDS），数组下标即解析位置。
    private static let fieldCount = 13
    private static let maximumDecompressedBytes = 256 * 1_024 * 1_024

    static func entries(fromHTML html: String) throws -> [CatalogEntry] {
        guard let b64 = extractBase64(html) else {
            throw CatalogIndexError.missingData
        }
        guard let compressed = Data(base64Encoded: b64, options: .ignoreCharacterWhitespace) else {
            throw CatalogIndexError.invalidBase64
        }
        let data: Data
        do {
            data = try GzipDecoder.decompress(compressed, maximumBytes: maximumDecompressedBytes)
        } catch {
            throw CatalogIndexError.corrupt
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw CatalogIndexError.notIndex
        }
        guard let rows = object as? [Any] else {
            throw CatalogIndexError.notIndex
        }
        return rows.compactMap { row in
            guard let row = row as? [Any] else { return nil }
            return makeEntry(from: row)
        }
    }

    // MARK: - 提取

    private static func extractBase64(_ html: String) -> String? {
        let pattern = "const\\s+DATA_B64\\s*=\\s*\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let body = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[body])
    }

    // MARK: - 单行映射

    private static func makeEntry(from row: [Any]) -> CatalogEntry? {
        guard row.count >= fieldCount else { return nil }

        let title = asString(row[0])
        let author = asString(row[1])
        let status = CatalogStatus(asString(row[2]))
        var fileName = asString(row[3])
        let sizeBytes = asInt64(row[4])
        let wordCount = asInt(row[5])
        let updatedAt = asString(row[6])
        let latestChapter = asString(row[7])
        let tags = asStrings(row[8])
        let summary = asString(row[9])
        var relPath = asString(row[10])
        let chapterCount = asInt(row[11])
        let drive = asString(row[12])

        // 对齐 expandBook：相对路径补“小说书库/”前缀；文件名缺省取路径末段。
        if !relPath.isEmpty, !relPath.hasPrefix("小说书库/") {
            relPath = "小说书库/" + relPath
        }
        if fileName.isEmpty {
            fileName = relPath.components(separatedBy: "/").last ?? ""
        }

        let id = relPath.isEmpty ? title + author : relPath
        let fallback = UUID().uuidString
        return CatalogEntry(
            id: id.isEmpty ? fallback : id,
            title: title.isEmpty ? (fileName.isEmpty ? "（无书名）" : fileName) : title,
            author: author,
            status: status,
            fileName: fileName,
            summary: summary,
            latestChapter: latestChapter,
            relPath: relPath,
            drive: drive,
            tags: tags,
            sizeBytes: sizeBytes,
            wordCount: wordCount,
            chapterCount: chapterCount,
            updatedAt: updatedAt
        )
    }

    // MARK: - 容错取值

    private static func asString(_ value: Any?) -> String {
        guard let value else { return "" }
        if let s = value as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    private static func asInt(_ value: Any?) -> Int {
        guard let n = value as? NSNumber else { return 0 }
        return n.intValue
    }

    private static func asInt64(_ value: Any?) -> Int64 {
        guard let n = value as? NSNumber else { return 0 }
        return n.int64Value
    }

    private static func asStrings(_ value: Any?) -> [String] {
        guard let arr = value as? [Any] else { return [] }
        return arr.map { asString($0) }.filter { !$0.isEmpty }
    }
}

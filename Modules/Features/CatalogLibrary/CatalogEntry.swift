import Foundation

/// 书库索引条目的完结状态，对齐清单里的中文枚举（已完结 / 未完结 / 未知）。
enum CatalogStatus: String, Equatable, Hashable, Codable {
    case completed = "已完结"
    case ongoing = "未完结"
    case unknown = "未知"

    init(_ raw: String?) {
        switch raw {
        case "已完结": self = .completed
        case "未完结": self = .ongoing
        default: self = .unknown
        }
    }

    /// 排序权重，对齐前端状态排序：已完结 0、未完结 1、未知 2。
    var sortRank: Int {
        switch self {
        case .completed: return 0
        case .ongoing: return 1
        case .unknown: return 2
        }
    }
}

/// 远端书库索引里的一本书。字段一一对应清单 HTML 内 DATA_B64 解压后的二维数组。
struct CatalogEntry: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var author: String
    var status: CatalogStatus
    var fileName: String
    var summary: String
    var latestChapter: String
    var relPath: String
    /// 盘标识：`s3`（缤纷云）/ `webdav`（小蓝 cloudreve）。
    var drive: String
    var tags: [String]
    var sizeBytes: Int64
    var wordCount: Int
    var chapterCount: Int
    var updatedAt: String

    /// 清单缺省：文件名取路径末段。
    var displayFileName: String {
        if !fileName.isEmpty { return fileName }
        return relPath.components(separatedBy: "/").last ?? ""
    }

    /// 对齐前端 fmtSize：≥1 MB 显示 x.x MB，≥1 KB 显示 x KB，否则字节。
    static func formatSize(_ bytes: Int64) -> String {
        if bytes >= 1_048_576 {
            return String(format: "%.1f MB", Double(bytes) / 1_048_576)
        }
        if bytes >= 1_024 {
            return String(format: "%.0f KB", Double(bytes) / 1_024)
        }
        return "\(bytes) B"
    }

    /// 对齐前端 fmtChar：≥10000 显示 x.x 万，否则原数字。
    static func formatWordCount(_ count: Int) -> String {
        if count >= 10_000 {
            return String(format: "%.1f 万", Double(count) / 10_000)
        }
        return "\(count)"
    }
}

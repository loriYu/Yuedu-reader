import Foundation

/// 旧独立 AO3Mirror App 导出的备份包（对齐旧仓 `BackupEnvelope` / `BackupWork`）。
///
/// 备份文件以 `.zip` 命名，但实际是单文件 JSON（v1 未打 ZIP）。包内含每部作品的
/// 原始 HTML 正文 + 元数据 + FA 私人标记 + 阅读进度；FA 索引快照与镜像列表不迁移。
///
/// 所有字段可选：旧包缺字段时解码为 nil，不向每本书写默认值（守同步哈希规则）。
enum Ao3Backup {
    static let format = "aomirror-backup"
    static let version = 1
}

/// 备份包外层信封：目录清单 + FA 索引快照 + 原始 HTML 正文 + 镜像站点列表。
struct Ao3BackupEnvelope: Codable {
    let format: String
    let version: Int
    let exportedAt: String
    let count: Int
    /// FA（FicArchive）完整本地备份字符串；fork 不从该快照恢复，仅保留解析。
    let faBackup: String?
    /// 镜像站点列表；fork 探测链路另算，不迁移。
    let mirrors: [Ao3BackupMirror]?
    let works: [Ao3BackupWork]
}

/// 镜像记录（仅解析，不入库；字段对齐旧仓 `Mirror`）。
struct Ao3BackupMirror: Codable {
    let name: String?
    let url: String?
}

/// 备份包内单条作品记录：元数据 + 原始 HTML 正文 + 私人标记 + 阅读进度。
struct Ao3BackupWork: Codable {
    let id: String
    let title: String
    let author: String
    let sourceMirror: String
    let sourceURL: String
    let language: String?
    let summary: String?
    let series: String?
    let status: String?
    let rating: String?
    let fandoms: [String]?
    let relationships: [String]?
    let characters: [String]?
    let generalTags: [String]?
    let warnings: [String]?
    let category: [String]?
    let wordCount: Int?
    let chapterCount: Int?
    let readingStatus: String?
    let progressRatio: Double?
    let downloadedAt: Date?
    let lastReadAt: Date?
    // MARK: FA 私人标记
    let fav: Bool?
    let loved: Bool?
    let reread: Bool?
    let hidden: Bool?
    let mainPairOverride: String?
    let customTags: [String]?
    let note: String?
    let ending: String?
    /// 正文原始 HTML（保留 AO3 头部，便于剥标签后由 TXT 管线切章节）。
    /// 旧版备份把纯文本正文存在 `txt`，`html` 缺省；两者至少有一个。
    let html: String?
    let txt: String?
}

enum Ao3BackupDecoder {
    /// 解析备份包；格式/版本不符、损坏或条目数不一致时返回 nil。
    static func decode(data: Data) -> Ao3BackupEnvelope? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let envelope = try? decoder.decode(Ao3BackupEnvelope.self, from: data),
              envelope.format == Ao3Backup.format,
              envelope.version == Ao3Backup.version,
              envelope.works.count == envelope.count else {
            return nil
        }
        return envelope
    }
}

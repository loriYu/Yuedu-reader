import Foundation

/// 单本阅读进度在 WebDAV 上的同步信封。
///
/// 位置字段与本地 `reading_position/<bookId>.json` 一致；外层带保存时间与设备标识，
/// 供多端比对新旧。旧版本拉到本设备时按 `textVersion` 隔离，不同正文版本的偏移互不覆盖。
struct PositionSyncEnvelope: Codable, Equatable {
    /// 书 ID（UUID 字符串），与文件名 `<bookId>.json` 对应。
    var id: String
    var spineIndex: Int
    var charOffset: Int
    var translationOffset: Int?
    var countsPictures: Bool?
    var textVersion: Int?
    var updatedAt: Date
    var deviceId: String
    var deviceName: String
}

/// 一次单本进度双向同步的结果，供阅读器给出对应提示。
enum PositionSyncOutcome: Equatable {
    /// 本地无进度，未上传也未拉取。
    case noLocalPosition
    /// 本地进度较新（或远端无），已上传到 WebDAV。
    case uploadedLocal
    /// 远端进度较新，已拉回本地。
    case pulledFromRemote
    /// 两端正文版本号不一致，按规则互不覆盖。
    case versionMismatch
}

/// 阅读器进度同步弹窗内容。
struct PositionSyncAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

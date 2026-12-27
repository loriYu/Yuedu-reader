import Foundation
import Combine

/// 正文 TXT 备份到第二台 WebDAV（「原文件网盘」）的结果。本轮只上传，不做下载恢复。
struct DriveBackupReport: Equatable {
    /// 纳入比对的本地 TXT 数量。
    let total: Int
    /// 远端缺失、本次已上传的数量。
    let uploaded: Int
    /// 远端已存在且大小一致、跳过的数量。
    let skipped: Int
    /// 远端已存在但大小不一致、未覆盖的数量。
    let mismatched: Int
    /// 大小不一致的文件相对路径，供人工核对。
    let mismatchedNames: [String]
}

/// 把本地 TXT 正文增量备份到第二台 WebDAV。
///
/// 与坚果云那条主备份链路相互独立：进度走 `WebDAVManager`，原始 TXT 走这里。
/// 只上传本地有、远端缺失的 TXT；远端已存在且大小一致则跳过，大小不一致不自动覆盖。
/// 封面、EPUB、漫画、音频、转换原始件与自动缓存都不在范围内。
@MainActor
final class DriveBackupManager: ObservableObject {

    static let shared = DriveBackupManager()

    // MARK: - Settings (persisted to UserDefaults)

    @Published var serverUrl: String {
        didSet { UserDefaults.standard.set(serverUrl, forKey: "webdav_drive_url") }
    }
    @Published var username: String {
        didSet { UserDefaults.standard.set(username, forKey: "webdav_drive_username") }
    }
    @Published var password: String {
        didSet { UserDefaults.standard.set(password, forKey: "webdav_drive_password") }
    }

    // MARK: - State

    @Published var isSyncing = false
    @Published var statusMessage = ""
    @Published var lastSyncDate: Date? {
        didSet {
            if let lastSyncDate {
                UserDefaults.standard.set(lastSyncDate, forKey: "webdav_drive_last_sync")
            }
        }
    }
    @Published var report: DriveBackupReport?

    private weak var boundBookStore: BookStore?

    /// 远端正文根目录。
    private let remoteRoot = "/yuedu/books/"

    private init() {
        serverUrl = UserDefaults.standard.string(forKey: "webdav_drive_url") ?? ""
        username = UserDefaults.standard.string(forKey: "webdav_drive_username") ?? ""
        password = UserDefaults.standard.string(forKey: "webdav_drive_password") ?? ""
        lastSyncDate = UserDefaults.standard.object(forKey: "webdav_drive_last_sync") as? Date
    }

    func bind(bookStore: BookStore) {
        boundBookStore = bookStore
    }

    var isConfigured: Bool {
        !serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Backup

    private var client: WebDAVDriveClient {
        WebDAVDriveClient(serverUrl: serverUrl, username: username, password: password)
    }

    /// 比对本地 TXT 与远端清单，只上传远端缺失的文件。
    func backupMissingTexts() async throws -> DriveBackupReport {
        guard isConfigured else {
            throw WebDAVError.invalidURL
        }
        isSyncing = true
        defer { Task { @MainActor in self.isSyncing = false } }

        let localFiles = localTextFiles()
        let drive = client
        try? await drive.mkcol(path: remoteRoot)

        let remote = try await drive.listEntries(path: remoteRoot)
        let remoteSize = Dictionary(uniqueKeysWithValues: remote.map { ($0.relativePath, $0.size) })

        var uploaded = 0
        var skipped = 0
        var mismatched = 0
        var mismatchedNames: [String] = []

        for entry in localFiles {
            try Task.checkCancellation()
            let remotePath = remoteRoot + entry.relativePath
            if let remoteSize = remoteSize[entry.relativePath] {
                if remoteSize == entry.size {
                    skipped += 1
                } else {
                    mismatched += 1
                    mismatchedNames.append(entry.relativePath)
                }
                continue
            }
            // 远端缺失：确保父目录存在后上传。
            if let parent = entry.relativePath.components(separatedBy: "/").dropLast().joined(separator: "/"),
               !parent.isEmpty {
                try? await drive.mkcol(path: remoteRoot + parent)
            }
            let data = try Data(contentsOf: entry.localURL)
            try await drive.put(data: data, path: remotePath)
            uploaded += 1
            statusMessage = String(format: localized("已上傳 %1$@ 項"), "\(uploaded)")
        }

        let result = DriveBackupReport(
            total: localFiles.count,
            uploaded: uploaded,
            skipped: skipped,
            mismatched: mismatched,
            mismatchedNames: mismatchedNames)
        report = result
        lastSyncDate = Date()
        return result
    }

    func testConnection() async -> Bool {
        await client.testConnection()
    }

    // MARK: - Local enumeration

    private struct LocalTextFile {
        let relativePath: String
        let localURL: URL
        let size: Int64
    }

    /// 纳入备份的本地 TXT：纯文本管线、文件名以 .txt 结尾、正文真实落在本地且非自动缓存。
    private func localTextFiles() -> [LocalTextFile] {
        let books = boundBookStore?.readingBooks ?? []
        return books.compactMap { book -> LocalTextFile? in
            guard book.resolvedPipelineKind == .txt else { return nil }
            let filename = book.contentFilename
            guard !filename.isEmpty, filename.hasSuffix(".txt") else { return nil }
            guard !filename.hasPrefix("__remote_cache__/") else { return nil }
            let url = StorageLocations.bookFile(filename)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
            return LocalTextFile(relativePath: filename, localURL: url, size: size)
        }
    }
}

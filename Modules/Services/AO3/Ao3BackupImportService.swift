import Foundation

/// 旧独立 AO3Mirror App 备份包导入 fork：HTML 剥标签转 TXT → 落地 BookStore →
/// 归固定 AO3 分组 → 回写 sidecar 元数据/私人标记/阅读进度。
///
/// 判重按标题 + 作者归一化（`WorkMatchKey`，NFKC/繁简/去标点空白），已存在则跳过；
/// 包内重复条目也去重。FA 索引快照、镜像列表、投递/回收站状态不迁移。
@MainActor
final class Ao3BackupImportService {
    /// 判重键：归一化后的标题与作者。
    private struct MatchKey: Hashable {
        let title: String
        let author: String
    }

    struct Result {
        let imported: Int
        /// 标题+作者已在架，按判重跳过。
        let skipped: Int
        /// 入库抛错（写文件 / 管线 / 元数据），与判重分开计数。
        let failed: Int
        let failures: [String]
    }

    private let store: BookStore

    init(store: BookStore) {
        self.store = store
    }

    func importEnvelope(_ envelope: Ao3BackupEnvelope) -> Result {
        var seen = Set<MatchKey>()
        for book in store.books {
            seen.insert(Self.key(title: book.title, author: book.author))
        }

        var imported = 0
        var skipped = 0
        var failures: [String] = []
        for work in envelope.works {
            let key = Self.key(title: work.title, author: work.author)
            if seen.contains(key) {
                skipped += 1
                continue
            }

            let raw = work.html ?? work.txt ?? ""
            let plainText = raw.strippedHTML
            guard !plainText.isEmpty else {
                failures.append("\(work.title)：正文为空（备份无 html/txt 字段）")
                continue
            }

            do {
                let book = try store.importWeb(
                    content: plainText,
                    title: work.title,
                    author: work.author,
                    sourceURL: work.sourceURL,
                    format: .plainText,
                    subdirectory: Ao3ImportService.ao3GroupName,
                    fileBaseName: BookFileNameSanitizer.ao3BaseName(title: work.title, author: work.author)
                )
                store.setGroup(Ao3ImportService.ao3GroupName, for: book.id)
                store.setAo3Metadata(Self.metadata(work: work), for: book.id)
                store.restoreBackupProgress(
                    bookId: book.id,
                    position: work.progressRatio,
                    lastReadAt: work.lastReadAt
                )
                seen.insert(key)
                imported += 1
            } catch {
                AppLogger.error("⟐ AO3 备份导入失败", error: error, context: ["title": work.title])
                failures.append("\(work.title)：\(error.localizedDescription)")
            }
        }
        return Result(imported: imported, skipped: skipped, failed: failures.count, failures: failures)
    }

    private static func key(title: String, author: String) -> MatchKey {
        MatchKey(title: WorkMatchKey.title(title), author: WorkMatchKey.author(author))
    }

    /// 备份条目 → AO3 sidecar 元数据（含私人标记）；溯源/标签/标记逐字段透传。
    ///
    /// 备份条目字段可能为空（旧包导出时下载解析就没填上，元信息只留在原始 HTML/TXT 头部）。
    /// 若备份带原始 HTML，重跑一遍作品页解析；若只剩纯文本，跑纯文本头解析，给空字段兜底，
    /// 规则对齐旧仓下载时的 `parseMeta(html:)` / `parseMeta(txt:)`；私人标记始终取备份，不被解析覆盖。
    private static func metadata(work: Ao3BackupWork) -> Ao3Metadata {
        let fallback: Ao3Metadata? = {
            if let html = work.html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Ao3MetaParser.parse(html: html, sourceURL: work.sourceURL).meta
            }
            if let txt = work.txt, !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Ao3MetaParser.parse(txt: txt, sourceURL: work.sourceURL).meta
            }
            return nil
        }()

        let pickString = { (backup: String?, parsed: String?) -> String? in
            if let v = backup?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return backup }
            return parsed
        }
        let pickArray = { (backup: [String]?, parsed: [String]?) -> [String]? in
            if let v = backup, !v.isEmpty { return v }
            return parsed
        }
        let pickNumber = { (backup: Int?, parsed: Int?) -> Int? in backup ?? parsed }

        return Ao3Metadata(
            sourceMirror: pickString(work.sourceMirror, fallback?.sourceMirror),
            sourceURL: pickString(work.sourceURL, fallback?.sourceURL),
            wordCount: pickNumber(work.wordCount, fallback?.wordCount),
            chapterCount: pickNumber(work.chapterCount, fallback?.chapterCount),
            fandoms: pickArray(work.fandoms, fallback?.fandoms),
            relationships: pickArray(work.relationships, fallback?.relationships),
            characters: pickArray(work.characters, fallback?.characters),
            generalTags: pickArray(work.generalTags, fallback?.generalTags),
            rating: pickString(work.rating, fallback?.rating),
            warnings: pickArray(work.warnings, fallback?.warnings),
            category: pickArray(work.category, fallback?.category),
            language: pickString(work.language, fallback?.language),
            summary: pickString(work.summary, fallback?.summary),
            series: pickString(work.series, fallback?.series),
            status: pickString(work.status, fallback?.status),
            fav: work.fav,
            loved: work.loved,
            reread: work.reread,
            hidden: work.hidden,
            mainPairOverride: work.mainPairOverride,
            customTags: work.customTags,
            note: work.note,
            ending: work.ending
        )
    }
}

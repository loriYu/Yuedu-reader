import Foundation

/// Exports an online book's chapters as a plain-text `.txt` file, written into the
/// app's user-visible Documents folder so it shows up in the Files app.
///
/// A chapter package's content is a normalized HTML fragment; it is converted to
/// plain text with the same reader utility (`ReaderHTMLUtilities.displayText`), so
/// what lands in the file matches what the reader shows. Comments, recommendation
/// blocks and ads are already stripped by the source parse/clean pipeline; this
/// exporter carries nothing beyond the chapter body and the chapter title.
final class BookTXTExporter: Sendable {

    enum Scope: String, CaseIterable, Identifiable {
        /// Fetch every chapter that is not already cached.
        case wholeBook
        /// Only write chapters already cached; uncached ones are skipped.
        case cachedOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .wholeBook:
                return localized("整本匯出")
            case .cachedOnly:
                return localized("僅已下載章節")
            }
        }
    }

    enum ExportError: Error, Equatable {
        case noChapters
        case allEmpty
    }

    struct Result: Equatable {
        let fileURL: URL
        let chapterCount: Int
        let skippedCount: Int
    }

    private let fetcher: ChapterFetching

    init(fetcher: ChapterFetching) {
        self.fetcher = fetcher
    }

    func export(
        book: ReadingBook,
        scope: Scope,
        store: BookStore?
    ) async throws -> Result {
        guard let refs = book.onlineChapters, !refs.isEmpty else {
            throw ExportError.noChapters
        }

        var chapterTexts: [String] = []
        var skipped = 0

        for ref in refs {
            let package: ChapterPackage?
            if let cached = await fetcher.cachedChapterPackage(book: book, chapterIndex: ref.index) {
                package = cached
            } else if scope == .wholeBook {
                package = try await fetcher.fetchChapter(
                    book: book,
                    chapterIndex: ref.index,
                    priority: .download,
                    store: store
                )
            } else {
                package = nil
            }

            guard let package,
                  !package.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                skipped += 1
                continue
            }

            let body = ReaderHTMLUtilities.displayText(
                fromHTMLFragment: package.content,
                preservingLineBreaks: true
            )
            guard !body.isEmpty else {
                skipped += 1
                continue
            }

            let title = package.renderTitle.isEmpty ? ref.title : package.renderTitle
            chapterTexts.append("【\(title)】\n\n\(body)")
        }

        guard !chapterTexts.isEmpty else { throw ExportError.allEmpty }

        let text = chapterTexts.joined(separator: "\n\n\n")
        let fileURL = try write(text: text, book: book)
        return Result(
            fileURL: fileURL,
            chapterCount: chapterTexts.count,
            skippedCount: skipped
        )
    }

    // MARK: - File writing

    /// Subdirectory under Documents where exported TXT files live. Visible in the
    /// Files app under 我的 iPhone → this app, because `UIFileSharingEnabled` is on.
    private static let exportDirectoryName = "ExportedTXT"

    private func write(text: String, book: ReadingBook) throws -> URL {
        let directory = StorageLocations.documents
            .appendingPathComponent(Self.exportDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileName = Self.fileName(book: book)
        let fileURL = directory.appendingPathComponent(fileName)

        // UTF-8 with a BOM so Windows Notepad opens it without a garbled encoding.
        var data = Data("\u{FEFF}".utf8)
        data.append(text.data(using: .utf8) ?? Data())
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    /// `书名-作者.txt`; illegal file-name characters are replaced with `_`. An empty
    /// author falls back to just the book title.
    static func fileName(book: ReadingBook) -> String {
        let title = Self.sanitize(book.title)
        let author = Self.sanitize(book.author)
        let stem = author.isEmpty ? title : "\(title)-\(author)"
        return "\(stem.isEmpty ? "exported" : stem).txt"
    }

    private static func sanitize(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let cleaned = name.unicodeScalars
            .map { illegal.contains($0) ? "_" : Character($0) }
            .map(String.init)
            .joined()
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

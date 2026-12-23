import Foundation
import WebKit

/// Orchestrates an AO3 work page through fetch → parse → plain-text import → shelf group.
///
/// Stage-2 pipeline (方案①: the work lands as a TXT in the existing BookStore, so the
/// shelf's pagination, TOC, progress, bookmarks and sync all reuse the built-in paths).
/// The HTML is parsed for metadata first; only the stripped plain text is written to disk.
@MainActor
final class Ao3ImportService {

    /// Fixed preset group every AO3 work is filed under. Stage 5 locks this group from
    /// rename/delete; here it only assigns the name.
    static let ao3GroupName = "AO3"

    private let store: BookStore
    private let fetcher: Ao3WorkFetcher

    init(store: BookStore, fetcher: Ao3WorkFetcher = Ao3WorkFetcher()) {
        self.store = store
        self.fetcher = fetcher
    }

    /// Fetch the work at `url`, parse its metadata, import the stripped plain text into
    /// the BookStore, file it under the fixed AO3 group and attach the AO3 sidecar.
    /// - Parameter webView: the fa page's loaded WebView for the script-world DOM read; nil
    ///   falls straight back to the native URLSession path.
    @discardableResult
    func importWork(url: URL, webView: WKWebView?) async throws -> ReadingBook {
        let html = try await fetcher.fetchWorkHTML(url: url, webView: webView)
        return try importHTML(html: html, sourceURL: url.absoluteString)
    }

    /// Import an already-held work-page HTML (e.g. an exported file downloaded to disk, or
    /// a DOM read from the current page) straight into the BookStore. Shared by the
    /// network fetch path and the probe-browser download callback so both file under the
    /// fixed AO3 group and attach the same sidecar.
    @discardableResult
    func importHTML(html: String, sourceURL: String) throws -> ReadingBook {
        let started = Date()
        let parsed = Ao3MetaParser.parse(html: html, sourceURL: sourceURL)

        // Strip tags but keep block-level line breaks; the TXT pipeline then parses chapters.
        let plainText = html.strippedHTML

        let book = try store.importWeb(
            content: plainText,
            title: parsed.title,
            author: parsed.author,
            sourceURL: sourceURL,
            format: .plainText
        )

        store.setGroup(Self.ao3GroupName, for: book.id)
        store.setAo3Metadata(parsed.meta, for: book.id)
        let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
        AppLogger.info("⟐ AO3 入库完成", context: ["title": parsed.title, "author": parsed.author, "sourceURL": sourceURL, "bytes": plainText.count, "elapsedMs": elapsedMs])
        return book
    }
}

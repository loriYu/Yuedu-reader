import Foundation

/// Bounds source-controlled metadata before a SwiftUI detail hierarchy sees it.
///
/// Imported rules can return an entire HTML document as a book introduction.
/// Limit both the raw normalization input and the final display value so iOS 17
/// never has to measure an unbounded `Text` inside the detail `ScrollView`.
enum OnlineBookDetailPresentationPolicy {
    static let maximumRawIntroCharacters = 32_000
    static let maximumIntroCharacters = 4_000

    /// Account/server metadata lines aggregated novel sources print above the real
    /// summary (current service, welcome-back, data source, mode, resume chapter,
    /// latest chapter, word count, status). They are not part of the book intro.
    private static let statusLinePattern = try! NSRegularExpression(
        pattern: "^(?:當前服務|当前服务|歡迎回來|欢迎回来|數據來源|数据来源|當前模式|当前模式|訪問模式|访问模式|閱讀至|阅读至|最新章節|最新章节|書籍字數|书籍字数|書籍狀態|书籍状态|字數|字数|狀態|状态|章節進度|章节進度|閱讀進度|阅读进度)\\s*[：:]"
    )

    /// A "summary" heading such as `📖 書籍簡介：` or `作品简介:`. The real intro
    /// starts after it; everything before it (status block, site chrome) is dropped.
    private static let summaryHeadingPattern = try! NSRegularExpression(
        pattern: "^[^一-龥A-Za-z0-9]{0,4}?\\s*(?:書籍簡介|书籍简介|作品簡介|作品简介|內容簡介|内容简介|內容介紹|内容介绍|簡介|简介)\\s*[：:]\\s*(.*)$"
    )

    /// Drop aggregated-source status prefix lines and, when a summary heading is
    /// present, keep only the text after it. A text with neither marker passes through
    /// unchanged so ordinary catalog descriptions are never touched.
    static func stripAggregatedStatusBlocks(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var beforeHeading: [String] = []
        var afterHeading: [String] = []
        var pastHeading = false
        var hit = false
        let fullTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}"))
        for raw in lines {
            let line = raw.trimmingCharacters(in: fullTrim)
            guard !line.isEmpty else { continue }
            let ns = NSRange(line.startIndex..., in: line)
            if statusLinePattern.firstMatch(in: line, range: ns) != nil {
                hit = true
                continue
            }
            if let heading = summaryHeadingPattern.firstMatch(in: line, range: ns) {
                hit = true
                pastHeading = true
                beforeHeading.removeAll()
                let trailing = String(line[Range(heading.range(at: 1), in: line)!])
                    .trimmingCharacters(in: fullTrim)
                if !trailing.isEmpty { afterHeading.append(trailing) }
                continue
            }
            if pastHeading {
                afterHeading.append(line)
            } else {
                beforeHeading.append(line)
            }
        }
        guard hit else { return text }
        let kept = pastHeading ? afterHeading : beforeHeading
        return kept.joined(separator: "\n")
    }

    @inline(never)
    static func sanitizeIntro(_ rawIntro: String, indentParagraphs: Bool = true) -> String {
        let rawPrefix = rawIntro.prefix(maximumRawIntroCharacters + 1)
        let rawWasTruncated = rawPrefix.count > maximumRawIntroCharacters
        let boundedRaw = String(rawPrefix.prefix(maximumRawIntroCharacters))
        // Legado's prefix modes keep their markup for the detail page to render;
        // the raw bound above still applies to them.
        if BookIntroContent.usesPrefixMode(boundedRaw) {
            return boundedRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let formatted = Self.stripAggregatedStatusBlocks(LegadoHTMLFormatter.format(boundedRaw))
        // Rule-based novels use Legado's paragraph indentation. OPDS metadata is
        // ordinary catalog text; it shares sanitization/bounds without that style.
        let cleaned = indentParagraphs
            ? LegadoHTMLFormatter.indentingEveryParagraph(formatted)
            : formatted.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        guard !cleaned.isEmpty else { return "" }

        let displayPrefix = cleaned.prefix(maximumIntroCharacters + 1)
        let displayWasTruncated = displayPrefix.count > maximumIntroCharacters
        let boundedDisplay = String(displayPrefix.prefix(maximumIntroCharacters))
        if rawWasTruncated || displayWasTruncated {
            return boundedDisplay + "…"
        }
        return boundedDisplay
    }

    static func sanitized(_ book: OnlineBook) -> OnlineBook {
        var result = book
        let normalizedName = book.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedName.caseInsensitiveCompare("undefined") == .orderedSame
            || normalizedName.caseInsensitiveCompare("null") == .orderedSame
        {
            // Missing JSON fields can cross a source-JS rule boundary as these
            // literal sentinel strings. Treat them as absent so the detail view
            // keeps the valid search-result title instead of displaying the sentinel.
            result.name = ""
        }
        result.intro = sanitizeIntro(book.intro)
        return result
    }
}

import Foundation

/// Result of parsing one AO3 work page's HTML: display title/author plus the
/// AO3-only metadata that goes onto the `ReadingBook`'s `ao3` sidecar.
///
/// Ported from the AO3Mirror standalone app (`DownloadStore.parseMeta`). Only the
/// page-derived fields are filled here; private marks (fav/loved/reread/...) arrive
/// later from the fa bridge (`marksSync`), not from this parse.
struct Ao3ParsedWork: Sendable {
    let title: String
    let author: String
    let meta: Ao3Metadata
}

enum Ao3MetaParser {

    static func parse(html: String, sourceURL: String) -> Ao3ParsedWork {
        let title = firstMatch(pattern: #"<h1[^>]*>(.*?)</h1>"#, in: html)
            ?? firstMatch(pattern: #"<title>(.*?)</title>"#, in: html)
            ?? "未命名作品"

        let author = firstMatch(pattern: #"rel="author"[^>]*>(.*?)</a>"#, in: html)
            ?? firstMatch(pattern: #"byline.*?<a[^>]*>(.*?)</a>"#, in: html)
            ?? "未知作者"

        let wordCount: Int? = {
            guard let w = firstMatch(pattern: #"Words:\s*([\d,]+)"#, in: html) else { return nil }
            return Int(w.replacingOccurrences(of: ",", with: ""))
        }()

        var chapterCount: Int?
        var chapterTotal: Int?
        if let regex = try? NSRegularExpression(pattern: #"Chapters:\s*(\d+)\s*/\s*(\d+)"#),
           let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: html.utf16.count)),
           let r1 = Range(match.range(at: 1), in: html),
           let r2 = Range(match.range(at: 2), in: html) {
            chapterCount = Int(html[r1])
            chapterTotal = Int(html[r2])
        } else if let c = firstMatch(pattern: #"Chapters:\s*([\d/]+)"#, in: html) {
            chapterCount = Int(c.split(separator: "/").first ?? "")
        }

        var fandoms: [String] = []
        var relationships: [String] = []
        var characters: [String] = []
        var generalTags: [String] = []
        var rating = ""
        var warnings: [String] = []
        var category: [String] = []
        var language = ""
        var series = ""
        var completedDate: String?

        if let block = firstMatch(pattern: #"<dl class="tags">(.*?)</dl>"#, in: html) {
            let pairRegex = try? NSRegularExpression(
                pattern: #"<dt>\s*([^:]+):\s*</dt>\s*<dd>(.*?)</dd>"#,
                options: [.dotMatchesLineSeparators]
            )
            let range = NSRange(location: 0, length: block.utf16.count)
            pairRegex?.enumerateMatches(in: block, range: range) { match, _, _ in
                guard let match,
                      let labelR = Range(match.range(at: 1), in: block),
                      let ddR = Range(match.range(at: 2), in: block) else { return }
                let label = block[labelR].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let dd = String(block[ddR])
                let items = ddItems(dd)
                switch label {
                case "rating":
                    rating = items.first ?? ""
                case "archive warning", "warnings", "warning":
                    warnings = items
                case "category", "categories":
                    category = items
                case "fandom", "fandoms":
                    fandoms = items.map { $0.replacingOccurrences(of: #"\s*-\s*Fandom$"#, with: "", options: .regularExpression) }
                case "relationships", "relationship":
                    relationships = items
                case "characters", "character":
                    characters = items
                case "tags", "additional tags", "freeform tags", "freeforms":
                    generalTags = items
                case "language":
                    language = stripTags(dd)
                case "series":
                    series = items.first ?? stripTags(dd)
                case "stats":
                    completedDate = firstMatch(pattern: #"Completed:\s*([^\n<]+)"#, in: dd)
                default:
                    break
                }
            }
        }

        // 简介：#chapters 之前的第一个 blockquote（userstuff / summary 块）
        let summaryPattern = #"<blockquote class="(?:userstuff|summary)[^"]*">(.*?)</blockquote>"#
        var summary = ""
        if let chapterIdx = html.range(of: #"id="chapters""#, options: .regularExpression) {
            let prefix = String(html[..<chapterIdx.lowerBound])
            summary = stripTags(firstMatch(pattern: summaryPattern, in: prefix) ?? "")
        }
        if summary.isEmpty {
            summary = stripTags(firstMatch(pattern: summaryPattern, in: html) ?? "")
        }

        // 完结状态
        var status = "连载"
        if completedDate != nil {
            status = "完结"
        } else if let cur = chapterCount, let total = chapterTotal, cur >= total {
            status = "完结"
        } else if stripTags(title).contains("完结") {
            status = "完结"
        }

        let mirror = URL(string: sourceURL)?.host ?? sourceURL

        let meta = Ao3Metadata(
            sourceMirror: mirror,
            sourceURL: sourceURL,
            wordCount: wordCount,
            chapterCount: chapterCount,
            fandoms: fandoms.isEmpty ? nil : fandoms,
            relationships: relationships.isEmpty ? nil : relationships,
            characters: characters.isEmpty ? nil : characters,
            generalTags: generalTags.isEmpty ? nil : generalTags,
            rating: rating.isEmpty ? nil : rating,
            warnings: warnings.isEmpty ? nil : warnings,
            category: category.isEmpty ? nil : category,
            language: language.isEmpty ? nil : language,
            summary: summary.isEmpty ? nil : summary,
            series: series.isEmpty ? nil : series,
            status: status
        )

        return Ao3ParsedWork(
            title: stripTags(title),
            author: stripTags(author),
            meta: meta
        )
    }

    // MARK: - Helpers (ported)

    private static func ddItems(_ dd: String) -> [String] {
        var items: [String] = []
        let linkRegex = try? NSRegularExpression(
            pattern: #"<a[^>]*>(.*?)</a>"#,
            options: [.dotMatchesLineSeparators]
        )
        let range = NSRange(location: 0, length: dd.utf16.count)
        linkRegex?.enumerateMatches(in: dd, range: range) { match, _, _ in
            guard let match, let r = Range(match.range(at: 1), in: dd) else { return }
            let text = stripTags(String(dd[r]))
            if !text.isEmpty { items.append(text) }
        }
        if items.isEmpty {
            let text = stripTags(dd)
            if !text.isEmpty { items.append(text) }
        }
        return items
    }

    private static func firstMatch(pattern: String, in html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(location: 0, length: html.utf16.count)
        guard let match = regex.firstMatch(in: html, range: range) else { return nil }
        if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: html) {
            return String(html[r])
        }
        guard let r0 = Range(match.range(at: 0), in: html) else { return nil }
        return String(html[r0])
    }

    private static func stripTags(_ s: String) -> String {
        var out = s.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        let map: [String: String] = [
            "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
            "&#39;": "'", "&nbsp;": " ", "&mdash;": "—", "&ndash;": "–"
        ]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            var last = out.startIndex
            var pieces: [String] = []
            regex.enumerateMatches(in: out, range: NSRange(out.startIndex..., in: out)) { match, _, _ in
                guard let match,
                      let hx = Range(match.range(at: 1), in: out),
                      let numR = Range(match.range(at: 2), in: out) else { return }
                let isHex = out[hx] == "x"
                let n = isHex ? Int(out[numR], radix: 16) : Int(out[numR])
                guard let n else { return }
                pieces.append(String(out[last..<numR.lowerBound]))
                pieces.append(String(UnicodeScalar(n) ?? "?"))
                last = numR.upperBound
            }
            pieces.append(String(out[last...]))
            out = pieces.joined()
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

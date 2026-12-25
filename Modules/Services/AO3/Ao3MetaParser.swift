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

    // MARK: - Plain-text header parser (ported from old DownloadStore.parseMeta(txt:))

    /// 纯文本作品头解析：备份条目无原始 HTML、正文是 TXT（含中文书目头 + AO3 英文头）时，
    /// 从「书名/作者/【简介】/Words/Chapters」等行回填标题、作者与简介。对齐旧仓纯文本兜底。
    static func parse(txt: String, sourceURL: String) -> Ao3ParsedWork {
        let lines = txt.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var title = ""
        var author = ""
        var finalSourceURL = sourceURL
        var rating = ""
        var warnings: [String] = []
        var category: [String] = []
        var fandoms: [String] = []
        var relationships: [String] = []
        var characters: [String] = []
        var generalTags: [String] = []
        var language = ""
        var series = ""
        var summary = ""
        var wordCount: Int?
        var chapterCount: Int?
        var chapterTotal: Int?

        if let url = firstMatch(pattern: #"(https?://[^\s]+)"#, in: txt) {
            finalSourceURL = url
        }

        var cnSummaryLines: [String] = []
        var enSummaryLines: [String] = []
        // "" 不在摘要内；"cn" 中文头段；"en" 英文 Summary 段。
        var summaryKind = ""
        var titleCandidate = ""

        func appendSummary(_ text: String) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            if summaryKind == "en" { enSummaryLines.append(t) }
            else if summaryKind == "cn" { cnSummaryLines.append(t) }
        }

        for (index, line) in lines.enumerated() {
            // 作者行：`by <name>`，出现时把作者行之前的候选固化为标题。
            if let am = firstMatch(pattern: #"^by\s+(.+)$"#, in: line) {
                author = am
                if title.isEmpty { title = titleCandidate }
                summaryKind = ""
                continue
            }

            // 拆出标签与同行值；兼容半角 `:` 与全角 `：`。
            let label: String
            let inlineValue: String
            if let colon = line.firstIndex(of: ":") ?? line.firstIndex(of: "：") {
                label = String(line[..<colon])
                inlineValue = String(line[line.index(after: colon)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                label = line
                inlineValue = ""
            }
            let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            let labelKey = trimmedLabel.lowercased()

            // 中文整理头（部分 TXT 在 AO3 英文头前另附一段中文书目信息）。
            switch trimmedLabel {
            case "书名", "标题", "作品名":
                title = inlineValue
                titleCandidate = inlineValue
                summaryKind = ""
                continue
            case "作者", "作者名":
                author = inlineValue
                summaryKind = ""
                continue
            case "简介", "内容简介", "文案":
                if summaryKind == "" { summaryKind = "cn" }
                appendSummary(inlineValue)
                continue
            case "预警", "警告", "避雷":
                appendSummary("\(trimmedLabel)：\(inlineValue)")
                continue
            case "标签", "标签名", "附加标签":
                generalTags = splitItems(inlineValue)
                summaryKind = ""
                continue
            default:
                break
            }
            if line == "【简介】" || line == "[简介]" {
                summaryKind = "cn"
                continue
            }

            // 命中标签行：同行冒号后有值用同行，否则取紧随其后的非空行（摘要例外按多行收集）。
            if let key = txtLabelKey(labelKey) {
                let nextValue = lines.dropFirst(index + 1).first ?? ""
                let value = !inlineValue.isEmpty ? inlineValue : nextValue
                switch key {
                case "rating":
                    rating = value
                case "archive warning", "warnings", "warning":
                    warnings = splitItems(value)
                case "category", "categories":
                    category = splitItems(value)
                case "fandom", "fandoms":
                    fandoms = splitItems(value).map(stripFandomSuffix)
                case "relationship", "relationships":
                    relationships = splitItems(value).map(stripRelationshipSuffix)
                case "character", "characters":
                    characters = splitItems(value).map(stripCharacterSuffix)
                case "additional tags", "freeform tags", "tags", "freeforms":
                    generalTags = splitItems(value).map(stripFreeformSuffix)
                case "language":
                    language = value
                case "series":
                    series = value
                case "words":
                    if let w = firstMatch(pattern: #"([\d,]+)"#, in: value) {
                        wordCount = Int(w.replacingOccurrences(of: ",", with: ""))
                    }
                case "chapters":
                    let nums = splitChapters(value)
                    chapterCount = nums.0
                    chapterTotal = nums.1
                case "summary":
                    summaryKind = "en"
                default:
                    break
                }
                // 除 Summary 外，其它标签键行结束当前摘要段。
                if key != "summary" { summaryKind = "" }
                continue
            }

            if summaryKind != "" {
                // 摘要收集到章节/备注/下一个标签为止。
                if txtIsSectionBreak(line) {
                    summaryKind = ""
                } else if txtIsStructural(line) || line == title || line == titleCandidate {
                    // 标题重复行、署名、链接等结构行不进摘要。
                    summaryKind = ""
                } else if summaryKind == "en", !cnSummaryLines.isEmpty {
                    // 英文简介以中文简介为基准收口：出现第一行不属于中文简介的内容即视为正文。
                    let cnSet = Set(cnSummaryLines.map { normalizeSummaryLine($0) })
                    if cnSet.contains(normalizeSummaryLine(line)) {
                        appendSummary(line)
                    } else {
                        summaryKind = ""
                    }
                } else {
                    appendSummary(line)
                }
                continue
            }

            // 标题候选：跳过 Preface、源链接、标签值之外的结构性词。
            if !txtIsStructural(line) {
                titleCandidate = line
            }
        }

        let enSummary = enSummaryLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let cnSummary = cnSummaryLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        summary = enSummary.isEmpty ? cnSummary : enSummary
        if title.isEmpty { title = titleCandidate }

        // 兜底：Stats 合并行标签不是 Words/Chapters 时，对整段文本再正则提取一次。
        if wordCount == nil,
           let w = firstMatch(pattern: #"Words:\s*([\d,]+)"#, in: txt) {
            wordCount = Int(w.replacingOccurrences(of: ",", with: ""))
        }
        if chapterCount == nil,
           let c = firstMatch(pattern: #"Chapters:\s*(\d+)\s*/\s*(\d+|\?)"#, in: txt) {
            let nums = splitChapters(c)
            chapterCount = nums.0
            chapterTotal = nums.1
        }

        var status = "连载"
        if let total = chapterTotal, let cur = chapterCount, cur >= total {
            status = "完结"
        }

        let mirror = URL(string: finalSourceURL)?.host ?? finalSourceURL

        let meta = Ao3Metadata(
            sourceMirror: mirror,
            sourceURL: finalSourceURL,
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
            title: title.isEmpty ? "未命名作品" : title,
            author: author.isEmpty ? "未知作者" : author,
            meta: meta
        )
    }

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

    // MARK: - Plain-text helpers (ported)

    /// 把纯文本标签行归一到内部键；不识别返回 nil。
    private static func txtLabelKey(_ label: String) -> String? {
        switch label {
        case "rating", "archive warning", "archive warnings", "warnings", "warning",
             "category", "categories", "fandom", "fandoms",
             "relationship", "relationships", "character", "characters",
             "additional tags", "freeform tags", "tags", "freeforms",
             "language", "series", "words", "chapters", "summary", "stats",
             "published", "updated", "notes", "status":
            return label
        default:
            return nil
        }
    }

    /// 逗号拆分标签，去空白与空项。
    private static func splitItems(_ value: String) -> [String] {
        value.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// 摘要行归一化：去掉所有空白，便于中英简介行比对。
    private static func normalizeSummaryLine(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    /// 去掉 AO3 标签值里的 ` - Fandom` 后缀。
    private static func stripFandomSuffix(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*-\s*Fandom$"#, with: "", options: .regularExpression)
    }

    /// 去掉 AO3 标签值里的 ` - Relationship` 后缀。
    private static func stripRelationshipSuffix(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*-\s*Relationship$"#, with: "", options: .regularExpression)
    }

    /// 去掉 AO3 标签值里的 ` - Character` 后缀。
    private static func stripCharacterSuffix(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*-\s*Character$"#, with: "", options: .regularExpression)
    }

    /// 去掉 AO3 附加标签值里的 ` - Freeform` 后缀。
    private static func stripFreeformSuffix(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*-\s*Freeform$"#, with: "", options: .regularExpression)
    }

    /// 解析 `Chapters: 20/?` 这类值；分母为 ? 时返回 nil。
    private static func splitChapters(_ value: String) -> (Int?, Int?) {
        let cur = firstMatch(pattern: #"^(\d+)"#, in: value).flatMap { Int($0) }
        var total: Int?
        if let m = firstMatch(pattern: #"/\s*(\d+)"#, in: value) { total = Int(m) }
        return (cur, total)
    }

    /// 摘要段落结束的结构性行（章节、备注、统计、标签）。
    private static func txtIsSectionBreak(_ line: String) -> Bool {
        let lower = line.lowercased()
        if lower.hasPrefix("chapter ") || lower == "notes" || lower.hasPrefix("notes") { return true }
        if lower.hasPrefix("published:") || lower.hasPrefix("updated:") || lower.hasPrefix("words:") { return true }
        return txtLabelKey(lower.replacingOccurrences(of: ":", with: "")) != nil
    }

    /// 标题候选需要跳过的结构性/非作品名行。
    private static func txtIsStructural(_ line: String) -> Bool {
        let lower = line.lowercased()
        if lower == "preface" { return true }
        if lower.hasPrefix("posted originally") { return true }
        if lower.hasPrefix("http") { return true }
        if lower == "summary" || lower == "notes" { return true }
        if txtLabelKey(lower.replacingOccurrences(of: ":", with: "")) != nil { return true }
        return false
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

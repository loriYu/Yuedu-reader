import Foundation

/// AO3-only metadata and private markers attached to a `ReadingBook`.
///
/// Lives in an optional sidecar so ordinary imported books carry nothing extra and old
/// shelves decode without this field. Every field is optional: missing values stay `nil`
/// and are not written back into JSON, which keeps sync hashes stable for books without
/// AO3 data.
///
/// Reading progress (status/position/last-read) and trash/Reeden delivery are owned by
/// Yuedu's own record, so they are intentionally not duplicated here.
struct Ao3Metadata: Codable, Equatable, Sendable {
    // MARK: 来源溯源
    var sourceMirror: String?
    var sourceURL: String?

    // MARK: 章节/字数
    var wordCount: Int?
    var chapterCount: Int?

    // MARK: AO3 专属标签
    var fandoms: [String]?
    var relationships: [String]?
    var characters: [String]?
    var generalTags: [String]?
    var rating: String?
    var warnings: [String]?
    var category: [String]?
    var language: String?
    var summary: String?
    var series: String?
    /// 完结 / 连载
    var status: String?

    // MARK: FA 私人标记
    var fav: Bool?
    var loved: Bool?
    var reread: Bool?
    var hidden: Bool?
    var mainPairOverride: String?
    var customTags: [String]?
    var note: String?
    var ending: String?

    private enum CodingKeys: String, CodingKey {
        case sourceMirror, sourceURL, wordCount, chapterCount
        case fandoms, relationships, characters, generalTags, rating, warnings, category, language, summary, series, status
        case fav, loved, reread, hidden, mainPairOverride, customTags, note, ending
    }

    init(sourceMirror: String? = nil, sourceURL: String? = nil,
         wordCount: Int? = nil, chapterCount: Int? = nil,
         fandoms: [String]? = nil, relationships: [String]? = nil,
         characters: [String]? = nil, generalTags: [String]? = nil,
         rating: String? = nil, warnings: [String]? = nil, category: [String]? = nil,
         language: String? = nil, summary: String? = nil, series: String? = nil,
         status: String? = nil,
         fav: Bool? = nil, loved: Bool? = nil, reread: Bool? = nil, hidden: Bool? = nil,
         mainPairOverride: String? = nil, customTags: [String]? = nil,
         note: String? = nil, ending: String? = nil) {
        self.sourceMirror = sourceMirror
        self.sourceURL = sourceURL
        self.wordCount = wordCount
        self.chapterCount = chapterCount
        self.fandoms = fandoms
        self.relationships = relationships
        self.characters = characters
        self.generalTags = generalTags
        self.rating = rating
        self.warnings = warnings
        self.category = category
        self.language = language
        self.summary = summary
        self.series = series
        self.status = status
        self.fav = fav
        self.loved = loved
        self.reread = reread
        self.hidden = hidden
        self.mainPairOverride = mainPairOverride
        self.customTags = customTags
        self.note = note
        self.ending = ending
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceMirror = try c.decodeIfPresent(String.self, forKey: .sourceMirror)
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL)
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount)
        chapterCount = try c.decodeIfPresent(Int.self, forKey: .chapterCount)
        fandoms = try c.decodeIfPresent([String].self, forKey: .fandoms)
        relationships = try c.decodeIfPresent([String].self, forKey: .relationships)
        characters = try c.decodeIfPresent([String].self, forKey: .characters)
        generalTags = try c.decodeIfPresent([String].self, forKey: .generalTags)
        rating = try c.decodeIfPresent(String.self, forKey: .rating)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings)
        category = try c.decodeIfPresent([String].self, forKey: .category)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        series = try c.decodeIfPresent(String.self, forKey: .series)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        fav = try c.decodeIfPresent(Bool.self, forKey: .fav)
        loved = try c.decodeIfPresent(Bool.self, forKey: .loved)
        reread = try c.decodeIfPresent(Bool.self, forKey: .reread)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
        mainPairOverride = try c.decodeIfPresent(String.self, forKey: .mainPairOverride)
        customTags = try c.decodeIfPresent([String].self, forKey: .customTags)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        ending = try c.decodeIfPresent(String.self, forKey: .ending)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(sourceMirror, forKey: .sourceMirror)
        try c.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try c.encodeIfPresent(wordCount, forKey: .wordCount)
        try c.encodeIfPresent(chapterCount, forKey: .chapterCount)
        try c.encodeIfPresent(fandoms, forKey: .fandoms)
        try c.encodeIfPresent(relationships, forKey: .relationships)
        try c.encodeIfPresent(characters, forKey: .characters)
        try c.encodeIfPresent(generalTags, forKey: .generalTags)
        try c.encodeIfPresent(rating, forKey: .rating)
        try c.encodeIfPresent(warnings, forKey: .warnings)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(language, forKey: .language)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(series, forKey: .series)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(fav, forKey: .fav)
        try c.encodeIfPresent(loved, forKey: .loved)
        try c.encodeIfPresent(reread, forKey: .reread)
        try c.encodeIfPresent(hidden, forKey: .hidden)
        try c.encodeIfPresent(mainPairOverride, forKey: .mainPairOverride)
        try c.encodeIfPresent(customTags, forKey: .customTags)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(ending, forKey: .ending)
    }
}

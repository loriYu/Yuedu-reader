import Foundation

/// An AO3 mirror site the probe can check and the browser can open.
///
/// Ported from the AO3Mirror standalone app (`Models.swift`); the storage and probe
/// engine keep the same shapes so the mirror list and last-good selection carry over.
struct Mirror: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    var name: String
    var baseUrl: String
    var searchTemplate: String
    var enabled: Bool
    var note: String
    var successCount: Int
    var failCount: Int
    var lastSuccessAt: Date?
    var lastStatus: String
    var latencyMs: Int

    static func make(name: String, baseUrl: String, note: String = "") -> Mirror {
        Mirror(
            id: UUID().uuidString,
            name: name,
            baseUrl: baseUrl,
            searchTemplate: "{base}/works/search?work_search[query]={q}",
            enabled: true,
            note: note,
            successCount: 0,
            failCount: 0,
            lastSuccessAt: nil,
            lastStatus: "",
            latencyMs: 0
        )
    }
}

/// A mirror announcement/aggregation page: it cannot search works itself, it only lists
/// current mirror domains in its article links.
struct MirrorSource: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    var url: String
    var note: String
    var enabled: Bool

    static func make(url: String, note: String = "") -> MirrorSource {
        MirrorSource(id: UUID().uuidString, url: url, note: note, enabled: true)
    }
}

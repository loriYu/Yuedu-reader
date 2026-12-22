import Foundation

/// A pending mirror candidate extracted from an announcement/aggregation page.
struct MirrorCandidate: Identifiable, Equatable, Hashable, Sendable {
    /// Normalized host (without `www.`) used as the id.
    let id: String
    let url: String
    let host: String
    let sourceName: String
}

/// Fetches announcement pages and extracts mirror outbound links, filtering static/
/// site-local/tipping domains and normalizing hosts for dedupe.
///
/// Ported from the AO3Mirror standalone app (`MirrorSourceFetcher.swift`). Only the link
/// target (`href`) is read, not the announcement body text, whose listed domain may be stale.
final class MirrorSourceFetcher: Sendable {
    static let shared = MirrorSourceFetcher()

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"]
        return URLSession(configuration: config)
    }()

    /// Fetch announcement pages, extract links, filter out already-stored hosts.
    func fetchCandidates(sources: [MirrorSource], existingHosts: Set<String>) async -> [MirrorCandidate] {
        var out: [MirrorCandidate] = []
        var seen = Set<String>()

        for source in sources where source.enabled {
            guard let sourceHost = Self.host(of: source.url) else { continue }
            let pages = await Self.fetchPages(session: session, sourceURL: source.url)
            let allLinks = pages.flatMap { Self.extractLinks($0) }

            // First pass: collect whole static-asset domains (theme CSS/JS/image domains) so
            // their root links are excluded too.
            var staticHosts = Set<String>()
            for href in allLinks {
                guard let u = URL(string: href), let h = u.host else { continue }
                if Self.pathHasStaticSuffix(u.path) {
                    staticHosts.insert(Self.normalizeHost(h.lowercased()))
                }
            }

            // Second pass: decide mirror candidates.
            for href in allLinks {
                guard let u = URL(string: href), let h = u.host?.lowercased() else { continue }
                let host = Self.normalizeHost(h)
                if host == sourceHost || host.hasSuffix("." + sourceHost) { continue }
                if staticHosts.contains(host) { continue }
                if Self.isExcluded(host: host, path: u.path) { continue }
                if seen.contains(host) || existingHosts.contains(host) { continue }
                seen.insert(host)
                out.append(MirrorCandidate(
                    id: host,
                    url: "https://\(host)/",
                    host: host,
                    sourceName: sourceHost
                ))
            }
        }
        return out
    }

    // MARK: - Fetching

    /// Fetch the home page first, then common RSS paths to collect outbound links.
    private static func fetchPages(session: URLSession, sourceURL: String) async -> [String] {
        var pages: [String] = []
        guard let base = URL(string: sourceURL) else { return pages }

        if let html = await fetchString(session: session, url: base) {
            pages.append(html)
        }

        let rssPaths = ["/index.php/feed/", "/feed/", "/index.php/feed/rss/"]
        for path in rssPaths {
            guard let rss = URL(string: path, relativeTo: base) else { continue }
            if let text = await fetchString(session: session, url: rss) {
                pages.append(text)
            }
        }
        return pages
    }

    private static func fetchString(session: URLSession, url: URL) async -> String? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    // MARK: - Link extraction

    private static func extractLinks(_ html: String) -> [String] {
        var links: [String] = []
        let patterns = ["href=\"([^\"]+)\"", "src=\"([^\"]+)\"", "(https?://[^\\s\"'<>\\\\)]+)"]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let range = NSRange(html.startIndex..., in: html)
            regex.enumerateMatches(in: html, options: [], range: range) { match, _, _ in
                guard let r = match?.range(at: 1), let sub = Range(r, in: html) else { return }
                links.append(String(html[sub]))
            }
        }
        return links
    }

    // MARK: - Filtering

    private static let blockedPathFragments: [String] = [
        "/index.php/", "/archives/", "/author/", "/category/", "/feed/", "/admin/",
        "/tag/", "/usr/", "/shop/", "/comment", "/search", "/about", "/start-page",
        "/themes/", "/plugins/"
    ]

    private static let blockedHostSuffixes: [String] = [
        "typecho.org", "w3.org", "purl.org", "wellformedweb.org", "schema.org", "typecho.net"
    ]

    private static let staticSuffixes: [String] = [
        ".css", ".js", ".png", ".jpg", ".jpeg", ".gif", ".ico", ".svg", ".woff", ".woff2",
        ".ttf", ".eot", ".map", ".webp"
    ]

    private static func pathHasStaticSuffix(_ path: String) -> Bool {
        let lower = path.lowercased()
        return staticSuffixes.contains { lower.hasSuffix($0) }
    }

    private static func isExcluded(host: String, path: String) -> Bool {
        let lowerHost = host.lowercased()
        let lowerPath = path.lowercased()

        for suffix in blockedHostSuffixes where lowerHost == suffix || lowerHost.hasSuffix("." + suffix) {
            return true
        }
        for frag in blockedPathFragments where lowerPath.contains(frag) {
            return true
        }
        if pathHasStaticSuffix(lowerPath) {
            return true
        }
        return false
    }

    static func host(of urlString: String) -> String? {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else { return nil }
        return normalizeHost(host)
    }

    static func normalizeHost(_ host: String) -> String {
        var h = host.lowercased()
        while h.hasPrefix("www.") { h = String(h.dropFirst(4)) }
        return h
    }
}

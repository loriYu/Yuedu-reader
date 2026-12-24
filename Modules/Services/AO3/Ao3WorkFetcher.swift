import Foundation
import WebKit

/// Why an AO3 work page could not be turned into storable HTML.
enum Ao3FetchError: Error, Equatable, Sendable {
    case invalidURL
    case challengeStub
    case nonWorkDetail
    case emptyBody
    case rejected(status: Int, message: String)
}

/// Two-stage work-page fetch, ported from the AO3Mirror standalone app (`ReaderScreen`).
///
/// Stage 1 reads the rendered DOM from an already-loaded WebView; stage 2 falls back to a
/// native URLSession with a browser UA and the WebView's cookies, for pages the script
/// world cannot read (static export / nosniff). Both stages go through the same
/// plausibility and challenge-stub guards before the HTML is handed to the importer.
@MainActor
final class Ao3WorkFetcher {

    /// Fetch the work-page HTML. `webView` is the fa page's loaded view when available;
    /// pass nil to go straight to the native URLSession path.
    func fetchWorkHTML(url: URL, webView: WKWebView?) async throws -> String {
        // 不做 /works/ 路径硬拦截：兜底场景当前页可能已是 /downloads/ 导出 HTML（旧仓
        // ReaderScreen.fetchHTMLNative 同样只下载当前页、不判路径）。是否为有效正文交给
        // 下方 plausibility / challenge-stub 守卫把关，避免导出兜底页被误判 nonWorkDetail。
        var html = ""
        if let webView {
            html = await readCurrentHTML(webView).html
        }

        if html.isEmpty {
            let native = await fetchHTMLNative(url, webView: webView)
            let ok = (200..<300).contains(native.status) && Self.plausibleHTML(native.html)
            guard ok else {
                throw Ao3FetchError.rejected(
                    status: native.status,
                    message: native.error?.localizedDescription ?? "页面不是有效作品正文"
                )
            }
            html = native.html
        }

        guard Self.plausibleHTML(html) else {
            throw Ao3FetchError.rejected(status: 0, message: "页面不是有效作品正文")
        }
        guard !Self.isChallengeStub(html: html) else {
            throw Ao3FetchError.challengeStub
        }
        return html
    }

    // MARK: - Guards

    /// 判断返回体是否像一份真实作品 HTML：含常见正文结构标签且有一定长度。
    private static func plausibleHTML(_ html: String) -> Bool {
        guard html.count > 40 else { return false }
        let lower = html.lowercased()
        let markers = ["<html", "<body", "<div", "<article", "<p>", "<h1", "<dl", "<blockquote", "<section"]
        return markers.contains { lower.contains($0) }
    }

    private static func isChallengeStub(html: String, title: String = "") -> Bool {
        let lower = html.lowercased()
        let stubMarkers = [
            "请启用 javascript", "启用 javascript", "enable javascript",
            "javascript is disabled", "刷新此页面", "refresh this page",
            "请启用浏览器", "please enable javascript",
        ]
        if stubMarkers.contains(where: { lower.contains($0) }) { return true }
        let t = title.lowercased()
        if t.contains("请启用 javascript") || t.contains("enable javascript") || t.contains("刷新此页面") { return true }
        return false
    }

    /// 判定 URL 是否为作品详情页（/works/ 下、非导出下载目录、非搜索）。
    static func isWorkDetail(_ urlString: String) -> Bool {
        guard let u = URL(string: urlString) else { return false }
        let p = u.path
        return p.contains("/works/") && !p.contains("/downloads/") && !p.contains("/search")
    }

    // MARK: - Stage 1: script-world DOM read

    private func readCurrentHTML(_ webView: WKWebView) async -> (html: String, error: Error?) {
        let scriptResult: (html: String, error: Error?) = await withCheckedContinuation { cont in
            webView.evaluateJavaScript("document.documentElement.outerHTML") { result, error in
                if let s = result as? String, !s.isEmpty {
                    cont.resume(returning: (html: s, error: nil as Error?))
                    return
                }
                webView.evaluateJavaScript("document.body ? document.body.innerHTML : ''") { r2, e2 in
                    cont.resume(returning: (html: (r2 as? String) ?? "", error: error ?? e2))
                }
            }
        }
        if !scriptResult.html.isEmpty { return scriptResult }

        // 第二通道：page world。脚本世界抛 code=4 时，page world 仍可能访问已渲染文档。
        do {
            let value = try await webView.callAsyncJavaScript(
                "(function(){ return document.documentElement.outerHTML; })()",
                arguments: [:],
                in: nil,
                contentWorld: .page
            )
            if let s = value as? String, !s.isEmpty {
                return (html: s, error: nil)
            }
            return (html: "", error: scriptResult.error)
        } catch {
            return (html: "", error: error)
        }
    }

    // MARK: - Stage 2: native URLSession fallback

    /// 浏览器 UA：裸 URLSession 默认 UA 常被镜像网关按非浏览器请求拦成 400。
    private static let browserUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// 把 WebView cookie store 的回调式 getAllCookies 包成异步取全量 cookie。
    private func allCookies(of webView: WKWebView?) async -> [HTTPCookie] {
        guard let webView else { return [] }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        return await withCheckedContinuation { cont in
            store.getAllCookies { cookies in
                cont.resume(returning: cookies)
            }
        }
    }

    private func fetchHTMLNative(_ target: URL, webView: WKWebView?) async -> (html: String, status: Int, error: Error?) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpAdditionalHeaders = [
            "User-Agent": Self.browserUA,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Referer": target.absoluteString,
        ]
        // 同步 WebView cookie（含挑战/验证态）到原生会话。
        let cookies = await allCookies(of: webView)
        if let storage = cfg.httpCookieStorage {
            for c in cookies { storage.setCookie(c) }
        }
        let session = URLSession(configuration: cfg)
        do {
            var req = URLRequest(url: target)
            req.httpShouldHandleCookies = true
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let html = String(data: data, encoding: .utf8) ?? ""
            return (html, status, nil)
        } catch {
            return ("", 0, error)
        }
    }
}

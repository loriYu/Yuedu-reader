import SwiftUI
import UIKit
import WebKit

/// 原样渲染本地 HTML 的全屏 WebView。
///
/// 不套用 App 的字号/主题/边距设置：HTML 自带的字体、配色、排版全部保留，
/// 与旧软件工具箱里的全屏本地网页打开方式一致。
struct HTMLArchiveWebView: UIViewRepresentable {
    let html: String
    var baseURL: URL? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.loadHTMLString(html, baseURL: baseURL)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.loadedHTML != html {
            context.coordinator.loadedHTML = html
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    final class Coordinator: NSObject {
        var loadedHTML: String?
    }
}

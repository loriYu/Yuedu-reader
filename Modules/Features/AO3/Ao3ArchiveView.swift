import SwiftUI
import WebKit

/// AO3 镜像书库页面（阶段3 切片 3A：骨架先行）。
///
/// 内嵌本地打包的 `Resources/FicArchive/fa.html`，注册 `faBridge` 桥接。本轮只做：
/// 页面加载、桥注册、`open / error / diag / faMeta / marksSync` 回调抛出；
/// 落库（阶段2 链路）、唤起原生阅读器、标记回写分别在阶段4 / 阶段5 接。
/// 壁纸缓存、皮肤 JSON 应用、批量删/并、备份恢复、Reeden 投递是旧独立 App 链路，本轮不搬。
struct Ao3ArchiveView: View {
    /// 阶段4 接 open 落库时再持有；3A 骨架先让 WebView 挂起来。
    @State private var webView: WKWebView?

    var body: some View {
        Ao3ArchiveWebView(webView: $webView)
            .navigationTitle("AO3")
            .navigationBarTitleDisplayMode(.inline)
            .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - WebView 容器

/// 精简 fa 页 WebView：本地加载 fa.html，把 `faBridge` 消息分发到回调闭包。
struct Ao3ArchiveWebView: UIViewRepresentable {
    @Binding var webView: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let cfg = WKWebViewConfiguration()
        // 默认持久存储，保留 IndexedDB 跨重启；与原仓行为一致。
        cfg.websiteDataStore = .default()
        cfg.userContentController.add(coordinator, name: "faBridge")
        // 注入 fa 引导层：定义原生全局钩子、打底 CSS、锁 viewport、错误上报。
        cfg.userContentController.addUserScript(
            WKUserScript(source: Ao3Bootstrap.startScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        cfg.userContentController.addUserScript(
            WKUserScript(source: Ao3Bootstrap.endScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear

        coordinator.attach(webView: wv)

        if let url = Self.faHTMLURL() {
            // 允许读到父目录下的 rose/、skins/ 子资源。
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            AppLogger.error("⟐ AO3 fa.html 资源未找到", error: nil)
        }

        DispatchQueue.main.async { self.webView = wv }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func faHTMLURL() -> URL? {
        // 同步组打包时资源被平铺到 bundle 根目录（无 FicArchive 子目录），
        // 先按子目录找，找不到再回退到根目录。
        let candidates = [
            Bundle.main.url(forResource: "fa", withExtension: "html", subdirectory: "FicArchive"),
            Bundle.main.url(forResource: "fa", withExtension: "html")
        ]
        return candidates.compactMap { $0 }.first
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        private weak var webView: WKWebView?

        func attach(webView: WKWebView) {
            self.webView = webView
        }

        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "faBridge",
                  let body = message.body as? [String: Any],
                  let action = body["action"] as? String else { return }

            switch action {
            case "open":
                // 阶段4：交 Ao3ImportService 下载入库并唤起原生阅读器。3A 骨架先记日志。
                let file = body["file"] as? String ?? ""
                AppLogger.info("⟐ AO3 点书(open) 占位", context: ["file": file])
            case "error":
                let text = body["message"] as? String ?? "未知错误"
                AppLogger.error("⟐ AO3 fa 页错误", error: NSError(domain: "Ao3Archive", code: 0, userInfo: [NSLocalizedDescriptionKey: text]))
            case "diag":
                let text = body["message"] as? String ?? "（无诊断内容）"
                AppLogger.info("⟐ AO3 fa 诊断", context: ["message": text])
            case "faMeta":
                // 阶段5：faMeta 元数据回写 sidecar。
                break
            case "marksSync":
                // 阶段5：私人标记回写 sidecar。
                break
            case "delete", "bulkDelete", "bulkMerge", "bgImage", "deliver", "theme",
                 "faBackup", "faRestore":
                // 旧独立 App 链路，本轮占位不处理。
                break
            default:
                break
            }
        }
    }
}

import SwiftUI
import WebKit
import UniformTypeIdentifiers
import UIKit

/// AO3 镜像书库页面。
///
/// 内嵌本地打包的 `Resources/FicArchive/fa.html`，注册 `faBridge` 桥接。
///
/// 阶段4：把 BookStore 中固定 AO3 分组的已入库作品映射成前端 `works` 注入页面渲染；
/// 卡片点击经 `open` 桥回传原生，唤起现有阅读器链路（`BookReaderView(bookId:)`）。
/// 阶段5：开放 fa 页元数据编辑，`faMeta` / `marksSync` 回写 BookStore sidecar；
/// AO3 分组在数据层锁定，不可改名/解散。
struct Ao3ArchiveView: View {
    @EnvironmentObject private var store: BookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// 由 fullScreenCover 弹出时置 true，左上角显示「完成」关闭按钮；
    /// push 进导航栈时保持 false，沿用系统自带返回，避免重复。
    var showCloseButton: Bool = false
    @State private var webView: WKWebView?
    /// 待唤起阅读器的书；fullScreenCover 直开原生阅读器。
    @State private var openBookId: UUID?
    /// 旧 AO3 备份文件选择器。
    @State private var showBackupPicker = false
    /// 导入结果 / 错误提示文案。
    @State private var backupMessage: String?
    @State private var showBackupAlert = false
    /// WebView 协调器：导入完成后重放一次作品注入，刷新当前 fa 页列表。
    @State private var coordinator: Ao3ArchiveWebView.Coordinator?
    /// 内置外观选择（default/frosted/receipt），持久化到本机；独立于前端个人皮肤列表。
    @AppStorage("fa.skin.v1") private var skinKey: String = "default"

    private var coverBinding: Binding<Bool> {
        Binding(get: { openBookId != nil }, set: { if !$0 { openBookId = nil } })
    }

    var body: some View {
        Ao3ArchiveWebView(webView: $webView, coordinatorRef: $coordinator, store: store, onOpenBook: { openBookId = $0 })
            .navigationTitle("AO3")
            .navigationBarTitleDisplayMode(.inline)
            .ignoresSafeArea(edges: .bottom)
            .toolbar {
                if showCloseButton {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 17, weight: .medium))
                        }
                        .accessibilityLabel("关闭")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { skinKey = "default" } label: {
                            Label("默认外观", systemImage: skinKey == "default" ? "checkmark" : "")
                        }
                        Button { skinKey = "frosted" } label: {
                            Label("磨砂玻璃", systemImage: skinKey == "frosted" ? "checkmark" : "")
                        }
                        Button { skinKey = "receipt" } label: {
                            Label("超市小票", systemImage: skinKey == "receipt" ? "checkmark" : "")
                        }
                    } label: {
                        Image(systemName: "paintbrush")
                            .font(.system(size: 18))
                    }
                    .accessibilityLabel("外观皮肤")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button("导入旧 AO3 备份") { showBackupPicker = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18))
                    }
                    .accessibilityLabel("AO3 菜单")
                }
            }
            .fileImporter(
                isPresented: $showBackupPicker,
                allowedContentTypes: [.zip, .json],
                allowsMultipleSelection: false
            ) { result in
                handleBackupImport(result: result)
            }
            .alert("导入结果", isPresented: $showBackupAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(backupMessage ?? "")
            }
            .fullScreenCover(isPresented: coverBinding, onDismiss: {
                // 阅读器退出后重放作品注入：进度位置已落库，卡片进度条/状态同步刷新。
                coordinator?.refreshWorks()
            }) {
                if let id = openBookId {
                    BookReaderView(bookId: id)
                        .environmentObject(store)
                }
            }
            .onAppear {
                coordinator?.skinKey = skinKey
                coordinator?.applySkin()
                coordinator?.resumeFrontend()
                coordinator?.refreshWorks()
            }
            .onDisappear { coordinator?.suspendFrontend() }
            // 监听书库变化：探测浏览器入库 / 删除 / 标记后回到本页自动重放注入，无需重启或退出阅读器。
            // 双保险：objectWillChange 先于记录落地，onChange(books) 在数组真正变化后再触发一次，
            // 避免只靠 objectWillChange 时上层订阅未被调度导致新书迟迟不进 FA 页。
            .onReceive(store.objectWillChange) { _ in
                coordinator?.refreshWorks()
            }
            .onChange(of: store.books) { _, _ in
                coordinator?.refreshWorks()
            }
            .onChange(of: skinKey) { _, key in
                coordinator?.skinKey = key
                coordinator?.applySkin()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: coordinator?.resumeFrontend()
                case .background, .inactive: coordinator?.suspendFrontend()
                default: break
                }
            }
    }

    /// 读取所选备份文件，解析信封并批量入库；失败回显原因，不影响已入库书籍。
    private func handleBackupImport(result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            backupMessage = error.localizedDescription
            showBackupAlert = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let envelope = Ao3BackupDecoder.decode(data: data) else {
                    backupMessage = "不是有效的旧 AO3 备份文件"
                    showBackupAlert = true
                    return
                }
                let result = Ao3BackupImportService(store: store).importEnvelope(envelope)
                coordinator?.refreshWorks()
                var message = "导入 \(result.imported) 本，已在架跳过 \(result.skipped) 本"
                if result.failed > 0 {
                    message += "，失败 \(result.failed) 本"
                    let shown = result.failures.prefix(3).joined(separator: "\n")
                    message += "\n\(shown)"
                }
                backupMessage = message
                showBackupAlert = true
            } catch {
                backupMessage = "读取失败：\(error.localizedDescription)"
                showBackupAlert = true
            }
        }
    }
}

// MARK: - WebView 容器

/// 精简 fa 页 WebView：本地加载 fa.html，把 `faBridge` 消息分发到回调闭包。
struct Ao3ArchiveWebView: UIViewRepresentable {
    @Binding var webView: WKWebView?
    @Binding var coordinatorRef: Coordinator?
    let store: BookStore
    let onOpenBook: (UUID) -> Void

    func makeUIView(context: Context) -> UIView {
        let coordinator = context.coordinator
        coordinatorRef = coordinator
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
        wv.navigationDelegate = coordinator
        wv.uiDelegate = coordinator

        coordinator.attach(webView: wv)

        // 外层容器：底置原生固定壁纸层，WebView 透明透出，壁纸不随内容截断/滚动。
        let container = UIView()
        let bgImageView = UIImageView()
        bgImageView.contentMode = .scaleAspectFill
        bgImageView.clipsToBounds = true
        bgImageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(bgImageView)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(wv)
        coordinator.container = container
        coordinator.bgImageView = bgImageView
        coordinator.applyWallpaper()

        if let url = Self.faHTMLURL() {
            // 允许读到父目录下的 rose/、skins/ 子资源。
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            AppLogger.error("⟐ AO3 fa.html 资源未找到", error: nil)
        }

        DispatchQueue.main.async { self.webView = wv }
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // 主题 / 卡片设置变更后刷新壁纸并重放软件外壳 CSS，保证 WebView 跟上当前主题。
        context.coordinator.applyWallpaper()
        context.coordinator.applySoftwareThemeCSS()
    }

    static func faHTMLURL() -> URL? {
        // 同步组打包时资源被平铺到 bundle 根目录（无 FicArchive 子目录），
        // 先按子目录找，找不到再回退到根目录。
        let candidates = [
            Bundle.main.url(forResource: "fa", withExtension: "html", subdirectory: "FicArchive"),
            Bundle.main.url(forResource: "fa", withExtension: "html")
        ]
        return candidates.compactMap { $0 }.first
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, onOpenBook: onOpenBook)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        private weak var webView: WKWebView?
        /// 原生固定壁纸层：钉在 WebView 后方，整屏铺满，不随 body 内容截断或跟随滚动。
        weak var bgImageView: UIImageView?
        /// 外层容器：兜底底色，壁纸未配置时透出主题纯色。
        weak var container: UIView?
        private let store: BookStore
        private let onOpenBook: (UUID) -> Void
        /// 原生内置外观选择（default/frosted/receipt），由外层 @AppStorage 同步。
        var skinKey: String = "default"

        init(store: BookStore, onOpenBook: @escaping (UUID) -> Void) {
            self.store = store
            self.onOpenBook = onOpenBook
        }

        func attach(webView: WKWebView) {
            self.webView = webView
        }

        /// 把全局资源库页面背景图挂到原生固定层；无图时清空，透出容器兜底底色。
        func applyWallpaper() {
            guard let wv = webView, let container else { return }
            let scheme = wv.traitCollection.userInterfaceStyle
            let preset = AppearanceThemePreset.activeAppThemes.theme(for: scheme)
            container.backgroundColor = preset?.appPageBackground ?? UIColor.systemBackground
            let settings = GlobalSettings.shared
            let slice = settings.resolvedPageBackgroundSlice(
                for: .library, colorScheme: scheme == .dark ? .dark : .light
            )
            if let name = slice?.imageFileName,
               let image = AppearancePageBackgroundImageStore.shared.image(fileName: name) {
                bgImageView?.image = image
                bgImageView?.alpha = CGFloat(slice?.imageOpacity ?? 1)
            } else {
                bgImageView?.image = nil
                bgImageView?.alpha = 1
            }
        }

        /// 导入新书后重放作品注入，刷新当前 fa 页列表。
        /// objectWillChange 先于记录落地，派到下一帧再读书库注入，避免读到旧快照被签名去重跳过。
        func refreshWorks() {
            AppLogger.info("⟐ AO3 重放作品注入，刷新进度/状态", context: ["books": store.books.count])
            DispatchQueue.main.async { [weak self] in self?.injectWorks() }
        }

        /// 切走书库 / 退后台：暂停前端定时器与 CSS 动画，压住离屏发热。
        func suspendFrontend() {
            webView?.evaluateJavaScript("globalThis.__faSuspend && globalThis.__faSuspend()")
        }

        /// 切回书库 / 回前台：恢复前端。
        func resumeFrontend() {
            webView?.evaluateJavaScript("globalThis.__faResume && globalThis.__faResume()")
        }

        // MARK: 软件主题外壳

        /// 把软件当前主题色与书架卡片参数注入 FA 页，覆盖作品卡片与搜索面板外壳；
        /// FA 内部标签 / 简介 / 排版生成不动。FA 自定义主题仍优先覆盖本默认层。
        func applySoftwareThemeCSS() {
            guard let wv = webView else { return }
            let scheme = wv.traitCollection.userInterfaceStyle
            let preset = AppearanceThemePreset.activeAppThemes.theme(for: scheme)
            let settings = GlobalSettings.shared

            let paper = preset?.appCardBackground ?? UIColor.secondarySystemGroupedBackground
            let soft = preset?.appSecondaryBackground ?? UIColor.tertiarySystemBackground
            let line = preset?.appSeparator ?? UIColor.separator
            let ink = preset?.text ?? UIColor.label
            let accent = preset?.accent ?? UIColor.tintColor
            let bg = preset?.appPageBackground ?? UIColor.systemBackground

            let fillOpacity = settings.bookshelfCardFillOpacity
            let corner = settings.bookshelfCardCornerRadius
            let padX = settings.bookshelfCardHorizontalPadding
            let padY = settings.bookshelfCardVerticalPadding
            let layer = settings.customCardBackground?.layer(for: scheme)
            let padTop = layer?.padTop ?? padY
            let padBottom = layer?.padBottom ?? padY
            let padLeft = layer?.padLeft ?? padX
            let padRight = layer?.padRight ?? padX
            let bandScale = layer?.bandScale ?? 1

            let fillAlpha = 1 - fillOpacity
            var bgImage: String?
            if let fileName = layer?.imageFileName,
               let data = AppearanceCardBackgroundImageStore.shared.fileData(fileName: fileName) {
                let ext = (fileName as NSString).pathExtension.lowercased()
                let mime = ext == "png" ? "image/png" : ext == "webp" ? "image/webp" : "image/jpeg"
                bgImage = "data:\(mime);base64,\(data.base64EncodedString())"
            }

            // 页面壁纸由原生固定层持有（applyWallpaper），body/#view 透明透出，不在 CSS 铺背景图。
            let borderWidth = layer?.borderWidth ?? 0
            let borderEnabled = layer?.borderEnabled ?? (borderWidth > 0)
            let borderColor = (layer?.borderHex).map {
                AppearanceThemePreset.hex($0, alpha: layer?.borderOpacity ?? 1)
            } ?? line

            // 卡片图适配：
            //  - stretch：整幅图拉伸铺满卡片（100% 100%）。
            //  - nineSlice：真九宫切片，border-image 切出四角/四边帽块固定不缩放、中心纸纹拉伸，
            //    切片比例来自 layer（相对图尺寸的 0–1 分数）；切片全为 0 时回退居中裁切，避免整幅压扁。
            let sliceTop = layer?.sliceTop ?? 0
            let sliceRight = layer?.sliceRight ?? 0
            let sliceBottom = layer?.sliceBottom ?? 0
            let sliceLeft = layer?.sliceLeft ?? 0
            let hasSlice = layer?.mode == .nineSlice &&
                [sliceTop, sliceRight, sliceBottom, sliceLeft].contains { $0 > 0 }
            let cardFit = layer?.mode == .nineSlice ? "cover" : "100% 100%"

            var css = ""
            css += ":root{--bg:\(bg.faCSS());--paper:\(paper.faCSS());--ink:\(ink.faCSS());--muted:\(ink.faCSS(alpha:0.62));--accent:\(accent.faCSS());--soft:\(soft.faCSS());--line:\(line.faCSS());}\n"

            css += "body,#view{background-color:transparent!important;background-image:none!important;}\n"

            css += ".work,.panel{background-color:\(paper.faCSS(alpha: fillAlpha))!important;border-radius:\(corner)px!important;padding:\(padTop)px \(padRight)px \(padBottom)px \(padLeft)px!important;"
            if let bgImage {
                if hasSlice {
                    // 九宫切片：fill 保留中心块铺满内容区；stretch 拉伸中间纸纹，四角帽块不被拉粗/压扁。
                    let slice = "\(sliceTop * 100)% \(sliceRight * 100)% \(sliceBottom * 100)% \(sliceLeft * 100)%"
                    // 帽块显示带宽跟随切片分数：top/bottom 相对卡片高、left/right 相对卡片宽，
                    // 与原生 capInsets 的边带口径一致；固定倍数会把帽块压进 12px 边带导致压扁。
                    // 帽块显示带宽 = 切片分数 × 边饰倍数；边饰越小，边框花纹越细。
                    let band = "\(sliceTop * 100 * bandScale)% \(sliceRight * 100 * bandScale)% \(sliceBottom * 100 * bandScale)% \(sliceLeft * 100 * bandScale)%"
                    css += "border-image-source:url('\(bgImage)')!important;"
                    css += "border-image-slice:\(slice) fill!important;"
                    css += "border-image-width:\(band)!important;border-image-outset:0!important;border-image-repeat:stretch!important;"
                    css += "border-style:solid!important;border-width:12px!important;"
                } else {
                    css += "background-image:url('\(bgImage)')!important;background-size:\(cardFit);background-position:center;background-repeat:no-repeat;"
                }
            }
            // 九切片图自带金边，不再叠加 fork 原生描边；stretch 模式保留独立描边开关。
            if hasSlice {
                css += "border-color:transparent!important;"
            } else if borderEnabled && borderWidth > 0 {
                css += "border:\(borderWidth)px solid \(borderColor.faCSS())!important;"
            } else {
                css += "border:0!important;"
            }
            css += "}\n"

            // 压掉 FA 皮肤四角花藤与自带卡片底图，让位软件外壳。
            css += ".work.a68-skin-target>.a69-card-background{display:none!important}\n"
            css += ".work.a68-skin-target::before,.work.a68-skin-target::after{display:none!important}\n"
            // 搜索 / 筛选输入框配色跟随软件次级面。
            css += ".search input,.filters select,.filters input{background-color:\(soft.faCSS());border-color:\(line.faCSS());color:\(ink.faCSS());}\n"

            let js = """
            (function(){
              try {
                var old = document.getElementById('fa-software-theme');
                if (old) old.remove();
                var st = document.createElement('style');
                st.id = 'fa-software-theme';
                st.textContent = \(Ao3Bootstrap.cssTemplate(css));
                (document.head || document.documentElement).appendChild(st);
              } catch (e) {
                try { window.webkit.messageHandlers.faBridge.postMessage({action:'diag',message:'software theme css: '+(e&&e.message)}); } catch(_){}
              }
            })();
            """
            wv.evaluateJavaScript(js)
        }

        // MARK: 内置外观皮肤（原生 CSS 注入，独立于前端 IndexedDB 个人皮肤列表）

        /// 读取预置皮肤 JSON 中的 globalUi CSS（纯模板，无图片/字体素材）。
        private func loadSkinCSS(_ resource: String) -> String? {
            let candidates = [
                Bundle.main.url(forResource: resource, withExtension: "json", subdirectory: "FicArchive/skins"),
                Bundle.main.url(forResource: resource, withExtension: "json")
            ]
            guard let url = candidates.compactMap({ $0 }).first,
                  let data = try? Data(contentsOf: url),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let skins = root["skins"] as? [[String: Any]],
                  let skin = skins.first,
                  let appearance = skin["appearance"] as? [String: Any],
                  let extras = appearance["skinExtras"] as? [String: Any],
                  let globalUi = extras["globalUi"] as? [String: Any],
                  let css = globalUi["source"] as? String else { return nil }
            return css
        }

        /// 按当前 skinKey 把选定皮肤 CSS 注入页面；default 移除内置皮肤样式层。
        /// FA 选择器别名 `.fa-card` 映射到真实卡片节点 `.a68-skin-target`。
        func applySkin() {
            guard let wv = webView else { return }
            let resource: String?
            switch skinKey {
            case "frosted": resource = "FicArchive-Frosted-Glass"
            case "receipt": resource = "FicArchive-Receipt-Universal"
            default: resource = nil
            }
            var css: String?
            if let resource, let raw = loadSkinCSS(resource) {
                css = raw.replacingOccurrences(of: ".fa-card", with: ".a68-skin-target") + Ao3Bootstrap.sideGlassCSS
            }
            let js: String
            if let css {
                let mapped = Ao3Bootstrap.cssTemplate(css)
                js = """
                (function(){try{
                  var s=document.getElementById('fa-native-skin');
                  if(!s){s=document.createElement('style');s.id='fa-native-skin';document.head.appendChild(s);}
                  s.textContent=\(mapped);
                }catch(e){try{window.webkit.messageHandlers.faBridge.postMessage({action:'diag',message:'applySkin: '+(e&&e.message)});}catch(_){}}}
                })();
                """
            } else {
                js = "var s=document.getElementById('fa-native-skin');if(s)s.remove();"
            }
            wv.evaluateJavaScript(js)
        }

        // MARK: WKUIDelegate

        /// 拦截 target=_blank，避免在 WKWebView 里开新窗口。
        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            return nil
        }

        /// 前端 JS `confirm()`：弹原生确认框，按用户选择回传真实结果。未接管时 WebKit 默认
        /// 拒绝，「使用皮肤 / 覆盖同名 / 删除」等确认会被否、不写入。
        func webView(_ webView: WKWebView,
                     runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            presentConfirm(title: "确认", message: message.isEmpty ? "确认执行此操作？" : message,
                           completion: completionHandler)
        }

        /// 前端 JS `alert()`：否则消息会被静默丢弃。
        func webView(_ webView: WKWebView,
                     runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            DispatchQueue.main.async {
                guard let host = self.topmostViewController() else { completionHandler(); return }
                let alert = UIAlertController(title: "提示", message: message.isEmpty ? "" : message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler() })
                host.present(alert, animated: true)
            }
        }

        private func topmostViewController() -> UIViewController? {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return nil }
            var top = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
                ?? scene.windows.first?.rootViewController
            while let presented = top?.presentedViewController { top = presented }
            return top
        }

        private func presentConfirm(title: String, message: String,
                                    completion: @escaping (Bool) -> Void) {
            DispatchQueue.main.async {
                guard let host = self.topmostViewController() else { completion(false); return }
                let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completion(false) })
                alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completion(true) })
                host.present(alert, animated: true)
            }
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyWallpaper()
            applySoftwareThemeCSS()
            applySkin()
            seedBuiltinSkins()
            // 页面重载后前端 state 已清空，重置签名保证本次注入必然重放。
            lastInjectionSignature = ""
            injectWorks()
        }

        /// 把 bundle 内置皮肤幂等种子进前端个人皮肤列表；已存在同名则不覆盖用户改动。
        /// 兼容新信封 `{schema,version,skin}` 与 Studio 信封 `{root,skins:[...]}`。
        private func seedBuiltinSkins() {
            guard let wv = webView else { return }
            let resources = [
                "FicArchive-Archive-Card",
                "FicArchive-Frosted-Glass",
                "FicArchive-Receipt-Universal"
            ]
            for name in resources {
                let candidates = [
                    Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "FicArchive/skins"),
                    Bundle.main.url(forResource: name, withExtension: "json")
                ]
                guard let url = candidates.compactMap({ $0 }).first,
                      let data = try? Data(contentsOf: url),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else {
                    AppLogger.info("⟐ 内置皮肤包未找到或解析失败", context: ["file": name])
                    continue
                }
                let skinObject: Any
                if let skins = root["skins"] as? [[String: Any]] {
                    skinObject = skins.first ?? [:]
                } else if let skin = root["skin"] {
                    skinObject = skin
                } else {
                    skinObject = root
                }
                guard let skinData = try? JSONSerialization.data(withJSONObject: skinObject, options: []),
                      let skinJSON = String(data: skinData, encoding: .utf8) else { continue }
                let js = """
            (function(){ try { var s = \(skinJSON); if (window.ficA68SeedBuiltinSkin) { window.ficA68SeedBuiltinSkin(s); } else { (window.__faPendingSeeds = window.__faPendingSeeds || []).push(s); } } catch(e){ try{ window.webkit.messageHandlers.faBridge.postMessage({action:'diag',message:'seed skin: '+(e&&e.message)}); }catch(_){} } })();
            """
                wv.evaluateJavaScript(js)
                AppLogger.info("⟐ 内置皮肤种子已注入", context: ["file": url.lastPathComponent])
            }
        }

        // 上一次注入的作品签名；签名未变（纯进度/主题刷新）时跳过重放注入，避免反复 evaluate。
        private var lastInjectionSignature: String = ""

        /// 由在架 AO3 作品的 id/标题/进度拼出稳定签名，用于判断书库是否发生需要重放注入的变化。
        private func injectionSignature() -> String {
            let works = store.books
                .filter { $0.group == Ao3ImportService.ao3GroupName }
                .filter { $0.ao3?.trashedAt == nil }
            return works
                .map { "\($0.id.uuidString):\($0.title):\(Int(progressRatio($0) * 1000))" }
                .joined(separator: "|")
        }

        // MARK: 作品注入

        /// 把 AO3 分组已入库作品映射成前端 `works` JSON，注入页面后切到「全部作品」渲染。
        /// 书库签名未变时跳过，避免监听书库变化触发的重复注入。
        private func injectWorks() {
            guard let wv = webView else {
                AppLogger.info("⟐ AO3 注入跳过：webView 未就绪")
                return
            }
            let signature = injectionSignature()
            if signature == lastInjectionSignature {
                AppLogger.info("⟐ AO3 注入跳过：签名未变", context: ["books": store.books.count])
                return
            }
            lastInjectionSignature = signature
            let json = worksJSON()
            let prog = progressJSON()
            let ao3Count = store.books.filter { $0.group == Ao3ImportService.ao3GroupName && $0.ao3?.trashedAt == nil }.count
            AppLogger.info("⟐ AO3 重放注入", context: ["ao3Books": ao3Count])
            let js = """
            (function(){
              try {
                var works = \(json);
                var prog = \(prog);
                if (typeof state !== 'undefined' && state) { state.works = works; }
                window.__faProgress = prog;
                if (typeof navigate === 'function') { navigate('all'); }
                else if (typeof render === 'function') { render(); }
                window.__faRenderProgress && window.__faRenderProgress();
                var now = (typeof state !== 'undefined' && state && state.works) ? state.works.length : -1;
                try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'diag', message: 'inject result works=' + now }); } catch(_){}
              } catch (e) {
                try { window.webkit.messageHandlers.faBridge.postMessage({ action: 'diag', message: 'inject works: ' + (e && e.message) }); } catch (_) {}
              }
            })();
            """
            wv.evaluateJavaScript(js)
        }

        /// 从 BookStore 取固定 AO3 分组的在架作品，映射为前端 work 对象数组（JSON）。
        private func worksJSON() -> String {
            let works = store.books
                .filter { $0.group == Ao3ImportService.ao3GroupName }
                .filter { $0.ao3?.trashedAt == nil }
                .map { book -> [String: Any] in
                    let m = book.ao3
                    let ratio = progressRatio(book)
                    let status = readingStatus(book, ratio: ratio)
                    let version: [String: Any] = [
                        "title": book.title,
                        "authors": splitAuthors(book.author),
                        "language": m?.language ?? "zh",
                        "relationships": m?.relationships ?? [],
                        "fandoms": m?.fandoms ?? [],
                        "characters": m?.characters ?? [],
                        "tags": m?.generalTags ?? [],
                        "warnings": m?.warnings ?? [],
                        "category": m?.category ?? [],
                        "summary": m?.summary ?? book.customIntro ?? "",
                        "chapters": m?.chapterCount ?? 0,
                        "total": m?.chapterCount ?? 0,
                        "words": m?.wordCount ?? 0,
                        "complete": m?.status == "完结",
                        "format": "TXT",
                        "kind": "original",
                        "filename": "\(book.title).txt",
                        "path": "AO3",
                        "hash": book.id.uuidString,
                        "locations": ["AO3"],
                        "rating": m?.rating ?? "",
                        "aoId": ""
                    ]
                    return [
                        "id": book.id.uuidString,
                        "versions": [version],
                        "status": status,
                        "favorite": m?.fav ?? false,
                        "loved": m?.loved ?? false,
                        "reread": m?.reread ?? false,
                        "hidden": m?.hidden ?? false,
                        "ending": m?.ending ?? "",
                        "note": m?.note ?? "",
                        "customTags": m?.customTags ?? [],
                        "ratio": ratio,
                        "trashed": false,
                        "delivered": m?.deliveredAt != nil,
                        "reedenId": m?.reedenId ?? ""
                    ]
                }
            guard let data = try? JSONSerialization.data(withJSONObject: works, options: []),
                  let str = String(data: data, encoding: .utf8) else { return "[]" }
            return str
        }

        /// 进度 0~1：优先 sidecar 对账值，否则取阅读器当前位置。
        private func progressRatio(_ book: ReadingBook) -> Double {
            let raw = book.ao3?.progressRatio ?? book.currentPosition
            return min(max(raw, 0), 1)
        }

        /// 阅读状态：sidecar 已存优先；否则按进度位置推断 finished/reading/unread。
        private func readingStatus(_ book: ReadingBook, ratio: Double) -> String {
            if let saved = book.ao3?.readingStatus, !saved.isEmpty { return saved }
            if ratio >= 0.98 { return "finished" }
            if ratio > 0.005 { return "reading" }
            return "unread"
        }

        /// 注入进度条数据 `__faProgress`：f=id, r=ratio, s=status, c=章, w=字。
        private func progressJSON() -> String {
            let prog = store.books
                .filter { $0.group == Ao3ImportService.ao3GroupName }
                .filter { $0.ao3?.trashedAt == nil }
                .map { book -> [String: Any] in
                    let ratio = progressRatio(book)
                    return [
                        "f": book.id.uuidString,
                        "r": ratio,
                        "s": readingStatus(book, ratio: ratio),
                        "c": book.ao3?.chapterCount ?? 0,
                        "w": book.ao3?.wordCount ?? 0
                    ]
                }
            guard let data = try? JSONSerialization.data(withJSONObject: prog, options: []),
                  let str = String(data: data, encoding: .utf8) else { return "[]" }
            return str
        }

        private func splitAuthors(_ raw: String) -> [String] {
            raw.split { $0 == "," || $0 == "，" || $0 == "、" }
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        // MARK: 桥接消息

        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "faBridge",
                  let body = message.body as? [String: Any],
                  let action = body["action"] as? String else { return }

            switch action {
            case "open":
                // 卡片点击：前端回传 work id（= book.id.uuidString），原生唤起阅读器。
                let idStr = body["id"] as? String ?? ""
                guard let uuid = UUID(uuidString: idStr) else {
                    AppLogger.info("⟐ AO3 点书(open) 标识无效", context: ["id": idStr])
                    return
                }
                guard store.readingBook(id: uuid) != nil else {
                    AppLogger.info("⟐ AO3 点书(open) 书不存在", context: ["id": idStr])
                    return
                }
                onOpenBook(uuid)

            case "delete":
                // 移入可恢复回收站：只打标记、正文保留；彻底删除走 BookStore.purgeTrashed。
                let idStr = body["id"] as? String ?? ""
                guard let uuid = UUID(uuidString: idStr) else {
                    AppLogger.info("⟐ AO3 删除(delete) 标识无效", context: ["id": idStr])
                    return
                }
                store.markTrashed(true, bookId: uuid)
                refreshWorks()

            case "bulkDelete":
                // 批量移入回收站（前端批量选择回传 ids）。
                let ids = (body["ids"] as? [String]) ?? []
                let uuids = ids.compactMap { UUID(uuidString: $0) }
                AppLogger.info("⟐ AO3 批量删除(bulkDelete) 数量=\(uuids.count)")
                uuids.forEach { store.markTrashed(true, bookId: $0) }
                if !uuids.isEmpty { refreshWorks() }

            case "deliver":
                deliverWork(body: body)

            case "faMeta":
                // 标题/作者人工覆盖回写。
                if let works = body["works"] as? [[String: Any]] {
                    applyFaMeta(works)
                }

            case "marksSync":
                // 私人标记 / 标签 / 简介等回写 sidecar。
                if let works = body["works"] as? [[String: Any]] {
                    applyMarks(works)
                }

            case "error":
                let text = body["message"] as? String ?? "未知错误"
                var detail = text
                if let d = body["detail"] as? [String: Any] {
                    let source = d["source"] as? String ?? ""
                    let name = d["name"] as? String ?? ""
                    let target = d["target"] as? String ?? ""
                    let file = d["filename"] as? String ?? ""
                    let line = d["line"] as? Int ?? 0
                    let col = d["col"] as? Int ?? 0
                    let stack = d["stack"] as? String ?? ""
                    var loc = ""
                    if !file.isEmpty { loc = "\(file):\(line):\(col)" }
                    var parts = [text]
                    if !source.isEmpty { parts.append(source == "rejection" ? "Promise 未捕获拒绝" : source) }
                    if !name.isEmpty { parts.append(name) }
                    if !target.isEmpty { parts.append("target:\(target)") }
                    if !loc.isEmpty { parts.append(loc) }
                    if !stack.isEmpty { parts.append(stack) }
                    detail = parts.joined(separator: " | ")
                }
                AppLogger.error("⟐ AO3 fa 页错误", error: NSError(domain: "Ao3Archive", code: 0, userInfo: [NSLocalizedDescriptionKey: detail]))
            case "diag":
                let text = body["message"] as? String ?? "（无诊断内容）"
                AppLogger.info("⟐ AO3 fa 诊断", context: ["message": text])

            case "bulkMerge", "bgImage", "theme", "faBackup", "faRestore":
                // 旧独立 App 链路，本轮占位不处理。
                break
            default:
                break
            }
        }

        // MARK: 回写

        /// 回写前端人工修改的书名/作者（保留其余 sidecar 字段）。
        private func applyFaMeta(_ works: [[String: Any]]) {
            for item in works {
                guard let idStr = item["id"] as? String, let uuid = UUID(uuidString: idStr),
                      let book = store.readingBook(id: uuid) else { continue }
                let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let authors = (item["authors"] as? [String]) ?? []
                let author = authors.map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                store.updateBook(bookId: uuid, title: title, author: author.isEmpty ? book.author : author)
            }
        }

        /// 回写前端标记/标签/简介等到 AO3 sidecar，溯源与字数章节等探测字段保留。
        private func applyMarks(_ works: [[String: Any]]) {
            for item in works {
                guard let idStr = item["id"] as? String, let uuid = UUID(uuidString: idStr),
                      let book = store.readingBook(id: uuid) else { continue }
                var meta = book.ao3 ?? Ao3Metadata()
                meta.relationships = asStringArray(item["relationships"])
                meta.fandoms = asStringArray(item["fandoms"])
                meta.characters = asStringArray(item["characters"])
                meta.generalTags = asStringArray(item["tags"])
                meta.warnings = asStringArray(item["warnings"])
                meta.category = asStringArray(item["category"])
                meta.summary = (item["summary"] as? String)?.isEmpty == false ? item["summary"] as? String : meta.summary
                meta.rating = (item["rating"] as? String)?.isEmpty == false ? item["rating"] as? String : meta.rating
                if let status = item["status"] as? String, !status.isEmpty { meta.status = status }
                meta.customTags = asStringArray(item["customTags"])
                meta.note = item["note"] as? String
                meta.fav = item["favorite"] as? Bool
                meta.loved = item["loved"] as? Bool
                meta.reread = item["reread"] as? Bool
                meta.hidden = item["hidden"] as? Bool
                meta.ending = item["ending"] as? String
                store.setAo3Metadata(meta, for: uuid)
            }
        }

        private func asStringArray(_ value: Any?) -> [String]? {
            guard let arr = value as? [String] else { return nil }
            let cleaned = arr.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return cleaned.isEmpty ? nil : cleaned
        }

        /// 投递：取正文写临时 TXT → 系统分享面板 → 标记已投递。
        /// 旧仓外链深链（reeden://）与书号回填 UI 留后续；本轮先打通分享与投递状态。
        private func deliverWork(body: [String: Any]) {
            let idStr = body["id"] as? String ?? ""
            guard let uuid = UUID(uuidString: idStr),
                  let book = store.readingBook(id: uuid) else {
                AppLogger.info("⟐ AO3 投递(deliver) 标识无效或书不存在", context: ["id": idStr])
                return
            }
            let raw = store.content(for: book)
            let text = TXTExporter.plainText(from: raw)
            guard !text.isEmpty else {
                AppLogger.error("⟐ AO3 投递(deliver) 正文为空", error: NSError(domain: "Ao3Archive", code: 2, userInfo: ["id": idStr]))
                return
            }
            let fileName = TXTExporter.safeFileName(title: book.title, author: book.author)
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            do {
                try text.write(to: tmpURL, atomically: true, encoding: .utf8)
            } catch {
                AppLogger.error("⟐ AO3 投递(deliver) 写临时文件失败", error: error)
                return
            }
            AppLogger.info("⟐ AO3 投递(deliver) 准备分享 id=\(uuid.uuidString) chars=\(text.count) file=\(fileName)")
            SystemShareSheet.present(fileURL: tmpURL)
            store.markDelivered(bookId: uuid)
        }
    }
}

private extension UIColor {
    /// 转成 CSS `rgba(...)`；Display P3 越界分量先 clamp，避免 UInt32(负) 陷阱。
    func faCSS(alpha: CGFloat = 1) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return "rgba(255,255,255,\(alpha))"
        }
        let clamp: (CGFloat) -> CGFloat = { min(max($0, 0), 1) }
        return String(format: "rgba(%.0f,%.0f,%.0f,%.2f)",
                      clamp(r) * 255, clamp(g) * 255, clamp(b) * 255, clamp(a) * alpha)
    }
}

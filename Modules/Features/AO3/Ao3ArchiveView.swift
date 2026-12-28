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
        wv.uiDelegate = coordinator.dialogDelegate
        AppLogger.info("⟐ AO3 委托挂载完成", context: [
            "uiDelegate": wv.uiDelegate.map { String(describing: type(of: $0)) } ?? "nil",
            "navigationDelegate": wv.navigationDelegate.map { String(describing: type(of: $0)) } ?? "nil"
        ])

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
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        /// 独立的非 MainActor 弹框委托：WKUIDelegate 的 JS 弹窗回调由 WebKit 从非主
        /// 隔离上下文派发，挂在 @MainActor 隔离类上会被隔离检查拦截（方法不回调），
        /// 故 confirm/alert/createWebView 拆到下面这个普通委托对象承接。
        let dialogDelegate = Ao3DialogUIDelegate()
        private weak var webView: WKWebView?
        /// 原生固定壁纸层：钉在 WebView 后方，整屏铺满，不随 body 内容截断或跟随滚动。
        weak var bgImageView: UIImageView?
        /// 外层容器：兜底底色，壁纸未配置时透出主题纯色。
        weak var container: UIView?
        private let store: BookStore
        private let onOpenBook: (UUID) -> Void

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

        /// 前端本地库读完覆盖 state.works 后兜底强制重注入：重置签名绕过去重，
        /// 把原生正本刷回，避免 IndexedDB 旧记录把刚入库的新书冲掉。
        func forceRefreshWorks() {
            lastInjectionSignature = ""
            AppLogger.info("⟐ AO3 dbReady 强制重注入", context: ["books": store.books.count])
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

        /// 壳只负责把页面壁纸透出；卡片底色、边框、角花、圆角、间距与配色全部交 FA 前端皮肤体系。
        /// 这里仅保证 body/#view 透明，让原生固定壁纸层可见，不再覆盖前端任何卡片样式或主题色。
        func applySoftwareThemeCSS() {
            guard let wv = webView else { return }
            let css = "body,#view{background-color:transparent!important;background-image:none!important;}\n"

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

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyWallpaper()
            applySoftwareThemeCSS()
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
                    // 展示简介回退链与原生書架一致：手寫 customIntro → 書源 sourceIntro → AO3 summary。
                    let displayIntro = [book.customIntro, book.sourceIntro, m?.summary]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty } ?? ""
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
                        "summary": displayIntro,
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
                        "added": book.addedDate.timeIntervalSince1970 * 1000,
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

            case "dbReady":
                // 前端本地库读完覆盖 state 后兜底强制重注入：绕过签名去重，把原生正本刷回。
                forceRefreshWorks()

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

/// 独立的非 MainActor `WKUIDelegate`：承接前端 JS `confirm()` / `alert()` / 弹窗创建。
///
/// 不能挂在 `@MainActor` 的 Coordinator 上：Swift 6 严格并发下，WebKit 从非主隔离上下文
/// 派发的弹窗委托会被隔离检查拦截，方法完全不回调（表现为皮肤「使用 / 删除」点了没反应）。
/// 本对象不访问 BookStore，纯 UI 弹框；`uiDelegate` 是弱引用，由 Coordinator 强持有。
final class Ao3DialogUIDelegate: NSObject, WKUIDelegate {

    /// `window.open` / `target="_blank"`：不在第二个 WebView 打开，拦截返回 nil。
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        return nil
    }

    /// 前端 JS `confirm()`：弹原生确认框，按用户选择回传真实结果。未接管时 WebKit 默认
    /// 拒绝，「使用皮肤 / 覆盖同名 / 删除」等确认会被否、不写入。
    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        AppLogger.info("⟐ AO3 原生 confirm 委托已回调", context: ["message": String(message.prefix(40))])
        guard let presenter = Self.presenter(for: webView) else {
            AppLogger.error("⟐ AO3 原生 confirm 取不到顶层弹窗容器，按取消返回", error: nil)
            completionHandler(false)
            return
        }
        AppLogger.info("⟐ AO3 原生 confirm 容器就绪，弹出确认框",
                       context: ["vc": String(describing: type(of: presenter))])
        let alert = UIAlertController(
            title: "确认",
            message: message.isEmpty ? "确认执行此操作？" : message,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
            AppLogger.info("⟐ AO3 原生 confirm 用户选择=取消"); completionHandler(false)
        })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            AppLogger.info("⟐ AO3 原生 confirm 用户选择=确定"); completionHandler(true)
        })
        presenter.present(alert, animated: true)
    }

    /// 前端 JS `alert()`：否则消息会被静默丢弃。
    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        guard let presenter = Self.presenter(for: webView) else {
            AppLogger.error("⟐ AO3 原生 alert 取不到顶层弹窗容器", error: nil)
            completionHandler()
            return
        }
        let alert = UIAlertController(
            title: "提示", message: message.isEmpty ? "" : message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler() })
        presenter.present(alert, animated: true)
    }

    /// 沿响应链找到承载 WebView 的最近 ViewController，再上浮到其最顶层 presented 页，
    /// 不依赖宿主具体页面结构。
    private static func presenter(for webView: WKWebView) -> UIViewController? {
        var responder: UIResponder? = webView
        while let current = responder {
            if let controller = current as? UIViewController {
                var top = controller
                while let presented = top.presentedViewController { top = presented }
                return top
            }
            responder = current.next
        }
        return nil
    }
}

import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: BookStore
    @EnvironmentObject private var subscriptionStore: SubscriptionStore
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Bindable private var gs = GlobalSettings.shared
    /// 來源配置管理, 模組 and its pages, and 聚合設定 push `ExploreNavigationRoute` values. A page
    /// opened by `navigationDestination(isPresented:)` on a stack without a path is pushed again on
    /// top of a value pushed after it (模組 reappeared over 測試倉庫), so each is a value.
    @State private var path = NavigationPath()
    /// 模組's 新增模組 (its toolbar), presented from this root: the one place a module is added.
    @StateObject private var moduleFlow = RuleModuleAddFlow()
    @State private var showDownloadManager = false
    @State private var showReplaceRules = false
    @State private var showBackupSync = false
    @State private var showCacheManagement = false
    @State private var showLanServer = false
    @State private var showTTSSettings = false
    @State private var showNetworkSettings = false
    #if DEBUG
    @State private var autoOpenDiagnostics = false
    #endif
    private let privacyPolicyURL = URL(string: "https://yuedureader.com/privacy")
    private let userAgreementURL = URL(string: "https://yuedureader.com/terms")
    private let sourceCodeURL = URL(string: "https://github.com/CHANG-JUI-LIN/Yuedu-reader/releases")

    private var appLanguageFooter: String {
        // The name iOS Settings lists the app under: the display name (閱讀), not the bundle name.
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "App"
        let template = localized("跟隨系統語言。可在「設定 → %@ → 語言」單獨設定")
        return String(format: template, appName)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }

    private var commitSHA: String? {
        let sha = Bundle.main.infoDictionary?["GitCommitSHA"] as? String
        return sha.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 完整展示串：`3.0.3 (1287) [3fb2b52]`，方括号内为构建提交短 hash，便于对回提交链。
    private var versionDisplay: String {
        var parts = ["\(appVersion) (\(buildNumber))"]
        if let commitSHA { parts.append("[\(commitSHA)]") }
        return parts.joined(separator: " ")
    }

    private var appearanceThemeName: String {
        gs.appearanceTheme(
            for: colorScheme,
            isProActive: subscriptionStore.hasAccess(.readerThemePacks)
        ).localizedName
    }

    var body: some View {
        NavigationStack(path: $path) {
                Form {
                    // Grouped by what each is for (maintainer, 2026-10-27): 一般, 資源, 閱讀, 資料, 支援.

                    // ── 一般 ──
                    // 書架顯示 (每列欄數, 預設封面) lives in 外觀主題's 介面 since 2026-09-29.
                    Section {
                        NavigationLink {
                            AppearanceThemeView()
                        } label: {
                            HStack {
                                Label(localized("外觀主題"), systemImage: "paintpalette.fill")
                                    .foregroundColor(DSColor.textPrimary)
                                    .labelStyle(IconConsistentLabelStyle())
                                Spacer(minLength: 12)
                                Text(appearanceThemeName)
                                    .font(DSFont.caption)
                                    .foregroundColor(DSColor.textSecondary)
                            }
                        }

                        DSSettingsRow(
                            icon: "globe",
                            title: localized("語言"),
                            action: {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                        )
                    } header: {
                        Text(localized("設定分組：一般"))
                            .foregroundStyle(DSColor.textSecondary)
                    } footer: {
                        Text(appLanguageFooter)
                            .dsSectionFooter()
                    }
                    .interfaceSectionSurface()

                    // ── 資源 ──
                    // Where every source is added (maintainer, 2026-10-27: 「把添加資源的入口都放在設置頁」):
                    // each kind's page, whose toolbar adds one. 資源庫 lists what is there. RSS 訂閱
                    // stays in 資源庫, a page to read rather than a setting (the maintainer's choice).
                    Section {
                        DSSettingsRow(
                            icon: "books.vertical.fill",
                            title: localized("來源配置管理"),
                            action: { path.append(ExploreNavigationRoute.sourceManager) }
                        )
                        .accessibilityIdentifier("settings_sources")

                        // 模組 (M6), here since the maintainer moved it from 資源庫's •••
                        // (2026-10-17: 「模組設定頁在設置好了」).
                        DSSettingsRow(
                            icon: "puzzlepiece.extension.fill",
                            title: localized("模組"),
                            action: { path.append(ExploreNavigationRoute.moduleManager) }
                        )
                        .accessibilityIdentifier("settings_modules")

                        NavigationLink {
                            RemoteLibrarySettingsView()
                        } label: {
                            Label(localized("遠端書庫"), systemImage: "server.rack")
                                .foregroundColor(DSColor.textPrimary)
                                .labelStyle(IconConsistentLabelStyle())
                        }
                        .accessibilityIdentifier("settings_remote_libraries")

                        // 聚合設定 (unified library 5d-3d, decision 21): here only, as Emby's
                        // aggregation settings sit in its user settings.
                        DSSettingsRow(
                            icon: "square.stack.3d.up.fill",
                            title: localized("聚合設定"),
                            action: { path.append(ExploreNavigationRoute.aggregationSettings) }
                        )
                        .accessibilityIdentifier("settings_aggregation")

                        DSSettingsRow(
                            icon: "network",
                            title: localized("網路設定"),
                            action: { showNetworkSettings = true }
                        )
                    } header: {
                        Text(localized("設定分組：資源"))
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .interfaceSectionSurface()

                    // ── 閱讀 ──
                    Section {
                        DSSettingsRow(
                            icon: "waveform",
                            title: localized("語音朗讀設定"),
                            action: { showTTSSettings = true }
                        )

                        DSSettingsRow(
                            icon: "text.magnifyingglass",
                            title: localized("替換規則"),
                            action: { showReplaceRules = true }
                        )

                        Toggle(isOn: $gs.readerStripDuplicateTitle) {
                            Label(localized("去除重複標題"), systemImage: "doc.text")
                                .foregroundColor(DSColor.textPrimary)
                                .labelStyle(IconConsistentLabelStyle())
                        }

                        NavigationLink {
                            DiagnosticsView()
                        } label: {
                            Label(localized("診斷紀錄"), systemImage: "ladybug")
                                .foregroundColor(DSColor.textPrimary)
                                .labelStyle(IconConsistentLabelStyle())
                        }
                        .accessibilityIdentifier("settings_diagnostics")

                        // FB-139: pushed, not a sheet like 替換規則 — its file importer needs a
                        // first-level presenter on iOS 17.
                        NavigationLink {
                            TXTTocRuleListView()
                        } label: {
                            Label(localized("TXT 分章規則"), systemImage: "list.number")
                                .foregroundColor(DSColor.textPrimary)
                                .labelStyle(IconConsistentLabelStyle())
                        }
                        .accessibilityIdentifier("settings_txt_toc_rules")
                    } header: {
                        Text(localized("設定分組：閱讀"))
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .interfaceSectionSurface()

                    // ── 資料 ──
                    Section {
                        DSSettingsRow(
                            icon: "arrow.triangle.2.circlepath.icloud",
                            title: localized("備份與同步"),
                            detail: localized("iCloud、WebDAV"),
                            action: { showBackupSync = true }
                        )

                        DSSettingsRow(
                            icon: "arrow.down.circle.fill",
                            title: localized("下載管理"),
                            detail: String(format: localized("%d 本"), downloadedBooksCount),
                            action: { showDownloadManager = true }
                        )

                        DSSettingsRow(
                            icon: "externaldrive.fill",
                            title: localized("快取管理"),
                            action: { showCacheManagement = true }
                        )

                        DSSettingsRow(
                            icon: "wifi",
                            title: localized("局域網服務"),
                            action: { showLanServer = true }
                        )
                    } header: {
                        Text(localized("設定分組：資料"))
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .interfaceSectionSurface()

                    // ── 支援 ──
                    Section {
                        NavigationLink {
                            AboutSupportView(
                                appVersion: versionDisplay,
                                privacyPolicyURL: privacyPolicyURL,
                                userAgreementURL: userAgreementURL,
                                sourceCodeURL: sourceCodeURL
                            )
                        } label: {
                            HStack {
                                Label(localized("關於 Yuedu Reader"), systemImage: "info.circle.fill")
                                    .foregroundColor(DSColor.textPrimary)
                                    .labelStyle(IconConsistentLabelStyle())
                                Spacer(minLength: 12)
                                Text(versionDisplay)
                                    .font(DSFont.caption)
                                    .foregroundColor(DSColor.textSecondary)
                            }
                        }
                    } header: {
                        Text(localized("設定分組：支援"))
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .interfaceSectionSurface()
                }
            .softScrollEdges()
            .themedAppSurface(for: .settings)
            .rootTabTitle(localized("設定"), onScroll: .minimizesBar)
            // Back from 外觀主題: its 淺色／深色 preview ends here.
            .onAppear { gs.endAppearanceSlotPreview() }
            // 來源配置管理, 模組 and 聚合設定 are `ExploreNavigationRoute` values, as are 模組's own
            // pages (官方模組, 匯入的模組, a repository, a module). None of them opens a source's
            // page, the one route that goes out to the browser, so this stack has no browser to open.
            .exploreRouteDestinations(openBrowser: { _ in })
            #if DEBUG
            // Screenshot/driver hooks: `-open-diagnostics` pushes 診斷紀錄 and
            // `-open-feedback-center` pushes 回饋中心 straight from launch, so their
            // appearance can be inspected without driving the tab bar. Same shape as the
            // `-browser-overlay` launch flags in `yuedu_appApp.init()`, and compiled out
            // of Release.
            .navigationDestination(isPresented: $autoOpenDiagnostics) {
                DiagnosticsView()
            }
            .onAppear {
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-open-diagnostics") {
                    autoOpenDiagnostics = true
                }
            }
            #endif
            .sheet(isPresented: $showDownloadManager) {
                DownloadManagementView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showNetworkSettings) {
                NetworkSettingsView()
            }
            .sheet(isPresented: $showReplaceRules) {
                ReplaceRuleListView()
            }
            .sheet(isPresented: $showBackupSync) {
                BackupSyncView()
            }
            .sheet(isPresented: $showCacheManagement) {
                CacheManagementView(service: CacheManagementService(coverOwner: store, retentionOwner: store))
            }
            .sheet(isPresented: $showLanServer) {
                LanServerView().environmentObject(store)
            }
            .sheet(isPresented: $showTTSSettings) {
                TTSSettingsView()
            }
            // The only file importer on this root (one per view: SwiftUI presents just one).
            .ruleModuleAddFlow(moduleFlow)
        }
        .environment(\.ruleModuleAddFlow, moduleFlow)
    }

    private var downloadedBooksCount: Int {
        store.books.filter { $0.isOnline && $0.offlineDownloadState == .available }.count
    }

}

private struct AboutSupportView: View {
    @Environment(\.openURL) private var openURL
    @Environment(OnboardingState.self) private var onboarding: OnboardingState?
    let appVersion: String
    let privacyPolicyURL: URL?
    let userAgreementURL: URL?
    let sourceCodeURL: URL?

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image("YueduLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 82, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)

                    Text(localized("閱讀"))
                        .font(DSFont.title3.weight(.semibold))
                        .foregroundStyle(DSColor.textPrimary)

                    Text(localized("聯絡方式、版本資訊與政策協議"))
                        .font(DSFont.footnote)
                        .foregroundColor(DSColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .interfaceSectionSurface()

            Section(header: Text(localized("版本資訊")).foregroundStyle(DSColor.textSecondary)) {
                HStack {
                    Label(localized("版本"), systemImage: "number")
                        .foregroundColor(DSColor.textPrimary)
                        .labelStyle(IconConsistentLabelStyle())
                    Spacer(minLength: 12)
                    Text(appVersion)
                        .font(DSFont.caption)
                        .foregroundColor(DSColor.textSecondary)
                }

                if let onboarding {
                    actionRow(
                        icon: "hand.wave",
                        title: localized("新手導覽"),
                        detail: localized("再看一次 App 介紹和基本操作"),
                        trailingIcon: "chevron.right"
                    ) {
                        withAnimation(DSAnimation.standard) { onboarding.replay() }
                    }
                    .accessibilityIdentifier("about.onboarding")
                }
            }
            .interfaceSectionSurface()

            Section(header: Text(localized("開放原始碼")).foregroundStyle(DSColor.textSecondary)) {
                actionRow(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: localized("原始碼與開源授權"),
                    detail: localized("取得本版本對應原始碼與 MPL-2.0 授權"),
                    trailingIcon: "arrow.up.right"
                ) {
                    if let url = sourceCodeURL {
                        openURL(url)
                    }
                }
            }
            .interfaceSectionSurface()

            Section {
                actionRow(
                    icon: "hand.raised.fill",
                    title: localized("隱私權政策"),
                    detail: localized("本機資料、同步與第三方來源說明"),
                    trailingIcon: "arrow.up.right"
                ) {
                    if let url = privacyPolicyURL {
                        openURL(url)
                    }
                }

                actionRow(
                    icon: "doc.text.fill",
                    title: localized("使用者協議"),
                    detail: localized("使用規則、第三方內容與責任邊界"),
                    trailingIcon: "arrow.up.right"
                ) {
                    if let url = userAgreementURL {
                        openURL(url)
                    }
                }
            } header: {
                Text(localized("政策與協議"))
                    .foregroundStyle(DSColor.textSecondary)
            } footer: {
                Text(localized("使用來源配置、第三方服務與未來付費功能前，請先閱讀相關條款。"))
                    .dsSectionFooter()
            }
            .interfaceSectionSurface()
        }
        .softScrollEdges()
        .navigationTitle(localized("關於 Yuedu Reader"))
        .toolbarTitleDisplayMode(.inline)
        .themedAppSurface(for: .settings)
    }

    private func actionRow(
        icon: String,
        title: String,
        detail: String,
        trailingIcon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                // Decorative, as the trailing one: VoiceOver reads the row's title and detail,
                // not the symbols' names.
                Image(systemName: icon)
                    .font(DSFont.fixed(size: 18, weight: .medium))
                    .frame(width: 28, height: 28)
                    .foregroundColor(DSColor.textPrimary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .foregroundColor(DSColor.textPrimary)
                    Text(detail)
                        .font(DSFont.caption)
                        .foregroundColor(DSColor.textSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 12)

                Image(systemName: trailingIcon)
                    .font(DSFont.caption)
                    .foregroundColor(DSColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(BookStore())
        .environmentObject(SubscriptionStore.shared)
}

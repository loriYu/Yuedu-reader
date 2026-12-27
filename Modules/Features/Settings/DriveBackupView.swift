import SwiftUI

/// 第二台 WebDAV（原文件网盘）设置：配置服务器、比对并上传本地缺失的 TXT 正文。
/// 本轮只上传，不做下载恢复。
struct DriveBackupView: View {

    @StateObject private var manager = DriveBackupManager.shared

    @State private var showAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    var body: some View {
        Form {
            serverSection
            actionsSection
            statusSection
        }
        .softScrollEdges()
        .navigationTitle(localized("原文件網盤"))
        .toolbarTitleDisplayMode(.inline)
        .themedAppSurface(for: .settings)
        .disabled(manager.isSyncing)
        .overlay {
            if manager.isSyncing {
                syncingOverlay
            }
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button(localized("確定"), role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }

    // MARK: - Sections

    private var serverSection: some View {
        Section(header: Text(localized("伺服器設定")).foregroundStyle(DSColor.textSecondary)) {
            HStack {
                Text(localized("網址"))
                    .foregroundColor(DSColor.textSecondary)
                TextField("https://example.com/dav", text: $manager.serverUrl)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .keyboardType(.URL)
            }
            HStack {
                Text(localized("帳號"))
                    .foregroundColor(DSColor.textSecondary)
                TextField(localized("使用者名稱"), text: $manager.username)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
            HStack {
                Text(localized("密碼"))
                    .foregroundColor(DSColor.textSecondary)
                SecureField(localized("密碼"), text: $manager.password)
            }
        }
        .interfaceSectionSurface()
    }

    private var actionsSection: some View {
        Section(header: Text(localized("操作")).foregroundStyle(DSColor.textSecondary)) {
            Button {
                Task { await testConnection() }
            } label: {
                Label(localized("測試連線"), systemImage: "network")
                    .foregroundColor(DSColor.accent)
            }

            Button {
                Task { await runBackup() }
            } label: {
                Label(localized("備份原文件（只傳缺失）"), systemImage: "folder.and.arrow.up")
                    .foregroundColor(DSColor.accent)
            }
        }
        .interfaceSectionSurface()
    }

    private var statusSection: some View {
        Section(header: Text(localized("狀態")).foregroundStyle(DSColor.textSecondary)) {
            if let date = manager.lastSyncDate {
                HStack {
                    Text(localized("上次同步"))
                        .foregroundColor(DSColor.textSecondary)
                    Spacer()
                    Text(date, style: .relative)
                        .foregroundColor(DSColor.textPrimary)
                }
            }
            if !manager.statusMessage.isEmpty {
                Text(manager.statusMessage)
                    .foregroundColor(DSColor.textSecondary)
                    .font(DSFont.footnote)
            }
            if let report = manager.report {
                Divider()
                reportRow(localized("本機 TXT 總數"), "\(report.total)")
                reportRow(localized("本次上傳"), "\(report.uploaded)")
                reportRow(localized("遠端已存在，跳過"), "\(report.skipped)")
                reportRow(localized("大小不一致，未覆蓋"), "\(report.mismatched)")
                if !report.mismatchedNames.isEmpty {
                    ForEach(report.mismatchedNames, id: \.self) { name in
                        Text(name)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
            }
        }
        .interfaceSectionSurface()
    }

    private func reportRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundColor(DSColor.textSecondary)
            Spacer()
            Text(value)
                .foregroundColor(DSColor.textPrimary)
        }
    }

    private var syncingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.4)
                Text(manager.statusMessage.isEmpty ? localized("備份中…") : manager.statusMessage)
                    .foregroundColor(.white)
                    .font(DSFont.subheadline)
            }
            .padding(24)
            .background(.ultraThinMaterial)
            .cornerRadius(16)
        }
    }

    // MARK: - Actions

    private func testConnection() async {
        guard validateSettings() else { return }
        let ok = await manager.testConnection()
        alertTitle = ok ? localized("連線成功") : localized("連線失敗")
        alertMessage = ok
            ? localized("已成功連線至 WebDAV 伺服器")
            : localized("無法連線，請確認網址、帳號及密碼")
        showAlert = true
    }

    private func runBackup() async {
        guard validateSettings() else { return }
        do {
            let report = try await manager.backupMissingTexts()
            alertTitle = localized("備份完成")
            alertMessage = String(
                format: localized("本機 %1$@ 項，上傳 %2$@，跳過 %3$@，不一致 %4$@。"),
                "\(report.total)", "\(report.uploaded)", "\(report.skipped)", "\(report.mismatched)")
            showAlert = true
        } catch {
            alertTitle = localized("操作失敗")
            alertMessage = error.localizedDescription
            showAlert = true
        }
    }

    @discardableResult
    private func validateSettings() -> Bool {
        guard !manager.serverUrl.isEmpty else {
            alertTitle = localized("設定不完整")
            alertMessage = localized("請填寫伺服器網址")
            showAlert = true
            return false
        }
        return true
    }
}

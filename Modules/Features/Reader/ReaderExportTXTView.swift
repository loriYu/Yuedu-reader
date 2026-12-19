import SwiftUI

/// Export the current online book as a plain-text `.txt`.
///
/// Two actions are split on purpose: 儲存 writes the file into the app's Documents
/// folder (visible in the Files app); 分享 runs the system share sheet on the file
/// afterwards. The exporter itself lives in the service layer; this sheet only picks
/// the scope and shows progress/result.
struct ReaderExportTXTView: View {
    let book: ReadingBook
    let onExport: (BookTXTExporter.Scope) async throws -> BookTXTExporter.Result
    let onShare: (URL) -> Void
    let onClose: () -> Void

    @State private var scope: BookTXTExporter.Scope = .wholeBook
    @State private var exporting = false
    @State private var result: BookTXTExporter.Result?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: DSSpacing.xs) {
                        Text(book.title)
                            .font(DSFont.headline)
                            .lineLimit(2)
                            .foregroundStyle(DSColor.textPrimary)
                        if !book.author.isEmpty {
                            Text(book.author)
                                .font(DSFont.caption)
                                .foregroundColor(DSColor.textSecondary)
                        }
                    }
                    .padding(.vertical, DSSpacing.xs)
                }
                .interfaceSectionSurface()

                Section(header: Text(localized("匯出範圍")).foregroundStyle(DSColor.textSecondary)) {
                    Picker(localized("範圍"), selection: $scope) {
                        ForEach(BookTXTExporter.Scope.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .interfaceSectionSurface()

                if let result {
                    Section {
                        Label(
                            String(format: localized("已匯出 %d 章"), result.chapterCount),
                            systemImage: "checkmark.circle.fill"
                        )
                        .foregroundColor(.green)
                        if result.skippedCount > 0 {
                            Text(String(format: localized("略過 %d 章（空白或未下載）"), result.skippedCount))
                                .font(DSFont.caption)
                                .foregroundColor(DSColor.textSecondary)
                        }
                    }
                    .interfaceSectionSurface()
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundColor(.red)
                    }
                    .interfaceSectionSurface()
                }

                Section {
                    Button {
                        Task { await export() }
                    } label: {
                        Label(
                            exporting ? localized("匯出中…") : localized("儲存到檔案"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .disabled(exporting)

                    Button {
                        Task {
                            await export()
                            if let result { onShare(result.fileURL) }
                        }
                    } label: {
                        Label(localized("分享…"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(exporting)
                }
                .interfaceSectionSurface()
            }
            .softScrollEdges()
            .navigationTitle(localized("匯出 TXT"))
            .toolbarTitleDisplayMode(.inline)
            .themedAppSurface(for: .settings)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onClose() } label: { Image(systemName: "xmark") }
                }
            }
        }
    }

    private func export() async {
        exporting = true
        errorMessage = nil
        result = nil
        do {
            result = try await onExport(scope)
        } catch {
            AppLogger.error("⟐ TXT export failed", error: error)
            errorMessage = localized("匯出失敗，請稍後再試")
        }
        exporting = false
    }
}

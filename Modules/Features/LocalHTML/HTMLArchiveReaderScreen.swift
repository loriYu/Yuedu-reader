import SwiftUI

/// 全屏打开一条本地 HTML 存档：左上角关闭退回列表，工具栏可把文件分享出去。
struct HTMLArchiveReaderScreen: View {
    @ObservedObject var store: HTMLArchiveStore
    let entry: HTMLArchiveEntry
    @Environment(\.dismiss) private var dismiss

    @State private var html: String?
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            Group {
                if let html {
                    HTMLArchiveWebView(html: html)
                        .ignoresSafeArea(edges: .bottom)
                } else if let loadError {
                    ContentUnavailableView {
                        UnavailableLabel(localized("打不開"), systemImage: "doc.text")
                    } description: {
                        Text(loadError).foregroundStyle(DSColor.textSecondary)
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(localized("關閉"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        share()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(localized("分享"))
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            html = try store.html(for: entry)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func share() {
        SystemShareSheet.present(fileURL: store.fileURL(for: entry))
    }
}

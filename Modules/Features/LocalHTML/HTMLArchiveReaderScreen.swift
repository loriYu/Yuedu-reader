import SwiftUI

/// 全屏打开一条本地 HTML 存档：不保留导航栏白条，关闭/分享以悬浮按钮叠在网页之上。
struct HTMLArchiveReaderScreen: View {
    @ObservedObject var store: HTMLArchiveStore
    let entry: HTMLArchiveEntry
    @Environment(\.dismiss) private var dismiss

    @State private var html: String?
    @State private var loadError: String?

    var body: some View {
        ZStack(alignment: .top) {
            DSColor.background.ignoresSafeArea()

            Group {
                if let html {
                    HTMLArchiveWebView(html: html)
                        .ignoresSafeArea(edges: .vertical)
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

            overlayBar
        }
        .statusBarHidden(true)
        .task { await load() }
    }

    private var overlayBar: some View {
        HStack {
            overlayButton(icon: "xmark", label: localized("關閉")) { dismiss() }
            Spacer()
            overlayButton(icon: "square.and.arrow.up", label: localized("分享")) { share() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func overlayButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial)
                .clipShape(Circle())
        }
        .accessibilityLabel(label)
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

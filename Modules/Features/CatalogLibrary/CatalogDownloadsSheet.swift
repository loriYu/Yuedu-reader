import SwiftUI

/// 「我的下载」列表：集中展示从小蓝网盘书库索引下载入库的副本，支持分享与删除。
/// 打开书仍走书架；这里只做来源渠道的集中管理与去重。
struct CatalogDownloadsSheet: View {
    @EnvironmentObject private var bookStore: BookStore
    @Environment(\.dismiss) private var dismiss
    let catalogStore: CatalogLibraryStore

    @State private var bookToDelete: ReadingBook?

    private var downloadedBooks: [ReadingBook] {
        bookStore.readingBooks
            .filter { $0.catalogSource != nil }
            .sorted {
                ($0.catalogSource?.downloadedAt ?? Date()) > ($1.catalogSource?.downloadedAt ?? Date())
            }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            List {
                if downloadedBooks.isEmpty {
                    ContentUnavailableView(
                        "暂无下载",
                        systemImage: "tray.and.arrow.down",
                        description: Text("从小蓝网盘书库下载入库的书会列在这里，可在这里分享或删除。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(downloadedBooks) { book in
                        CatalogDownloadRow(
                            book: book,
                            downloadedAt: book.catalogSource?.downloadedAt,
                            dateFormatter: Self.dateFormatter,
                            onShare: { share(book) },
                            onDelete: { bookToDelete = book }
                        )
                    }
                }
            }
            .navigationTitle("我的下载")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("删除这本书？", isPresented: Binding(
                get: { bookToDelete != nil },
                set: { if !$0 { bookToDelete = nil } }
            )) {
                Button("取消", role: .cancel) { bookToDelete = nil }
                Button("删除", role: .destructive) {
                    if let book = bookToDelete { delete(book) }
                }
            } message: {
                if let book = bookToDelete {
                    Text("将从本机删除《\(book.title)》及其本地文件，此操作不可恢复。")
                }
            }
        }
    }

    private func share(_ book: ReadingBook) {
        guard let url = bookStore.shareableFileURL(for: book) else { return }
        SystemShareSheet.present(fileURL: url)
    }

    private func delete(_ book: ReadingBook) {
        bookStore.delete(bookId: book.id)
        catalogStore.syncDownloaded(from: bookStore)
        bookToDelete = nil
    }
}

private struct CatalogDownloadRow: View {
    let book: ReadingBook
    let downloadedAt: Date?
    let dateFormatter: DateFormatter
    let onShare: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(book.title)
                .font(DSFont.headline)
                .foregroundStyle(DSColor.textPrimary)
                .lineLimit(2)
            Text(book.author.isEmpty ? "—" : book.author)
                .font(DSFont.footnote)
                .foregroundStyle(DSColor.textSecondary)
            if let downloadedAt {
                Text("下载于 \(dateFormatter.string(from: downloadedAt))")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
            }
            HStack(spacing: DSSpacing.md) {
                Button(action: onShare) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .font(DSFont.footnote)
                }
                Button(action: onDelete) {
                    Label("删除", systemImage: "trash")
                        .font(DSFont.footnote)
                        .foregroundStyle(.red)
                }
                Spacer()
            }
            .buttonStyle(.plain)
            .padding(.top, DSSpacing.xs)
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

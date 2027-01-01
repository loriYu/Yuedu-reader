import SwiftUI
import UniformTypeIdentifiers

/// 本地 HTML 存档列表：从文件或网址导入，点条目全屏打开；可分享、重命名、删除。
///
/// 这是一块独立于现有书架/书库的本地存档，入口挂在资料库里。
struct HTMLArchiveScreen: View {
    @StateObject private var store = HTMLArchiveStore.shared

    @State private var showFileImporter = false
    @State private var showLinkAlert = false
    @State private var linkText = ""
    @State private var opening: HTMLArchiveEntry?
    @State private var renameTarget: HTMLArchiveEntry?
    @State private var renameText = ""
    @State private var importError: String?

    private var htmlContentTypes: [UTType] {
        var types: [UTType] = [.html]
        if let htm = UTType(filenameExtension: "htm") { types.append(htm) }
        return types
    }

    var body: some View {
        List {
            Section {
                if store.items.isEmpty {
                    emptyState
                } else {
                    ForEach(store.items) { item in
                        Button {
                            open(item)
                        } label: {
                            row(item)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.delete(item)
                            } label: {
                                Label(localized("刪除"), systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                renameTarget = item
                                renameText = item.name
                            } label: {
                                Label(localized("重新命名"), systemImage: "pencil")
                            }
                            Button {
                                SystemShareSheet.present(fileURL: store.fileURL(for: item))
                            } label: {
                                Label(localized("分享"), systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) {
                                store.delete(item)
                            } label: {
                                Label(localized("刪除"), systemImage: "trash")
                            }
                        }
                    }
                }
            } footer: {
                if !store.items.isEmpty {
                    Text(footerText)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(localized("HTML 存檔"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label(localized("從文件選擇"), systemImage: "folder")
                    }
                    Button {
                        linkText = ""
                        showLinkAlert = true
                    } label: {
                        Label(localized("貼上連結"), systemImage: "link")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(localized("導入 HTML"))
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: htmlContentTypes,
            allowsMultipleSelection: false,
            onCompletion: importFiles
        )
        .alert(localized("貼上連結"), isPresented: $showLinkAlert) {
            TextField(localized("網址"), text: $linkText)
                .keyboardType(.URL)
                .autocapitalization(.none)
                .disableAutocorrection(true)
            Button(localized("取消"), role: .cancel) { }
            Button(localized("保存")) {
                Task { await saveLink() }
            }
        } message: {
            Text(localized("把網頁網址貼上，會抓回 HTML 存成本機離線副本。"))
        }
        .alert(localized("重新命名"), isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField(localized("名字"), text: $renameText)
            Button(localized("取消"), role: .cancel) { renameTarget = nil }
            Button(localized("保存")) {
                if let target = renameTarget {
                    store.rename(target, to: renameText)
                }
                renameTarget = nil
            }
        }
        .alert(localized("出錯了"), isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button(localized("好"), role: .cancel) { }
        } message: {
            Text(importError ?? "")
        }
        .fullScreenCover(item: $opening) { entry in
            HTMLArchiveReaderScreen(store: store, entry: entry)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            UnavailableLabel(localized("還沒有存檔的 HTML"), systemImage: "doc.text")
        } description: {
            Text(localized("點右上角 +，從文件挑一個 HTML，或貼上網址存成離線副本；之後在這裡點一下就能直接打開。"))
                .foregroundStyle(DSColor.textSecondary)
        }
    }

    private var footerText: String {
        let count = store.items.count
        let total = store.items.reduce(Int64(0)) { $0 + store.fileSizeBytes(for: $1) }
        return String(
            format: localized("%d 項 · 佔用 %@。左滑刪除，長按可分享或重新命名。"),
            count,
            ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        )
    }

    private func row(_ item: HTMLArchiveEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle(item))
                    .font(.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func subtitle(_ item: HTMLArchiveEntry) -> String {
        let size = ByteCountFormatter.string(
            fromByteCount: store.fileSizeBytes(for: item), countStyle: .file)
        let date = item.addedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(size) · \(date)"
    }

    // MARK: - 导入

    private func open(_ item: HTMLArchiveEntry) {
        opening = item
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            guard let url = urls.first else { return }
            let item = try store.importLocalFile(from: url)
            open(item)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func saveLink() async {
        let trimmed = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.normalizedURL(trimmed) else {
            importError = localized("連結格式不對，檢查後再試")
            return
        }
        do {
            let item = try await store.importRemoteURL(url)
            open(item)
        } catch {
            importError = error.localizedDescription
        }
    }

    private static func normalizedURL(_ string: String) -> URL? {
        guard var components = URLComponents(string: string) else { return nil }
        if components.scheme == nil {
            components.scheme = "https"
        }
        guard let url = components.url, url.host != nil else { return nil }
        return url
    }
}

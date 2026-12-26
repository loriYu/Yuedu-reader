import SwiftUI

/// 書籍編輯頁 › 管理角色：本書角色的增、批量加入、左滑刪除、編輯模式拖動排序。
///
/// 只掛當前這本書，不做跨書角色池；導入角色這一版未做。
struct CharacterManagementView: View {
    let bookId: UUID
    @EnvironmentObject private var store: BookStore

    @State private var searchText = ""
    /// Drives the reorder handles; mirrors the chrome icon settings page.
    @State private var editMode: EditMode = .inactive
    @State private var showsAddAlert = false
    @State private var addNameText = ""
    @State private var showsBulkSheet = false
    @State private var bulkText = ""

    /// 本書角色（去空白、去重，保持元數據裡的順序）。
    private var characters: [String] {
        guard let book = store.readingBook(id: bookId) else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        for raw in book.ao3?.characters ?? [] {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !seen.contains(t) else { continue }
            seen.insert(t)
            out.append(t)
        }
        return out
    }

    private var searchActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filtered: [String] {
        guard searchActive else { return characters }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return characters.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(DSColor.textSecondary)
                    TextField(localized("搜尋角色"), text: $searchText)
                        .autocorrectionDisabled()
                }
            }
            .interfaceSectionSurface()

            Section {
                if filtered.isEmpty {
                    Text(localized(characters.isEmpty ? "還沒有角色" : "沒有匹配的角色"))
                        .foregroundStyle(DSColor.textSecondary)
                } else {
                    ForEach(filtered, id: \.self) { name in
                        Text(name)
                            .font(DSFont.body)
                            .foregroundStyle(DSColor.textPrimary)
                    }
                    .onDelete(perform: delete)
                    // 搜索過濾狀態下拖動排序的索引不對應全量，這時禁用拖動。
                    .onMove(perform: searchActive ? nil : move)
                }
            } header: {
                Text(String(format: localized("角色數量"), characters.count))
                    .foregroundStyle(DSColor.textSecondary)
            }
            .interfaceSectionSurface()
        }
        .softScrollEdges()
        .scrollContentBackground(.hidden)
        .navigationTitle(localized("管理角色"))
        .toolbarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .environment(\.editMode, $editMode)
        .themedAppSurface(for: .settings)
        .alert(localized("添加角色"), isPresented: $showsAddAlert) {
            TextField(localized("角色名"), text: $addNameText)
            Button(localized("取消"), role: .cancel) {}
            Button(localized("確定")) {
                store.addCharacter(addNameText, bookId: bookId)
            }
        }
        .sheet(isPresented: $showsBulkSheet) {
            bulkAddSheet
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button {
                    addNameText = ""
                    showsAddAlert = true
                } label: {
                    Label(localized("添加角色"), systemImage: "plus")
                }
                Button {
                    bulkText = ""
                    showsBulkSheet = true
                } label: {
                    Label(localized("批量創建角色"), systemImage: "square.and.pencil")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            EditButton()
        }
    }

    private var bulkAddSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(localized("批量角色名"), text: $bulkText, axis: .vertical)
                        .lineLimit(4...10)
                        .autocorrectionDisabled()
                } footer: {
                    Text(localized("按換行、逗號或頓號分隔，逐個加入；已存在的自動跳過。"))
                        .dsSectionFooter()
                }
            }
            .navigationTitle(localized("批量創建角色"))
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("取消")) { showsBulkSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("確定")) {
                        store.addCharacters(Self.splitNames(bulkText), bookId: bookId)
                        showsBulkSheet = false
                    }
                }
            }
            .themedAppSurface(for: .settings)
        }
    }

    private func delete(at offsets: IndexSet) {
        offsets.forEach { store.removeCharacter(filtered[$0], bookId: bookId) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var list = characters
        list.move(fromOffsets: source, toOffset: destination)
        store.reorderCharacters(bookId: bookId, ordered: list)
    }

    /// 按換行、逗號、頓號、分號、斜線、空格拆成名字，去空白去空項。
    private static func splitNames(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，、；;／/ \n\t")
        return text.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 代码片段库弹层（⇧⌘L，编辑器右上角花括号按钮 / 命令面板）：
/// 内置 44 个 + 用户自建片段，分类分组、搜索、收藏/最近/我的
/// 筛选，点行看详情与正文预览，点 + 直接插入编辑器光标处。
/// 用户片段可新建/编辑/删除，任意片段可复制为我的、导出
/// .codesnippet（Xcode 可读），也可导入 Xcode 的 .codesnippet。
/// 纯触摸可达：插入、收藏、新建、导入都在按钮上，
/// 快捷键只是加速。纯逻辑在 CodeSnippets 服务层。
struct SnippetLibraryView: View {
    @ObservedObject var store: MXSnippetStore = .shared
    /// 是否有可插入的编辑器（无文件时只能浏览/管理）。
    var canInsert: Bool = true
    /// 选区存为片段时预填的正文；非 nil 时打开即进新建表单。
    @Binding var draftBody: String?
    var onInsert: (MXCodeSnippet) -> Void = { _ in }

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var filter: MXSnippetLibraryFilter = .all
    @State private var categoryFilter: MXSnippetCategory?
    @State private var showEditor = false
    @State private var editingSnippet: MXCodeSnippet?
    @State private var showImporter = false
    @State private var message: String?
    @State private var deleteCandidate: MXCodeSnippet?
    @State private var exportDocument: MXCodeSnippetDocument?
    @State private var exportFileName = "Snippet.codesnippet"
    @State private var showExporter = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var results: [MXCodeSnippet] {
        MXSnippetSearch.search(
            snippets: store.allSnippets,
            query: query,
            filter: filter,
            category: categoryFilter,
            favoriteIDs: store.favoriteIDs,
            recentIDs: store.recentIDs
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                Divider()
                content
            }
            .navigationTitle(s.t("代码片段库", "Code Snippets"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                prompt: s.t(
                    "搜索标题、触发词、正文",
                    "Search title, trigger, body"
                )
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("关闭", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            draftBody = nil
                            showEditor = true
                        } label: {
                            Label(
                                s.t("新建片段", "New Snippet"),
                                systemImage: "plus"
                            )
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label(
                                s.t(
                                    "导入 .codesnippet…",
                                    "Import .codesnippet…"
                                ),
                                systemImage: "tray.and.arrow.down"
                            )
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(
                        s.t("新建或导入片段", "New or import snippet")
                    )
                }
            }
            .onAppear {
                // 选区存为片段：打开库即进新建表单，正文已预填。
                if draftBody != nil {
                    showEditor = true
                }
            }
            .sheet(isPresented: $showEditor) {
                SnippetEditorView(
                    store: store,
                    existing: nil,
                    initialBody: draftBody ?? ""
                ) { _ in
                    filter = .mine
                }
            }
            .sheet(item: $editingSnippet) { snippet in
                SnippetEditorView(
                    store: store,
                    existing: snippet,
                    initialBody: snippet.body
                ) { _ in }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: Self.importableTypes,
                allowsMultipleSelection: true
            ) { result in
                handleImport(result)
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: UTType(
                    filenameExtension: "codesnippet"
                ) ?? .data,
                defaultFilename: exportFileName
            ) { result in
                if case .failure(let error) = result {
                    message = error.localizedDescription
                }
            }
            .alert(
                s.t("代码片段库", "Code Snippets"),
                isPresented: Binding(
                    get: { message != nil },
                    set: { if !$0 { message = nil } }
                )
            ) {
                Button(s.t("好", "OK"), role: .cancel) {
                    message = nil
                }
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog(
                deleteCandidate.map {
                    s.t(
                        "删除片段「\($0.title(chinese: true))」？",
                        "Delete snippet \"\($0.title(chinese: false))\"?"
                    )
                } ?? "",
                isPresented: Binding(
                    get: { deleteCandidate != nil },
                    set: { if !$0 { deleteCandidate = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(
                    s.t("删除", "Delete"), role: .destructive
                ) {
                    if let candidate = deleteCandidate {
                        store.delete(id: candidate.id)
                    }
                    deleteCandidate = nil
                }
                Button(s.t("取消", "Cancel"), role: .cancel) {
                    deleteCandidate = nil
                }
            } message: {
                Text(s.t(
                    "只删这一条自建片段，收藏与最近记录一并清掉。",
                    "Deletes this custom snippet and its favorite/recent records."
                ))
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 筛选栏

    private var filterBar: some View {
        VStack(spacing: 8) {
            Picker(s.t("筛选", "Filter"), selection: $filter) {
                ForEach(
                    MXSnippetLibraryFilter.allCases, id: \.self
                ) { option in
                    Text(option.title(chinese: chinese)).tag(option)
                }
            }
            .pickerStyle(.segmented)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryChip(
                        title: s.t("全部类别", "All Categories"),
                        category: nil
                    )
                    ForEach(
                        MXSnippetCategory.allCases, id: \.self
                    ) { category in
                        categoryChip(
                            title: category.title(chinese: chinese),
                            category: category
                        )
                    }
                }
            }
            if let error = store.lastPersistenceError {
                Text(s.t(
                    "片段保存失败：\(error)（内存里已更新，下次保存会整份写回）",
                    "Snippet save failed: \(error) (kept in memory; next save writes everything)"
                ))
                .font(.caption)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func categoryChip(
        title: String, category: MXSnippetCategory?
    ) -> some View {
        let isOn = categoryFilter == category
        return Button {
            categoryFilter = category
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(
                        isOn
                            ? MXTheme.accent.opacity(0.2)
                            : Color.secondary.opacity(0.12)
                    )
                )
                .foregroundStyle(
                    isOn ? MXTheme.accent : Color.secondary
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .mxAccessibilityToggleValue(isOn)
    }

    // MARK: - 列表

    @ViewBuilder
    private var content: some View {
        let found = results
        if found.isEmpty {
            MXEmptyState(
                systemImage: "curlybraces",
                title: emptyTitle,
                message: emptyMessage
            ) {
                if filter == .mine, query.isEmpty {
                    Button(s.t("新建片段", "New Snippet")) {
                        draftBody = nil
                        showEditor = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } else {
            List {
                ForEach(MXSnippetSearch.grouped(found)) { group in
                    Section {
                        ForEach(group.snippets) { snippet in
                            snippetRow(snippet)
                        }
                    } header: {
                        Label(
                            "\(group.category.title(chinese: chinese))"
                                + " (\(group.snippets.count))",
                            systemImage: group.category.systemImage
                        )
                    }
                }
                Section {
                    Text(s.t(
                        "触发词会进编辑器补全候选；作用域只作登记与导出，补全不按作用域过滤。导出 .codesnippet 后放进 Mac 的 ~/Library/Developer/Xcode/UserData/CodeSnippets/ 即可在 Xcode 里用。",
                        "Triggers join editor completion; scope is recorded and exported but completion is not scope-filtered. Exported .codesnippet files work in Xcode from ~/Library/Developer/Xcode/UserData/CodeSnippets/."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var emptyTitle: String {
        if !query.isEmpty {
            return s.t("没有匹配的片段", "No Matching Snippets")
        }
        switch filter {
        case .favorites:
            return s.t("还没有收藏", "No Favorites Yet")
        case .recent:
            return s.t("还没有使用记录", "Nothing Used Yet")
        case .mine:
            return s.t("还没有自建片段", "No Custom Snippets Yet")
        case .all, .builtIn:
            return s.t("这个类别是空的", "This Category Is Empty")
        }
    }

    private var emptyMessage: String {
        if !query.isEmpty {
            return s.t(
                "换个词试试：标题、触发词、关键词与正文都能搜。",
                "Try another term: title, trigger, keywords and body are all searchable."
            )
        }
        switch filter {
        case .favorites:
            return s.t(
                "点片段行尾的星星收藏，常用的放这里。",
                "Tap the star on a snippet row to favorite it."
            )
        case .recent:
            return s.t(
                "从库里或补全插入过的片段会出现在这里。",
                "Snippets inserted from the library or completion appear here."
            )
        case .mine:
            return s.t(
                "新建一个，或在编辑器里选中代码「存为片段」，也可以导入 Xcode 的 .codesnippet。",
                "Create one, save a selection from the editor, or import an Xcode .codesnippet."
            )
        case .all, .builtIn:
            return s.t(
                "换个类别看看。",
                "Try another category."
            )
        }
    }

    private func snippetRow(_ snippet: MXCodeSnippet) -> some View {
        HStack(spacing: 10) {
            NavigationLink {
                SnippetDetailView(
                    store: store,
                    snippetID: snippet.id,
                    canInsert: canInsert,
                    onInsert: insert,
                    onEdit: { editingSnippet = $0 },
                    onDelete: { deleteCandidate = $0 },
                    onExport: exportSnippet,
                    onMessage: { message = $0 }
                )
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(snippet.title(chinese: chinese))
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if snippet.isUserDefined {
                            Text(s.t("我的", "Mine"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(
                                        MXTheme.accent.opacity(0.15)
                                    )
                                )
                                .foregroundStyle(MXTheme.accent)
                        }
                    }
                    if !snippet.summary(chinese: chinese).isEmpty {
                        Text(snippet.summary(chinese: chinese))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        if !snippet.trigger.isEmpty {
                            Label(
                                snippet.trigger,
                                systemImage: "text.cursor"
                            )
                            .font(.caption2.monospaced())
                        }
                        Text(snippet.scope.title(chinese: chinese))
                            .font(.caption2)
                        Text(s.t(
                            "\(snippet.lineCount) 行",
                            "\(snippet.lineCount) lines"
                        ))
                        .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            Button {
                store.toggleFavorite(id: snippet.id)
            } label: {
                Image(systemName: store.isFavorite(id: snippet.id)
                    ? "star.fill" : "star")
                    .foregroundStyle(
                        store.isFavorite(id: snippet.id)
                            ? Color.orange : Color.secondary
                    )
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.isFavorite(id: snippet.id)
                ? s.t("取消收藏", "Unfavorite")
                : s.t("收藏", "Favorite"))
            if canInsert {
                Button {
                    insert(snippet)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(MXTheme.accent)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.t(
                    "插入「\(snippet.title(chinese: true))」到光标处",
                    "Insert \"\(snippet.title(chinese: false))\" at cursor"
                ))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if snippet.isUserDefined {
                Button(role: .destructive) {
                    deleteCandidate = snippet
                } label: {
                    Label(s.t("删除", "Delete"), systemImage: "trash")
                }
                Button {
                    editingSnippet = snippet
                } label: {
                    Label(s.t("编辑", "Edit"), systemImage: "pencil")
                }
                .tint(.blue)
            }
        }
        .contextMenu {
            if canInsert {
                Button {
                    insert(snippet)
                } label: {
                    Label(
                        s.t("插入到光标处", "Insert at Cursor"),
                        systemImage: "plus.circle"
                    )
                }
            }
            Button {
                UIPasteboard.general.string = snippet.body
                message = s.t("已复制片段正文。", "Snippet body copied.")
            } label: {
                Label(s.t("复制正文", "Copy Body"),
                      systemImage: "doc.on.doc")
            }
            Button {
                duplicate(snippet)
            } label: {
                Label(
                    s.t("复制为我的片段", "Duplicate as Mine"),
                    systemImage: "plus.square.on.square"
                )
            }
            Button {
                exportSnippet(snippet)
            } label: {
                Label(
                    s.t("导出 .codesnippet", "Export .codesnippet"),
                    systemImage: "square.and.arrow.up"
                )
            }
        }
    }

    // MARK: - 动作

    private func insert(_ snippet: MXCodeSnippet) {
        store.recordUse(id: snippet.id)
        onInsert(snippet)
        dismiss()
    }

    private func duplicate(_ snippet: MXCodeSnippet) {
        do {
            let copy = try store.duplicate(
                snippet, chinese: chinese
            )
            message = s.t(
                "已复制为「\(copy.titleZH)」，触发词 \(copy.trigger.isEmpty ? "（无）" : copy.trigger)。",
                "Duplicated as \"\(copy.titleEN)\" with trigger \(copy.trigger.isEmpty ? "(none)" : copy.trigger)."
            )
        } catch let error as MXSnippetValidationError {
            message = error.message(chinese: chinese)
        } catch {
            message = error.localizedDescription
        }
    }

    private func exportSnippet(_ snippet: MXCodeSnippet) {
        do {
            exportDocument = MXCodeSnippetDocument(
                data: try MXCodeSnippetFile.data(for: snippet)
            )
            exportFileName = MXCodeSnippetFile.fileName(for: snippet)
            showExporter = true
        } catch {
            message = error.localizedDescription
        }
    }

    private func handleImport(
        _ result: Result<[URL], Error>
    ) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let urls):
            var imported = 0
            var triggerCleared = 0
            var failures: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                do {
                    let data = try Data(contentsOf: url)
                    let outcome = try store.importCodeSnippet(
                        data: data
                    )
                    imported += 1
                    if outcome.triggerCleared {
                        triggerCleared += 1
                    }
                } catch let error as MXCodeSnippetFileError {
                    failures.append(
                        "\(url.lastPathComponent)："
                            + error.message(chinese: chinese)
                    )
                } catch let error as MXSnippetValidationError {
                    failures.append(
                        "\(url.lastPathComponent)："
                            + error.message(chinese: chinese)
                    )
                } catch {
                    failures.append(
                        "\(url.lastPathComponent)："
                            + error.localizedDescription
                    )
                }
            }
            var lines: [String] = []
            if imported > 0 {
                lines.append(s.t(
                    "已导入 \(imported) 个片段到「我的」。",
                    "Imported \(imported) snippet(s) into Mine."
                ))
            }
            if triggerCleared > 0 {
                lines.append(s.t(
                    "\(triggerCleared) 个触发词与现存片段冲突或不合法，已清空触发词（片段照常入库，可编辑补上）。",
                    "\(triggerCleared) trigger(s) conflicted or were invalid and were cleared (snippets still imported; edit to set a trigger)."
                ))
            }
            lines.append(contentsOf: failures)
            if imported > 0 {
                filter = .mine
            }
            message = lines.joined(separator: "\n")
        }
    }

    private static var importableTypes: [UTType] {
        var types: [UTType] = [.data]
        if let type = UTType(filenameExtension: "codesnippet") {
            types.insert(type, at: 0)
        }
        return types
    }
}

// MARK: - 片段详情

private struct SnippetDetailView: View {
    @ObservedObject var store: MXSnippetStore
    var snippetID: String
    var canInsert: Bool
    var onInsert: (MXCodeSnippet) -> Void
    var onEdit: (MXCodeSnippet) -> Void
    var onDelete: (MXCodeSnippet) -> Void
    var onExport: (MXCodeSnippet) -> Void
    var onMessage: (String) -> Void

    @EnvironmentObject private var settings: AppSettings

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    var body: some View {
        Group {
            if let snippet = store.snippet(id: snippetID) {
                detail(snippet)
            } else {
                MXEmptyState(
                    systemImage: "curlybraces",
                    title: s.t("片段已不存在", "Snippet Gone"),
                    message: s.t(
                        "它可能刚被删除，返回列表看看。",
                        "It may have just been deleted; go back to the list."
                    )
                )
            }
        }
        .navigationTitle(
            store.snippet(id: snippetID)?.title(chinese: chinese)
                ?? s.t("片段", "Snippet")
        )
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ snippet: MXCodeSnippet) -> some View {
        List {
            Section {
                if !snippet.summary(chinese: chinese).isEmpty {
                    Text(snippet.summary(chinese: chinese))
                        .font(.subheadline)
                }
                LabeledContent(
                    s.t("分类", "Category"),
                    value: snippet.category.title(chinese: chinese)
                )
                LabeledContent(
                    s.t("作用域", "Scope"),
                    value: snippet.scope.title(chinese: chinese)
                )
                LabeledContent(
                    s.t("补全触发词", "Completion Trigger"),
                    value: snippet.trigger.isEmpty
                        ? s.t("（无，只在库里插入）", "(none, library only)")
                        : snippet.trigger
                )
                LabeledContent(
                    s.t("来源", "Source"),
                    value: snippet.isUserDefined
                        ? s.t("我的片段", "My snippet")
                        : s.t("内置片段", "Built-in")
                )
                if !snippet.placeholderNames.isEmpty {
                    LabeledContent(
                        s.t("占位符", "Placeholders"),
                        value: snippet.placeholderNames
                            .joined(separator: ", ")
                    )
                }
            }
            Section(s.t("正文", "Body")) {
                Text(snippet.body)
                    .font(MXTheme.codeFont(size: 13))
                    .textSelection(.enabled)
            }
            Section {
                if canInsert {
                    Button {
                        onInsert(snippet)
                    } label: {
                        Label(
                            s.t("插入到光标处", "Insert at Cursor"),
                            systemImage: "plus.circle.fill"
                        )
                    }
                }
                Button {
                    store.toggleFavorite(id: snippet.id)
                } label: {
                    Label(
                        store.isFavorite(id: snippet.id)
                            ? s.t("取消收藏", "Unfavorite")
                            : s.t("收藏", "Favorite"),
                        systemImage: store.isFavorite(id: snippet.id)
                            ? "star.fill" : "star"
                    )
                }
                Button {
                    UIPasteboard.general.string = snippet.body
                    onMessage(s.t(
                        "已复制片段正文。", "Snippet body copied."
                    ))
                } label: {
                    Label(s.t("复制正文", "Copy Body"),
                          systemImage: "doc.on.doc")
                }
                if snippet.isUserDefined {
                    Button {
                        onEdit(snippet)
                    } label: {
                        Label(s.t("编辑", "Edit"),
                              systemImage: "pencil")
                    }
                }
                Button {
                    duplicate(snippet)
                } label: {
                    Label(
                        s.t("复制为我的片段", "Duplicate as Mine"),
                        systemImage: "plus.square.on.square"
                    )
                }
                Button {
                    onExport(snippet)
                } label: {
                    Label(
                        s.t(
                            "导出 .codesnippet",
                            "Export .codesnippet"
                        ),
                        systemImage: "square.and.arrow.up"
                    )
                }
                if snippet.isUserDefined {
                    Button(role: .destructive) {
                        onDelete(snippet)
                    } label: {
                        Label(s.t("删除", "Delete"),
                              systemImage: "trash")
                    }
                }
            } footer: {
                if !snippet.isUserDefined {
                    Text(s.t(
                        "内置片段不能直接改：复制为我的片段后随便改，原版保持不变。",
                        "Built-in snippets can't be edited directly; duplicate one as yours to change it."
                    ))
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func duplicate(_ snippet: MXCodeSnippet) {
        do {
            let copy = try store.duplicate(
                snippet, chinese: chinese
            )
            onMessage(s.t(
                "已复制为「\(copy.titleZH)」，触发词 \(copy.trigger.isEmpty ? "（无）" : copy.trigger)。",
                "Duplicated as \"\(copy.titleEN)\" with trigger \(copy.trigger.isEmpty ? "(none)" : copy.trigger)."
            ))
        } catch let error as MXSnippetValidationError {
            onMessage(error.message(chinese: chinese))
        } catch {
            onMessage(error.localizedDescription)
        }
    }
}

// MARK: - 新建 / 编辑表单

private struct SnippetEditorView: View {
    @ObservedObject var store: MXSnippetStore
    var existing: MXCodeSnippet?
    var initialBody: String
    var onSaved: (MXCodeSnippet) -> Void

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var summary = ""
    @State private var trigger = ""
    @State private var category: MXSnippetCategory = .custom
    @State private var scope: MXSnippetScope = .all
    @State private var bodyText = ""
    @State private var errorMessage: String?
    @State private var didLoad = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    var body: some View {
        NavigationStack {
            Form {
                Section(s.t("基本", "Basics")) {
                    TextField(
                        s.t("标题", "Title"), text: $title
                    )
                    TextField(
                        s.t("说明（可选）", "Summary (optional)"),
                        text: $summary
                    )
                    TextField(
                        s.t(
                            "补全触发词（可选，如 myfunc）",
                            "Completion trigger (optional, e.g. myfunc)"
                        ),
                        text: $trigger
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.body.monospaced())
                    Picker(
                        s.t("分类", "Category"),
                        selection: $category
                    ) {
                        ForEach(
                            MXSnippetCategory.allCases, id: \.self
                        ) { option in
                            Text(option.title(chinese: chinese))
                                .tag(option)
                        }
                    }
                    Picker(
                        s.t("作用域", "Scope"),
                        selection: $scope
                    ) {
                        ForEach(
                            MXSnippetScope.allCases, id: \.self
                        ) { option in
                            Text(option.title(chinese: chinese))
                                .tag(option)
                        }
                    }
                }
                Section {
                    TextEditor(text: $bodyText)
                        .font(MXTheme.codeFont(size: 13))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: 180)
                    Button {
                        if !bodyText.isEmpty,
                           !bodyText.hasSuffix("\n"),
                           !bodyText.hasSuffix(" ") {
                            bodyText += " "
                        }
                        bodyText += "<#name#>"
                    } label: {
                        Label(
                            s.t(
                                "在末尾加占位符 <#name#>",
                                "Append placeholder <#name#>"
                            ),
                            systemImage: "text.cursor"
                        )
                    }
                } header: {
                    Text(s.t("正文", "Body"))
                } footer: {
                    Text(s.t(
                        "正文按零缩进书写，插入时后续行自动按光标行缩进平移。占位符写 <#name#>，插入后选中第一个，Tab 或「下一个占位符」逐个跳。",
                        "Write the body at zero indent; later lines shift to the cursor line's indent on insert. Use <#name#> placeholders — the first is selected on insert, Tab jumps to the next."
                    ))
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(existing == nil
                ? s.t("新建片段", "New Snippet")
                : s.t("编辑片段", "Edit Snippet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("保存", "Save")) { save() }
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                if let existing {
                    title = existing.titleZH
                    summary = existing.summaryZH
                    trigger = existing.trigger
                    category = existing.category
                    scope = existing.scope
                    bodyText = existing.body
                } else {
                    bodyText = initialBody
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        do {
            let saved: MXCodeSnippet
            if var existing {
                existing.titleZH = title
                existing.summaryZH = summary
                existing.trigger = trigger
                existing.category = category
                existing.scope = scope
                existing.body = bodyText
                guard try store.update(existing) else {
                    errorMessage = s.t(
                        "片段已不存在，无法保存。",
                        "This snippet no longer exists."
                    )
                    return
                }
                saved = existing
            } else {
                saved = try store.add(
                    title: title,
                    summary: summary,
                    category: category,
                    scope: scope,
                    trigger: trigger,
                    body: bodyText
                )
            }
            onSaved(saved)
            dismiss()
        } catch let error as MXSnippetValidationError {
            errorMessage = error.message(chinese: chinese)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 导出文档

/// fileExporter 用的 .codesnippet 文档包装。
struct MXCodeSnippetDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [UTType(filenameExtension: "codesnippet") ?? .data]
    }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(
        configuration: WriteConfiguration
    ) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 文件模板库弹层（文件树 + 菜单「新建文件（模板）」/
/// ⌘N / 命令面板「新建文件（模板）」）：内置 16 个 +
/// 用户自建模板，分类分组、搜索、收藏/最近/我的筛选，
/// 点行看详情与正文，点 + 填文件名（可带文件夹）与
/// 自定义变量后按模板生成文件并打开。用户模板可
/// 新建/编辑/删除，任意模板可复制为我的、导出
/// .mxfiletemplate，也可导入；项目文件长按「存为
/// 文件模板」打开本页即进新建表单（initialDraft）。
/// 纯触摸可达，快捷键只是加速。纯逻辑在 FileTemplates。
struct FileTemplateLibraryView: View {
    @ObservedObject var store: MXFileTemplateStore = .shared
    /// 当前项目名（渲染 ___PROJECTNAME___）；无项目传空串。
    var projectName: String = ""
    /// 是否能按模板生成文件（无项目时只能浏览/管理）。
    var canCreate: Bool = true
    /// 当前项目已有文件路径（生成表单查重名/避重名用）。
    var existingPaths: Set<String> = []
    /// 「存为文件模板」预填草稿；非 nil 时打开即进新建表单。
    var initialDraft: MXFileTemplateDraft? = nil
    /// 按模板生成文件：返回 true 才关弹层（失败如重名
    /// 由宿主报错、弹层保留让用户改名）。
    var onCreate: (String, String, MXFileTemplate) -> Bool = {
        _, _, _ in false
    }

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var filter: MXFileTemplateLibraryFilter = .all
    @State private var categoryFilter: MXFileTemplateCategory?
    @State private var showEditor = false
    @State private var editingTemplate: MXFileTemplate?
    @State private var creatingTemplate: MXFileTemplate?
    @State private var showImporter = false
    @State private var message: String?
    @State private var deleteCandidate: MXFileTemplate?
    @State private var exportDocument: MXFileTemplateDocument?
    @State private var exportFileName = "Template.mxfiletemplate"
    @State private var showExporter = false
    @State private var didOpenInitialDraft = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var results: [MXFileTemplate] {
        MXFileTemplateSearch.search(
            templates: store.allTemplates,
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
            .navigationTitle(s.t("文件模板", "File Templates"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                prompt: s.t(
                    "搜索标题、扩展名、正文",
                    "Search title, extension, body"
                )
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("关闭", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            showEditor = true
                        } label: {
                            Label(
                                s.t("新建模板", "New Template"),
                                systemImage: "plus"
                            )
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label(
                                s.t(
                                    "导入 .mxfiletemplate…",
                                    "Import .mxfiletemplate…"
                                ),
                                systemImage: "tray.and.arrow.down"
                            )
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(
                        s.t("新建或导入模板", "New or import template")
                    )
                }
            }
            .onAppear {
                // 存为模板：打开库即进新建表单，草稿已预填。
                if initialDraft != nil, !didOpenInitialDraft {
                    didOpenInitialDraft = true
                    showEditor = true
                }
            }
            .sheet(isPresented: $showEditor) {
                FileTemplateEditorView(
                    store: store,
                    existing: nil,
                    draft: initialDraft ?? MXFileTemplateDraft()
                ) { _ in
                    filter = .mine
                }
            }
            .sheet(item: $editingTemplate) { template in
                FileTemplateEditorView(
                    store: store,
                    existing: template,
                    draft: MXFileTemplateDraft(
                        title: template.titleZH,
                        summary: template.summaryZH,
                        category: template.category,
                        fileExtension: template.fileExtension,
                        defaultBaseName: template.defaultBaseName,
                        body: template.body
                    )
                ) { _ in }
            }
            .sheet(item: $creatingTemplate) { template in
                FileTemplateCreateView(
                    template: template,
                    projectName: projectName,
                    existingPaths: existingPaths
                ) { path, content in
                    if onCreate(path, content, template) {
                        store.recordUse(id: template.id)
                        creatingTemplate = nil
                        dismiss()
                        return true
                    }
                    return false
                }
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
                    filenameExtension: "mxfiletemplate"
                ) ?? .data,
                defaultFilename: exportFileName
            ) { result in
                if case .failure(let error) = result {
                    message = error.localizedDescription
                }
            }
            .alert(
                s.t("文件模板", "File Templates"),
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
                        "删除模板「\($0.title(chinese: true))」？",
                        "Delete template \"\($0.title(chinese: false))\"?"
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
                    "只删这一条自建模板，收藏与最近记录一并清掉；已生成的文件不受影响。",
                    "Deletes this custom template and its favorite/recent records; files already created are untouched."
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
                    MXFileTemplateLibraryFilter.allCases, id: \.self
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
                        MXFileTemplateCategory.allCases, id: \.self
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
                    "模板保存失败：\(error)（内存里已更新，下次保存会整份写回）",
                    "Template save failed: \(error) (kept in memory; next save writes everything)"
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
        title: String, category: MXFileTemplateCategory?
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
                systemImage: "doc.badge.gearshape",
                title: emptyTitle,
                message: emptyMessage
            ) {
                if filter == .mine, query.isEmpty {
                    Button(s.t("新建模板", "New Template")) {
                        showEditor = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } else {
            List {
                ForEach(MXFileTemplateSearch.grouped(found)) { group in
                    Section {
                        ForEach(group.templates) { template in
                            templateRow(template)
                        }
                    } header: {
                        Label(
                            "\(group.category.title(chinese: chinese))"
                                + " (\(group.templates.count))",
                            systemImage: group.category.systemImage
                        )
                    }
                }
                Section {
                    Text(s.t(
                        "变量沿用 Xcode 写法：___FILEBASENAME___、___PROJECTNAME___、___DATE___ 等生成时自动替换，___VARIABLE_名字___ 生成时填。导出的是 .mxfiletemplate（JSON），不是 Xcode 的 .xctemplate 文件夹包；正文粘到 Mac 的 .xctemplate 里可直接用。",
                        "Variables use Xcode syntax: ___FILEBASENAME___, ___PROJECTNAME___, ___DATE___ and friends fill in on create; ___VARIABLE_name___ prompts for a value. Export is .mxfiletemplate (JSON), not an Xcode .xctemplate bundle — but the body pastes straight into one on a Mac."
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
            return s.t("没有匹配的模板", "No Matching Templates")
        }
        switch filter {
        case .favorites:
            return s.t("还没有收藏", "No Favorites Yet")
        case .recent:
            return s.t("还没有使用记录", "Nothing Used Yet")
        case .mine:
            return s.t("还没有自建模板", "No Custom Templates Yet")
        case .all, .builtIn:
            return s.t("这个类别是空的", "This Category Is Empty")
        }
    }

    private var emptyMessage: String {
        if !query.isEmpty {
            return s.t(
                "换个词试试：标题、扩展名、关键词与正文都能搜。",
                "Try another term: title, extension, keywords and body are all searchable."
            )
        }
        switch filter {
        case .favorites:
            return s.t(
                "点模板行尾的星星收藏，常用的放这里。",
                "Tap the star on a template row to favorite it."
            )
        case .recent:
            return s.t(
                "按模板生成过文件后会出现在这里。",
                "Templates you've created files from appear here."
            )
        case .mine:
            return s.t(
                "新建一个，或长按项目文件「存为文件模板」，也可以导入 .mxfiletemplate。",
                "Create one, long-press a project file to save it as a template, or import a .mxfiletemplate."
            )
        case .all, .builtIn:
            return s.t("换个类别看看。", "Try another category.")
        }
    }

    private func templateRow(
        _ template: MXFileTemplate
    ) -> some View {
        HStack(spacing: 10) {
            NavigationLink {
                FileTemplateDetailView(
                    store: store,
                    templateID: template.id,
                    canCreate: canCreate,
                    onCreate: { creatingTemplate = $0 },
                    onEdit: { editingTemplate = $0 },
                    onDelete: { deleteCandidate = $0 },
                    onExport: exportTemplate,
                    onMessage: { message = $0 }
                )
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(template.title(chinese: chinese))
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if template.isUserDefined {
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
                    if !template.summary(chinese: chinese).isEmpty {
                        Text(template.summary(chinese: chinese))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        Label(
                            ".\(template.fileExtension)",
                            systemImage: "doc"
                        )
                        .font(.caption2.monospaced())
                        Text(template.defaultBaseName)
                            .font(.caption2.monospaced())
                        Text(s.t(
                            "\(template.lineCount) 行",
                            "\(template.lineCount) lines"
                        ))
                        .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            Button {
                store.toggleFavorite(id: template.id)
            } label: {
                Image(systemName: store.isFavorite(id: template.id)
                    ? "star.fill" : "star")
                    .foregroundStyle(
                        store.isFavorite(id: template.id)
                            ? Color.orange : Color.secondary
                    )
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.isFavorite(id: template.id)
                ? s.t("取消收藏", "Unfavorite")
                : s.t("收藏", "Favorite"))
            if canCreate {
                Button {
                    creatingTemplate = template
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(MXTheme.accent)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.t(
                    "用「\(template.title(chinese: true))」新建文件",
                    "New file from \"\(template.title(chinese: false))\""
                ))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if template.isUserDefined {
                Button(role: .destructive) {
                    deleteCandidate = template
                } label: {
                    Label(s.t("删除", "Delete"), systemImage: "trash")
                }
                Button {
                    editingTemplate = template
                } label: {
                    Label(s.t("编辑", "Edit"), systemImage: "pencil")
                }
                .tint(.blue)
            }
        }
        .contextMenu {
            if canCreate {
                Button {
                    creatingTemplate = template
                } label: {
                    Label(
                        s.t("用此模板新建文件", "New File from Template"),
                        systemImage: "doc.badge.plus"
                    )
                }
            }
            Button {
                UIPasteboard.general.string = template.body
                message = s.t("已复制模板正文。", "Template body copied.")
            } label: {
                Label(s.t("复制正文", "Copy Body"),
                      systemImage: "doc.on.doc")
            }
            Button {
                duplicate(template)
            } label: {
                Label(
                    s.t("复制为我的模板", "Duplicate as Mine"),
                    systemImage: "plus.square.on.square"
                )
            }
            Button {
                exportTemplate(template)
            } label: {
                Label(
                    s.t("导出 .mxfiletemplate", "Export .mxfiletemplate"),
                    systemImage: "square.and.arrow.up"
                )
            }
        }
    }

    // MARK: - 动作

    private func duplicate(_ template: MXFileTemplate) {
        do {
            let copy = try store.duplicate(
                template, chinese: chinese
            )
            message = s.t(
                "已复制为「\(copy.titleZH)」，可在「我的」里编辑。",
                "Duplicated as \"\(copy.titleEN)\"; edit it under Mine."
            )
        } catch let error as MXFileTemplateValidationError {
            message = error.message(chinese: chinese)
        } catch {
            message = error.localizedDescription
        }
    }

    private func exportTemplate(_ template: MXFileTemplate) {
        do {
            exportDocument = MXFileTemplateDocument(
                data: try MXFileTemplateFile.data(for: template)
            )
            exportFileName = MXFileTemplateFile.fileName(
                for: template
            )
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
                    _ = try store.importTemplate(data: data)
                    imported += 1
                } catch let error as MXFileTemplateFileError {
                    failures.append(
                        "\(url.lastPathComponent)："
                            + error.message(chinese: chinese)
                    )
                } catch let error as MXFileTemplateValidationError {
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
                    "已导入 \(imported) 个模板到「我的」。",
                    "Imported \(imported) template(s) into Mine."
                ))
                filter = .mine
            }
            lines.append(contentsOf: failures)
            message = lines.joined(separator: "\n")
        }
    }

    private static var importableTypes: [UTType] {
        var types: [UTType] = [.data]
        if let type = UTType(filenameExtension: "mxfiletemplate") {
            types.insert(type, at: 0)
        }
        return types
    }
}

// MARK: - 模板详情

private struct FileTemplateDetailView: View {
    @ObservedObject var store: MXFileTemplateStore
    var templateID: String
    var canCreate: Bool
    var onCreate: (MXFileTemplate) -> Void
    var onEdit: (MXFileTemplate) -> Void
    var onDelete: (MXFileTemplate) -> Void
    var onExport: (MXFileTemplate) -> Void
    var onMessage: (String) -> Void

    @EnvironmentObject private var settings: AppSettings

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    var body: some View {
        Group {
            if let template = store.template(id: templateID) {
                detail(template)
            } else {
                MXEmptyState(
                    systemImage: "doc.badge.gearshape",
                    title: s.t("模板已不存在", "Template Gone"),
                    message: s.t(
                        "它可能刚被删除，返回列表看看。",
                        "It may have just been deleted; go back to the list."
                    )
                )
            }
        }
        .navigationTitle(
            store.template(id: templateID)?.title(chinese: chinese)
                ?? s.t("文件模板", "File Template")
        )
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ template: MXFileTemplate) -> some View {
        List {
            Section {
                if !template.summary(chinese: chinese).isEmpty {
                    Text(template.summary(chinese: chinese))
                        .font(.subheadline)
                }
                LabeledContent(
                    s.t("分类", "Category"),
                    value: template.category.title(chinese: chinese)
                )
                LabeledContent(
                    s.t("文件扩展名", "File Extension"),
                    value: ".\(template.fileExtension)"
                )
                LabeledContent(
                    s.t("默认文件名", "Default File Name"),
                    value: template.defaultBaseName
                )
                LabeledContent(
                    s.t("来源", "Source"),
                    value: template.isUserDefined
                        ? s.t("我的模板", "My template")
                        : s.t("内置模板", "Built-in")
                )
                if !template.variableNames.isEmpty {
                    LabeledContent(
                        s.t("用到的变量", "Variables Used"),
                        value: template.variableNames
                            .map { "___\($0)___" }
                            .joined(separator: ", ")
                    )
                }
            }
            Section(s.t("正文", "Body")) {
                if template.body.isEmpty {
                    Text(s.t(
                        "（空白文件，正文为空）",
                        "(blank file — empty body)"
                    ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else {
                    Text(template.body)
                        .font(MXTheme.codeFont(size: 13))
                        .textSelection(.enabled)
                }
            }
            Section {
                if canCreate {
                    Button {
                        onCreate(template)
                    } label: {
                        Label(
                            s.t(
                                "用此模板新建文件",
                                "New File from Template"
                            ),
                            systemImage: "doc.badge.plus"
                        )
                    }
                }
                Button {
                    store.toggleFavorite(id: template.id)
                } label: {
                    Label(
                        store.isFavorite(id: template.id)
                            ? s.t("取消收藏", "Unfavorite")
                            : s.t("收藏", "Favorite"),
                        systemImage: store.isFavorite(id: template.id)
                            ? "star.fill" : "star"
                    )
                }
                Button {
                    UIPasteboard.general.string = template.body
                    onMessage(s.t(
                        "已复制模板正文。", "Template body copied."
                    ))
                } label: {
                    Label(s.t("复制正文", "Copy Body"),
                          systemImage: "doc.on.doc")
                }
                if template.isUserDefined {
                    Button {
                        onEdit(template)
                    } label: {
                        Label(s.t("编辑", "Edit"),
                              systemImage: "pencil")
                    }
                }
                Button {
                    duplicate(template)
                } label: {
                    Label(
                        s.t("复制为我的模板", "Duplicate as Mine"),
                        systemImage: "plus.square.on.square"
                    )
                }
                Button {
                    onExport(template)
                } label: {
                    Label(
                        s.t(
                            "导出 .mxfiletemplate",
                            "Export .mxfiletemplate"
                        ),
                        systemImage: "square.and.arrow.up"
                    )
                }
                if template.isUserDefined {
                    Button(role: .destructive) {
                        onDelete(template)
                    } label: {
                        Label(s.t("删除", "Delete"),
                              systemImage: "trash")
                    }
                }
            } footer: {
                if !template.isUserDefined {
                    Text(s.t(
                        "内置模板不能直接改：复制为我的模板后随便改，原版保持不变。",
                        "Built-in templates can't be edited directly; duplicate one as yours to change it."
                    ))
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func duplicate(_ template: MXFileTemplate) {
        do {
            let copy = try store.duplicate(
                template, chinese: chinese
            )
            onMessage(s.t(
                "已复制为「\(copy.titleZH)」，可在「我的」里编辑。",
                "Duplicated as \"\(copy.titleEN)\"; edit it under Mine."
            ))
        } catch let error as MXFileTemplateValidationError {
            onMessage(error.message(chinese: chinese))
        } catch {
            onMessage(error.localizedDescription)
        }
    }
}

// MARK: - 按模板生成文件表单

private struct FileTemplateCreateView: View {
    var template: MXFileTemplate
    var projectName: String
    var existingPaths: Set<String>
    /// 返回 true 表示已生成（宿主关弹层），false 留在
    /// 表单里改名（重名等错误由宿主报错）。
    var onCreate: (String, String) -> Bool

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var path = ""
    @State private var customValues: [String: String] = [:]
    @State private var didLoad = false
    /// 作者/组织记住上次填写（渲染文件头用）。
    @AppStorage("fileTemplateAuthor") private var author = ""
    @AppStorage("fileTemplateOrganization")
    private var organization = ""

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var completedPath: String {
        MXFileTemplateNaming.completedPath(
            path, fileExtension: template.fileExtension
        )
    }

    private var pathExists: Bool {
        !completedPath.isEmpty
            && existingPaths.contains(completedPath)
    }

    private var rendered: MXFileTemplateRenderResult {
        let base = MXFileTemplateNaming.fileBaseName(
            fromPath: completedPath.isEmpty
                ? template.defaultBaseName : completedPath
        )
        return MXFileTemplateRenderer.render(
            body: template.body,
            context: MXFileTemplateContext(
                fileBaseName: base,
                projectName: projectName,
                author: author.trimmingCharacters(
                    in: .whitespaces
                ).isEmpty ? "MiniXcode" : author,
                organization: organization,
                customValues: customValues
            ),
            fileExtension: template.fileExtension
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        s.t(
                            "路径，如 Views/HomeView.swift",
                            "Path, e.g. Views/HomeView.swift"
                        ),
                        text: $path
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.body.monospaced())
                    if pathExists {
                        Label(
                            s.t(
                                "「\(completedPath)」已存在，换个名字。",
                                "\"\(completedPath)\" already exists; pick another name."
                            ),
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                } header: {
                    Text(s.t("文件名", "File Name"))
                } footer: {
                    Text(s.t(
                        "路径含文件夹时自动建文件夹；没写扩展名时自动补 .\(template.fileExtension)。类型名按文件名生成（___FILEBASENAMEASIDENTIFIER___）。",
                        "Folders in the path are created automatically; .\(template.fileExtension) is appended when no extension is typed. Type names derive from the file name (___FILEBASENAMEASIDENTIFIER___)."
                    ))
                }
                if !template.customVariableNames.isEmpty {
                    Section(s.t("模板变量", "Template Variables")) {
                        ForEach(
                            template.customVariableNames, id: \.self
                        ) { name in
                            HStack {
                                Text(name)
                                    .font(.body.monospaced())
                                    .foregroundStyle(.secondary)
                                TextField(
                                    name,
                                    text: Binding(
                                        get: {
                                            customValues[name] ?? ""
                                        },
                                        set: {
                                            customValues[name] = $0
                                        }
                                    )
                                )
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
                Section {
                    TextField(
                        s.t("作者（文件头）", "Author (file header)"),
                        text: $author
                    )
                    TextField(
                        s.t(
                            "组织（可选，版权行）",
                            "Organization (optional, copyright)"
                        ),
                        text: $organization
                    )
                } header: {
                    Text(s.t("文件头", "File Header"))
                } footer: {
                    Text(s.t(
                        "作者/组织只用于替换 ___FULLUSERNAME___ / ___ORGANIZATIONNAME___ 并记住上次填写；作者留空时写 MiniXcode。",
                        "Author/organization only fill ___FULLUSERNAME___ / ___ORGANIZATIONNAME___ and are remembered; a blank author becomes MiniXcode."
                    ))
                }
                Section(s.t("预览", "Preview")) {
                    if rendered.text.isEmpty {
                        Text(s.t(
                            "（空白文件）", "(blank file)"
                        ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    } else {
                        Text(rendered.text)
                            .font(MXTheme.codeFont(size: 12))
                            .textSelection(.enabled)
                    }
                    if !rendered.unresolvedVariables.isEmpty {
                        Label(
                            s.t(
                                "未替换的变量：\(rendered.unresolvedVariables.map { "___\($0)___" }.joined(separator: ", "))（会原样写进文件）",
                                "Unresolved variables: \(rendered.unresolvedVariables.map { "___\($0)___" }.joined(separator: ", ")) (kept as-is in the file)"
                            ),
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(s.t(
                "新建「\(template.title(chinese: true))」",
                "New \"\(template.title(chinese: false))\""
            ))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("创建", "Create")) {
                        if onCreate(
                            completedPath, rendered.text
                        ) {
                            dismiss()
                        }
                    }
                    .disabled(completedPath.isEmpty || pathExists)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                path = MXFileTemplateNaming.suggestedPath(
                    for: template, existingPaths: existingPaths
                )
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - 新建 / 编辑表单

private struct FileTemplateEditorView: View {
    @ObservedObject var store: MXFileTemplateStore
    var existing: MXFileTemplate?
    var draft: MXFileTemplateDraft
    var onSaved: (MXFileTemplate) -> Void

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var summary = ""
    @State private var category: MXFileTemplateCategory = .custom
    @State private var fileExtension = "swift"
    @State private var defaultBaseName = "NewFile"
    @State private var bodyText = ""
    @State private var errorMessage: String?
    @State private var didLoad = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    /// 可一键插入正文末尾的变量。
    private static let insertableVariables = [
        "___FILEBASENAME___",
        "___FILEBASENAMEASIDENTIFIER___",
        "___FILENAME___",
        "___PROJECTNAME___",
        "___FULLUSERNAME___",
        "___DATE___",
        "___VARIABLE_name___",
    ]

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
                    Picker(
                        s.t("分类", "Category"),
                        selection: $category
                    ) {
                        ForEach(
                            MXFileTemplateCategory.allCases, id: \.self
                        ) { option in
                            Text(option.title(chinese: chinese))
                                .tag(option)
                        }
                    }
                    HStack {
                        Text(s.t("扩展名", "Extension"))
                        Spacer()
                        TextField("swift", text: $fileExtension)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.body.monospaced())
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 120)
                    }
                    HStack {
                        Text(s.t("默认文件名", "Default Name"))
                        Spacer()
                        TextField(
                            "NewFile", text: $defaultBaseName
                        )
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.body.monospaced())
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 180)
                    }
                }
                Section {
                    TextEditor(text: $bodyText)
                        .font(MXTheme.codeFont(size: 13))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: 220)
                    Menu {
                        ForEach(
                            Self.insertableVariables, id: \.self
                        ) { variable in
                            Button(variable) {
                                if !bodyText.isEmpty,
                                   !bodyText.hasSuffix("\n"),
                                   !bodyText.hasSuffix(" ") {
                                    bodyText += " "
                                }
                                bodyText += variable
                            }
                        }
                    } label: {
                        Label(
                            s.t(
                                "在末尾插入变量",
                                "Insert Variable at End"
                            ),
                            systemImage: "text.cursor"
                        )
                    }
                } header: {
                    Text(s.t("正文", "Body"))
                } footer: {
                    Text(s.t(
                        "变量生成时替换：___FILEBASENAME___ 文件名、___FILEBASENAMEASIDENTIFIER___ 类型名、___PROJECTNAME___ 项目名、___FULLUSERNAME___ 作者、___DATE___ 日期；___VARIABLE_名字___ 生成时填。正文可为空（空白文件模板）。存为模板时项目专属名字不会自动消失，保存前检查一遍。",
                        "Variables fill in on create: ___FILEBASENAME___ file name, ___FILEBASENAMEASIDENTIFIER___ type name, ___PROJECTNAME___ project, ___FULLUSERNAME___ author, ___DATE___ date; ___VARIABLE_name___ prompts. Body may be empty (blank-file template). When saving a file as a template, project-specific names don't vanish on their own — check before saving."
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
                ? s.t("新建模板", "New Template")
                : s.t("编辑模板", "Edit Template"))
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
                title = draft.title
                summary = draft.summary
                category = draft.category
                fileExtension = draft.fileExtension
                defaultBaseName = draft.defaultBaseName
                bodyText = draft.body
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        do {
            let saved: MXFileTemplate
            if var existing {
                existing.titleZH = title
                existing.summaryZH = summary
                existing.category = category
                existing.fileExtension = fileExtension
                existing.defaultBaseName = defaultBaseName
                existing.body = bodyText
                guard try store.update(existing) else {
                    errorMessage = s.t(
                        "模板已不存在，无法保存。",
                        "This template no longer exists."
                    )
                    return
                }
                saved = existing
            } else {
                saved = try store.add(draft: MXFileTemplateDraft(
                    title: title,
                    summary: summary,
                    category: category,
                    fileExtension: fileExtension,
                    defaultBaseName: defaultBaseName,
                    body: bodyText
                ))
            }
            onSaved(saved)
            dismiss()
        } catch let error as MXFileTemplateValidationError {
            errorMessage = error.message(chinese: chinese)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 导出文档

/// fileExporter 用的 .mxfiletemplate 文档包装。
struct MXFileTemplateDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [UTType(filenameExtension: "mxfiletemplate") ?? .data]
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

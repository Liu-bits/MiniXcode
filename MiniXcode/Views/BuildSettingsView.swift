import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Build Settings / .xcconfig 编辑器。
///
/// 四个页签：设置（常用构建设置目录表单，双语说明 + 校验 +
/// 后端接线状态）、赋值（全部赋值行含条件赋值与 #include，
/// 可增删改）、预览（选 SDK/配置/架构看变量展开，include
/// 先内联合并）、源码（直接改文本，切回时重新解析）。
///
/// 诚实边界在界面明说：保存只写 .xcconfig 文件；当前单 target
/// 后端尚未把这些设置传给真实编译器，改这里不改变下一次构建。
/// 注释保留策略：未改动的行逐字保留，只有改过值的赋值行按
/// 规范写法重新生成（行尾注释保留）。
///
/// 集成方式：本视图不直接碰共享文件。通用入口传 filePath /
/// content / projectFiles / onSave；已有 WorkspaceStore + FileNode
/// 的场景用 BuildSettingsNodeView 包装（走现有 writeProjectFile）。
struct BuildSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    let filePath: String
    let projectFiles: [ProjectFile]
    /// 保存回调：返回 true 表示已落盘。
    let onSave: (String) -> Bool

    @State private var document: XCConfigDocument
    @State private var loadedContent: String
    @State private var tab = 0  // 0 设置，1 赋值，2 预览，3 源码
    @State private var previousTab = 0
    @State private var searchText = ""
    @State private var sourceDraft: String
    @State private var statusMessage: String?
    @State private var importing = false
    @State private var exporting = false
    // 预览上下文
    @State private var previewSDK = "iphoneos"
    @State private var previewConfig = "Debug"
    @State private var previewArch = "arm64"
    // 新增赋值 / include 草稿
    @State private var newKey = ""
    @State private var newConditions = ""
    @State private var newValue = ""
    @State private var addError: String?
    @State private var newIncludePath = ""
    @State private var newIncludeOptional = false

    init(
        filePath: String,
        content: String,
        projectFiles: [ProjectFile] = [],
        onSave: @escaping (String) -> Bool
    ) {
        self.filePath = filePath
        self.projectFiles = projectFiles
        self.onSave = onSave
        _document = State(
            initialValue: XCConfigDocument.parse(content)
        )
        _loadedContent = State(initialValue: content)
        _sourceDraft = State(initialValue: content)
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    private var isDirty: Bool {
        tab == 3
            ? sourceDraft != loadedContent
            : document.serialized() != loadedContent
    }

    private var fileName: String {
        (filePath as NSString).lastPathComponent
    }

    var body: some View {
        VStack(spacing: 0) {
            // 头部走液态玻璃兼容层：iOS 26+ 真玻璃，旧系统 material。
            VStack(spacing: 0) {
                header
                tabPicker
            }
            .mxGlassBar()
            Divider()
            tabContent
        }
        .background(MXTheme.editorBackground)
        .onChange(of: tab) { newTab in
            if previousTab == 3, newTab != 3 {
                // 离开源代码：以源码为准重新解析。
                document = XCConfigDocument.parse(sourceDraft)
            }
            if newTab == 3 {
                sourceDraft = document.serialized()
            }
            previousTab = newTab
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: Self.xcconfigTypes,
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .fileExporter(
            isPresented: $exporting,
            document: XCConfigExportDocument(
                text: XCConfigTextIO.exportText(document: document)
            ),
            contentType: .plainText,
            defaultFilename: XCConfigTextIO.exportFileName(
                suggested: fileName
            )
        ) { result in
            switch result {
            case .success:
                statusMessage = s.t("已导出。", "Exported.")
            case .failure(let error):
                statusMessage = error.localizedDescription
            }
        }
    }

    private static var xcconfigTypes: [UTType] {
        var types: [UTType] = [.plainText]
        if let xcconfig = UTType(filenameExtension: "xcconfig") {
            types.insert(xcconfig, at: 0)
        }
        return types
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName)
                    .font(.headline)
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button {
                    importing = true
                } label: {
                    Label(
                        s.t("导入 .xcconfig 文本…",
                            "Import .xcconfig text…"),
                        systemImage: "square.and.arrow.down"
                    )
                }
                Button {
                    exporting = true
                } label: {
                    Label(
                        s.t("导出 .xcconfig…", "Export .xcconfig…"),
                        systemImage: "square.and.arrow.up"
                    )
                }
                Button {
                    UIPasteboard.general.string =
                        document.serialized()
                    statusMessage = s.t(
                        "已复制全部文本。", "Copied all text.")
                } label: {
                    Label(
                        s.t("复制全部文本", "Copy all text"),
                        systemImage: "doc.on.doc"
                    )
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(s.t("导入导出", "Import / Export"))
            Button {
                save()
            } label: {
                Label(
                    s.t("保存", "Save"),
                    systemImage: "square.and.arrow.down"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!isDirty)
        }
        .padding(12)
    }

    private var headerSubtitle: String {
        if let statusMessage { return statusMessage }
        if isDirty { return s.t("未保存", "Unsaved changes") }
        return s.t(
            "已保存 · \(document.assignments.count) 条赋值，"
                + "\(document.includes.count) 条 include",
            "Saved · \(document.assignments.count) assignments, "
                + "\(document.includes.count) includes"
        )
    }

    private var tabPicker: some View {
        Picker(s.t("页签", "Tab"), selection: $tab) {
            Text(s.t("设置", "Settings")).tag(0)
            Text(s.t("赋值", "Assignments")).tag(1)
            Text(s.t("预览", "Preview")).tag(2)
            Text(s.t("源码", "Source")).tag(3)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case 1: assignmentsForm
        case 2: previewForm
        case 3: sourceEditor
        default: settingsForm
        }
    }

    // MARK: 设置目录表单

    private var settingsForm: some View {
        Form {
            Section {
                TextField(
                    s.t("搜索设置（键名/说明）",
                        "Search settings (key / description)"),
                    text: $searchText
                )
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            }
            honestySection
            diagnosticsSection(document.validationDiagnostics())
            ForEach(BuildSettingCategory.allCases, id: \.self) {
                category in
                let definitions = filteredDefinitions(in: category)
                if !definitions.isEmpty {
                    Section(category.title(chinese: chinese)) {
                        ForEach(definitions) { definition in
                            definitionRow(definition)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func filteredDefinitions(
        in category: BuildSettingCategory
    ) -> [BuildSettingDefinition] {
        BuildSettingsCatalog.search(searchText)
            .filter { $0.category == category }
    }

    private var honestySection: some View {
        Section {
            Label(
                s.t(
                    "保存只写这个 .xcconfig 文件。当前单 target 后端"
                        + "尚未把这些设置传给真实编译器：部署目标、"
                        + "Bundle ID、优化等仍取项目记录与 Scheme，"
                        + "改这里不会改变下一次构建。每项下方标了它与"
                        + "后端的关系。",
                    "Saving only writes this .xcconfig file. The "
                        + "current single-target backend does not feed "
                        + "these settings to the real compiler yet: "
                        + "deployment target, bundle ID, optimization "
                        + "etc. still come from the project record and "
                        + "Scheme, so editing here does not change the "
                        + "next build. Each item notes its backend "
                        + "relationship below."
                ),
                systemImage: "info.circle"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func diagnosticsSection(
        _ diagnostics: [XCConfigDiagnostic]
    ) -> some View {
        if !diagnostics.isEmpty {
            Section(s.t("校验", "Validation")) {
                ForEach(
                    Array(diagnostics.enumerated()), id: \.offset
                ) { _, diagnostic in
                    diagnosticRow(diagnostic)
                }
            }
        }
    }

    private func diagnosticRow(
        _ diagnostic: XCConfigDiagnostic
    ) -> some View {
        Label {
            Text(diagnostic.message(chinese: chinese))
                .font(.subheadline)
        } icon: {
            Image(systemName: diagnosticIcon(diagnostic.severity))
                .foregroundStyle(
                    diagnosticColor(diagnostic.severity))
        }
    }

    private func diagnosticIcon(
        _ severity: XCConfigDiagnosticSeverity
    ) -> String {
        switch severity {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle"
        }
    }

    private func diagnosticColor(
        _ severity: XCConfigDiagnosticSeverity
    ) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info: return .secondary
        }
    }

    @ViewBuilder
    private func definitionRow(
        _ definition: BuildSettingDefinition
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(definition.title(chinese: chinese))
                Text(definition.key)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            definitionControl(definition)
            Text(definition.detail(chinese: chinese))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(definition.backendSupport.note(chinese: chinese))
                .font(.caption2)
                .foregroundStyle(.tertiary)
            conditionalNote(definition)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func conditionalNote(
        _ definition: BuildSettingDefinition
    ) -> some View {
        let count = document.conditionalCount(forKey: definition.key)
        if count > 0 {
            Text(s.t(
                "另有 \(count) 条条件赋值，在「赋值」页签查看；"
                    + "这里只改无条件的那条。",
                "\(count) conditional assignment(s) exist; see the "
                    + "Assignments tab. This edits the unconditional "
                    + "one only."
            ))
            .font(.caption2)
            .foregroundStyle(MXTheme.accent)
        }
    }

    @ViewBuilder
    private func definitionControl(
        _ definition: BuildSettingDefinition
    ) -> some View {
        switch definition.kind {
        case .boolean:
            choicePicker(definition, options: ["YES", "NO"])
        case .enumeration(let options):
            choicePicker(definition, options: options)
        case .version, .bundleIdentifier, .path, .stringList,
             .string:
            TextField(
                s.t("未设置", "Not set"),
                text: valueBinding(definition)
            )
            .font(.subheadline.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        }
    }

    private func choicePicker(
        _ definition: BuildSettingDefinition, options: [String]
    ) -> some View {
        let current = document.unconditionalValue(
            forKey: definition.key) ?? ""
        let allOptions = options.contains(current) || current.isEmpty
            ? options : options + [current]
        return Picker(
            definition.title(chinese: chinese),
            selection: valueBinding(definition)
        ) {
            Text(s.t("未设置", "Not set")).tag("")
            ForEach(allOptions, id: \.self) { option in
                Text(option).tag(option)
            }
        }
        .labelsHidden()
    }

    private func valueBinding(
        _ definition: BuildSettingDefinition
    ) -> Binding<String> {
        Binding(
            get: {
                document.unconditionalValue(forKey: definition.key)
                    ?? ""
            },
            set: { newValue in
                let trimmed = newValue
                    .trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    document.removeAssignments(
                        forKey: definition.key, conditions: [])
                } else {
                    document.setValue(
                        newValue, forKey: definition.key)
                }
                statusMessage = nil
            }
        )
    }
}

// MARK: - 赋值页签

extension BuildSettingsView {

    private var assignmentsForm: some View {
        Form {
            includeSection
            assignmentSection
            addAssignmentSection
            addIncludeSection
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var includeSection: some View {
        if !document.includes.isEmpty {
            Section {
                ForEach(
                    includeResolutions, id: \.line
                ) { resolution in
                    includeRow(resolution)
                }
            } header: {
                Text("#include")
            } footer: {
                Text(s.t(
                    "被包含文件在 include 处内联，后写的赋值覆盖"
                        + "先写的；#include? 缺失时跳过。",
                    "Included files inline at the include point; "
                        + "later assignments win. #include? is "
                        + "skipped when missing."
                ))
            }
        }
    }

    private var includeResolutions:
        [BuildSettingsProjectFiles.IncludeResolution]
    {
        BuildSettingsProjectFiles.includeResolutions(
            document: document, filePath: filePath,
            files: projectFiles
        )
    }

    private func includeRow(
        _ resolution: BuildSettingsProjectFiles.IncludeResolution
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: resolution.exists
                ? "checkmark.circle.fill"
                : (resolution.optional
                    ? "questionmark.circle"
                    : "xmark.octagon.fill"))
                .foregroundStyle(resolution.exists
                    ? Color.green
                    : (resolution.optional
                        ? Color.secondary : Color.red))
            VStack(alignment: .leading, spacing: 1) {
                Text((resolution.optional ? "#include? \"" : "#include \"")
                    + resolution.includePath + "\"")
                    .font(.subheadline.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(includeStatusText(resolution))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            deleteLineButton(line: resolution.line)
        }
    }

    private func includeStatusText(
        _ resolution: BuildSettingsProjectFiles.IncludeResolution
    ) -> String {
        if resolution.exists, let resolved = resolution.resolvedPath {
            return s.t("已找到：\(resolved)", "Found: \(resolved)")
        }
        if resolution.resolvedPath == nil {
            return s.t(
                "路径不合法或逃出项目根",
                "Invalid path or escapes the project")
        }
        return resolution.optional
            ? s.t("可选文件不在项目里，跳过",
                  "Optional file not in project; skipped")
            : s.t("文件不在项目里，设置不完整",
                  "File not in project; settings incomplete")
    }

    private var assignmentSection: some View {
        Section {
            if document.assignments.isEmpty {
                Text(s.t(
                    "还没有赋值。在「设置」页签填，或在下方添加。",
                    "No assignments yet. Fill them in Settings or "
                        + "add one below."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            ForEach(document.assignments, id: \.lineNumber) {
                assignment in
                assignmentRow(assignment)
            }
        } header: {
            Text(s.t("全部赋值", "All Assignments"))
        } footer: {
            Text(s.t(
                "同名多条：条件最具体者胜，条件数相同取最后一条。"
                    + "注释行与认不出的行原样保留，在「源码」查看。",
                "For duplicate keys the most specific conditions "
                    + "win; ties go to the last line. Comments and "
                    + "unrecognized lines are kept as-is; see Source."
            ))
        }
    }

    private func assignmentRow(
        _ assignment: XCConfigAssignment
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(assignment.key + assignment.conditionsText)
                    .font(.subheadline.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(s.t(
                    "第 \(assignment.lineNumber) 行",
                    "Line \(assignment.lineNumber)"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                deleteLineButton(line: assignment.lineNumber)
            }
            TextField(
                s.t("值（可含 $(VAR) / $(inherited)）",
                    "Value (may contain $(VAR) / $(inherited))"),
                text: Binding(
                    get: { assignment.value },
                    set: { newValue in
                        document.setValue(
                            newValue,
                            atLineNumber: assignment.lineNumber)
                        statusMessage = nil
                    }
                )
            )
            .font(.subheadline.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            if let comment = assignment.trailingComment {
                Text("// \(comment)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func deleteLineButton(line: Int) -> some View {
        Button(role: .destructive) {
            document.removeLine(atLineNumber: line)
            statusMessage = nil
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.t(
            "删除第 \(line) 行", "Delete line \(line)"))
    }

    private var addAssignmentSection: some View {
        Section {
            TextField(
                s.t("键名，如 OTHER_SWIFT_FLAGS",
                    "Key, e.g. OTHER_SWIFT_FLAGS"),
                text: $newKey
            )
            .font(.subheadline.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            TextField(
                s.t("条件（可空），如 sdk=iphoneos*, config=Debug",
                    "Conditions (optional), e.g. sdk=iphoneos*, "
                        + "config=Debug"),
                text: $newConditions
            )
            .font(.subheadline.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            TextField(s.t("值", "Value"), text: $newValue)
                .font(.subheadline.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if let addError {
                Label(
                    addError,
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.orange)
            }
            Button {
                addAssignment()
            } label: {
                Label(
                    s.t("添加 / 更新赋值", "Add / Update Assignment"),
                    systemImage: "plus.circle"
                )
            }
            .disabled(newKey
                .trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text(s.t("新增赋值", "New Assignment"))
        } footer: {
            Text(s.t(
                "同键同条件已有赋值时更新最后一条，否则追加到文末。"
                    + "目录外的键名是合法的自定义设置。",
                "Updates the last assignment with the same key and "
                    + "conditions, otherwise appends. Keys outside "
                    + "the catalog are valid custom settings."
            ))
        }
    }

    private func addAssignment() {
        let key = newKey.trimmingCharacters(in: .whitespaces)
        guard XCConfigDocument.isValidSettingKey(key) else {
            addError = s.t(
                "键名不合法：字母/下划线开头，后接字母数字下划线。",
                "Invalid key: start with a letter or underscore, "
                    + "then letters, digits, underscores.")
            return
        }
        guard let conditions = XCConfigCondition.parseList(
            newConditions
        ) else {
            addError = s.t(
                "条件写错了：应如 sdk=iphoneos*, config=Debug。",
                "Invalid conditions: expected e.g. "
                    + "sdk=iphoneos*, config=Debug.")
            return
        }
        document.setValue(
            newValue, forKey: key, conditions: conditions)
        addError = nil
        newKey = ""
        newConditions = ""
        newValue = ""
        statusMessage = nil
    }

    private var addIncludeSection: some View {
        Section {
            TextField(
                s.t("相对路径，如 Config/Base.xcconfig",
                    "Relative path, e.g. Config/Base.xcconfig"),
                text: $newIncludePath
            )
            .font(.subheadline.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            Toggle(
                s.t("可选（#include?，缺失时跳过）",
                    "Optional (#include?, skipped when missing)"),
                isOn: $newIncludeOptional
            )
            Button {
                let path = newIncludePath
                    .trimmingCharacters(in: .whitespaces)
                guard !path.isEmpty else { return }
                document.addInclude(
                    path: path, optional: newIncludeOptional)
                newIncludePath = ""
                statusMessage = nil
            } label: {
                Label(
                    s.t("添加 include", "Add Include"),
                    systemImage: "plus.circle"
                )
            }
            .disabled(newIncludePath
                .trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text(s.t("新增 include", "New Include"))
        }
    }
}

// MARK: - 预览页签

extension BuildSettingsView {

    private var previewContext: XCConfigContext {
        XCConfigContext(
            sdk: previewSDK, config: previewConfig,
            arch: previewArch)
    }

    /// 预览用的合并文档：当前编辑内容替换进项目文件列表后
    /// 内联 include；文件不在项目列表时只用当前文档。
    private var previewMerged:
        (document: XCConfigDocument,
         diagnostics: [XCConfigDiagnostic])
    {
        guard projectFiles.contains(
            where: { $0.relativePath == filePath }
        ) else {
            return (document, [])
        }
        var files = projectFiles
        if let index = files.firstIndex(
            where: { $0.relativePath == filePath }
        ) {
            files[index].content = document.serialized()
        }
        let merged = BuildSettingsProjectFiles.mergedDocument(
            rootPath: filePath, files: files)
        return (merged.document ?? document, merged.diagnostics)
    }

    private var previewForm: some View {
        let merged = previewMerged
        let rows = merged.document.expansionPreview(
            context: previewContext,
            external: ["SRCROOT": "."]
        )
        return Form {
            contextSection
            previewNoteSection
            diagnosticsSection(merged.diagnostics)
            previewRowsSection(rows)
        }
        .scrollContentBackground(.hidden)
    }

    private var contextSection: some View {
        Section(s.t("构建上下文", "Build Context")) {
            Picker("SDK", selection: $previewSDK) {
                Text("iphoneos").tag("iphoneos")
                Text("iphonesimulator").tag("iphonesimulator")
                Text("macosx").tag("macosx")
            }
            Picker(
                s.t("配置", "Configuration"),
                selection: $previewConfig
            ) {
                Text("Debug").tag("Debug")
                Text("Release").tag("Release")
            }
            Picker(
                s.t("架构", "Architecture"),
                selection: $previewArch
            ) {
                Text("arm64").tag("arm64")
                Text("x86_64").tag("x86_64")
            }
        }
    }

    private var previewNoteSection: some View {
        Section {
            Label(
                s.t(
                    "展开口径：文档内赋值优先，其次外部变量"
                        + "（预览里 SRCROOT=.）；$(inherited) 没有"
                        + "下层级提供时展开为空。查不到的变量保留"
                        + " $(VAR) 原样并在行下标出，不做展开。"
                        + "$(VAR:修饰符) 不模拟。",
                    "Expansion: document assignments win, then "
                        + "external variables (SRCROOT=. here); "
                        + "$(inherited) expands to empty without a "
                        + "lower level. Unknown variables stay as "
                        + "$(VAR) and are flagged, left unexpanded. "
                        + "$(VAR:modifier) is not simulated."
                ),
                systemImage: "info.circle"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private func previewRowsSection(
        _ rows: [XCConfigPreviewRow]
    ) -> some View {
        Section {
            if rows.isEmpty {
                Text(s.t(
                    "当前上下文里没有生效的赋值。",
                    "No assignments apply in this context."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.key) { row in
                previewRow(row)
            }
        } header: {
            Text(s.t("生效值（展开后）", "Effective Values (Expanded)"))
        }
    }

    private func previewRow(_ row: XCConfigPreviewRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.key + row.conditionsText)
                .font(.subheadline.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            if row.rawValue != row.expansion.text {
                Text(row.rawValue)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Text(row.expansion.text.isEmpty
                ? s.t("（空）", "(empty)")
                : row.expansion.text)
                .font(.subheadline.monospaced())
            expansionWarnings(row.expansion)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func expansionWarnings(
        _ expansion: XCConfigExpansion
    ) -> some View {
        if !expansion.unresolvedVariables.isEmpty {
            Label(
                s.t(
                    "未解析："
                        + expansion.unresolvedVariables
                            .joined(separator: ", "),
                    "Unresolved: "
                        + expansion.unresolvedVariables
                            .joined(separator: ", ")
                ),
                systemImage: "questionmark.circle"
            )
            .font(.caption)
            .foregroundStyle(.orange)
        }
        if !expansion.cyclicVariables.isEmpty {
            Label(
                s.t(
                    "循环引用已截断："
                        + expansion.cyclicVariables
                            .joined(separator: ", "),
                    "Cyclic reference truncated: "
                        + expansion.cyclicVariables
                            .joined(separator: ", ")
                ),
                systemImage: "arrow.triangle.2.circlepath"
            )
            .font(.caption)
            .foregroundStyle(.red)
        }
    }
}

// MARK: - 源码页签 / 保存 / 导入

extension BuildSettingsView {

    private var sourceEditor: some View {
        VStack(spacing: 0) {
            TextEditor(text: $sourceDraft)
                .font(MXTheme.codeFont())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Divider()
            Text(s.t(
                "直接改文本；切回其他页签重新解析。注释行、空行、"
                    + "认不出的行原样保留；只有表单改过值的赋值行"
                    + "按规范写法重新生成（行尾注释保留）。// 起注释，"
                    + "值里的 http:// 也会被截断（Xcode 同口径）。",
                "Edit the text directly; other tabs re-parse it. "
                    + "Comments, blank and unrecognized lines are "
                    + "kept as-is; only form-edited assignments are "
                    + "regenerated canonically (trailing comments "
                    + "kept). // starts a comment, so http:// in a "
                    + "value is truncated too (same as Xcode)."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private func save() {
        if tab == 3 {
            document = XCConfigDocument.parse(sourceDraft)
        }
        let content = document.serialized()
        if onSave(content) {
            loadedContent = content
            sourceDraft = content
            statusMessage = s.t("已保存。", "Saved.")
        } else {
            statusMessage = s.t(
                "保存失败，内容还在编辑器里。",
                "Save failed; your edits are still here.")
        }
    }

    private func handleImport(
        _ result: Result<[URL], Error>
    ) {
        switch result {
        case .failure(let error):
            statusMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8)
                else {
                    statusMessage = s.t(
                        "导入失败：不是 UTF-8 文本。",
                        "Import failed: not UTF-8 text.")
                    return
                }
                document = XCConfigTextIO.importDocument(text: text)
                sourceDraft = text
                if tab == 3 { tab = 0 }
                statusMessage = s.t(
                    "已导入 \(url.lastPathComponent)，保存后落盘。",
                    "Imported \(url.lastPathComponent); save to "
                        + "write it.")
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - WorkspaceStore 包装与导出文档

/// 已有工作区的接法：选中 .xcconfig 文件节点时显示本视图。
/// 保存走现有 writeProjectFile（原地更新节点 + 持久化），
/// 不需要改共享文件；统一接线时在 WorkspaceView 按扩展名分发即可。
struct BuildSettingsNodeView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var node: FileNode

    var body: some View {
        BuildSettingsView(
            filePath: node.relativePath,
            content: node.content,
            projectFiles: store.currentProject?.files ?? []
        ) { content in
            store.writeProjectFile(
                path: node.relativePath, content: content)
        }
        .id(node.id)
    }
}

/// fileExporter 用的纯文本文件文档。
private struct XCConfigExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func fileWrapper(
        configuration: WriteConfiguration
    ) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

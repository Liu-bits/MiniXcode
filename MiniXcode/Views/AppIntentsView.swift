import SwiftUI
import UIKit

/// App Intents / App Shortcuts 页：扫描现有源码 +
/// 生成骨架。
///
/// 数据来自 MXAppIntentsTemplate 对项目源码的静态
/// 扫描（编辑缓冲，未保存也算）与规格生成。诚实
/// 边界在界面明说：MiniXcode 本地后端还没链接
/// AppIntents 框架、也没生成元数据，这里只是源码
/// 模板 / 静态检查，Xcode 构建才会真被系统发现。
/// 本页尚未接线到工作区导航（后续统一接线），生成
/// 文件先预览 / 复制，不直接写进项目。
struct AppIntentsPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var tab = 0 // 0 检查 / 1 生成
    @State private var report: MXAppIntentScanReport?
    @State private var severityFilter = 0 // 0 全部/1 错误/2 警告/3 提示
    @State private var copiedReport = false
    @State private var previewFile: MXAppIntentPreviewFile?
    @State private var copiedFilePath: String?

    // 生成表单（初始值与示例规格一致，可改）。
    @State private var intentTypeName = "OpenNoteIntent"
    @State private var intentTitle = "打开笔记"
    @State private var intentDescription = "打开指定笔记。"
    @State private var openAppWhenRun = true
    @State private var includeInShortcuts = true
    @State private var shortTitle = "打开笔记"
    @State private var systemImageName = "note.text"
    @State private var phrasesText =
        "在 ${applicationName} 打开\\(\\.$note)\n"
        + "用 ${applicationName} 打开笔记"
    @State private var returnKind: MXAppIntentReturnKind =
        .dialogOnly
    @State private var returnTypeName = "String"
    @State private var hasParameter = true
    @State private var parameterName = "note"
    @State private var parameterTitle = "笔记"
    @State private var parameterKind:
        MXAppIntentParameterKind = .entity
    @State private var parameterOptional = false
    @State private var includeEntity = true
    @State private var entityTypeName = "NoteEntity"
    @State private var entityDisplayName = "笔记"
    @State private var entityStringQuery = true

    private var s: MXStrings { settings.strings }
    private var chinese: Bool {
        settings.strings.language.isChinese
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(
                s.t("模式", "Mode"), selection: $tab
            ) {
                Text(s.t("检查现有源码", "Check Sources"))
                    .tag(0)
                Text(s.t("生成骨架", "Generate")).tag(1)
            }
            .pickerStyle(.segmented)
            .padding(12)
            honestBanner
            if tab == 0 {
                scanContent
            } else {
                generateContent
            }
        }
        .onAppear {
            if report == nil { rescan() }
        }
        .sheet(item: $previewFile) { preview in
            previewSheet(preview.file)
        }
    }

    private var honestBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(MXTheme.accent)
                .accessibilityHidden(true)
            Text(s.t(
                "诚实边界：本地后端还没链接 AppIntents "
                    + "框架、也没生成元数据，这里是源码模板"
                    + "与静态检查（iOS 16+）；放进 Mac 的 "
                    + "Xcode 工程构建才会真出现在快捷指令 / "
                    + "Siri / 聚焦里。",
                "Honest boundary: the local backend does "
                    + "not link AppIntents or generate "
                    + "metadata yet. This is source "
                    + "templates and static checks (iOS "
                    + "16+); an Xcode build is what Siri, "
                    + "Shortcuts and Spotlight discover."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(10)
        .mxGlassCard(cornerRadius: 12)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: 检查页

    @ViewBuilder
    private var scanContent: some View {
        if store.currentProject == nil {
            MXEmptyState(
                systemImage: "mic",
                title: s.t("还没有项目", "No project yet"),
                message: s.t(
                    "先新建或打开一个项目，再扫描它的 "
                        + "App Intents；生成骨架页不用项目"
                        + "也能用。",
                    "Create or open a project first to "
                        + "scan its App Intents. Generating "
                        + "works without a project."
                ),
                tint: MXTheme.accent
            ) { EmptyView() }
        } else if let report {
            VStack(spacing: 0) {
                scanControls(report)
                Divider()
                List {
                    declarationsSection(report)
                    issuesSection(report)
                    availabilitySection
                }
                .listStyle(.insetGrouped)
            }
        } else {
            ProgressView(
                s.t("正在扫描源码…", "Scanning sources…")
            )
            .frame(
                maxWidth: .infinity, maxHeight: .infinity
            )
        }
    }

    private func rescan() {
        report = MXAppIntentsTemplate.scan(
            files: store.fileSnapshots,
            deploymentTarget:
                store.currentProject?.minimumOSVersion
        )
        copiedReport = false
    }

    private func scanControls(
        _ report: MXAppIntentScanReport
    ) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    rescan()
                } label: {
                    Label(
                        s.t("重新扫描", "Rescan"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    UIPasteboard.general.string =
                        report.textReport(chinese: chinese)
                    copiedReport = true
                } label: {
                    Label(
                        copiedReport
                            ? s.t("已复制", "Copied")
                            : s.t("复制报告", "Copy Report"),
                        systemImage: copiedReport
                            ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer(minLength: 0)
                if report.errorCount > 0 {
                    Label(
                        "\(report.errorCount) "
                            + s.t("个错误", "errors"),
                        systemImage:
                            "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
                }
            }
            Picker(
                s.t("严重程度", "Severity"),
                selection: $severityFilter
            ) {
                Text(s.t("全部", "All")).tag(0)
                Text(s.t("错误", "Errors")).tag(1)
                Text(s.t("警告", "Warnings")).tag(2)
                Text(s.t("提示", "Info")).tag(3)
            }
            .pickerStyle(.segmented)
            Text(summaryText(report))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(MXTheme.sidebarBackground.opacity(0.6))
    }

    private func summaryText(
        _ report: MXAppIntentScanReport
    ) -> String {
        let intents = report.declarations(of: .intent).count
        let entities = report.declarations(of: .entity).count
        let queries = report.declarations(of: .query).count
        let providers = report.declarations(
            of: .shortcutsProvider
        ).count
        if chinese {
            return "扫描 \(report.scannedFileCount) 个 Swift "
                + "文件：意图 \(intents)、实体 \(entities)、"
                + "查询 \(queries)、Provider \(providers)；"
                + "错误 \(report.errorCount)、警告 "
                + "\(report.warningCount)。"
        }
        return "Scanned \(report.scannedFileCount) Swift "
            + "files: \(intents) intents, \(entities) "
            + "entities, \(queries) queries, \(providers) "
            + "providers; \(report.errorCount) errors, "
            + "\(report.warningCount) warnings."
    }

    private func declarationsSection(
        _ report: MXAppIntentScanReport
    ) -> some View {
        Section(
            s.t("已识别声明", "Declarations")
        ) {
            if report.declarations.isEmpty {
                Text(s.t(
                    "没发现 AppIntent / AppEntity / 查询 / "
                        + "AppShortcutsProvider。去「生成骨架」"
                        + "页生成一套，或手写后重新扫描。",
                    "No AppIntent, AppEntity, query or "
                        + "AppShortcutsProvider found. "
                        + "Generate a set, or rescan after "
                        + "writing one."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            } else {
                ForEach(report.declarations) { declaration in
                    declarationRow(declaration)
                }
            }
        }
    }

    private func declarationRow(
        _ declaration: MXAppIntentDeclaration
    ) -> some View {
        Button {
            if store.jumpToLocation(
                filePath: declaration.filePath,
                range: NSRange(location: 0, length: 0),
                line: declaration.line
            ) {
                onJumpedToFile()
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(
                        declaration.kind.displayName(
                            chinese: chinese
                        )
                    )
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        MXTheme.selection, in: Capsule()
                    )
                    Text(declaration.typeName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Text(declarationDetail(declaration))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func declarationDetail(
        _ declaration: MXAppIntentDeclaration
    ) -> String {
        var parts = [
            "\(declaration.filePath):\(declaration.line)"
        ]
        if let title = declaration.title, !title.isEmpty {
            parts.append(title)
        }
        if declaration.kind == .intent {
            if let open = declaration.openAppWhenRun {
                parts.append(open
                    ? s.t("运行时打开 App", "opens app")
                    : s.t("后台运行", "background"))
            }
            if !declaration.parameterNames.isEmpty {
                parts.append(
                    s.t("参数 ", "params ")
                        + declaration.parameterNames
                            .joined(separator: ", ")
                )
            }
        }
        if declaration.kind == .shortcutsProvider {
            parts.append(
                "\(declaration.appShortcutCount) "
                    + s.t("个 App Shortcut", "App Shortcuts")
            )
        }
        return parts.joined(separator: " · ")
    }

    private var filteredIssues: [MXAppIntentIssue] {
        guard let report else { return [] }
        switch severityFilter {
        case 1:
            return report.issues.filter {
                $0.severity == .error
            }
        case 2:
            return report.issues.filter {
                $0.severity == .warning
            }
        case 3:
            return report.issues.filter {
                $0.severity == .info
            }
        default:
            return report.issues
        }
    }

    private func issuesSection(
        _ report: MXAppIntentScanReport
    ) -> some View {
        Section(s.t("检查发现", "Findings")) {
            if filteredIssues.isEmpty {
                Text(report.issues.isEmpty
                    ? s.t(
                        "没有发现问题（静态检查范围内）。",
                        "No findings within static checks."
                    )
                    : s.t(
                        "当前筛选下没有发现。",
                        "No findings under this filter."
                    ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            } else {
                ForEach(filteredIssues) { issue in
                    issueRow(issue)
                }
            }
        }
    }

    private func issueRow(
        _ issue: MXAppIntentIssue
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: severityImage(issue.severity))
                .foregroundStyle(severityColor(issue.severity))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.message(chinese: chinese))
                    .font(.subheadline)
                if let filePath = issue.filePath {
                    Text(
                        filePath
                            + (issue.line.map { ":\($0)" }
                                ?? "")
                    )
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            issue.severity.displayName(chinese: chinese)
                + "：" + issue.message(chinese: chinese)
        )
    }

    private func severityImage(
        _ severity: MXAppIntentIssueSeverity
    ) -> String {
        switch severity {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle"
        }
    }

    private func severityColor(
        _ severity: MXAppIntentIssueSeverity
    ) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info: return MXTheme.accent
        }
    }

    private var availabilitySection: some View {
        Section(s.t("可用性说明", "Availability")) {
            ForEach(
                MXAppIntentScanReport.availabilityNotes(
                    chinese: chinese
                ),
                id: \.self
            ) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 生成页

/// 预览弹层用的 Identifiable 包装（不改共享的
/// ExtensionTemplateFile）。
private struct MXAppIntentPreviewFile: Identifiable {
    var file: ExtensionTemplateFile
    var id: String { file.relativePath }
}

extension AppIntentsPane {

    /// 表单 → 规格。短语按行拆，空行丢弃。
    var currentSpec: MXAppIntentsSpec {
        let phrases = phrasesText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map {
                $0.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
            }
            .filter { !$0.isEmpty }
        var parameters: [MXAppIntentParameterSpec] = []
        if hasParameter {
            parameters.append(MXAppIntentParameterSpec(
                name: parameterName,
                title: parameterTitle,
                kind: parameterKind,
                isOptional: parameterOptional,
                entityTypeName: parameterKind == .entity
                    ? entityTypeName : "",
                enumTypeName: parameterKind == .appEnum
                    ? "ItemKind" : ""
            ))
        }
        var entities: [MXAppEntitySpec] = []
        if includeEntity {
            entities.append(MXAppEntitySpec(
                typeName: entityTypeName,
                displayName: entityDisplayName,
                includeSuggestedEntities: true,
                includeStringQuery: entityStringQuery
            ))
        }
        var enums: [MXAppEnumSpec] = []
        if hasParameter, parameterKind == .appEnum {
            enums.append(MXAppEnumSpec(
                typeName: "ItemKind",
                displayName: parameterTitle,
                cases: [
                    MXAppEnumCaseSpec(
                        name: "first", title: "第一项"
                    ),
                    MXAppEnumCaseSpec(
                        name: "second", title: "第二项"
                    ),
                ]
            ))
        }
        return MXAppIntentsSpec(
            appName: store.currentProject?.name ?? "",
            intents: [
                MXAppIntentSpec(
                    typeName: intentTypeName,
                    title: intentTitle,
                    intentDescription: intentDescription,
                    openAppWhenRun: openAppWhenRun,
                    parameters: parameters,
                    returnKind: returnKind,
                    returnTypeName: returnTypeName,
                    includeInShortcuts: includeInShortcuts,
                    phrases: phrases,
                    shortTitle: shortTitle,
                    systemImageName: systemImageName
                ),
            ],
            entities: entities,
            enums: enums,
            shortcutTileColorName: "blue"
        )
    }

    var currentPlan: MXAppIntentsPlan {
        MXAppIntentsTemplate.makePlan(spec: currentSpec)
    }

    var generateContent: some View {
        List {
            intentFormSection
            parameterFormSection
            shortcutFormSection
            planIssuesSection
            planFilesSection
            planNotesSection
        }
        .listStyle(.insetGrouped)
    }

    var intentFormSection: some View {
        Section(s.t("意图 AppIntent", "Intent (AppIntent)")) {
            labeledField(
                s.t("类型名（即 identifier）", "Type name (identifier)"),
                text: $intentTypeName
            )
            labeledField(
                s.t("标题 title", "Title"), text: $intentTitle
            )
            labeledField(
                s.t("说明 description", "Description"),
                text: $intentDescription
            )
            Toggle(
                s.t(
                    "运行时打开 App（openAppWhenRun）",
                    "Open app when run"
                ),
                isOn: $openAppWhenRun
            )
            Picker(
                s.t("返回值", "Return value"),
                selection: $returnKind
            ) {
                ForEach(
                    MXAppIntentReturnKind.allCases, id: \.self
                ) { kind in
                    Text(kind.displayName(chinese: chinese))
                        .tag(kind)
                }
            }
            if returnKind.returnsValue {
                Picker(
                    s.t("值类型", "Value type"),
                    selection: $returnTypeName
                ) {
                    Text("String").tag("String")
                    Text("Int").tag("Int")
                    Text("Double").tag("Double")
                    Text("Bool").tag("Bool")
                }
            }
        }
    }

    var parameterFormSection: some View {
        Section(s.t("参数与实体", "Parameter & entity")) {
            Toggle(
                s.t("带一个参数", "Has a parameter"),
                isOn: $hasParameter
            )
            if hasParameter {
                labeledField(
                    s.t("参数名", "Parameter name"),
                    text: $parameterName
                )
                labeledField(
                    s.t("参数标题", "Parameter title"),
                    text: $parameterTitle
                )
                Picker(
                    s.t("参数类型", "Parameter type"),
                    selection: $parameterKind
                ) {
                    ForEach(
                        MXAppIntentParameterKind.allCases,
                        id: \.self
                    ) { kind in
                        Text(
                            kind.displayName(chinese: chinese)
                        )
                        .tag(kind)
                    }
                }
                Toggle(
                    s.t("可选参数", "Optional"),
                    isOn: $parameterOptional
                )
            }
            Toggle(
                s.t(
                    "生成实体 + 查询（AppEntity / EntityQuery）",
                    "Generate entity + query"
                ),
                isOn: $includeEntity
            )
            if includeEntity {
                labeledField(
                    s.t("实体类型名", "Entity type name"),
                    text: $entityTypeName
                )
                labeledField(
                    s.t("实体显示名", "Entity display name"),
                    text: $entityDisplayName
                )
                Toggle(
                    s.t(
                        "按文本搜索（EntityStringQuery）",
                        "String query (EntityStringQuery)"
                    ),
                    isOn: $entityStringQuery
                )
            }
        }
    }

    var shortcutFormSection: some View {
        Section(
            s.t(
                "App Shortcut（Siri / 聚焦）",
                "App Shortcut (Siri / Spotlight)"
            )
        ) {
            Toggle(
                s.t(
                    "进 AppShortcutsProvider",
                    "Include in AppShortcutsProvider"
                ),
                isOn: $includeInShortcuts
            )
            if includeInShortcuts {
                labeledField(
                    s.t("短标题 shortTitle", "Short title"),
                    text: $shortTitle
                )
                labeledField(
                    s.t(
                        "图标 systemImageName",
                        "Icon (systemImageName)"
                    ),
                    text: $systemImageName
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.t(
                        "短语（每行一条，必须含 "
                            + "${applicationName}，可用 "
                            + "\\(\\.$参数名)）",
                        "Phrases (one per line, each must "
                            + "contain ${applicationName}; "
                            + "\\(\\.$parameter) allowed)"
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    TextEditor(text: $phrasesText)
                        .font(.subheadline.monospaced())
                        .frame(minHeight: 64)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
        }
    }

    var planIssuesSection: some View {
        Section(s.t("规格校验", "Spec validation")) {
            if currentPlan.issues.isEmpty {
                Label(
                    s.t(
                        "校验通过：短语占位符、identifier、"
                            + "参数引用都没问题。",
                        "Valid: phrase placeholders, "
                            + "identifier and parameter "
                            + "references check out."
                    ),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.green)
            } else {
                ForEach(currentPlan.issues) { issue in
                    issueRow(issue)
                }
            }
        }
    }

    var planFilesSection: some View {
        Section(
            s.t(
                "生成文件（预览 / 复制）",
                "Generated files (preview / copy)"
            )
        ) {
            ForEach(
                currentPlan.files, id: \.relativePath
            ) { file in
                fileRow(file)
            }
            Text(s.t(
                "本页尚未接线写进项目：先预览 / 复制，"
                    + "后续统一接线后可一键加入项目。",
                "Not wired to write into the project "
                    + "yet: preview or copy for now; "
                    + "one-tap add comes with the wiring."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    func fileRow(
        _ file: ExtensionTemplateFile
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: file.relativePath
                .hasSuffix(".md") ? "doc.text" : "curlybraces")
                .foregroundStyle(MXTheme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.relativePath)
                    .font(.subheadline.monospaced())
                Text(
                    "\(file.content.count) "
                        + s.t("字符", "characters")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(s.t("预览", "Preview")) {
                previewFile = MXAppIntentPreviewFile(
                    file: file
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button(
                copiedFilePath == file.relativePath
                    ? s.t("已复制", "Copied")
                    : s.t("复制", "Copy")
            ) {
                UIPasteboard.general.string = file.content
                copiedFilePath = file.relativePath
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    var planNotesSection: some View {
        Section(s.t("诚实说明", "Honest notes")) {
            ForEach(currentPlan.notes, id: \.self) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    func labeledField(
        _ label: String, text: Binding<String>
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            TextField(label, text: text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }

    func previewSheet(
        _ file: ExtensionTemplateFile
    ) -> some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                Text(file.content)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(
                        maxWidth: .infinity,
                        alignment: .leading
                    )
                    .padding(12)
            }
            .navigationTitle(file.relativePath)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(s.t("复制", "Copy")) {
                        UIPasteboard.general.string =
                            file.content
                        copiedFilePath = file.relativePath
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(s.t("关闭", "Close")) {
                        previewFile = nil
                    }
                }
            }
        }
    }
}

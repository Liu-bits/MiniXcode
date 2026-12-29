import SwiftUI
import UIKit

/// Metal / Shader 模板与检查页（独立新增，待统一接线：
/// 选中 .metal 文件时显示本页）。
///
/// 三个页签：检查（入口函数、[[buffer]]/[[texture]]/
/// [[sampler]] 绑定、静态校验结论、贴 Swift 源码做
/// 入口名与绑定索引交叉检查、iOS 16 说明）、模板
/// （.metal 顶点/片段/compute 骨架与 Swift MetalKit
/// 渲染/compute 骨架，可复制、在项目里新建文件、或
/// 替换当前文件）、源码（直接改当前 .metal）。
///
/// 诚实边界（界面顶部明说）：本地后端未接 Metal 编译器
/// 前只有源码模板与静态检查，不编译 .metallib、不运行
/// shader；检查通过不等于 MSL 无误。
struct MetalShaderView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var node: FileNode
    @EnvironmentObject private var settings: AppSettings

    @State private var tab = 0  // 0 检查，1 模板，2 源码
    @State private var baseName: String
    @State private var includeTexture = true
    @State private var includeUniformBuffer = true
    @State private var selectedTemplate: MXMetalTemplateKind =
        .renderMetal
    @State private var swiftSource = ""
    @State private var message: String?
    @State private var showReplaceConfirm = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    init(store: WorkspaceStore, node: FileNode) {
        _store = ObservedObject(wrappedValue: store)
        _node = ObservedObject(wrappedValue: node)
        let stem = (node.name as NSString).deletingPathExtension
        _baseName = State(initialValue: stem.isEmpty
            ? "Triangle" : stem)
    }

    private var report: MXMetalShaderReport {
        MXMetalShaderAnalyzer.analyze(node.content)
    }

    private var crossIssues: [MXMetalIssue] {
        let trimmed = swiftSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else { return [] }
        return MXMetalShaderAnalyzer.crossCheck(
            metalSource: node.content, swiftSource: swiftSource
        )
    }

    private var options: MXMetalTemplateOptions {
        MXMetalTemplateOptions(
            baseName: baseName,
            includeTexture: includeTexture,
            includeUniformBuffer: includeUniformBuffer,
            chineseComments: chinese
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if tab == 1 {
                templatesTab
            } else if tab == 2 {
                sourceTab
            } else {
                checkTab
            }
        }
        .background(MXTheme.editorBackground)
        .onChange(of: node.id) { _ in
            tab = 0
            swiftSource = ""
            let stem = (node.name as NSString)
                .deletingPathExtension
            baseName = stem.isEmpty ? "Triangle" : stem
        }
        .confirmationDialog(
            s.t("替换当前文件？", "Replace current file?"),
            isPresented: $showReplaceConfirm,
            titleVisibility: .visible
        ) {
            Button(
                s.t("替换并保存", "Replace and Save"),
                role: .destructive
            ) {
                replaceCurrentFile()
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(s.t(
                "将用模板源码覆盖 \(node.name) 的现有内容"
                    + "并保存，原内容无法从本页恢复。",
                "This overwrites \(node.name) with the template "
                    + "source and saves. The old content cannot "
                    + "be restored from this page."
            ))
        }
        .alert(
            s.t("Metal 模板与检查", "Metal Templates & Check"),
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button(s.t("好", "OK"), role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu")
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(node.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Picker(s.t("页签", "Tab"), selection: $tab) {
                Text(s.t("检查", "Check")).tag(0)
                Text(s.t("模板", "Templates")).tag(1)
                Text(s.t("源码", "Source")).tag(2)
            }
            .pickerStyle(.segmented)
            .frame(minWidth: 180)
            Button {
                store.save(node)
            } label: {
                Label(
                    s.t("保存", "Save"),
                    systemImage: "square.and.arrow.down"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!node.isDirty)
        }
        .padding(12)
        .mxGlassBar()
    }

    private var headerSubtitle: String {
        if node.isDirty {
            return s.t("未保存", "Unsaved")
        }
        return report.summary(chinese: chinese)
    }

    // MARK: 检查页签

    private var checkTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                honestBanner
                summaryCard
                entriesSection
                bindingsSection
                issuesSection
                crossCheckSection
                notesSection
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var honestBanner: some View {
        Label(
            MXMetalShaderHonesty.banner(chinese: chinese),
            systemImage: "info.circle"
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard()
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                report.isValid
                    ? s.t("静态检查通过（无错误）",
                          "Static check passed (no errors)")
                    : s.t("静态检查未通过",
                          "Static check failed"),
                systemImage: report.isValid
                    ? "checkmark.seal.fill" : "xmark.octagon.fill"
            )
            .font(.headline)
            .foregroundStyle(report.isValid ? .green : .red)
            Text(report.summary(chinese: chinese))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !report.includes.isEmpty {
                Text(s.t(
                    "引入：\(report.includes.joined(separator: "、"))",
                    "Includes: "
                        + report.includes.joined(separator: ", ")
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if !report.structNames.isEmpty {
                Text(s.t(
                    "结构体：\(report.structNames.joined(separator: "、"))",
                    "Structs: "
                        + report.structNames.joined(separator: ", ")
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard()
    }

    private var entriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("入口函数", "Entry Points"),
                systemImage: "function"
            )
            if report.functions.isEmpty {
                emptyText(s.t(
                    "没有识别到 kernel / vertex / fragment 入口。"
                        + "去「模板」页签生成一份骨架，或在「源码」"
                        + "页签手写。",
                    "No kernel / vertex / fragment entry found. "
                        + "Generate a skeleton in Templates, or "
                        + "write one in Source."
                ))
            } else {
                ForEach(report.functions) { function in
                    entryRow(function)
                }
            }
        }
    }

    private func entryRow(
        _ function: MXMetalFunction
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: function.kind.systemImage)
                    .foregroundStyle(MXTheme.accent)
                Text(function.name)
                    .font(.subheadline.weight(.semibold))
                    .textSelection(.enabled)
                Text(function.kind.title(chinese: chinese))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !function.isDefinition {
                    Text(s.t("仅声明", "Declaration only"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Text(s.t(
                    "第 \(function.line) 行",
                    "Line \(function.line)"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Text(s.t(
                "返回 \(function.returnType.isEmpty ? "?" : function.returnType)"
                    + " · 参数 \(function.parameters.count) 个"
                    + " · 绑定 \(function.bindings.count) 处"
                    + (function.hasStageIn ? " · stage_in" : ""),
                "Returns "
                    + (function.returnType.isEmpty
                        ? "?" : function.returnType)
                    + " · \(function.parameters.count) parameters"
                    + " · \(function.bindings.count) bindings"
                    + (function.hasStageIn ? " · stage_in" : "")
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard(cornerRadius: 10)
    }

    private var bindingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("资源绑定", "Resource Bindings"),
                systemImage: "link"
            )
            if report.bindings.isEmpty {
                emptyText(s.t(
                    "没有 [[buffer]] / [[texture]] / "
                        + "[[sampler]] 绑定。入口若需要外部资源，"
                        + "在参数上写绑定属性，Swift 侧用相同"
                        + "index 送入。",
                    "No [[buffer]] / [[texture]] / [[sampler]] "
                        + "bindings. Add binding attributes to "
                        + "entry parameters and feed them from "
                        + "Swift with the same index."
                ))
            } else {
                ForEach(report.bindings) { binding in
                    bindingRow(binding)
                }
            }
        }
    }

    private func bindingRow(
        _ binding: MXMetalBinding
    ) -> some View {
        HStack(spacing: 8) {
            Text("[[\(binding.kind.rawValue)"
                + "(\(binding.index.map { String($0) } ?? "?"))]]")
                .font(MXTheme.codeFont(size: 12))
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(binding.parameterName ?? s.t(
                    "（未命名参数）", "(unnamed parameter)"
                ))
                .font(.subheadline)
                Text(s.t(
                    "\(binding.functionName) · "
                        + "\(binding.kind.title(chinese: true))"
                        + " · 第 \(binding.line) 行",
                    "\(binding.functionName) · "
                        + "\(binding.kind.title(chinese: false))"
                        + " · line \(binding.line)"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard(cornerRadius: 10)
    }

    private var issuesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("检查结论", "Findings"),
                systemImage: "checklist"
            )
            if report.issues.isEmpty {
                Label(
                    s.t("没有错误或警告。注意这只是静态检查，"
                            + "不等于已编译运行。",
                        "No errors or warnings. Remember this is "
                            + "a static check, not a compile or run."),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.green)
            } else {
                ForEach(report.issues) { issue in
                    issueRow(issue)
                }
            }
        }
    }

    private func issueRow(_ issue: MXMetalIssue) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: issue.severity.systemImage)
                .foregroundStyle(severityColor(issue.severity))
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.message(chinese: chinese))
                    .font(.subheadline)
                    .textSelection(.enabled)
                Text(issue.severity.title(chinese: chinese)
                    + " · " + issue.code.rawValue
                    + (issue.line.map {
                        s.t(" · 第 \($0) 行", " · line \($0)")
                    } ?? ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard(cornerRadius: 10)
    }

    private func severityColor(
        _ severity: MXMetalIssueSeverity
    ) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info: return .blue
        }
    }

    private var crossCheckSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("与 Swift 交叉检查", "Cross-check with Swift"),
                systemImage: "arrow.left.arrow.right"
            )
            Text(s.t(
                "把调用方的 Swift 源码贴进来，核对 "
                    + "makeFunction(name:) 的入口名与 "
                    + "setVertexBuffer / setFragmentTexture / "
                    + "setBuffer 等 index 是否与本文件对得上。"
                    + "只在本页内存里比对，不保存。",
                "Paste the calling Swift source to verify that "
                    + "makeFunction(name:) entries and the "
                    + "index: values in setVertexBuffer / "
                    + "setFragmentTexture / setBuffer match this "
                    + "file. Compared in memory only, not saved."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            TextEditor(text: $swiftSource)
                .font(MXTheme.codeFont(size: 12))
                .frame(height: 120)
                .scrollContentBackground(.hidden)
                .padding(6)
                .mxGlassCard(cornerRadius: 10)
                .accessibilityLabel(s.t(
                    "Swift 源码（交叉检查用）",
                    "Swift source for cross-check"
                ))
            crossCheckResult
        }
    }

    @ViewBuilder
    private var crossCheckResult: some View {
        if swiftSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty {
            emptyText(s.t(
                "尚未贴入 Swift 源码。",
                "No Swift source pasted yet."
            ))
        } else if crossIssues.isEmpty {
            Label(
                s.t("入口名与绑定索引两边对得上。",
                    "Entry names and binding indices match."),
                systemImage: "checkmark.circle.fill"
            )
            .font(.subheadline)
            .foregroundStyle(.green)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(crossIssues) { issue in
                    issueRow(issue)
                }
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("iOS 16 与 Metal 说明",
                    "iOS 16 & Metal Notes"),
                systemImage: "book"
            )
            ForEach(MXMetalShaderHonesty.notes) { note in
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.title(chinese: chinese))
                        .font(.subheadline.weight(.semibold))
                    Text(note.body(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mxGlassCard(cornerRadius: 10)
            }
        }
    }

    // MARK: 模板页签

    private var templatesTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                honestBanner
                templateOptionsCard
                templatePickerCard
                templatePreviewCard
                templateActions
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var templateOptionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(
                s.t("模板选项", "Template Options"),
                systemImage: "slider.horizontal.3"
            )
            HStack(spacing: 8) {
                Text(s.t("基础名", "Base name"))
                    .font(.subheadline)
                TextField("Triangle", text: $baseName)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            Text(s.t(
                "入口名：\(options.vertexFunctionName) / "
                    + "\(options.fragmentFunctionName) / "
                    + "\(options.kernelFunctionName)"
                    + "（基础名会被清洗成合法标识符）",
                "Entries: \(options.vertexFunctionName) / "
                    + "\(options.fragmentFunctionName) / "
                    + "\(options.kernelFunctionName) "
                    + "(the base name is sanitized into a "
                    + "valid identifier)"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            Toggle(
                s.t("片段带纹理 + 采样器绑定",
                    "Fragment texture + sampler bindings"),
                isOn: $includeTexture
            )
            .font(.subheadline)
            Toggle(
                s.t("片段带 uniform 缓冲区",
                    "Fragment uniform buffer"),
                isOn: $includeUniformBuffer
            )
            .font(.subheadline)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard()
    }

    private var templatePickerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("选择模板", "Choose a Template"),
                systemImage: "doc.on.doc"
            )
            ForEach(MXMetalTemplateKind.allCases) { kind in
                templateKindRow(kind)
            }
        }
    }

    private func templateKindRow(
        _ kind: MXMetalTemplateKind
    ) -> some View {
        Button {
            selectedTemplate = kind
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selectedTemplate == kind
                    ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(MXTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title(chinese: chinese))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(kind.detail(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                    Text(kind.suggestedFileName(options: options))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mxGlassCard(cornerRadius: 10)
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(selectedTemplate == kind)
    }

    private var templatePreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(
                s.t("预览", "Preview"),
                systemImage: "eye"
            )
            ScrollView([.vertical, .horizontal]) {
                Text(selectedTemplate.source(options: options))
                    .font(MXTheme.codeFont(size: 12))
                    .textSelection(.enabled)
                    .frame(
                        maxWidth: .infinity,
                        alignment: .leading
                    )
                    .padding(10)
            }
            .frame(height: 360)
            .mxGlassCard(cornerRadius: 10)
        }
    }

    private var templateActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string =
                        selectedTemplate.source(options: options)
                    message = s.t(
                        "模板源码已复制。",
                        "Template source copied."
                    )
                } label: {
                    Label(
                        s.t("复制源码", "Copy Source"),
                        systemImage: "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
                Button {
                    createFileFromTemplate()
                } label: {
                    Label(
                        s.t("在项目里新建文件",
                            "Create File in Project"),
                        systemImage: "doc.badge.plus"
                    )
                }
                .buttonStyle(.borderedProminent)
            }
            if selectedTemplate.isMetalSource {
                Button(role: .destructive) {
                    showReplaceConfirm = true
                } label: {
                    Label(
                        s.t("用模板替换当前文件",
                            "Replace Current File with Template"),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .buttonStyle(.bordered)
            } else {
                Text(s.t(
                    "Swift 骨架请用「在项目里新建文件」或复制，"
                        + "不要覆盖 .metal 文件。",
                    "Create the Swift skeleton as a new file or "
                        + "copy it; do not overwrite the .metal "
                        + "file with it."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 源码页签

    private var sourceTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(report.summary(chinese: chinese))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            TextEditor(text: $node.content)
                .font(MXTheme.codeFont(size: 13))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
                .accessibilityLabel(s.t(
                    "Metal 源码编辑器", "Metal source editor"
                ))
        }
    }

    // MARK: 动作与小件

    private func createFileFromTemplate() {
        let fileName = selectedTemplate.suggestedFileName(
            options: options
        )
        let directory = (node.relativePath as NSString)
            .deletingLastPathComponent
        let path = directory.isEmpty
            ? fileName : "\(directory)/\(fileName)"
        let created = store.addFile(
            path: path,
            content: selectedTemplate.source(options: options),
            templateTitle: selectedTemplate.title(
                chinese: chinese
            )
        )
        if created {
            message = s.t(
                "已新建 \(path)。注意：.metal 文件还要构建"
                    + "后端编成 metallib 才能被 Swift 加载。",
                "Created \(path). Note: the .metal file still "
                    + "needs the build backend to compile it "
                    + "into a metallib before Swift can load it."
            )
        } else {
            message = store.lastError ?? s.t(
                "新建失败，可能已有同名文件。换个基础名再试。",
                "Creation failed; a file with that name may "
                    + "already exist. Try another base name."
            )
            store.lastError = nil
        }
    }

    private func replaceCurrentFile() {
        node.content = selectedTemplate.source(options: options)
        store.save(node)
        tab = 0
        message = s.t(
            "已用模板替换并保存 \(node.name)，检查结论已更新。",
            "Replaced and saved \(node.name) from the "
                + "template; findings are refreshed."
        )
    }

    private func sectionTitle(
        _ title: String, systemImage: String
    ) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mxGlassCard(cornerRadius: 10)
    }
}

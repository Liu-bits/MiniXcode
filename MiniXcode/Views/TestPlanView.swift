import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Test Plan (.xctestplan) 编辑页（独立页，待统一接线）。
///
/// 数据来自 MXTestPlan 纯逻辑：解析/生成官方 JSON 子集、
/// 校验、与已发现测试的映射。接线方式（后续统一做）：
/// 传 projectName、store.fileSnapshots、已发现用例
/// （TestDiscovery.discover / testRunner.discovered），
/// onSave 把 (路径, JSON) 写回项目（如
/// store.writeProjectFile(path:content:)）；不传 onSave
/// 时只能复制/导出文件，界面明说。
///
/// 诚实边界：本地没有编译器/测试运行后端，这里编辑的
/// sanitizer、覆盖率、超时、重复、随机顺序都不能真跑，
/// 要在真 Xcode / xcodebuild / Actions 上才生效；
/// 子集之外的官方字段原样保留但改不了；新建计划的
/// target 没有 identifier，导入 Xcode 可能要重选 target。
struct TestPlanPane: View {
    var projectName: String
    var files: [ProjectFileSnapshot]
    var discovered: [DiscoveredTestCase]
    var onSave: ((String, String) -> Bool)?

    @EnvironmentObject private var settings: AppSettings

    @State private var plan: MXTestPlan
    @State private var planPath: String
    /// nil = Shared Settings（defaultOptions），否则 configuration id。
    @State private var selectedScopeID: String?
    @State private var selectedTargetName: String?
    @State private var newTargetName = ""
    @State private var message: String?
    @State private var copied = false
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var showPasteImport = false
    @State private var pasteText = ""
    @State private var pasteError: String?

    init(
        projectName: String,
        files: [ProjectFileSnapshot] = [],
        discovered: [DiscoveredTestCase] = [],
        onSave: ((String, String) -> Bool)? = nil
    ) {
        self.projectName = projectName
        self.files = files
        self.discovered = discovered
        self.onSave = onSave
        let candidate = MXTestPlanDiscovery.find(in: files)
            .first { $0.plan != nil }
        if let candidate, let existing = candidate.plan {
            _plan = State(initialValue: existing)
            _planPath = State(initialValue: candidate.path)
        } else {
            _plan = State(initialValue: MXTestPlanDiscovery
                .makeDefaultPlan(
                    projectName: projectName, discovered: discovered
                ))
            _planPath = State(initialValue: MXTestPlanCodec
                .suggestedFileName(projectName: projectName))
        }
        _selectedTargetName = State(
            initialValue: nil
        )
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    private var issues: [MXTestPlanIssue] {
        MXTestPlanValidator.validate(plan, discovered: discovered)
    }

    private var mapping: MXTestPlanMappingReport {
        MXTestPlanMapping.map(plan: plan, discovered: discovered)
    }

    private var jsonText: String {
        (try? MXTestPlanCodec.jsonText(for: plan)) ?? "{}"
    }

    private var selectedConfiguration: MXTestPlanConfiguration? {
        guard let selectedScopeID else { return nil }
        return plan.configurations.first { $0.id == selectedScopeID }
    }

    private var optionsBinding: Binding<MXTestPlanOptions> {
        Binding(
            get: {
                selectedConfiguration?.options ?? plan.defaultOptions
            },
            set: { newValue in
                if let id = selectedScopeID,
                   let index = plan.configurations.firstIndex(
                       where: { $0.id == id }
                   ) {
                    plan.configurations[index].options = newValue
                } else {
                    plan.defaultOptions = newValue
                }
                copied = false
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            controlsBar
            Divider()
            List {
                honestBannerSection
                configurationsSection
                optionsSections
                testTargetsSection
                mappingSection
                validationSection
                jsonSection
            }
            .listStyle(.insetGrouped)
        }
        .onAppear {
            if selectedTargetName == nil {
                selectedTargetName = plan.testTargets.first?.target.name
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: Self.importableTypes,
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .fileExporter(
            isPresented: $showExporter,
            document: MXTestPlanDocument(
                data: Data(jsonText.utf8)
            ),
            contentType: Self.exportType,
            defaultFilename: (planPath as NSString).lastPathComponent
        ) { result in
            if case .failure(let error) = result {
                message = error.localizedDescription
            }
        }
        .sheet(isPresented: $showPasteImport) {
            pasteImportSheet
        }
        .alert(
            s.t("Test Plan", "Test Plan"),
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

    private static var importableTypes: [UTType] {
        var types: [UTType] = [.json, .plainText]
        if let planType = UTType(filenameExtension: "xctestplan") {
            types.insert(planType, at: 0)
        }
        return types
    }

    private static var exportType: UTType {
        UTType(filenameExtension: "xctestplan") ?? .json
    }

    // MARK: 顶部操作

    private var controlsBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checklist")
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                TextField(
                    s.t("计划文件路径", "Plan file path"),
                    text: $planPath
                )
                .font(.subheadline.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                if issues.contains(where: { $0.severity == .error }) {
                    Label(
                        "\(issues.filter { $0.severity == .error }.count)",
                        systemImage: "xmark.octagon.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
                    .accessibilityLabel(s.t(
                        "有校验错误", "Validation errors"
                    ))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    controlButtons
                }
            }
        }
        .padding(12)
        .mxGlassBar()
    }

    @ViewBuilder
    private var controlButtons: some View {
        if let onSave {
            Button {
                if onSave(planPath, jsonText) {
                    message = s.t(
                        "已保存到项目：\(planPath)",
                        "Saved to project: \(planPath)"
                    )
                } else {
                    message = s.t(
                        "保存失败，原因见项目页提示。",
                        "Save failed; see the project page."
                    )
                }
            } label: {
                Label(s.t("保存到项目", "Save to Project"),
                      systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        Button { showExporter = true } label: {
            Label(s.t("导出文件", "Export"),
                  systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button { showImporter = true } label: {
            Label(s.t("导入文件", "Import File"),
                  systemImage: "folder")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button {
            pasteText = ""
            pasteError = nil
            showPasteImport = true
        } label: {
            Label(s.t("粘贴导入", "Paste JSON"),
                  systemImage: "doc.on.clipboard")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button {
            UIPasteboard.general.string = jsonText
            copied = true
        } label: {
            Label(
                copied ? s.t("已复制", "Copied")
                    : s.t("复制 JSON", "Copy JSON"),
                systemImage: copied ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button {
            UIPasteboard.general.string = plan.textReport(
                chinese: chinese, discovered: discovered
            )
            copied = true
        } label: {
            Label(s.t("复制报告", "Copy Report"),
                  systemImage: "list.clipboard")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button { reloadFromProject() } label: {
            Label(s.t("载入项目内计划", "Load from Project"),
                  systemImage: "arrow.clockwise")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button { makeDefault() } label: {
            Label(s.t("按已发现用例新建", "New from Discovered"),
                  systemImage: "plus.circle")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func reloadFromProject() {
        let candidates = MXTestPlanDiscovery.find(in: files)
        if let candidate = candidates.first(where: { $0.plan != nil }),
           let existing = candidate.plan {
            plan = existing
            planPath = candidate.path
            selectedScopeID = nil
            selectedTargetName = plan.testTargets.first?.target.name
            message = s.t(
                "已载入 \(candidate.path)。",
                "Loaded \(candidate.path)."
            )
        } else if let broken = candidates.first {
            message = s.t(
                "项目里的 \(broken.path) 解析失败："
                    + (broken.errorMessage ?? ""),
                "Could not parse \(broken.path): "
                    + (broken.errorMessage ?? "")
            )
        } else {
            message = s.t(
                "项目里还没有 .xctestplan 文件，当前是新建的默认计划。",
                "No .xctestplan in the project yet; "
                    + "showing a new default plan."
            )
        }
    }

    private func makeDefault() {
        plan = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: projectName, discovered: discovered
        )
        planPath = MXTestPlanCodec.suggestedFileName(
            projectName: projectName
        )
        selectedScopeID = nil
        selectedTargetName = plan.testTargets.first?.target.name
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let data = try Data(contentsOf: url)
                plan = try MXTestPlanCodec.parse(data: data)
                planPath = url.lastPathComponent
                selectedScopeID = nil
                selectedTargetName = plan.testTargets.first?.target.name
                message = s.t(
                    "已导入 \(url.lastPathComponent)，"
                        + "校验结果见下方。",
                    "Imported \(url.lastPathComponent); "
                        + "see validation below."
                )
            } catch let error as MXTestPlanError {
                message = error.message(chinese: chinese)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private var pasteImportSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text(s.t(
                    "把 .xctestplan 的 JSON 粘贴进来。子集之外的"
                        + "官方字段会原样保留，导出时不丢。",
                    "Paste .xctestplan JSON. Fields outside the "
                        + "supported subset are preserved verbatim."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                TextEditor(text: $pasteText)
                    .font(.caption.monospaced())
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                Color.secondary.opacity(0.3)
                            )
                    )
                if let pasteError {
                    Label(pasteError,
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(
                            maxWidth: .infinity, alignment: .leading
                        )
                }
            }
            .padding()
            .navigationTitle(s.t("粘贴导入", "Paste JSON"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) {
                        showPasteImport = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("导入", "Import")) {
                        do {
                            plan = try MXTestPlanCodec.parse(
                                text: pasteText
                            )
                            selectedScopeID = nil
                            selectedTargetName = plan.testTargets
                                .first?.target.name
                            showPasteImport = false
                        } catch let error as MXTestPlanError {
                            pasteError = error.message(
                                chinese: chinese
                            )
                        } catch {
                            pasteError = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    // MARK: 诚实边界

    private var honestBannerSection: some View {
        Section {
            Label {
                Text(s.t(
                    "本地不能真跑：MiniXcode 没有编译器/测试运行"
                        + "后端，sanitizer、覆盖率、超时、重复、"
                        + "随机顺序在这里只是按官方 .xctestplan "
                        + "JSON 写出，要在真 Xcode / xcodebuild / "
                        + "GitHub Actions 上才生效。编辑的是官方"
                        + "字段子集，子集之外的字段原样保留但改"
                        + "不了；新建计划的 target 没有 identifier，"
                        + "导入 Xcode 可能要重新选一次 target。"
                        + (onSave == nil
                            ? "当前未接保存通道，只能复制/导出。"
                            : ""),
                    "Cannot run locally: MiniXcode has no compiler "
                        + "or test-runner backend, so sanitizers, "
                        + "coverage, timeouts, repetitions and "
                        + "random order are only written as "
                        + "official .xctestplan JSON and take "
                        + "effect in Xcode / xcodebuild / Actions. "
                        + "This edits a subset of official fields; "
                        + "others are preserved verbatim but not "
                        + "editable here. New targets have no "
                        + "identifier; Xcode may ask you to "
                        + "re-select them."
                        + (onSave == nil
                            ? " No save channel is wired yet; "
                                + "copy/export only."
                            : "")
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.indigo)
            }
        }
    }

    // MARK: Configurations

    private var configurationsSection: some View {
        Section {
            scopeRow(
                title: s.t("Shared Settings（共同底）",
                           "Shared Settings"),
                subtitle: "defaultOptions",
                isSelected: selectedScopeID == nil
            ) {
                selectedScopeID = nil
            }
            ForEach(
                Array(plan.configurations.enumerated()),
                id: \.offset
            ) { _, configuration in
                scopeRow(
                    title: configuration.name,
                    subtitle: configuration.id,
                    isSelected: selectedScopeID == configuration.id
                ) {
                    selectedScopeID = configuration.id
                }
            }
            if let configuration = selectedConfiguration {
                HStack(spacing: 8) {
                    TextField(
                        s.t("配置名", "Configuration name"),
                        text: Binding(
                            get: { configuration.name },
                            set: { newName in
                                if let index = plan.configurations
                                    .firstIndex(where: {
                                        $0.id == configuration.id
                                    }) {
                                    plan.configurations[index].name =
                                        newName
                                }
                            }
                        )
                    )
                    .autocorrectionDisabled()
                    Button {
                        selectedScopeID = plan.duplicateConfiguration(
                            id: configuration.id
                        )
                    } label: {
                        Image(systemName: "plus.square.on.square")
                    }
                    .accessibilityLabel(s.t(
                        "复制这个配置", "Duplicate configuration"
                    ))
                    Button(role: .destructive) {
                        if plan.removeConfiguration(
                            id: configuration.id
                        ) {
                            selectedScopeID = nil
                        } else {
                            message = s.t(
                                "至少保留一个 configuration。",
                                "Keep at least one configuration."
                            )
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(s.t(
                        "删除这个配置", "Delete configuration"
                    ))
                }
            }
            Button {
                selectedScopeID = plan.addConfiguration()
            } label: {
                Label(s.t("新增 configuration",
                          "Add Configuration"),
                      systemImage: "plus.circle")
            }
        } header: {
            HStack {
                Text(s.t("Configurations（同一批测试换条件跑）",
                         "Configurations"))
                Spacer()
                Text("\(plan.configurations.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "下面编辑的是当前选中范围：Shared Settings 是所有"
                    + "配置的共同底，单个 configuration 里没写的"
                    + "字段继承它。生效值 = Shared 叠上配置自己的。",
                "Below edits the selected scope. Shared Settings "
                    + "are the common base; unset fields in a "
                    + "configuration inherit from it."
            ))
        }
    }

    private func scopeRow(
        title: String, subtitle: String, isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isSelected
                    ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(
                        isSelected ? Color.indigo : Color.secondary
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(
                            isSelected ? .semibold : .regular
                        ))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(isSelected)
    }

    // MARK: Options 编辑（按组拆 section，每组 ≤10 行）

    @ViewBuilder
    private var optionsSections: some View {
        localizationCoverageSection
        sanitizerSection
        executionSection
        attachmentSection
        environmentSection
        argumentsSection
        expansionSection
    }

    private var scopeTitle: String {
        selectedConfiguration?.name
            ?? s.t("Shared Settings", "Shared Settings")
    }

    private func triStateRow(
        title: String,
        value: Binding<Bool?>
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline)
            Spacer(minLength: 0)
            Picker(title, selection: Binding(
                get: { value.wrappedValue.map { $0 ? 1 : 0 } ?? -1 },
                set: { value.wrappedValue = $0 < 0 ? nil : $0 == 1 }
            )) {
                Text(selectedScopeID == nil
                    ? s.t("未设置", "Unset")
                    : s.t("继承", "Inherit")).tag(-1)
                Text(s.t("关", "Off")).tag(0)
                Text(s.t("开", "On")).tag(1)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 190)
            .labelsHidden()
            .accessibilityLabel(title)
        }
    }

    private func optionalTextRow(
        title: String, placeholder: String,
        value: Binding<String?>
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline)
            Spacer(minLength: 0)
            TextField(placeholder, text: Binding(
                get: { value.wrappedValue ?? "" },
                set: {
                    let trimmed = $0.trimmingCharacters(
                        in: .whitespaces
                    )
                    value.wrappedValue = trimmed.isEmpty ? nil : $0
                }
            ))
            .font(.subheadline.monospaced())
            .multilineTextAlignment(.trailing)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .frame(maxWidth: 170)
        }
    }

    private var localizationCoverageSection: some View {
        Section {
            optionalTextRow(
                title: s.t("应用语言 language", "Language"),
                placeholder: "zh-Hans / en",
                value: optionsBinding.language
            )
            optionalTextRow(
                title: s.t("应用地区 region", "Region"),
                placeholder: "CN / US",
                value: optionsBinding.region
            )
            triStateRow(
                title: s.t("代码覆盖率 codeCoverage",
                           "Code Coverage"),
                value: optionsBinding.codeCoverage
            )
            ForEach(
                Array((optionsBinding.codeCoverageTargets
                    .wrappedValue ?? []).enumerated()),
                id: \.offset
            ) { _, ref in
                HStack(spacing: 8) {
                    Label(ref.name, systemImage: "scope")
                        .font(.subheadline.monospaced())
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        var targets = optionsBinding
                            .codeCoverageTargets.wrappedValue ?? []
                        targets.removeAll { $0.id == ref.id }
                        optionsBinding.codeCoverageTargets
                            .wrappedValue = targets.isEmpty
                            ? nil : targets
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel(s.t(
                        "移除覆盖率目标", "Remove coverage target"
                    ))
                }
            }
            Button {
                var targets = optionsBinding.codeCoverageTargets
                    .wrappedValue ?? []
                guard !targets.contains(where: {
                    $0.name == projectName
                }) else {
                    message = s.t(
                        "覆盖率目标已包含 \(projectName)。",
                        "Coverage targets already include "
                            + projectName + "."
                    )
                    return
                }
                targets.append(MXTestPlanTargetRef(
                    name: projectName,
                    containerPath: "container:\(projectName).xcodeproj"
                ))
                optionsBinding.codeCoverageTargets.wrappedValue = targets
            } label: {
                Label(s.t("加覆盖率目标（默认项目名，可在 JSON 改）",
                          "Add Coverage Target"),
                      systemImage: "plus.circle")
            }
        } header: {
            Text("\(scopeTitle) · "
                + s.t("语言 / 地区 / 覆盖率",
                      "Language / Region / Coverage"))
        } footer: {
            Text(s.t(
                "覆盖率目标不列 = 统计全部；列了就只统计列出的。"
                    + "覆盖率开着会拖慢测试，本地也不能真统计。",
                "No coverage targets means all targets. "
                    + "Coverage slows tests and cannot be "
                    + "measured locally."
            ))
        }
    }

    private var sanitizerSection: some View {
        Section {
            triStateRow(
                title: "Address Sanitizer",
                value: optionsBinding.addressSanitizerEnabled
            )
            triStateRow(
                title: "Thread Sanitizer",
                value: optionsBinding.threadSanitizerEnabled
            )
            triStateRow(
                title: "Undefined Behavior Sanitizer",
                value: optionsBinding
                    .undefinedBehaviorSanitizerEnabled
            )
            triStateRow(
                title: "Main Thread Checker",
                value: optionsBinding.mainThreadCheckerEnabled
            )
            triStateRow(
                title: "Performance Antipattern Checker",
                value: optionsBinding
                    .performanceAntipatternCheckerEnabled
            )
        } header: {
            Text("\(scopeTitle) · "
                + s.t("Sanitizer / 运行时检查",
                      "Sanitizers / Runtime Checks"))
        } footer: {
            Text(s.t(
                "ASan 与 TSan 不能同时开（校验会拦，含 Shared "
                    + "叠加）。Sanitizer 要重新编译插桩，本地"
                    + "没有编译后端、跑不起来，导出后在 Xcode "
                    + "上才生效。",
                "ASan and TSan cannot both be on. Sanitizers "
                    + "need instrumented builds; they only take "
                    + "effect in Xcode after export."
            ))
        }
    }

    private var executionSection: some View {
        Section {
            Picker(
                s.t("执行顺序", "Execution Order"),
                selection: Binding(
                    get: {
                        optionsBinding.testExecutionOrdering
                            .wrappedValue?.rawValue ?? ""
                    },
                    set: {
                        optionsBinding.testExecutionOrdering
                            .wrappedValue = $0.isEmpty
                            ? nil
                            : MXTestExecutionOrdering(rawValue: $0)
                    }
                )
            ) {
                Text(selectedScopeID == nil
                    ? s.t("未设置（字母顺序）", "Unset (alphabetical)")
                    : s.t("继承", "Inherit")).tag("")
                Text(MXTestExecutionOrdering.alphabetical
                    .title(chinese: chinese)).tag("alphabetical")
                Text(MXTestExecutionOrdering.random
                    .title(chinese: chinese)).tag("random")
            }
            Picker(
                s.t("重复模式", "Repetition Mode"),
                selection: Binding(
                    get: {
                        optionsBinding.testRepetitionMode
                            .wrappedValue?.rawValue ?? ""
                    },
                    set: {
                        optionsBinding.testRepetitionMode
                            .wrappedValue = $0.isEmpty
                            ? nil
                            : MXTestRepetitionMode(rawValue: $0)
                    }
                )
            ) {
                Text(selectedScopeID == nil
                    ? s.t("未设置（不重复）", "Unset (no repetition)")
                    : s.t("继承", "Inherit")).tag("")
                Text(MXTestRepetitionMode.retryOnFailure
                    .title(chinese: chinese)).tag("retryOnFailure")
                Text(MXTestRepetitionMode.untilFailure
                    .title(chinese: chinese)).tag("untilFailure")
                Text(MXTestRepetitionMode.fixedRepetitions
                    .title(chinese: chinese)).tag("fixedRepetitions")
            }
            optionalStepperRow(
                title: s.t("最大重复次数", "Maximum Repetitions"),
                value: optionsBinding.maximumTestRepetitions,
                range: 1...20, step: 1, defaultValue: 3,
                suffix: s.t("次", "×")
            )
            triStateRow(
                title: s.t("测试超时 testTimeoutsEnabled",
                           "Test Timeouts"),
                value: optionsBinding.testTimeoutsEnabled
            )
            optionalStepperRow(
                title: s.t("默认时限", "Default Allowance"),
                value: optionsBinding
                    .defaultTestExecutionTimeAllowance,
                range: 60...3600, step: 60, defaultValue: 600,
                suffix: s.t("秒", "s")
            )
            optionalStepperRow(
                title: s.t("时限上限", "Maximum Allowance"),
                value: optionsBinding
                    .maximumTestExecutionTimeAllowance,
                range: 60...7200, step: 60, defaultValue: 1800,
                suffix: s.t("秒", "s")
            )
        } header: {
            Text("\(scopeTitle) · "
                + s.t("顺序 / 重复 / 超时",
                      "Order / Repetition / Timeouts"))
        } footer: {
            Text(s.t(
                "随机顺序能暴露用例间依赖；失败重试能掩盖 flaky，"
                    + "别当修好。时限按分钟向上取整，没开超时"
                    + "开关时写时限不生效（校验会提醒）。",
                "Random order exposes inter-test dependencies; "
                    + "retry-on-failure can mask flakiness. "
                    + "Allowances round up to whole minutes and "
                    + "need the timeout switch on."
            ))
        }
    }

    private func optionalStepperRow(
        title: String, value: Binding<Int?>,
        range: ClosedRange<Int>, step: Int,
        defaultValue: Int, suffix: String
    ) -> some View {
        HStack(spacing: 8) {
            Toggle(title, isOn: Binding(
                get: { value.wrappedValue != nil },
                set: { value.wrappedValue = $0 ? defaultValue : nil }
            ))
            .font(.subheadline)
            if let current = value.wrappedValue {
                Stepper(
                    "\(current)\(suffix)",
                    value: Binding(
                        get: { current },
                        set: { value.wrappedValue = $0 }
                    ),
                    in: range, step: step
                )
                .font(.subheadline.monospaced())
                .fixedSize()
            }
        }
    }

    private var attachmentSection: some View {
        Section {
            Picker(
                s.t("自动截屏格式", "Screen Capture Format"),
                selection: Binding(
                    get: {
                        optionsBinding.preferredScreenCaptureFormat
                            .wrappedValue?.rawValue ?? ""
                    },
                    set: {
                        optionsBinding.preferredScreenCaptureFormat
                            .wrappedValue = $0.isEmpty
                            ? nil
                            : MXScreenCaptureFormat(rawValue: $0)
                    }
                )
            ) {
                Text(s.t("未设置 / 继承", "Unset / Inherit")).tag("")
                Text(MXScreenCaptureFormat.screenshot
                    .title(chinese: chinese)).tag("screenshot")
                Text(MXScreenCaptureFormat.video
                    .title(chinese: chinese)).tag("video")
            }
            lifetimePicker(
                title: s.t("系统附件保留", "System Attachments"),
                value: optionsBinding.systemAttachmentLifetime
            )
            lifetimePicker(
                title: s.t("用户附件保留", "User Attachments"),
                value: optionsBinding.userAttachmentLifetime
            )
        } header: {
            Text("\(scopeTitle) · "
                + s.t("截屏 / 附件", "Capture / Attachments"))
        } footer: {
            Text(s.t(
                "主要影响 UI 测试的自动截图/录屏保留多久；"
                    + "本地不跑 UI 测试，这里只写字段。",
                "Mainly controls UI-test capture retention; "
                    + "this only writes the fields."
            ))
        }
    }

    private func lifetimePicker(
        title: String, value: Binding<MXAttachmentLifetime?>
    ) -> some View {
        Picker(title, selection: Binding(
            get: { value.wrappedValue?.rawValue ?? "" },
            set: {
                value.wrappedValue = $0.isEmpty
                    ? nil : MXAttachmentLifetime(rawValue: $0)
            }
        )) {
            Text(s.t("未设置 / 继承", "Unset / Inherit")).tag("")
            Text(MXAttachmentLifetime.keepAlways
                .title(chinese: chinese)).tag("keepAlways")
            Text(MXAttachmentLifetime.deleteOnSuccess
                .title(chinese: chinese)).tag("deleteOnSuccess")
            Text(MXAttachmentLifetime.keepNever
                .title(chinese: chinese)).tag("keepNever")
        }
    }

    private var environmentSection: some View {
        Section {
            ForEach(environmentBinding) { $entry in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { entry.isEnabled },
                        set: { entry.enabled = $0 }
                    ))
                    .labelsHidden()
                    .accessibilityLabel(s.t(
                        "启用 \(entry.key)", "Enable \(entry.key)"
                    ))
                    TextField("KEY", text: $entry.key)
                        .font(.subheadline.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Text("=").foregroundStyle(.secondary)
                    TextField(
                        s.t("值", "Value"), text: $entry.value
                    )
                    .font(.subheadline.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    Button(role: .destructive) {
                        removeEnvironment(id: entry.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel(s.t(
                        "删除环境变量", "Delete variable"
                    ))
                }
            }
            Button {
                var entries = environmentBinding.wrappedValue
                entries.append(MXTestPlanEnvironmentEntry(
                    key: "NEW_VARIABLE", value: ""
                ))
                environmentBinding.wrappedValue = entries
            } label: {
                Label(s.t("加环境变量", "Add Variable"),
                      systemImage: "plus.circle")
            }
        } header: {
            Text("\(scopeTitle) · "
                + s.t("环境变量", "Environment Variables"))
        } footer: {
            Text(s.t(
                "值里可用 $(变量名) 引用构建变量，展开目标见"
                    + "下方。别把密钥写进计划文件，它会进版本库。",
                "Values may reference $(VAR) build settings. "
                    + "Do not put secrets in the plan file."
            ))
        }
    }

    private var environmentBinding
        : Binding<[MXTestPlanEnvironmentEntry]>
    {
        Binding(
            get: {
                optionsBinding.environmentVariableEntries
                    .wrappedValue ?? []
            },
            set: {
                optionsBinding.environmentVariableEntries
                    .wrappedValue = $0.isEmpty ? nil : $0
            }
        )
    }

    private func removeEnvironment(id: UUID) {
        var entries = environmentBinding.wrappedValue
        entries.removeAll { $0.id == id }
        environmentBinding.wrappedValue = entries
    }

    private var argumentsSection: some View {
        Section {
            ForEach(argumentsBinding) { $entry in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { entry.isEnabled },
                        set: { entry.enabled = $0 }
                    ))
                    .labelsHidden()
                    .accessibilityLabel(s.t(
                        "启用参数", "Enable argument"
                    ))
                    TextField("-Argument", text: $entry.argument)
                        .font(.subheadline.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button(role: .destructive) {
                        removeArgument(id: entry.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel(s.t(
                        "删除参数", "Delete argument"
                    ))
                }
            }
            Button {
                var entries = argumentsBinding.wrappedValue
                entries.append(MXTestPlanArgumentEntry(
                    argument: "-NewArgument"
                ))
                argumentsBinding.wrappedValue = entries
            } label: {
                Label(s.t("加启动参数", "Add Argument"),
                      systemImage: "plus.circle")
            }
        } header: {
            Text("\(scopeTitle) · "
                + s.t("启动参数", "Launch Arguments"))
        } footer: {
            Text(s.t(
                "传给被测 App 的命令行参数，如 -UITesting。"
                    + "本地不启动被测 App，这里只写字段。",
                "Arguments passed to the app under test, "
                    + "e.g. -UITesting. Fields only here."
            ))
        }
    }

    private var argumentsBinding: Binding<[MXTestPlanArgumentEntry]> {
        Binding(
            get: {
                optionsBinding.commandLineArgumentEntries
                    .wrappedValue ?? []
            },
            set: {
                optionsBinding.commandLineArgumentEntries
                    .wrappedValue = $0.isEmpty ? nil : $0
            }
        )
    }

    private func removeArgument(id: UUID) {
        var entries = argumentsBinding.wrappedValue
        entries.removeAll { $0.id == id }
        argumentsBinding.wrappedValue = entries
    }

    private var expansionSection: some View {
        Section {
            optionalTextRow(
                title: s.t("变量展开目标", "Variable Expansion"),
                placeholder: projectName,
                value: Binding(
                    get: {
                        optionsBinding.targetForVariableExpansion
                            .wrappedValue?.name
                    },
                    set: { newName in
                        guard let newName, !newName.isEmpty else {
                            optionsBinding
                                .targetForVariableExpansion
                                .wrappedValue = nil
                            return
                        }
                        var ref = optionsBinding
                            .targetForVariableExpansion.wrappedValue
                            ?? MXTestPlanTargetRef(
                                name: newName,
                                containerPath:
                                    "container:\(projectName).xcodeproj"
                            )
                        ref.name = newName
                        optionsBinding.targetForVariableExpansion
                            .wrappedValue = ref
                    }
                )
            )
            if !plan.preservedUnknownKeys.isEmpty {
                Label(
                    s.t(
                        "保留的未知官方字段："
                            + plan.preservedUnknownKeys
                                .joined(separator: ", "),
                        "Preserved unknown fields: "
                            + plan.preservedUnknownKeys
                                .joined(separator: ", ")
                    ),
                    systemImage: "archivebox"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("\(scopeTitle) · "
                + s.t("变量展开 / 保留字段",
                      "Expansion / Preserved Fields"))
        } footer: {
            Text(s.t(
                "环境变量/参数里的 $(...) 按这个 target 的构建"
                    + "设置展开。子集外字段导出时原样写回。",
                "$(...) expands against this target's build "
                    + "settings. Unknown fields round-trip "
                    + "verbatim."
            ))
        }
    }

    // MARK: Test Targets

    private var selectedTarget: MXTestPlanTestTarget? {
        plan.testTargets.first {
            $0.target.name == selectedTargetName
        } ?? plan.testTargets.first
    }

    private var testTargetsSection: some View {
        Section {
            ForEach(
                Array(plan.testTargets.enumerated()), id: \.offset
            ) { _, entry in
                scopeRow(
                    title: entry.target.name,
                    subtitle: targetSubtitle(entry),
                    isSelected: selectedTarget?.target.name
                        == entry.target.name
                ) {
                    selectedTargetName = entry.target.name
                }
            }
            if let entry = selectedTarget {
                Toggle(
                    s.t("可并行 parallelizable", "Parallelizable"),
                    isOn: Binding(
                        get: { entry.parallelizable ?? false },
                        set: { newValue in
                            updateTarget(entry) {
                                $0.parallelizable = newValue
                            }
                        }
                    )
                )
                HStack(spacing: 8) {
                    Button {
                        updateTarget(entry) {
                            $0.selectedTests = nil
                        }
                    } label: {
                        Label(s.t("全部包含（删 selectedTests）",
                                  "Include All"),
                              systemImage: "checkmark.circle")
                    }
                    .controlSize(.small)
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        plan.testTargets.removeAll {
                            $0.target.name == entry.target.name
                        }
                        selectedTargetName = plan.testTargets
                            .first?.target.name
                    } label: {
                        Label(s.t("删除 target", "Delete Target"),
                              systemImage: "trash")
                    }
                    .controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                TextField(
                    s.t("新 target 名，如 \(projectName)UITests",
                        "New target name"),
                    text: $newTargetName
                )
                .font(.subheadline.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                Button {
                    let name = newTargetName.trimmingCharacters(
                        in: .whitespaces
                    )
                    guard !name.isEmpty,
                          !plan.testTargets.contains(where: {
                              $0.target.name.lowercased()
                                  == name.lowercased()
                          }) else {
                        message = s.t(
                            "target 名为空或已存在。",
                            "Target name is empty or already exists."
                        )
                        return
                    }
                    plan.testTargets.append(MXTestPlanTestTarget(
                        target: MXTestPlanTargetRef(
                            name: name,
                            containerPath:
                                "container:\(projectName).xcodeproj"
                        ),
                        parallelizable: true
                    ))
                    selectedTargetName = name
                    newTargetName = ""
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .accessibilityLabel(s.t(
                    "新增 test target", "Add test target"
                ))
            }
        } header: {
            HStack {
                Text(s.t("Test Targets", "Test Targets"))
                Spacer()
                Text("\(plan.testTargets.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "selectedTests 不写 = 全部包含、新测试自动进来；"
                    + "写了就只跑清单里的。新建 target 没有 "
                    + "identifier，导入 Xcode 可能要重选。",
                "Omitting selectedTests includes everything, "
                    + "including new tests. New targets have no "
                    + "identifier; Xcode may ask to re-select."
            ))
        }
    }

    private func targetSubtitle(
        _ entry: MXTestPlanTestTarget
    ) -> String {
        let selected = entry.selectedTests.map {
            s.t("选中 \($0.count)", "selected \($0.count)")
        } ?? s.t("全部包含", "all included")
        let skipped = s.t(
            "跳过 \(entry.skippedTests?.count ?? 0)",
            "skipped \(entry.skippedTests?.count ?? 0)"
        )
        return "\(selected) · \(skipped)"
            + (entry.target.identifier == nil
                ? s.t(" · 无 identifier", " · no identifier")
                : "")
    }

    private func updateTarget(
        _ entry: MXTestPlanTestTarget,
        mutate: (inout MXTestPlanTestTarget) -> Void
    ) {
        guard let index = plan.testTargets.firstIndex(
            where: { $0.target.name == entry.target.name }
        ) else { return }
        mutate(&plan.testTargets[index])
    }

    // MARK: 与已发现用例映射

    private var mappingSection: some View {
        Section {
            if discovered.isEmpty {
                Text(s.t(
                    "项目里还没发现测试用例（XCTestCase 子类 / "
                        + "@Test 函数），映射无从对照。先写测试"
                        + "文件或导入带测试的项目。",
                    "No tests discovered yet, so there is "
                        + "nothing to map against."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if let entry = selectedTarget,
                      let targetMapping = mapping.targets.first(
                          where: { $0.targetName == entry.target.name }
                      ) {
                mappingSummary(targetMapping)
                ForEach(assignedTests(targetMapping)) { testCase in
                    mappingRow(testCase, entry: entry)
                }
                staleRows(targetMapping)
            }
            if !mapping.unassigned.isEmpty {
                Label(
                    s.t(
                        "\(mapping.unassigned.count) 个用例推断不出"
                            + " target（路径里没有 XxxTests 目录）："
                            + mapping.unassigned
                                .map(\.displayName)
                                .joined(separator: ", "),
                        "\(mapping.unassigned.count) tests could "
                            + "not be assigned to a target: "
                            + mapping.unassigned
                                .map(\.displayName)
                                .joined(separator: ", ")
                    ),
                    systemImage: "questionmark.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if mapping.staleCount > 0 {
                Button {
                    let removed = plan.pruneStaleIdentifiers(
                        discovered: discovered
                    )
                    message = s.t(
                        "已清理 \(removed) 条过期条目。",
                        "Pruned \(removed) stale entries."
                    )
                } label: {
                    Label(s.t("清理过期 selected/skipped 条目",
                              "Prune Stale Entries"),
                          systemImage: "wand.and.stars")
                }
            }
        } header: {
            HStack {
                Text(s.t("与已发现用例对照", "Discovered Tests"))
                Spacer()
                Text("\(mapping.includedCount)/\(discovered.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "归属靠路径推断（XxxTests 目录名；只有一个 "
                    + "target 时全部归它），不是真 target 关系。"
                    + "关掉开关 = 写进 skippedTests；若跳过的是"
                    + "整套件条目，恢复时同套件其它用例也会恢复。",
                "Assignment is inferred from paths, not real "
                    + "target membership. Turning a switch off "
                    + "writes it into skippedTests."
            ))
        }
    }

    private func mappingSummary(
        _ targetMapping: MXTestPlanTargetMapping
    ) -> some View {
        Label(
            s.t(
                "\(targetMapping.targetName)：会跑 "
                    + "\(targetMapping.included.count) · "
                    + "跳过/未选中 \(targetMapping.skipped.count) · "
                    + "过期条目 "
                    + "\(targetMapping.staleSelected.count + targetMapping.staleSkipped.count)",
                "\(targetMapping.targetName): included "
                    + "\(targetMapping.included.count) · skipped "
                    + "\(targetMapping.skipped.count) · stale "
                    + "\(targetMapping.staleSelected.count + targetMapping.staleSkipped.count)"
            ),
            systemImage: "checklist"
        )
        .font(.caption.weight(.medium))
        .foregroundStyle(.indigo)
    }

    private func assignedTests(
        _ targetMapping: MXTestPlanTargetMapping
    ) -> [DiscoveredTestCase] {
        var seen: Set<String> = []
        return (targetMapping.included + targetMapping.skipped)
            .filter { seen.insert($0.id).inserted }
            .sorted {
                if $0.suiteName != $1.suiteName {
                    return $0.suiteName < $1.suiteName
                }
                return $0.name < $1.name
            }
    }

    private func mappingRow(
        _ testCase: DiscoveredTestCase,
        entry: MXTestPlanTestTarget
    ) -> some View {
        let skipped = MXTestPlanMapping.isSkipped(
            testCase, in: entry
        )
        let included = MXTestPlanMapping.isIncluded(
            testCase, in: entry
        )
        return HStack(spacing: 10) {
            Image(systemName: included
                ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(
                    included ? Color.green : Color.secondary
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(testCase.displayName)
                    .font(.subheadline.monospaced())
                Text("\(testCase.filePath):\(testCase.line) · "
                    + testCase.framework.displayName
                    + (skipped
                        ? s.t(" · 已跳过", " · skipped")
                        : included
                            ? ""
                            : s.t(" · 未被 selectedTests 选中",
                                  " · not selected")))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(
                get: { !skipped },
                set: { _ in
                    _ = plan.toggleSkipped(
                        testCase, targetName: entry.target.name
                    )
                }
            ))
            .labelsHidden()
            .accessibilityLabel(s.t(
                "运行 \(testCase.displayName)",
                "Run \(testCase.displayName)"
            ))
        }
    }

    @ViewBuilder
    private func staleRows(
        _ targetMapping: MXTestPlanTargetMapping
    ) -> some View {
        ForEach(
            Array(targetMapping.staleSelected.enumerated()),
            id: \.offset
        ) { _, stale in
            Label(
                s.t("selectedTests 过期：\(stale)",
                    "Stale selected: \(stale)"),
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption.monospaced())
            .foregroundStyle(.orange)
        }
        ForEach(
            Array(targetMapping.staleSkipped.enumerated()),
            id: \.offset
        ) { _, stale in
            Label(
                s.t("skippedTests 过期：\(stale)",
                    "Stale skipped: \(stale)"),
                systemImage: "info.circle"
            )
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
        }
    }

    // MARK: 校验 / JSON

    private var validationSection: some View {
        Section {
            if issues.isEmpty {
                Label(
                    s.t("校验通过（只查字段与映射，"
                            + "不保证 Xcode 一定接受）",
                        "Validation passed (fields and mapping "
                            + "only; Xcode acceptance not "
                            + "guaranteed)"),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.green)
            } else {
                ForEach(
                    Array(issues.enumerated()), id: \.offset
                ) { _, issue in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.message(chinese: chinese))
                                .font(.caption)
                            Text("\(issue.location) · \(issue.code)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    } icon: {
                        Image(systemName: issue.severity.systemImage)
                            .foregroundStyle(
                                issue.severity == .error
                                    ? Color.red
                                    : issue.severity == .warning
                                        ? Color.orange : Color.blue
                            )
                    }
                }
            }
        } header: {
            HStack {
                Text(s.t("校验", "Validation"))
                Spacer()
                Text("\(issues.count)")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var jsonSection: some View {
        Section {
            Text(jsonText)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } header: {
            Text(s.t("生成的 .xctestplan JSON",
                     "Generated .xctestplan JSON"))
        } footer: {
            Text(s.t(
                "键排序、2 空格缩进；与 Xcode 写出的文件语义"
                    + "一致，空白细节不保证逐字节相同。改动会"
                    + "实时反映在这里，保存/导出用的就是这份。",
                "Sorted keys, 2-space indent; semantically "
                    + "equal to Xcode's output, not byte-identical. "
                    + "Save/export uses exactly this text."
            ))
        }
    }
}

/// fileExporter 用的 .xctestplan 文档包装。
struct MXTestPlanDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        var types: [UTType] = [.json, .plainText]
        if let planType = UTType(filenameExtension: "xctestplan") {
            types.insert(planType, at: 0)
        }
        return types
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

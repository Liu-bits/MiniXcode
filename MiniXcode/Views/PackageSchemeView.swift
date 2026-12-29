import SwiftUI
import UIKit

/// 包依赖与 Scheme 配置页（工具栏 Scheme 菜单 / 检查器进入）。
///
/// - 包依赖：SPM 远程包的添加/编辑/删除、版本规则、要链接的
///   product、从项目 Package.swift 一键导入、生成可粘贴的
///   清单片段。诚实边界：编译器内部库未接入前只登记与校验，
///   不下载源码、不链接进 IPA，构建日志会明说。
/// - Scheme：新建/复制/删除/切换，Run/Archive 配置、优化等级、
///   目标设备、启动参数、环境变量；配置与优化真进构建流水线，
///   参数/变量在真机启动后端接入前只登记（运行日志列出）。
///   可导出 .xcscheme XML 复制到真 Xcode 工程。
struct PackageSchemeView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int

    init(store: WorkspaceStore, initialTab: Int = 0) {
        self.store = store
        _tab = State(initialValue: initialTab)
    }

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(s.t("包依赖与 Scheme", "Packages & Schemes"),
                       selection: $tab) {
                    Text(s.t("包依赖", "Packages")).tag(0)
                    Text("Scheme").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(12)
                Divider()
                Group {
                    if tab == 1 {
                        SchemeConfigPane(store: store)
                    } else {
                        PackageDependenciesPane(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(s.t("包依赖与 Scheme", "Packages & Schemes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - 包依赖页

private struct PackageDependenciesPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings

    @State private var editorTarget: EditorTarget?
    @State private var message: String?
    @State private var copiedSnippet = false

    private var s: MXStrings { settings.strings }

    private enum EditorTarget: Identifiable {
        case add
        case edit(SPMPackageDependency)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let dependency): return dependency.id.uuidString
            }
        }
    }

    var body: some View {
        List {
            if store.currentProject == nil {
                Section {
                    Text(s.t("还没有项目，先新建或打开一个项目再添加包依赖。",
                             "No project yet. Create or open a project first."))
                        .foregroundStyle(.secondary)
                }
            } else {
                dependenciesSection
                actionsSection
                snippetSection
            }
            if let message {
                Section {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Text(s.t(
                    "说明：包依赖现在只登记、校验并生成清单片段；"
                        + "当前版本不会下载源码或链接进 IPA，"
                        + "构建日志会说明有几个包未参与编译。",
                    "Note: dependencies are recorded, validated and used to "
                        + "generate manifest snippets only. This version does "
                        + "not download sources or link them into the IPA; the "
                        + "build log says how many packages did not take part."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editorTarget) { target in
            switch target {
            case .add:
                PackageDependencyFormView(store: store, existing: nil)
            case .edit(let dependency):
                PackageDependencyFormView(store: store, existing: dependency)
            }
        }
    }

    private var dependenciesSection: some View {
        Section {
            if store.packageDependencies.isEmpty {
                Text(s.t("还没有包依赖。点下面「添加包依赖」填仓库地址，"
                            + "或从项目里的 Package.swift 导入。",
                         "No package dependencies yet. Add one by URL, "
                            + "or import from the project's Package.swift."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.packageDependencies) { dependency in
                Button {
                    editorTarget = .edit(dependency)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "cube.box")
                                .foregroundStyle(MXTheme.accent)
                            Text(dependency.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(dependency.requirement.displayText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(dependency.url)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if dependency.products.isEmpty {
                            Label(
                                s.t("尚未指定要链接的 product，点开填写",
                                    "No linked product yet — tap to set"),
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(.orange)
                        } else {
                            Text(s.t("链接：", "Links: ")
                                + dependency.products.joined(separator: "、"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .mxAccessibilitySelected(
                    false
                )
            }
            .onDelete { offsets in
                for index in offsets
                where store.packageDependencies.indices.contains(index) {
                    message = store.removePackageDependency(
                        id: store.packageDependencies[index].id
                    )
                }
            }
        } header: {
            Text("\(s.t("包依赖", "Package Dependencies"))"
                + "（\(store.packageDependencies.count)）")
        } footer: {
            Text(s.t("点一条可编辑版本规则与 product，左滑删除。",
                     "Tap to edit the rule and products; swipe to delete."))
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                editorTarget = .add
            } label: {
                Label(s.t("添加包依赖…", "Add Package Dependency…"),
                      systemImage: "plus.circle")
            }
            if store.packageManifestContent != nil {
                Button {
                    message = store.importPackageDependenciesFromManifest()
                } label: {
                    Label(s.t("从 Package.swift 导入依赖",
                              "Import from Package.swift"),
                          systemImage: "square.and.arrow.down")
                }
            }
        }
    }

    private var snippetSection: some View {
        Section {
            Text(PackageManifestParser.manifestSnippet(
                for: store.packageDependencies
            ))
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            Button {
                UIPasteboard.general.string =
                    PackageManifestParser.manifestSnippet(
                        for: store.packageDependencies
                    )
                copiedSnippet = true
            } label: {
                Label(
                    copiedSnippet
                        ? s.t("已复制清单片段", "Snippet copied")
                        : s.t("复制清单片段", "Copy manifest snippet"),
                    systemImage: copiedSnippet
                        ? "checkmark.circle.fill" : "doc.on.doc"
                )
            }
            .disabled(store.packageDependencies.isEmpty)
        } header: {
            Text(s.t("Package.swift 清单片段", "Package.swift snippet"))
        } footer: {
            Text(s.t("可粘贴进真 Package.swift 的 dependencies 与 target 里。",
                     "Paste into a real Package.swift dependencies/target."))
        }
    }
}

/// 添加/编辑一条包依赖：地址、版本规则、要链接的 product。
/// 校验实时显示，不合法或与已有包重复时不能保存。
private struct PackageDependencyFormView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    let existing: SPMPackageDependency?

    @State private var url: String
    @State private var kind: PackageRequirementKind
    @State private var version: String
    @State private var upperVersion: String
    @State private var branch: String
    @State private var revision: String
    @State private var productsText: String
    @State private var errorMessage: String?

    init(store: WorkspaceStore, existing: SPMPackageDependency?) {
        self.store = store
        self.existing = existing
        _url = State(initialValue: existing?.url ?? "")
        _kind = State(initialValue: existing?.requirement.kind
            ?? .upToNextMajor)
        _version = State(initialValue: existing?.requirement.version ?? "")
        _upperVersion = State(initialValue:
            existing?.requirement.upperVersion ?? "")
        _branch = State(initialValue: existing?.requirement.branch ?? "")
        _revision = State(initialValue: existing?.requirement.revision ?? "")
        _productsText = State(initialValue:
            existing?.products.joined(separator: ", ") ?? "")
    }

    private var s: MXStrings { settings.strings }

    private var candidate: SPMPackageDependency {
        SPMPackageDependency(
            id: existing?.id ?? UUID(),
            url: url,
            requirement: PackageRequirement(
                kind: kind,
                version: version.trimmingCharacters(in: .whitespaces),
                upperVersion: upperVersion
                    .trimmingCharacters(in: .whitespaces),
                branch: branch.trimmingCharacters(in: .whitespaces),
                revision: revision.trimmingCharacters(in: .whitespaces)
            ),
            products: SPMPackageDependency.parseProducts(productsText)
        )
    }

    private var issues: [String] {
        var result = candidate.validationIssues()
        if store.packageDependencies.contains(where: {
            $0.id != candidate.id && $0.identity == candidate.identity
        }), SPMPackageDependency.urlValidationIssue(url) == nil {
            result.append(s.t("已经添加过这个包：", "Already added: ")
                + candidate.name)
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "https://github.com/apple/swift-collections",
                        text: $url
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    if !candidate.name.isEmpty,
                       SPMPackageDependency.urlValidationIssue(url) == nil {
                        LabeledContent(s.t("包名", "Package"),
                                       value: candidate.name)
                    }
                } header: {
                    Text(s.t("仓库地址", "Repository URL"))
                } footer: {
                    Text(s.t("支持 https:// 与 git@ 地址；本地路径包暂不支持。",
                             "https:// and git@ URLs; local path packages "
                                + "are not supported yet."))
                }

                Section(s.t("版本规则", "Dependency Rule")) {
                    Picker(s.t("规则", "Rule"), selection: $kind) {
                        ForEach(PackageRequirementKind.allCases, id: \.self) {
                            Text($0.displayName).tag($0)
                        }
                    }
                    switch kind {
                    case .upToNextMajor, .upToNextMinor, .exact:
                        TextField(s.t("版本，如 1.2.3", "Version, e.g. 1.2.3"),
                                  text: $version)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.numbersAndPunctuation)
                    case .range:
                        TextField(s.t("下限（含），如 1.0.0",
                                      "Lower bound, e.g. 1.0.0"),
                                  text: $version)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.numbersAndPunctuation)
                        TextField(s.t("上限（不含），如 2.0.0",
                                      "Upper bound, e.g. 2.0.0"),
                                  text: $upperVersion)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.numbersAndPunctuation)
                    case .branch:
                        TextField(s.t("分支，如 main", "Branch, e.g. main"),
                                  text: $branch)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    case .revision:
                        TextField(s.t("修订号（commit）", "Revision (commit)"),
                                  text: $revision)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    if candidate.requirement.validationIssues().isEmpty {
                        LabeledContent(
                            s.t("规则", "Rule"),
                            value: candidate.requirement.displayText
                        )
                    }
                }

                Section {
                    TextField(
                        s.t("如 Collections, OrderedCollections",
                            "e.g. Collections, OrderedCollections"),
                        text: $productsText
                    )
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                } header: {
                    Text(s.t("要链接的 Product", "Linked Products"))
                } footer: {
                    Text(s.t("逗号分隔，填包里要 import 的 product 名；"
                                + "留空表示还没指定，列表里会提醒。",
                             "Comma-separated product names to link; "
                                + "leave empty if not decided yet."))
                }

                if !issues.isEmpty, !url.isEmpty {
                    Section {
                        ForEach(issues, id: \.self) { issue in
                            Label(issue,
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(existing == nil
                ? s.t("添加包依赖", "Add Package")
                : s.t("编辑包依赖", "Edit Package"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("保存", "Save")) { save() }
                        .disabled(!issues.isEmpty)
                }
            }
        }
    }

    private func save() {
        let error = existing == nil
            ? store.addPackageDependency(candidate)
            : store.updatePackageDependency(candidate)
        if let error {
            errorMessage = error
        } else {
            dismiss()
        }
    }
}

// MARK: - Scheme 配置页

private struct SchemeConfigPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings

    /// 编辑草稿：改完点保存才写回项目记录，切换 Scheme 丢弃未保存修改。
    @State private var draft: MiniXcodeScheme?
    @State private var newSchemeName = ""
    @State private var message: String?
    @State private var copiedScheme = false

    private var s: MXStrings { settings.strings }

    private var schemes: [MiniXcodeScheme] {
        store.currentProject?.schemes ?? []
    }

    var body: some View {
        List {
            if store.currentProject == nil {
                Section {
                    Text(s.t("还没有项目，先新建或打开一个项目再配置 Scheme。",
                             "No project yet. Create or open a project first."))
                        .foregroundStyle(.secondary)
                }
            } else {
                schemeListSection
                if draft != nil {
                    editSection
                    argumentsSection
                    environmentSection
                    saveSection
                }
                exportSection
            }
            if let message {
                Section {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Text(s.t(
                    "Run 配置与优化等级会进入构建流水线（Debug 带 -D DEBUG）；"
                        + "启动参数/环境变量会先保存并写入日志，"
                        + "当前版本还不能在真机上启动 App 时传入它们。",
                    "Run configuration and optimization feed the build "
                        + "pipeline (Debug adds -D DEBUG). Launch arguments "
                        + "and environment variables are saved and logged, "
                        + "but this version cannot pass them to an app "
                        + "launched on a device yet."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .onAppear { loadDraft() }
        .onChange(of: store.selectedScheme?.id) { _ in loadDraft() }
    }

    private func loadDraft() {
        draft = store.selectedScheme
        copiedScheme = false
    }

    private var schemeListSection: some View {
        Section {
            ForEach(schemes) { scheme in
                Button {
                    store.selectScheme(id: scheme.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: scheme.id == store.selectedScheme?.id
                            ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(
                                scheme.id == store.selectedScheme?.id
                                    ? MXTheme.accent : Color.secondary
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scheme.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(scheme.summaryText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                for index in offsets where schemes.indices.contains(index) {
                    message = store.deleteScheme(id: schemes[index].id)
                }
                loadDraft()
            }
            HStack(spacing: 8) {
                TextField(s.t("新 Scheme 名", "New scheme name"),
                          text: $newSchemeName)
                    .autocorrectionDisabled()
                Button(s.t("新建", "New")) {
                    message = store.addScheme(name: newSchemeName)
                    if message == nil { newSchemeName = "" }
                    loadDraft()
                }
                .disabled(newSchemeName
                    .trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Button {
                message = store.duplicateSelectedScheme()
                loadDraft()
            } label: {
                Label(s.t("复制当前 Scheme", "Duplicate current scheme"),
                      systemImage: "plus.square.on.square")
            }
        } header: {
            Text("Scheme（\(schemes.count)）")
        } footer: {
            Text(s.t("点选切换（工具栏同步），左滑删除；至少保留一个。"
                        + "切换会丢弃下面未保存的修改。",
                     "Tap to switch, swipe to delete; one must remain. "
                        + "Switching discards unsaved edits below."))
        }
    }

    private var editSection: some View {
        Section(s.t("编辑当前 Scheme", "Edit Scheme")) {
            if let draft {
                TextField(s.t("名称", "Name"), text: draftBinding(\.name, fallback: ""))
                    .autocorrectionDisabled()
                Picker(s.t("Run 配置", "Run Configuration"),
                       selection: draftBinding(\.runConfiguration, fallback: .debug)) {
                    ForEach(BuildConfiguration.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Picker(s.t("Archive 配置", "Archive Configuration"),
                       selection: draftBinding(\.archiveConfiguration, fallback: .release)) {
                    ForEach(BuildConfiguration.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Picker(s.t("优化", "Optimization"),
                       selection: draftBinding(\.optimization, fallback: .none)) {
                    Text("Debug (-Onone)").tag(CompilerOptimization.none)
                    Text("Release (-O)").tag(CompilerOptimization.speed)
                    Text(s.t("体积 (-Osize)", "Size (-Osize)"))
                        .tag(CompilerOptimization.size)
                }
                Picker(s.t("目标设备", "Destination"),
                       selection: draftBinding(\.destination, fallback: "我的 iPhone")) {
                    Text(s.t("我的 iPhone（真机）", "My iPhone (device)"))
                        .tag("我的 iPhone")
                    Text(s.t("我的 iPad（真机）", "My iPad (device)"))
                        .tag("我的 iPad")
                }
                Text(s.t(
                    "真机目标是构建标签、非已配对设备，产物靠 IPA "
                        + "侧载安装；模拟器暂不支持（沙盒无 "
                        + "CoreSimulator、本机只有真机 SDK），"
                        + "原因与替代路径见工具栏目标菜单的"
                        + "「模拟器（暂不支持）…」。Archive 用上面的 "
                        + "Archive 配置构建并组装 .xcarchive，"
                        + "在构建页「归档」导出。",
                    "Physical-device destinations are build labels, not "
                        + "paired devices; install the IPA by sideloading. "
                        + "The simulator is unsupported (no CoreSimulator "
                        + "in the sandbox, device SDK only) — see the "
                        + "toolbar destination menu. Archive builds with "
                        + "the Archive configuration into an .xcarchive, "
                        + "exported from Build → Archives."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                LabeledContent(
                    s.t("摘要", "Summary"), value: draft.summaryText
                )
                .font(.caption)
            }
        }
    }

    private var argumentsSection: some View {
        Section {
            if let draft {
                ForEach(Array(draft.launchArguments.enumerated()),
                        id: \.element.id) { index, _ in
                    HStack(spacing: 8) {
                        Toggle("", isOn: argumentEnabledBinding(index))
                            .labelsHidden()
                        TextField(
                            s.t("参数，如 -DebugMode", "e.g. -DebugMode"),
                            text: argumentValueBinding(index)
                        )
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.subheadline, design: .monospaced))
                    }
                }
                .onDelete { offsets in
                    self.self.draft?.launchArguments.remove(
                        atOffsets: offsets
                    )
                }
                Button {
                    self.draft?.launchArguments.append(
                        SchemeLaunchArgument(value: "")
                    )
                } label: {
                    Label(s.t("添加启动参数", "Add launch argument"),
                          systemImage: "plus.circle")
                }
            }
        } header: {
            Text(s.t("启动参数", "Launch Arguments"))
        }
    }

    private var environmentSection: some View {
        Section {
            if let draft {
                ForEach(Array(draft.environmentVariables.enumerated()),
                        id: \.element.id) { index, variable in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: variableEnabledBinding(index))
                                .labelsHidden()
                            TextField("NAME",
                                      text: variableNameBinding(index))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                                .font(.system(.subheadline,
                                              design: .monospaced))
                        }
                        TextField(s.t("值", "Value"),
                                  text: variableValueBinding(index))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.subheadline, design: .monospaced))
                        if !variable.name.isEmpty,
                           !SchemeEnvironmentVariable
                               .isValidName(variable.name) {
                            Text(s.t("变量名不合法：字母/下划线开头，"
                                        + "只能含字母、数字、下划线",
                                     "Invalid name: letters, digits, "
                                        + "underscore; must not start "
                                        + "with a digit"))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .onDelete { offsets in
                    self.draft?.environmentVariables.remove(atOffsets: offsets)
                }
                Button {
                    self.draft?.environmentVariables.append(
                        SchemeEnvironmentVariable(name: "", value: "")
                    )
                } label: {
                    Label(s.t("添加环境变量", "Add environment variable"),
                          systemImage: "plus.circle")
                }
            }
        } header: {
            Text(s.t("环境变量", "Environment Variables"))
        }
    }

    private var saveSection: some View {
        Section {
            if let draft, !draft.validationIssues().isEmpty {
                ForEach(draft.validationIssues(), id: \.self) { issue in
                    Label(issue,
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Button {
                guard let draft else { return }
                message = store.updateScheme(draft)
                if message == nil {
                    message = s.t("Scheme 已保存。", "Scheme saved.")
                    loadDraft()
                }
            } label: {
                Label(s.t("保存 Scheme", "Save Scheme"),
                      systemImage: "square.and.arrow.down")
            }
            .disabled(draft == nil
                || draft == store.selectedScheme
                || !(draft?.validationIssues().isEmpty ?? false))
        }
    }

    private var exportSection: some View {
        Section {
            Button {
                guard let scheme = store.selectedScheme,
                      let project = store.currentProject else { return }
                UIPasteboard.general.string = SchemeExporter.xcschemeXML(
                    scheme: scheme, projectName: project.name
                )
                copiedScheme = true
            } label: {
                Label(
                    copiedScheme
                        ? s.t("已复制 .xcscheme", ".xcscheme copied")
                        : s.t("复制 .xcscheme XML", "Copy .xcscheme XML"),
                    systemImage: copiedScheme
                        ? "checkmark.circle.fill" : "doc.on.doc"
                )
            }
            .disabled(store.selectedScheme == nil)
        } header: {
            Text(s.t("导出", "Export"))
        } footer: {
            Text(s.t("粘贴到真 Xcode 工程 xcshareddata/xcschemes/ 下存为 "
                        + "<Scheme 名>.xcscheme；target 对不上时在 Xcode "
                        + "里重新选一次 target。",
                     "Save as <Scheme>.xcscheme under "
                        + "xcshareddata/xcschemes/ in a real Xcode project; "
                        + "reselect the target in Xcode if it does not match."))
        }
    }

    // MARK: 草稿绑定

    private func draftBinding<Value>(
        _ keyPath: WritableKeyPath<MiniXcodeScheme, Value>,
        fallback: Value
    ) -> Binding<Value> {
        Binding(
            get: { draft?[keyPath: keyPath] ?? fallback },
            set: { draft?[keyPath: keyPath] = $0 }
        )
    }

    private func argumentValueBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: {
                guard let draft,
                      draft.launchArguments.indices.contains(index)
                else { return "" }
                return draft.launchArguments[index].value
            },
            set: { value in
                guard draft?.launchArguments.indices.contains(index) == true
                else { return }
                draft?.launchArguments[index].value = value
            }
        )
    }

    private func argumentEnabledBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: {
                guard let draft,
                      draft.launchArguments.indices.contains(index)
                else { return false }
                return draft.launchArguments[index].isEnabled
            },
            set: { value in
                guard draft?.launchArguments.indices.contains(index) == true
                else { return }
                draft?.launchArguments[index].isEnabled = value
            }
        )
    }

    private func variableNameBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: {
                guard let draft,
                      draft.environmentVariables.indices.contains(index)
                else { return "" }
                return draft.environmentVariables[index].name
            },
            set: { value in
                guard draft?.environmentVariables.indices
                    .contains(index) == true else { return }
                draft?.environmentVariables[index].name = value
            }
        )
    }

    private func variableValueBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: {
                guard let draft,
                      draft.environmentVariables.indices.contains(index)
                else { return "" }
                return draft.environmentVariables[index].value
            },
            set: { value in
                guard draft?.environmentVariables.indices
                    .contains(index) == true else { return }
                draft?.environmentVariables[index].value = value
            }
        )
    }

    private func variableEnabledBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: {
                guard let draft,
                      draft.environmentVariables.indices.contains(index)
                else { return false }
                return draft.environmentVariables[index].isEnabled
            },
            set: { value in
                guard draft?.environmentVariables.indices
                    .contains(index) == true else { return }
                draft?.environmentVariables[index].isEnabled = value
            }
        )
    }
}

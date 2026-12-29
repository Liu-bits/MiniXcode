import SwiftUI
import UIKit

/// Info.plist 能力编辑器（独立页，后续统一接线）：
/// URL Schemes / Document Types / Background Modes /
/// Required Device Capabilities 四区，绑定一份 InfoPlistDocument，
/// 点「应用」才写回绑定；导入/导出 plist 片段。
///
/// 诚实边界（界面明说）：改这里只是改项目 Info.plist 的四个键，
/// 需构建后端把项目 Info.plist 写入最终 .app 的 Info.plist
/// 才生效；后台模式还需代码/entitlement/权限说明，
/// 自定义文档类型还需类型声明键，URL scheme 还需处理代码。
struct InfoPlistCapabilitiesView: View {
    @Binding var document: InfoPlistDocument
    @EnvironmentObject private var settings: AppSettings

    @State private var capabilities: MXInfoPlistCapabilities
    @State private var loadedValues: [String: PlistValue]
    @State private var section = 0  // 0 URL / 1 文档 / 2 后台 / 3 能力
    @State private var showImportExport = false
    @State private var applied = false

    init(document: Binding<InfoPlistDocument>) {
        _document = document
        let parsed = MXInfoPlistCapabilities(from: document.wrappedValue)
        _capabilities = State(initialValue: parsed)
        _loadedValues = State(initialValue: parsed.plistValues())
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }
    private var isDirty: Bool {
        capabilities.plistValues() != loadedValues
    }
    private var issues: [MXCapabilityIssue] {
        // 校验上下文用「应用后」的文档：权限说明等看当前文档，
        // 四键看编辑中的值。
        var preview = document
        capabilities.applying(to: &preview)
        return capabilities.validationIssues(in: preview)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            form
        }
        .background(MXTheme.editorBackground)
        .sheet(isPresented: $showImportExport) {
            InfoPlistCapabilitiesImportExportSheet(
                capabilities: $capabilities
            )
            .environmentObject(settings)
        }
    }

    // MARK: 头部

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(MXTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.t("Info.plist 能力", "Info.plist Capabilities"))
                        .font(.headline)
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showImportExport = true
                } label: {
                    Label(s.t("导入/导出", "Import/Export"),
                          systemImage: "arrow.up.arrow.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    apply()
                } label: {
                    Label(s.t("应用", "Apply"),
                          systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!isDirty)
            }
            Picker(s.t("分区", "Section"), selection: $section) {
                Text("URL").tag(0)
                Text(s.t("文档", "Documents")).tag(1)
                Text(s.t("后台", "Background")).tag(2)
                Text(s.t("能力", "Capabilities")).tag(3)
            }
            .pickerStyle(.segmented)
        }
        .padding(12)
    }

    private var headerSubtitle: String {
        if isDirty {
            return s.t("未应用 · 点「应用」写回 Info.plist",
                       "Not applied · tap Apply to write Info.plist")
        }
        if applied {
            return s.t("已应用 · 构建写入最终 Info.plist 后生效",
                       "Applied · takes effect when the build writes "
                           + "the final Info.plist")
        }
        return s.t("构建写入最终 Info.plist 后生效",
                   "Takes effect when the build writes the final "
                       + "Info.plist")
    }

    private func apply() {
        capabilities.applying(to: &document)
        loadedValues = capabilities.plistValues()
        applied = true
    }

    private func revert() {
        capabilities = MXInfoPlistCapabilities(from: document)
        loadedValues = capabilities.plistValues()
        applied = false
    }

    // MARK: 表单（每层 ViewBuilder 子项 ≤10）

    private var form: some View {
        Form {
            honestSection
            if section == 0 { urlSection }
            if section == 1 { documentSection }
            if section == 2 { backgroundSection }
            if section == 3 { capabilitySection }
            if !issues.isEmpty { issuesSection }
            if isDirty { revertSection }
        }
        .scrollContentBackground(.hidden)
    }

    private var honestSection: some View {
        Section {
            Label(
                s.t(
                    "这里改的是项目 Info.plist 的四个键；需构建后端"
                        + "把项目 Info.plist 写入最终 .app 的 "
                        + "Info.plist 才生效。后台模式还需对应代码、"
                        + "entitlement 与权限说明；自定义文档类型还需"
                        + " UTExported/ImportedTypeDeclarations；"
                        + "URL scheme 还需处理打开 URL 的代码。",
                    "This edits four keys in the project Info.plist. "
                        + "It takes effect only when the build backend "
                        + "writes that file into the final .app "
                        + "Info.plist. Background modes also need code, "
                        + "entitlements, and usage strings; custom "
                        + "document types need type declarations; URL "
                        + "schemes need handling code."
                ),
                systemImage: "info.circle"
            )
            .font(.subheadline)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mxGlassCard()
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private var issuesSection: some View {
        Section(s.t("校验", "Validation")) {
            ForEach(issues) { issue in
                Label(
                    issue.message(chinese: chinese),
                    systemImage: issue.severity == .error
                        ? "xmark.octagon.fill"
                        : "exclamationmark.triangle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(
                    issue.severity == .error ? .red : .orange
                )
            }
        }
    }

    private var revertSection: some View {
        Section {
            Button(role: .destructive) {
                revert()
            } label: {
                Label(s.t("放弃未应用的修改", "Discard unapplied changes"),
                      systemImage: "arrow.uturn.backward")
            }
        }
    }

    // MARK: URL Schemes

    @ViewBuilder
    private var urlSection: some View {
        Section {
            if capabilities.urlTypes.isEmpty {
                Text(s.t(
                    "还没有 URL 类型。加一条后，别的 App 和网页"
                        + "就能用 scheme:// 打开你的 App（处理代码"
                        + "要自己写）。scheme 先到先得，与别人撞名"
                        + "时系统不保证打开谁。",
                    "No URL types yet. Adding one lets other apps "
                        + "open yours via scheme:// (handling code is "
                        + "yours to write). Schemes are first-come; "
                        + "collisions are not arbitrated."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            ForEach(capabilities.urlTypes) { entry in
                MXURLTypeRow(
                    entry: urlEntryBinding(entry.id),
                    chinese: chinese,
                    onDelete: { deleteURLType(entry.id) }
                )
            }
            Button {
                capabilities.clearUnparsed(
                    forKey: MXInfoPlistCapabilities.urlTypesKey
                )
                capabilities.urlTypes.append(MXURLTypeEntry(
                    name: document.bundleIdentifier,
                    schemes: [
                        MXInfoPlistCapabilities.suggestedScheme(
                            bundleIdentifier: document.bundleIdentifier
                        ),
                    ].filter { !$0.isEmpty }
                ))
            } label: {
                Label(s.t("添加 URL 类型", "Add URL Type"),
                      systemImage: "plus.circle.fill")
            }
        } header: {
            Text("CFBundleURLTypes")
        } footer: {
            Text(s.t(
                "scheme 须字母开头、只含字母数字与 + - .，"
                    + "建议全小写且足够独特；http/tel 等系统"
                    + "scheme 抢不过来。",
                "Schemes start with a letter and contain letters, "
                    + "digits, +, -, . only. Prefer lowercase and "
                    + "distinctive; system schemes cannot be claimed."
            ))
        }
    }

    private func urlEntryBinding(
        _ id: UUID
    ) -> Binding<MXURLTypeEntry> {
        Binding(
            get: {
                capabilities.urlTypes.first { $0.id == id }
                    ?? MXURLTypeEntry()
            },
            set: { newValue in
                guard let index = capabilities.urlTypes
                    .firstIndex(where: { $0.id == id }) else { return }
                capabilities.clearUnparsed(
                    forKey: MXInfoPlistCapabilities.urlTypesKey
                )
                capabilities.urlTypes[index] = newValue
            }
        )
    }

    private func deleteURLType(_ id: UUID) {
        capabilities.clearUnparsed(
            forKey: MXInfoPlistCapabilities.urlTypesKey
        )
        capabilities.urlTypes.removeAll { $0.id == id }
    }

    // MARK: Document Types

    @ViewBuilder
    private var documentSection: some View {
        Section {
            if capabilities.documentTypes.isEmpty {
                Text(s.t(
                    "还没有文档类型。声明后系统才会在「打开方式」"
                        + "里把对应文件交给你的 App。",
                    "No document types yet. Declaring them lets the "
                        + "system offer matching files to your app."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            ForEach(capabilities.documentTypes) { entry in
                MXDocumentTypeRow(
                    entry: documentEntryBinding(entry.id),
                    chinese: chinese,
                    onDelete: { deleteDocumentType(entry.id) }
                )
            }
            Menu {
                Button(s.t("空白文档类型", "Blank document type")) {
                    addDocumentType(MXDocumentTypeEntry())
                }
                ForEach(
                    MXInfoPlistCapabilities.documentTypePresets
                ) { preset in
                    Button(preset.name) {
                        var copy = preset
                        copy.id = UUID()
                        addDocumentType(copy)
                    }
                }
            } label: {
                Label(s.t("添加文档类型", "Add Document Type"),
                      systemImage: "plus.circle.fill")
            }
        } header: {
            Text("CFBundleDocumentTypes")
        } footer: {
            Text(s.t(
                "UTI 是主力（LSItemContentTypes），扩展名不带点。"
                    + "自有格式还要另加 UTExportedTypeDeclarations，"
                    + "本页不代写那一键。",
                "UTIs (LSItemContentTypes) are primary; extensions "
                    + "have no dot. Custom formats also need "
                    + "UTExportedTypeDeclarations, not written here."
            ))
        }
    }

    private func addDocumentType(_ entry: MXDocumentTypeEntry) {
        capabilities.clearUnparsed(
            forKey: MXInfoPlistCapabilities.documentTypesKey
        )
        capabilities.documentTypes.append(entry)
    }

    private func documentEntryBinding(
        _ id: UUID
    ) -> Binding<MXDocumentTypeEntry> {
        Binding(
            get: {
                capabilities.documentTypes.first { $0.id == id }
                    ?? MXDocumentTypeEntry()
            },
            set: { newValue in
                guard let index = capabilities.documentTypes
                    .firstIndex(where: { $0.id == id }) else { return }
                capabilities.clearUnparsed(
                    forKey: MXInfoPlistCapabilities.documentTypesKey
                )
                capabilities.documentTypes[index] = newValue
            }
        )
    }

    private func deleteDocumentType(_ id: UUID) {
        capabilities.clearUnparsed(
            forKey: MXInfoPlistCapabilities.documentTypesKey
        )
        capabilities.documentTypes.removeAll { $0.id == id }
    }

    // MARK: Background Modes

    @ViewBuilder
    private var backgroundSection: some View {
        Section {
            ForEach(MXBackgroundModeCatalog.all) { mode in
                backgroundRow(mode)
            }
            ForEach(unknownBackgroundModes, id: \.self) { value in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(value).font(.subheadline)
                        Text(s.t("未知值，系统会忽略",
                                 "Unknown value; ignored by system"))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        capabilities.toggleBackgroundMode(
                            value, enabled: false
                        )
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        s.t("删除 \(value)", "Delete \(value)")
                    )
                }
            }
        } header: {
            Text("UIBackgroundModes")
        } footer: {
            Text(s.t(
                "只声明不实现会被审核追问；定位/蓝牙等还需对应"
                    + "权限说明，推送还需 entitlement。",
                "Declaring without implementing invites review "
                    + "questions; location/Bluetooth also need usage "
                    + "strings, push needs its entitlement."
            ))
        }
    }

    private var unknownBackgroundModes: [String] {
        capabilities.backgroundModes.filter {
            MXBackgroundModeCatalog.mode(for: $0) == nil
        }
    }

    private func backgroundRow(
        _ mode: MXBackgroundMode
    ) -> some View {
        Toggle(isOn: Binding(
            get: { capabilities.isBackgroundModeEnabled(mode.value) },
            set: {
                capabilities.toggleBackgroundMode(
                    mode.value, enabled: $0
                )
            }
        )) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(mode.label(chinese: chinese)) · \(mode.value)")
                    .font(.subheadline)
                Text(mode.note(chinese: chinese))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Required Capabilities

    @ViewBuilder
    private var capabilitySection: some View {
        Section {
            Toggle(
                s.t("字典形态（可写明确不要求）",
                    "Dictionary form (explicit false)"),
                isOn: Binding(
                    get: { capabilities.capabilitiesAsDictionary },
                    set: { newValue in
                        capabilities.clearUnparsed(
                            forKey: MXInfoPlistCapabilities
                                .requiredCapabilitiesKey
                        )
                        capabilities.capabilitiesAsDictionary = newValue
                        if !newValue {
                            capabilities.requiredCapabilities
                                .removeAll { !$0.required }
                        }
                    }
                )
            )
            ForEach(MXRequiredCapabilityCatalog.all) { capability in
                capabilityRow(capability)
            }
            ForEach(unknownCapabilities) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.value).font(.subheadline)
                        Text(s.t("不在已知目录，拼写错会挡住所有设备",
                                 "Not in known catalog; a typo "
                                     + "blocks every device"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        capabilities.clearUnparsed(
                            forKey: MXInfoPlistCapabilities
                                .requiredCapabilitiesKey
                        )
                        capabilities.requiredCapabilities
                            .removeAll { $0.value == entry.value }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        s.t("删除 \(entry.value)",
                            "Delete \(entry.value)")
                    )
                }
            }
        } header: {
            Text("UIRequiredDeviceCapabilities")
        } footer: {
            Text(s.t(
                "这是安装门槛：不满足的设备装不了。能用代码做"
                    + "可用性检查就别写在这里。",
                "This gates installation: devices lacking a "
                    + "capability cannot install. Prefer runtime "
                    + "availability checks."
            ))
        }
    }

    private var unknownCapabilities: [MXRequiredCapabilityEntry] {
        capabilities.requiredCapabilities.filter {
            MXRequiredCapabilityCatalog.capability(for: $0.value)
                == nil
        }
    }

    private func capabilityRow(
        _ capability: MXRequiredCapability
    ) -> some View {
        Toggle(isOn: Binding(
            get: {
                capabilities.isCapabilityRequired(capability.value)
            },
            set: {
                capabilities.toggleRequiredCapability(
                    capability.value, enabled: $0
                )
            }
        )) {
            VStack(alignment: .leading, spacing: 1) {
                Text(
                    "\(capability.label(chinese: chinese)) · "
                        + capability.value
                )
                .font(.subheadline)
                Text(capability.note(chinese: chinese))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 逗号列表字段

/// 逗号分隔列表输入：本地文本状态，打字中的逗号/空格不被
/// 解析回写吃掉；每次变化把解析结果同步给绑定。
private struct MXCommaListField: View {
    var label: String
    var placeholder: String
    @Binding var values: [String]
    @State private var text: String

    init(
        label: String, placeholder: String,
        values: Binding<[String]>
    ) {
        self.label = label
        self.placeholder = placeholder
        _values = values
        _text = State(initialValue: values.wrappedValue
            .joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text, axis: .vertical)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: text) { newText in
                    values = newText
                        .split(separator: ",")
                        .map {
                            $0.trimmingCharacters(in: .whitespaces)
                        }
                        .filter { !$0.isEmpty }
                }
        }
    }
}

private struct MXCapabilityTextField: View {
    var label: String
    var placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }
}

// MARK: - URL 类型行

private struct MXURLTypeRow: View {
    @Binding var entry: MXURLTypeEntry
    var chinese: Bool
    var onDelete: () -> Void

    private func t(_ zh: String, _ en: String) -> String {
        chinese ? zh : en
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    entry.schemes.first.map { "\($0)://" }
                        ?? t("新 URL 类型", "New URL type"),
                    systemImage: "link"
                )
                .font(.subheadline.weight(.semibold))
                Spacer()
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("删除 URL 类型",
                                      "Delete URL type"))
            }
            MXCapabilityTextField(
                label: "CFBundleURLName",
                placeholder: "com.example.app",
                text: $entry.name
            )
            MXCommaListField(
                label: t("Schemes（逗号分隔）", "Schemes (comma list)"),
                placeholder: "myapp, myapp-dev",
                values: $entry.schemes
            )
            Picker(t("角色", "Role"), selection: $entry.role) {
                Text(t("不写", "Omit")).tag("")
                Text("Editor").tag("Editor")
                Text("Viewer").tag("Viewer")
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 文档类型行

private struct MXDocumentTypeRow: View {
    @Binding var entry: MXDocumentTypeEntry
    var chinese: Bool
    var onDelete: () -> Void

    private func t(_ zh: String, _ en: String) -> String {
        chinese ? zh : en
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            MXCapabilityTextField(
                label: t("名称 CFBundleTypeName", "Name"),
                placeholder: t("如：我的格式", "e.g. My Format"),
                text: $entry.name
            )
            MXCommaListField(
                label: t("UTI（逗号分隔）", "UTIs (comma list)"),
                placeholder: "com.example.myformat",
                values: $entry.contentTypes
            )
            MXCommaListField(
                label: t("扩展名（不带点，逗号分隔）",
                         "Extensions (no dot, comma list)"),
                placeholder: "myfmt, mf",
                values: $entry.extensions
            )
            rolePickers
            Toggle(t("是包（LSTypeIsPackage）",
                     "Is a package (LSTypeIsPackage)"),
                   isOn: $entry.isPackage)
                .font(.subheadline)
        }
        .padding(.vertical, 4)
    }

    private var headerRow: some View {
        HStack {
            Label(
                entry.name.isEmpty
                    ? t("新文档类型", "New document type")
                    : entry.name,
                systemImage: "doc"
            )
            .font(.subheadline.weight(.semibold))
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("删除文档类型",
                                  "Delete document type"))
        }
    }

    private var rolePickers: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(t("角色", "Role"), selection: $entry.role) {
                Text(t("不写", "Omit")).tag("")
                Text("Editor").tag("Editor")
                Text("Viewer").tag("Viewer")
                Text("None").tag("None")
            }
            .pickerStyle(.segmented)
            Picker("LSHandlerRank", selection: $entry.handlerRank) {
                Text(t("不写", "Omit")).tag("")
                Text("Owner").tag("Owner")
                Text("Default").tag("Default")
                Text("Alternate").tag("Alternate")
                Text("None").tag("None")
            }
            .pickerStyle(.segmented)
        }
    }
}

// MARK: - 导入 / 导出片段

private struct InfoPlistCapabilitiesImportExportSheet: View {
    @Binding var capabilities: MXInfoPlistCapabilities
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var importText = ""
    @State private var importError: String?
    @State private var ignoredKeys: [String] = []
    @State private var exportFullPlist = false
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var exportText: String {
        exportFullPlist
            ? capabilities.exportedPlist()
            : capabilities.exportedFragment()
    }

    var body: some View {
        NavigationStack {
            Form {
                exportSection
                importSection
            }
            .scrollContentBackground(.hidden)
            .background(MXTheme.editorBackground)
            .navigationTitle(s.t("导入/导出片段",
                                 "Import/Export Fragment"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    private var exportSection: some View {
        Section {
            Picker(s.t("导出形态", "Export form"),
                   selection: $exportFullPlist) {
                Text(s.t("片段", "Fragment")).tag(false)
                Text(s.t("完整 plist", "Full plist")).tag(true)
            }
            .pickerStyle(.segmented)
            Text(exportText.isEmpty
                ? s.t("（四区都为空，没有可导出的键）",
                      "(All four sections are empty)")
                : exportText)
                .font(MXTheme.codeFont())
                .textSelection(.enabled)
            Button {
                UIPasteboard.general.string = exportText
                copied = true
            } label: {
                Label(copied ? s.t("已复制", "Copied")
                        : s.t("复制导出内容", "Copy Export"),
                      systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .disabled(exportText.isEmpty)
        } header: {
            Text(s.t("导出（仅四键）", "Export (four keys only)"))
        } footer: {
            Text(s.t(
                "片段可粘进已有 Info.plist 的根 dict；"
                    + "完整 plist 只含这四键，不是整份 Info.plist。",
                "Paste the fragment into an existing Info.plist "
                    + "root dict; the full plist contains only "
                    + "these four keys."
            ))
        }
    }

    private var importSection: some View {
        Section {
            TextEditor(text: $importText)
                .font(MXTheme.codeFont())
                .frame(minHeight: 140)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if let importError {
                Label(importError,
                      systemImage: "xmark.octagon.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
            if !ignoredKeys.isEmpty {
                Label(
                    s.t("已忽略非四键内容：",
                        "Ignored non-capability keys: ")
                        + ignoredKeys.joined(separator: ", "),
                    systemImage: "info.circle"
                )
                .font(.subheadline)
                .foregroundStyle(.orange)
            }
            Button {
                runImport()
            } label: {
                Label(s.t("导入并替换四区", "Import and Replace"),
                      systemImage: "square.and.arrow.down")
            }
            .disabled(importText.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty)
        } header: {
            Text(s.t("导入", "Import"))
        } footer: {
            Text(s.t(
                "接受完整 plist、根 dict 或裸 <key> 片段；"
                    + "只取四键，其余键忽略并报出。导入后仍需"
                    + "在主页面点「应用」。",
                "Accepts a full plist, a root dict, or a bare "
                    + "<key> fragment. Only the four keys are "
                    + "taken; others are reported. Tap Apply on "
                    + "the main page afterwards."
            ))
        }
    }

    private func runImport() {
        do {
            let result = try MXInfoPlistCapabilities
                .importFragment(importText)
            capabilities = result.capabilities
            ignoredKeys = result.ignoredKeys
            importError = nil
        } catch {
            importError = error.localizedDescription
            ignoredKeys = []
        }
    }
}

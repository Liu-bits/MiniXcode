import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// PrivacyInfo.xcprivacy 隐私清单表单编辑器（独立新增，
/// 待统一接线：选中 PrivacyInfo.xcprivacy 时显示本页）。
///
/// 表单编辑官方四键：追踪开关/追踪域名、收集的数据类型
/// （用途/是否关联身份/是否用于追踪）、Required Reason API
/// 类别与理由代码；表单不管的键原样保留可删。切到「源码」
/// 可直接改 XML，切回表单重新解析。支持导入现有
/// .xcprivacy、导出/复制生成的清单。
///
/// 诚实边界（界面明说）：这只是文件编辑。清单必须由构建
/// 后端打包进 .app 根目录（每个 framework/SDK 各自一份）
/// 才生效；未嵌入 IPA 前写得再对也不产生效果。目录按
/// Apple 官方常见类别整理，以官方文档为准；内容须与
/// App Store Connect 隐私标签一致并如实反映实际行为，
/// 本页不扫描二进制、不能替用户判断该声明什么。
struct PrivacyManifestView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var node: FileNode
    @EnvironmentObject private var settings: AppSettings

    @State private var tab = 0  // 0 表单，1 源码
    @State private var document: MXPrivacyManifestDocument
    @State private var loadedContent: String
    @State private var parseError: String?
    @State private var newDomain = ""
    @State private var domainError: String?
    @State private var message: String?
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportDocument: MXPrivacyManifestFileDocument?

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    init(store: WorkspaceStore, node: FileNode) {
        _store = ObservedObject(wrappedValue: store)
        _node = ObservedObject(wrappedValue: node)
        _loadedContent = State(initialValue: node.content)
        if node.content
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _document = State(
                initialValue: MXPrivacyManifestDocument.template()
            )
            _parseError = State(initialValue: nil)
        } else if let parsed = try? MXPrivacyManifestDocument
            .parse(node.content) {
            _document = State(initialValue: parsed)
            _parseError = State(initialValue: nil)
        } else {
            _document = State(
                initialValue: MXPrivacyManifestDocument.template()
            )
            _parseError = State(initialValue: "parse-failed")
        }
    }

    private var isDirty: Bool {
        tab == 0
            ? document.serialized() != loadedContent
            : node.content != loadedContent
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if tab == 1 {
                sourceEditor
            } else if parseError != nil {
                parseErrorView
            } else {
                form
            }
        }
        .background(MXTheme.editorBackground)
        .onAppear { reloadFromNode() }
        .onChange(of: node.id) { _ in
            tab = 0
            newDomain = ""
            domainError = nil
            reloadFromNode(force: true)
        }
        .onChange(of: tab) { newTab in
            if newTab == 0 { reloadFromNode() }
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
            document: exportDocument,
            contentType: UTType(filenameExtension: "xcprivacy")
                ?? .propertyList,
            defaultFilename: MXPrivacyManifestCatalog.fileName
        ) { result in
            if case .failure(let error) = result {
                message = error.localizedDescription
            }
        }
        .alert(
            s.t("隐私清单", "Privacy Manifest"),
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
        [
            UTType(filenameExtension: "xcprivacy") ?? .data,
            .propertyList,
            .data,
        ]
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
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
            Picker(s.t("编辑方式", "Mode"), selection: $tab) {
                Text(s.t("表单", "Form")).tag(0)
                Text(s.t("源码", "Source")).tag(1)
            }
            .pickerStyle(.segmented)
            .frame(minWidth: 140)
            actionsMenu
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
        .mxGlassBar()
    }

    private var headerSubtitle: String {
        if isDirty {
            return s.t("未保存", "Unsaved")
        }
        return s.t(
            "已保存 · \(document.collectedDataTypes.count) 种数据类型，"
                + "\(document.accessedAPITypes.count) 类 Required "
                + "Reason API",
            "Saved · \(document.collectedDataTypes.count) data "
                + "types, \(document.accessedAPITypes.count) "
                + "required-reason categories"
        )
    }

    private var actionsMenu: some View {
        Menu {
            Button {
                showImporter = true
            } label: {
                Label(
                    s.t("导入 .xcprivacy…", "Import .xcprivacy…"),
                    systemImage: "square.and.arrow.down.on.square"
                )
            }
            Button {
                startExport()
            } label: {
                Label(
                    s.t("导出 PrivacyInfo.xcprivacy…",
                        "Export PrivacyInfo.xcprivacy…"),
                    systemImage: "square.and.arrow.up.on.square"
                )
            }
            Button {
                UIPasteboard.general.string = currentSerialized()
                message = s.t(
                    "清单 XML 已复制。", "Manifest XML copied."
                )
            } label: {
                Label(
                    s.t("复制清单 XML", "Copy Manifest XML"),
                    systemImage: "doc.on.doc"
                )
            }
            Button(role: .destructive) {
                document = MXPrivacyManifestDocument.template()
                parseError = nil
                tab = 0
            } label: {
                Label(
                    s.t("重置为空模板", "Reset to Empty Template"),
                    systemImage: "arrow.counterclockwise"
                )
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(s.t("导入导出", "Import and export"))
    }

    // MARK: 表单

    private var form: some View {
        Form {
            honestBannerSection
            trackingSection
            collectedSection
            accessedSection
            otherKeysSection
            issuesSection
            warningsSection
        }
        .scrollContentBackground(.hidden)
    }

    private var honestBannerSection: some View {
        Section {
            Label(
                s.t(
                    "这只是文件编辑：清单须由构建后端打包进 .app "
                        + "根目录（每个 framework/SDK 各自一份）才"
                        + "生效，未嵌入 IPA 前不产生任何效果。目录"
                        + "按 Apple 官方常见类别整理，以官方文档"
                        + "为准；内容须与 App Store Connect 隐私"
                        + "标签一致并如实反映实际行为，本页不扫描"
                        + "二进制。第三方 SDK 自带清单，不要把 SDK "
                        + "的声明抄进 App 清单。",
                    "File editing only: the manifest takes effect "
                        + "only when the build backend packages it "
                        + "into the .app root (one per framework/"
                        + "SDK); before it is embedded in the IPA "
                        + "it does nothing. The catalog follows "
                        + "Apple's common categories — official "
                        + "documentation prevails. Contents must "
                        + "match App Store Connect privacy labels "
                        + "and actual behavior; this page does not "
                        + "scan binaries. SDKs ship their own "
                        + "manifests — do not copy their "
                        + "declarations into the app's."
                ),
                systemImage: "info.circle"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(10)
            .mxGlassCard()
            .listRowBackground(Color.clear)
        }
    }

    private var trackingSection: some View {
        Section {
            Toggle(
                s.t("用数据追踪用户", "Tracks users with data"),
                isOn: $document.tracking
            )
            Text("NSPrivacyTracking")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if document.tracking || !document.trackingDomains.isEmpty {
                ForEach(document.trackingDomains, id: \.self) { domain in
                    domainRow(domain)
                }
                addDomainRow
                if let domainError {
                    Label(
                        domainError,
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                }
            }
        } header: {
            Text(s.t("追踪", "Tracking"))
        } footer: {
            Text(s.t(
                "开启追踪须至少填一个追踪域名（只写域名本身，"
                    + "如 example.com）；关闭追踪时域名须清空。",
                "Tracking on requires at least one tracking "
                    + "domain (domain only, e.g. example.com); "
                    + "tracking off requires an empty list."
            ))
        }
    }

    private func domainRow(_ domain: String) -> some View {
        HStack {
            Text(domain)
                .font(.subheadline)
            Spacer()
            Button(role: .destructive) {
                document.removeTrackingDomain(domain)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                s.t("删除域名 \(domain)", "Delete domain \(domain)")
            )
        }
    }

    private var addDomainRow: some View {
        HStack(spacing: 8) {
            TextField(
                "tracking.example.com", text: $newDomain
            )
            .font(.subheadline)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            .onSubmit { addDomain() }
            Button(s.t("添加", "Add")) { addDomain() }
                .font(.subheadline)
                .disabled(
                    newDomain
                        .trimmingCharacters(in: .whitespaces)
                        .isEmpty
                )
        }
    }

    // MARK: 收集的数据类型

    private var collectedSection: some View {
        Section {
            if document.collectedDataTypes.isEmpty {
                Text(s.t(
                    "未声明收集任何数据。确实不收集（且 SDK 的"
                        + "收集由其自带清单声明）时保持为空。",
                    "No data collection declared. Keep empty if "
                        + "you truly collect nothing (SDK "
                        + "collection is declared in SDK manifests)."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            ForEach(document.collectedDataTypes) { entry in
                collectedEntryView(entry)
            }
            addDataTypeMenu
        } header: {
            Text(s.t(
                "收集的数据类型", "Collected Data Types"
            ))
        } footer: {
            Text(s.t(
                "每种数据一条：选用途（至少一个）、是否关联"
                    + "用户身份、是否用于追踪。同一种数据不要"
                    + "重复声明。",
                "One entry per data type: purposes (at least "
                    + "one), linked to identity, used for "
                    + "tracking. Do not declare a type twice."
            ))
        }
    }

    private var addDataTypeMenu: some View {
        Menu {
            ForEach(
                MXPrivacyManifestCatalog
                    .dataTypeGroups(chinese: chinese),
                id: \.self
            ) { group in
                Section(group) {
                    ForEach(
                        MXPrivacyManifestCatalog.dataTypes(
                            inGroup: group, chinese: chinese
                        )
                    ) { item in
                        Button(item.label(chinese: chinese)) {
                            if !document.addCollectedDataType(
                                item.value
                            ) {
                                message = s.t(
                                    "「\(item.label(chinese: true))」"
                                        + "已声明，不要重复添加。",
                                    "\"\(item.label(chinese: false))\""
                                        + " is already declared."
                                )
                            }
                        }
                        .disabled(
                            document.collectedDataTypes.contains {
                                $0.type == item.value
                            }
                        )
                    }
                }
            }
        } label: {
            Label(
                s.t("添加数据类型", "Add Data Type"),
                systemImage: "plus.circle"
            )
        }
    }

    private func collectedEntryView(
        _ entry: MXPrivacyCollectedDataEntry
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            dataTypePicker(entry)
            Toggle(
                s.t("关联用户身份", "Linked to identity"),
                isOn: entryBinding(entry, \.linkedToIdentity)
            )
            .font(.subheadline)
            Toggle(
                s.t("用于追踪", "Used for tracking"),
                isOn: entryBinding(entry, \.usedForTracking)
            )
            .font(.subheadline)
            Text(s.t("用途（至少选一个）", "Purposes (pick ≥1)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(MXPrivacyManifestCatalog.purposes) { purpose in
                purposeToggle(entry, purpose)
            }
            if !entry.extraValues.isEmpty {
                Text(s.t(
                    "含表单不管的键：\(entry.extraValues.keys
                        .sorted().joined(separator: "、"))，原样保留",
                    "Has unmanaged keys kept as-is: \(entry
                        .extraValues.keys.sorted()
                        .joined(separator: ", "))"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Button(role: .destructive) {
                document.removeCollectedDataType(id: entry.entryID)
            } label: {
                Label(
                    s.t("删除这条声明", "Delete this entry"),
                    systemImage: "trash"
                )
                .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
    }

    private func dataTypePicker(
        _ entry: MXPrivacyCollectedDataEntry
    ) -> some View {
        Picker(
            s.t("数据类型", "Data type"),
            selection: entryBinding(entry, \.type)
        ) {
            if MXPrivacyManifestCatalog
                .dataType(forValue: entry.type) == nil {
                Text(entry.type).tag(entry.type)
            }
            ForEach(MXPrivacyManifestCatalog.dataTypes) { item in
                Text(item.label(chinese: chinese)).tag(item.value)
            }
        }
        .font(.subheadline)
    }

    private func purposeToggle(
        _ entry: MXPrivacyCollectedDataEntry,
        _ purpose: MXPrivacyCatalogItem
    ) -> some View {
        Toggle(
            purpose.label(chinese: chinese),
            isOn: Binding(
                get: {
                    document.collectedDataTypes
                        .first { $0.entryID == entry.entryID }?
                        .purposes.contains(purpose.value) ?? false
                },
                set: { _ in
                    document.togglePurpose(
                        entryID: entry.entryID, purpose: purpose.value
                    )
                }
            )
        )
        .font(.subheadline)
    }

    private func entryBinding<Value>(
        _ entry: MXPrivacyCollectedDataEntry,
        _ keyPath: WritableKeyPath<MXPrivacyCollectedDataEntry, Value>
    ) -> Binding<Value> {
        Binding(
            get: {
                // 条目被删后绑定可能短暂悬空，回退到渲染时的值，
                // 不强解包。
                document.collectedDataTypes
                    .first { $0.entryID == entry.entryID }?[keyPath: keyPath]
                    ?? entry[keyPath: keyPath]
            },
            set: { newValue in
                guard let index = document.collectedDataTypes
                    .firstIndex(where: { $0.entryID == entry.entryID })
                else { return }
                document.collectedDataTypes[index][keyPath: keyPath] =
                    newValue
            }
        )
    }

    // MARK: Required Reason API

    private var accessedSection: some View {
        Section {
            ForEach(
                MXPrivacyManifestCatalog.accessedAPICategories
            ) { category in
                accessedCategoryView(category)
            }
            ForEach(unknownAccessedEntries) { entry in
                unknownAccessedRow(entry)
            }
        } header: {
            Text(s.t(
                "Required Reason API", "Required Reason APIs"
            ))
        } footer: {
            Text(s.t(
                "代码用到哪类 API 就开启哪类，并选与实际用法"
                    + "相符的理由代码（至少一个）；没用到的不要"
                    + "声明。理由代码以 Apple 官方文档为准。",
                "Enable each category your code actually uses "
                    + "and pick reason codes matching real usage "
                    + "(at least one); do not declare unused "
                    + "categories. Reason codes follow Apple's "
                    + "official documentation."
            ))
        }
    }

    private var unknownAccessedEntries: [MXPrivacyAccessedAPIEntry] {
        document.accessedAPITypes.filter {
            MXPrivacyManifestCatalog
                .accessedCategory(forValue: $0.category) == nil
        }
    }

    private func accessedCategoryView(
        _ category: MXPrivacyAccessedAPICategory
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: categoryBinding(category.value)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.label(chinese: chinese))
                    Text(category.value)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Text(category.exampleAPIs)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let entry = document.accessedEntry(
                forCategory: category.value
            ) {
                ForEach(category.reasons) { reason in
                    reasonToggle(entry, category, reason)
                }
                ForEach(
                    entry.reasons.filter {
                        category.reason(forCode: $0) == nil
                    },
                    id: \.self
                ) { code in
                    unknownReasonRow(category, code)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func reasonToggle(
        _ entry: MXPrivacyAccessedAPIEntry,
        _ category: MXPrivacyAccessedAPICategory,
        _ reason: MXPrivacyReasonCode
    ) -> some View {
        Toggle(isOn: Binding(
            get: {
                document.accessedEntry(forCategory: category.value)?
                    .reasons.contains(reason.code) ?? false
            },
            set: { _ in
                document.toggleReason(
                    category: category.value, reason: reason.code
                )
            }
        )) {
            VStack(alignment: .leading, spacing: 1) {
                Text(reason.code + (reason.isSDKOnly
                    ? s.t("（仅 SDK）", " (SDK only)") : ""))
                    .font(.subheadline.monospaced())
                Text(reason.detail(chinese: chinese))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func unknownReasonRow(
        _ category: MXPrivacyAccessedAPICategory, _ code: String
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(code).font(.subheadline.monospaced())
                Text(s.t(
                    "不在内置目录里，原样保留，请按官方文档核对",
                    "Not in the built-in catalog; kept as-is, "
                        + "verify against official documentation"
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
            Spacer()
            Button(role: .destructive) {
                document.toggleReason(
                    category: category.value, reason: code
                )
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                s.t("删除理由代码 \(code)",
                    "Delete reason code \(code)")
            )
        }
    }

    private func unknownAccessedRow(
        _ entry: MXPrivacyAccessedAPIEntry
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.category).font(.subheadline)
                Text(s.t(
                    "不在内置目录里，理由：\(entry.reasons
                        .joined(separator: "、"))，原样保留",
                    "Not in the built-in catalog; reasons: "
                        + "\(entry.reasons.joined(separator: ", "))"
                        + ", kept as-is"
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
            Spacer()
            Button(role: .destructive) {
                document.removeAccessedCategory(entry.category)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                s.t("删除类别 \(entry.category)",
                    "Delete category \(entry.category)")
            )
        }
    }

    private func categoryBinding(_ category: String) -> Binding<Bool> {
        Binding(
            get: { document.accessedEntry(forCategory: category) != nil },
            set: { enabled in
                if enabled {
                    document.addAccessedCategory(category)
                } else {
                    document.removeAccessedCategory(category)
                }
            }
        )
    }

    // MARK: 其他键 / 校验 / 提醒

    @ViewBuilder
    private var otherKeysSection: some View {
        if !document.otherKeys.isEmpty {
            Section {
                ForEach(document.otherKeys, id: \.self) { key in
                    HStack {
                        Text(key).font(.subheadline)
                        Spacer()
                        Button(role: .destructive) {
                            document.otherValues.removeValue(forKey: key)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            s.t("删除 \(key)", "Delete \(key)")
                        )
                    }
                }
            } header: {
                Text(s.t("其他键", "Other Keys"))
            } footer: {
                Text(s.t(
                    "表单不管的顶层键原样保留；要改值切到「源码」。",
                    "Unmanaged top-level keys are kept as-is; "
                        + "edit values in Source mode."
                ))
            }
        }
    }

    @ViewBuilder
    private var issuesSection: some View {
        let issues = document.validationIssues(chinese: chinese)
        if !issues.isEmpty {
            Section(s.t("校验（修好才能保存）",
                        "Validation (fix to save)")) {
                ForEach(issues, id: \.self) { issue in
                    Label(
                        issue,
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder
    private var warningsSection: some View {
        let warnings = document.warnings(chinese: chinese)
        if !warnings.isEmpty {
            Section(s.t("提醒", "Notes")) {
                ForEach(warnings, id: \.self) { warning in
                    Label(warning, systemImage: "bell")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 源码 / 解析失败

    private var sourceEditor: some View {
        VStack(spacing: 0) {
            TextEditor(text: $node.content)
                .font(MXTheme.codeFont())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Divider()
            Text(s.t(
                "直接改 XML；切回「表单」会重新解析，解析失败"
                    + "会报错。保存时官方四键自动补齐。",
                "Edit XML directly; switching back to Form "
                    + "re-parses. Saving fills in the four "
                    + "official keys."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private var parseErrorView: some View {
        MXEmptyState(
            systemImage: "exclamationmark.triangle.fill",
            title: s.t("隐私清单解析失败",
                       "Could not parse privacy manifest"),
            message: s.t(
                "文件不是合法的 PrivacyInfo.xcprivacy 结构，"
                    + "去源码修正，或重置为空模板重新填。",
                "The file is not a valid PrivacyInfo.xcprivacy; "
                    + "fix it in Source mode or reset to an "
                    + "empty template."
            ),
            tint: .orange
        ) {
            VStack(spacing: 8) {
                Button(s.t("去源码修正", "Fix in Source")) { tab = 1 }
                    .buttonStyle(.borderedProminent)
                Button(s.t("重置为空模板",
                           "Reset to Empty Template")) {
                    document = MXPrivacyManifestDocument.template()
                    parseError = nil
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: 动作

    private func addDomain() {
        if let error = document.addTrackingDomain(newDomain) {
            domainError = error
            return
        }
        domainError = nil
        newDomain = ""
        // 填了域名说明确实在追踪，顺手打开总开关保持一致。
        document.tracking = true
    }

    private func currentSerialized() -> String {
        if tab == 1,
           let parsed = try? MXPrivacyManifestDocument
               .parse(node.content) {
            return parsed.serialized()
        }
        return document.serialized()
    }

    private func startExport() {
        // 导出是把当前清单拿去别处用，校验问题不拦导出；
        // 问题已在表单「校验」节明示，保存仍会被拦。
        exportDocument = MXPrivacyManifestFileDocument(
            data: Data(currentSerialized().utf8)
        )
        showExporter = true
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let parsed = try MXPrivacyManifestDocument.parse(data)
                document = parsed
                parseError = nil
                tab = 0
                node.content = String(data: data, encoding: .utf8)
                    ?? parsed.serialized()
                message = s.t(
                    "已导入 \(url.lastPathComponent)，检查后点"
                        + "「保存」写回项目（保存时官方四键补齐）。",
                    "Imported \(url.lastPathComponent); review "
                        + "and tap Save to write it into the "
                        + "project."
                )
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func reloadFromNode(force: Bool = false) {
        guard force || node.content != loadedContent else { return }
        loadedContent = node.content
        if node.content
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document = MXPrivacyManifestDocument.template()
            parseError = nil
            return
        }
        do {
            document = try MXPrivacyManifestDocument
                .parse(node.content)
            parseError = nil
        } catch {
            parseError = error.localizedDescription
        }
    }

    private func save() {
        let toSave: MXPrivacyManifestDocument
        if tab == 1 {
            do {
                toSave = try MXPrivacyManifestDocument
                    .parse(node.content)
            } catch {
                message = error.localizedDescription
                return
            }
        } else {
            toSave = document
        }
        let issues = toSave.validationIssues(chinese: chinese)
        guard issues.isEmpty else {
            message = issues.joined(separator: "\n")
            return
        }
        node.content = toSave.serialized()
        store.save(node)
        loadedContent = node.content
        document = toSave
        document.missingTopLevelKeys = []
        parseError = nil
    }
}

/// fileExporter 用的 .xcprivacy 文档包装。
struct MXPrivacyManifestFileDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [UTType(filenameExtension: "xcprivacy") ?? .propertyList]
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

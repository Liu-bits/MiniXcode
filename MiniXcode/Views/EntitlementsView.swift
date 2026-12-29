import SwiftUI

/// Entitlements 表单编辑器（选中 *.entitlements 时显示）：
/// 按能力目录分组开关/列表/枚举编辑，表单不管的键原样保留可删，
/// 可添加自定义键，签名生成键只读提醒。切到「源码」可直接改
/// XML，切回表单重新解析；解析失败如实报错并停在源码。
struct EntitlementsView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var node: FileNode

    @State private var tab = 0  // 0 表单，1 源码
    @State private var document: EntitlementsDocument
    @State private var loadedContent: String
    @State private var parseError: String?
    /// 各列表能力「新增一项」的输入草稿（键 = entitlement 键）。
    @State private var newEntries: [String: String] = [:]
    // 自定义键草稿
    @State private var customKey = ""
    @State private var customIsBool = true
    @State private var customBoolValue = true
    @State private var customStringValue = ""
    @State private var customKeyError: String?

    init(store: WorkspaceStore, node: FileNode) {
        _store = ObservedObject(wrappedValue: store)
        _node = ObservedObject(wrappedValue: node)
        _loadedContent = State(initialValue: node.content)
        if let parsed = try? EntitlementsDocument.parse(node.content) {
            _document = State(initialValue: parsed)
            _parseError = State(initialValue: nil)
        } else {
            _document = State(initialValue: EntitlementsDocument())
            _parseError = State(
                initialValue: "Entitlements 解析失败，去源码修正。"
            )
        }
    }

    private var isDirty: Bool {
        tab == 0
            ? document.serialized() != loadedContent
            : node.isDirty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if tab == 1 {
                sourceEditor
            } else if let parseError {
                parseErrorView(parseError)
            } else {
                form
            }
        }
        .background(MXTheme.editorBackground)
        .onAppear { reloadFromNode() }
        .onChange(of: node.id) { _ in
            tab = 0
            newEntries = [:]
            reloadFromNode()
        }
        .onChange(of: tab) { newTab in
            if newTab == 0 {
                // 从源码切回表单：以源码为准重新解析。
                reloadFromNode()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(node.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(isDirty
                    ? "未保存"
                    : "已保存 · 已开启 \(document.enabledCapabilityCount) 项能力，签名时嵌入")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("编辑方式", selection: $tab) {
                Text("表单").tag(0)
                Text("源码").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(minWidth: 150)
            Button {
                save()
            } label: {
                Label("保存", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!isDirty)
        }
        .padding(12)
    }

    // MARK: 表单

    private var form: some View {
        Form {
            Section {
                Label(
                    "能力写进文件还不够：描述文件须在开发者后台开通对应"
                        + "能力；未签名 IPA 里 entitlements 不嵌入、不生效。",
                    systemImage: "info.circle"
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            ForEach(EntitlementsCatalog.groups, id: \.self) { group in
                Section(group) {
                    ForEach(
                        EntitlementsCatalog.capabilities(inGroup: group)
                    ) { capability in
                        capabilityRow(capability)
                    }
                }
            }
            customKeySection
            if !document.presentManagedKeys.isEmpty {
                Section {
                    ForEach(document.presentManagedKeys, id: \.self) { key in
                        otherKeyRow(key)
                    }
                } header: {
                    Text("签名生成键")
                } footer: {
                    Text("这些键签名时按描述文件重新生成，手写值会被覆盖；"
                        + "建议删除。")
                }
            }
            if !document.otherKeys.isEmpty {
                Section {
                    ForEach(document.otherKeys, id: \.self) { key in
                        otherKeyRow(key)
                    }
                } header: {
                    Text("其他键")
                } footer: {
                    Text("表单不管的键原样保留；要改值切到「源码」。")
                }
            }
            let issues = document.validationIssues(
                bundleIdentifier: store.currentProject?.bundleIdentifier
            )
            if !issues.isEmpty {
                Section("校验") {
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
            let warnings = document.warnings()
            if !warnings.isEmpty {
                Section("提醒") {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "bell")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func capabilityRow(
        _ capability: EntitlementCapability
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch capability.kind {
            case .bool, .fixedStringList:
                Toggle(isOn: enabledBinding(capability)) {
                    capabilityTitle(capability)
                }
            case .choice(let options):
                HStack {
                    capabilityTitle(capability)
                    Spacer()
                    Picker("", selection: choiceBinding(capability)) {
                        Text("未设置").tag("")
                        ForEach(options) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .labelsHidden()
                }
            case .string(let placeholder):
                capabilityTitle(capability)
                TextField(
                    placeholder,
                    text: stringBinding(capability.key)
                )
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            case .stringList(let placeholder):
                capabilityTitle(capability)
                ForEach(
                    document.stringList(forKey: capability.key),
                    id: \.self
                ) { entry in
                    EntitlementListRow(
                        entry: entry,
                        onCommit: { newValue in
                            replaceEntry(
                                entry, with: newValue, key: capability.key
                            )
                        },
                        onDelete: {
                            removeEntry(entry, key: capability.key)
                        }
                    )
                }
                HStack(spacing: 8) {
                    TextField(
                        placeholder,
                        text: newEntryBinding(capability.key)
                    )
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { addEntry(key: capability.key) }
                    Button("添加") { addEntry(key: capability.key) }
                        .font(.subheadline)
                        .disabled(
                            (newEntries[capability.key] ?? "")
                                .trimmingCharacters(in: .whitespaces)
                                .isEmpty
                        )
                }
            }
            Text(capability.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func capabilityTitle(
        _ capability: EntitlementCapability
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(capability.label)
            Text(capability.key)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func otherKeyRow(_ key: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(key)
                    .font(.subheadline)
                Text(document.summary(forKey: key))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button(role: .destructive) {
                document.values.removeValue(forKey: key)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除 \(key)")
        }
    }

    private var customKeySection: some View {
        Section {
            TextField(
                "键名，如 com.example.my-capability",
                text: $customKey
            )
            .font(.subheadline)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            Picker("值类型", selection: $customIsBool) {
                Text("布尔").tag(true)
                Text("字符串").tag(false)
            }
            .pickerStyle(.segmented)
            if customIsBool {
                Toggle("值", isOn: $customBoolValue)
            } else {
                TextField("字符串值", text: $customStringValue)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            if let customKeyError {
                Label(
                    customKeyError,
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.orange)
            }
            Button {
                addCustomKey()
            } label: {
                Label("添加自定义键", systemImage: "plus.circle")
            }
            .disabled(
                customKey.trimmingCharacters(in: .whitespaces).isEmpty
            )
        } header: {
            Text("自定义键")
        } footer: {
            Text("目录里没有的能力键可在这里添加；数组/字典值切到"
                + "「源码」写。")
        }
    }

    // MARK: 源码

    private var sourceEditor: some View {
        VStack(spacing: 0) {
            TextEditor(text: $node.content)
                .font(MXTheme.codeFont())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Divider()
            Text("直接改 XML；切回「表单」会重新解析，解析失败会报错。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
    }

    private func parseErrorView(_ message: String) -> some View {
        MXEmptyState(
            systemImage: "exclamationmark.triangle.fill",
            title: "Entitlements 解析失败",
            message: message,
            tint: .orange
        ) {
            Button("去源码修正") { tab = 1 }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: 绑定与保存

    private func enabledBinding(
        _ capability: EntitlementCapability
    ) -> Binding<Bool> {
        Binding(
            get: { document.isEnabled(capability) },
            set: { document.setEnabled($0, capability: capability) }
        )
    }

    private func choiceBinding(
        _ capability: EntitlementCapability
    ) -> Binding<String> {
        Binding(
            get: { document.stringValue(forKey: capability.key) },
            set: { document.setString($0, forKey: capability.key) }
        )
    }

    private func stringBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { document.stringValue(forKey: key) },
            set: { document.setString($0, forKey: key) }
        )
    }

    private func newEntryBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { newEntries[key] ?? "" },
            set: { newEntries[key] = $0 }
        )
    }

    private func addEntry(key: String) {
        let entry = (newEntries[key] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { return }
        var list = document.stringList(forKey: key)
        if !list.contains(entry) {
            list.append(entry)
            document.setStringList(list, forKey: key)
        }
        newEntries[key] = ""
    }

    private func replaceEntry(
        _ entry: String, with newValue: String, key: String
    ) {
        let trimmed = newValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        var list = document.stringList(forKey: key)
        guard let index = list.firstIndex(of: entry) else { return }
        if trimmed.isEmpty {
            list.remove(at: index)
        } else {
            list[index] = trimmed
        }
        document.setStringList(list, forKey: key)
    }

    private func removeEntry(_ entry: String, key: String) {
        var list = document.stringList(forKey: key)
        list.removeAll { $0 == entry }
        document.setStringList(list, forKey: key)
    }

    private func addCustomKey() {
        let value: PlistValue = customIsBool
            ? .bool(customBoolValue)
            : .string(customStringValue)
        if let error = document.addCustomKey(customKey, value: value) {
            customKeyError = error
            return
        }
        customKeyError = nil
        customKey = ""
        customStringValue = ""
        customBoolValue = true
    }

    private func reloadFromNode() {
        // 表单有未保存编辑且源码没变时不要重载（与 Info.plist 同口径）。
        guard node.content != loadedContent else { return }
        loadedContent = node.content
        do {
            document = try EntitlementsDocument.parse(node.content)
            parseError = nil
        } catch {
            parseError = error.localizedDescription
        }
    }

    private func save() {
        if tab == 1 {
            // 源码保存前先解析 + 校验，避免存进一份坏文件构建才发现。
            do {
                let parsed = try EntitlementsDocument.parse(node.content)
                let issues = parsed.validationIssues(
                    bundleIdentifier: store.currentProject?
                        .bundleIdentifier
                )
                guard issues.isEmpty else {
                    store.lastError = issues.joined(separator: "\n")
                    return
                }
            } catch {
                store.lastError = error.localizedDescription
                return
            }
            store.save(node)
            loadedContent = node.content
            store.log(.success, "Entitlements 已保存。")
            return
        }
        if store.saveEntitlements(document, path: node.relativePath) {
            loadedContent = document.serialized()
        }
    }
}

/// 列表能力的一项：本地草稿编辑，回车提交（清空提交 = 删除该项），
/// 右侧垃圾桶直接删。以条目字符串为身份，删除/改名后不串行。
private struct EntitlementListRow: View {
    let entry: String
    let onCommit: (String) -> Void
    let onDelete: () -> Void

    @State private var text: String

    init(
        entry: String,
        onCommit: @escaping (String) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.entry = entry
        self.onCommit = onCommit
        self.onDelete = onDelete
        _text = State(initialValue: entry)
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField(entry, text: $text)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { onCommit(text) }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除 \(entry)")
        }
    }
}

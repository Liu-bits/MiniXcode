import SwiftUI

/// 本地化文案表编辑器（选中 Localizable.xcstrings 时显示）：
/// 键列表 + 选中键的各语言译文编辑、添加/删除键与语言、
/// 从 Swift 源码扫描缺失键。每次编辑立即写回 .xcstrings；
/// 构建时编译成各语言 .lproj/Localizable.strings 进 .app。
struct LocalizationView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var node: FileNode

    @State private var catalog: LocalizationCatalog
    @State private var parseError: String?
    @State private var selectedKey: String?

    init(store: WorkspaceStore, node: FileNode) {
        _store = ObservedObject(wrappedValue: store)
        _node = ObservedObject(wrappedValue: node)
        if let parsed = try? LocalizationCatalog.parse(node.content) {
            _catalog = State(initialValue: parsed)
            _parseError = State(initialValue: nil)
            _selectedKey = State(initialValue: parsed.entries.first?.key)
        } else {
            _catalog = State(initialValue: LocalizationCatalog())
            _parseError = State(
                initialValue: "文案表解析失败，修正 JSON 后重新选中本文件。"
            )
            _selectedKey = State(initialValue: nil)
        }
    }
    @State private var searchText = ""
    @State private var showAddKey = false
    @State private var newKeyText = ""
    @State private var showRenameKey = false
    @State private var renameKeyText = ""
    @State private var scanMessage: String?

    private var filteredEntries: [LocalizationEntry] {
        guard !searchText.isEmpty else { return catalog.entries }
        return catalog.entries.filter {
            $0.key.localizedCaseInsensitiveContains(searchText)
                || $0.values.values.contains {
                    $0.localizedCaseInsensitiveContains(searchText)
                }
        }
    }

    private var selectedEntry: LocalizationEntry? {
        guard let selectedKey else { return filteredEntries.first }
        return catalog.entry(forKey: selectedKey) ?? filteredEntries.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let parseError {
                parseErrorView(parseError)
            } else {
                content
            }
        }
        .background(MXTheme.editorBackground)
        .onAppear { reloadFromNode() }
        .onChange(of: node.id) { _ in reloadFromNode() }
        .alert("新建键", isPresented: $showAddKey) {
            TextField("键，如 home_title", text: $newKeyText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("添加") { addKey() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("源语言译文默认等于键本身，其余语言留空待翻译。")
        }
        .alert("重命名键", isPresented: $showRenameKey) {
            TextField("新键名", text: $renameKeyText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("重命名") { renameSelectedKey() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("代码里引用这个键的地方也要一起改。")
        }
    }

    // MARK: 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .foregroundStyle(MXTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.name)
                        .font(.headline)
                    Text(statsText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button {
                        newKeyText = ""
                        showAddKey = true
                    } label: {
                        Label("新建键", systemImage: "plus")
                    }
                    Menu {
                        ForEach(
                            LocalizationLanguageCatalog.common,
                            id: \.identifier
                        ) { language in
                            Button {
                                addLanguage(language.identifier)
                            } label: {
                                if catalog.languages.contains(language.identifier) {
                                    Label(
                                        "\(language.label)（\(language.identifier)）",
                                        systemImage: "checkmark"
                                    )
                                } else {
                                    Text("\(language.label)（\(language.identifier)）")
                                }
                            }
                            .disabled(catalog.languages.contains(language.identifier))
                        }
                    } label: {
                        Label("添加语言", systemImage: "character.bubble")
                    }
                    Button {
                        scanSources()
                    } label: {
                        Label("从源码扫描缺失键", systemImage: "magnifyingglass")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加键或语言")
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("搜索键或译文", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .mxGlassCapsule()
            if let scanMessage {
                Text(scanMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    private var statsText: String {
        let total = catalog.entries.count
        let parts = catalog.languages.map { language in
            "\(language) \(catalog.translatedCount(in: language))/\(total)"
        }
        return "源语言 \(catalog.sourceLanguage) · " + parts.joined(separator: " · ")
    }

    // MARK: 内容

    private var content: some View {
        List {
            Section("键（\(filteredEntries.count)）") {
                if filteredEntries.isEmpty {
                    Text(catalog.entries.isEmpty
                        ? "还没有键，点右上角 + 新建，或从源码扫描。"
                        : "没有匹配「\(searchText)」的键。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(filteredEntries) { entry in
                    entryRow(entry)
                }
            }
            if let entry = selectedEntry {
                Section("译文 · \(entry.key)") {
                    entryDetail(entry)
                }
            }
            if catalog.languages.count > 1 {
                Section("语言") {
                    ForEach(catalog.languages, id: \.self) { language in
                        HStack {
                            Text("\(LocalizationLanguageCatalog.label(for: language))（\(language)）")
                            if language == catalog.sourceLanguage {
                                Text("源语言")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(catalog.translatedCount(in: language))/\(catalog.entries.count)")
                                .foregroundStyle(.secondary)
                            if language != catalog.sourceLanguage {
                                Button(role: .destructive) {
                                    removeLanguage(language)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除语言 \(language)")
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func entryRow(_ entry: LocalizationEntry) -> some View {
        Button {
            selectedKey = entry.key
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.key)
                        .font(MXTheme.codeFont())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(entry.values[catalog.sourceLanguage] ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                // 每种语言一个圆点：实心=已译，空心=待译。
                HStack(spacing: 3) {
                    ForEach(catalog.languages, id: \.self) { language in
                        Circle()
                            .fill(entry.isTranslated(in: language)
                                ? MXTheme.accent : Color.clear)
                            .overlay(
                                Circle().strokeBorder(
                                    MXTheme.separator, lineWidth: 0.5
                                )
                            )
                            .frame(width: 7, height: 7)
                    }
                }
                if entry.key == selectedEntry?.key {
                    Image(systemName: "checkmark")
                        .foregroundStyle(MXTheme.accent)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(entry.key == selectedEntry?.key)
        .accessibilityValue(
            "已译 \(catalog.languages.filter { entry.isTranslated(in: $0) }.count)"
                + "/\(catalog.languages.count) 种语言"
        )
        .contextMenu {
            Button {
                selectedKey = entry.key
                renameKeyText = entry.key
                showRenameKey = true
            } label: {
                Label("重命名键", systemImage: "pencil")
            }
            Button(role: .destructive) {
                removeKey(entry.key)
            } label: {
                Label("删除键", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                removeKey(entry.key)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func entryDetail(_ entry: LocalizationEntry) -> some View {
        ForEach(catalog.languages, id: \.self) { language in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(LocalizationLanguageCatalog.label(for: language))（\(language)）")
                        .font(.subheadline.weight(.medium))
                    if language == catalog.sourceLanguage {
                        Text("源语言")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(entry.isTranslated(in: language) ? "已翻译" : "待翻译")
                        .font(.caption)
                        .foregroundStyle(entry.isTranslated(in: language)
                            ? Color.green : Color.orange)
                }
                TextField(
                    "译文",
                    text: valueBinding(key: entry.key, language: language),
                    axis: .vertical
                )
                .font(.subheadline)
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("备注（给翻译者看）")
                .font(.subheadline.weight(.medium))
            TextField(
                "备注",
                text: commentBinding(key: entry.key),
                axis: .vertical
            )
            .font(.subheadline)
        }
        HStack {
            Button {
                renameKeyText = entry.key
                showRenameKey = true
            } label: {
                Label("重命名键", systemImage: "pencil")
            }
            Spacer()
            Button(role: .destructive) {
                removeKey(entry.key)
            } label: {
                Label("删除键", systemImage: "trash")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Text("改动立即写回 \(node.name)；构建时编译成各语言 "
            + ".lproj/Localizable.strings，空译文回退源语言。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func parseErrorView(_ message: String) -> some View {
        MXEmptyState(
            systemImage: "exclamationmark.triangle.fill",
            title: "文案表解析失败",
            message: message
                + "\n在文件树里以文本方式打开修正 JSON 后，重新选中本文件。",
            tint: .orange
        )
    }

    // MARK: 操作（每次编辑立即落盘）

    private func reloadFromNode() {
        do {
            catalog = try LocalizationCatalog.parse(node.content)
            parseError = nil
            // 切到另一个 .xcstrings 时旧选中键可能不在新表里，
            // 残留会让高亮/重命名指向不存在的键，重置到首键。
            if selectedKey == nil
                || catalog.entry(forKey: selectedKey ?? "") == nil {
                selectedKey = catalog.entries.first?.key
            }
        } catch {
            parseError = error.localizedDescription
        }
    }

    private func persist() {
        let content = catalog.serialized()
        node.content = content
        if store.writeProjectFile(path: node.relativePath, content: content) {
            node.savedContent = content
        }
    }

    private func addKey() {
        do {
            try catalog.addKey(newKeyText)
            selectedKey = newKeyText.trimmingCharacters(in: .whitespaces)
            persist()
            store.log(.success, "文案表已添加键 \(selectedKey ?? "")。")
        } catch {
            store.lastError = error.localizedDescription
        }
    }

    private func removeKey(_ key: String) {
        do {
            try catalog.removeKey(key)
            if selectedKey == key {
                selectedKey = catalog.entries.first?.key
            }
            persist()
            store.log(.info, "文案表已删除键 \(key)。")
        } catch {
            store.lastError = error.localizedDescription
        }
    }

    private func renameSelectedKey() {
        guard let oldKey = selectedEntry?.key else { return }
        do {
            try catalog.renameKey(oldKey, to: renameKeyText)
            selectedKey = renameKeyText.trimmingCharacters(in: .whitespaces)
            persist()
        } catch {
            store.lastError = error.localizedDescription
        }
    }

    private func addLanguage(_ language: String) {
        catalog.addLanguage(language)
        persist()
        store.log(.success, "文案表已添加语言 \(language)，全部键待翻译。")
    }

    private func removeLanguage(_ language: String) {
        catalog.removeLanguage(language)
        persist()
        store.log(.info, "文案表已删除语言 \(language)。")
    }

    private func scanSources() {
        let sources = store.allFiles
            .filter { $0.fileExtension == "swift" }
            .map { $0.content }
        let missing = catalog.missingKeys(inSwiftSources: sources)
        guard !missing.isEmpty else {
            scanMessage = "扫描完成：源码里的本地化键都已在文案表中。"
            return
        }
        for key in missing {
            try? catalog.addKey(key)
        }
        selectedKey = missing.first
        persist()
        scanMessage = "扫描完成：已补入 \(missing.count) 个缺失键"
            + "（\(missing.prefix(5).joined(separator: "、"))"
            + (missing.count > 5 ? "…" : "") + "），其余语言待翻译。"
        store.log(.success, scanMessage ?? "")
    }

    private func valueBinding(key: String, language: String) -> Binding<String> {
        Binding(
            get: { catalog.entry(forKey: key)?.values[language] ?? "" },
            set: { newValue in
                try? catalog.setValue(newValue, forKey: key, language: language)
                persist()
            }
        )
    }

    private func commentBinding(key: String) -> Binding<String> {
        Binding(
            get: { catalog.entry(forKey: key)?.comment ?? "" },
            set: { newValue in
                try? catalog.setComment(newValue, forKey: key)
                persist()
            }
        )
    }
}

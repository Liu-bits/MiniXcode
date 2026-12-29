import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 主题编辑器：浅色/深色各选一个主题（跟随系统时按外观切换），
/// 内置预置点按即用，复制一份为我的主题后可逐角色改色
/// （取色器 + 十六进制）、改名、翻明暗、删除；
/// 与 Xcode 互通：导出/导入 .xccolortheme，也支持 JSON 无损往返。
/// 预览走编辑器同一套 SwiftHighlighter，所见即所得；
/// 对比度不达标只警告不拦截，保存时明说。
struct ThemeEditorView: View {
    @ObservedObject var store: MXEditorThemeStore = .shared
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var editingTheme: MXEditorTheme?
    @State private var deleteCandidate: MXEditorTheme?
    @State private var message: String?
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportDocument = MXThemeDocument(data: Data())
    @State private var exportFileName = "Theme"
    @State private var exportContentType: UTType = .data

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    var body: some View {
        NavigationStack {
            List {
                previewSection
                themeSection(isDark: false)
                themeSection(isDark: true)
                if let error = store.lastPersistenceError {
                    Section {
                        Label(
                            s.t("主题保存失败：\(error)",
                                "Failed to save themes: \(error)"),
                            systemImage: "exclamationmark.triangle"
                        )
                        .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(s.t("编辑器主题", "Editor Themes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            createTheme(isDark: false)
                        } label: {
                            Label(s.t("新建浅色主题", "New Light Theme"),
                                  systemImage: "sun.max")
                        }
                        Button {
                            createTheme(isDark: true)
                        } label: {
                            Label(s.t("新建深色主题", "New Dark Theme"),
                                  systemImage: "moon")
                        }
                        Divider()
                        Button {
                            showImporter = true
                        } label: {
                            Label(
                                s.t("导入主题（.xccolortheme / JSON）",
                                    "Import Theme (.xccolortheme / JSON)"),
                                systemImage: "square.and.arrow.down"
                            )
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(s.t("新建或导入主题",
                                            "New or import theme"))
                }
            }
            .sheet(item: $editingTheme) { theme in
                ThemeEditView(store: store, theme: theme) { saved in
                    message = s.t(
                        "已保存主题「\(saved.name)」。",
                        "Saved theme \"\(saved.name)\"."
                    )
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
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFileName
            ) { result in
                if case .failure(let error) = result {
                    message = error.localizedDescription
                }
            }
            .confirmationDialog(
                deleteCandidate.map {
                    s.t("删除主题「\($0.name)」？",
                        "Delete theme \"\($0.name)\"?")
                } ?? "",
                isPresented: Binding(
                    get: { deleteCandidate != nil },
                    set: { if !$0 { deleteCandidate = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(s.t("删除", "Delete"), role: .destructive) {
                    if let candidate = deleteCandidate {
                        if store.delete(id: candidate.id) {
                            message = s.t(
                                "已删除「\(candidate.name)」，"
                                    + "正用它的外观已退回默认主题。",
                                "Deleted \"\(candidate.name)\"; "
                                    + "its appearance fell back to the default theme."
                            )
                        } else {
                            message = MXEditorThemeError.builtInReadOnly
                                .message(chinese: chinese)
                        }
                    }
                    deleteCandidate = nil
                }
                Button(s.t("取消", "Cancel"), role: .cancel) {
                    deleteCandidate = nil
                }
            }
            .alert(
                s.t("编辑器主题", "Editor Themes"),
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
    }

    // MARK: - 预览与列表

    private var previewSection: some View {
        Section {
            MXThemePreview(
                theme: store.resolvedTheme(isDark: colorScheme == .dark),
                fontSize: MXTheme.scaledEditorFontSize(
                    base: settings.editorFontSize,
                    dynamicTypeSize: .large
                )
            )
            LabeledContent(
                s.t("浅色外观用", "Light appearance"),
                value: store.resolvedTheme(isDark: false).name
            )
            LabeledContent(
                s.t("深色外观用", "Dark appearance"),
                value: store.resolvedTheme(isDark: true).name
            )
        } header: {
            Text(s.t("当前预览", "Preview"))
        } footer: {
            Text(s.t(
                "预览是当前外观实际生效的主题，走编辑器同一套语法高亮。点下面的主题即选中到对应外观，另一外观不受影响。",
                "The preview is the theme active for the current appearance, rendered with the editor's own syntax highlighter. Tap a theme to select it for its appearance; the other appearance is untouched."
            ))
        }
    }

    private func themeSection(isDark: Bool) -> some View {
        Section {
            ForEach(store.themes(isDark: isDark)) { theme in
                themeRow(theme)
            }
        } header: {
            Text(isDark
                ? s.t("深色主题", "Dark Themes")
                : s.t("浅色主题", "Light Themes"))
        }
    }

    private func themeRow(_ theme: MXEditorTheme) -> some View {
        let selected = store.isSelected(theme)
        return Button {
            store.select(id: theme.id)
        } label: {
            HStack(spacing: 12) {
                swatches(theme)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.name)
                        .foregroundStyle(.primary)
                    Text(theme.isBuiltIn
                        ? s.t("内置预置", "Built-in")
                        : s.t("我的主题", "Mine"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !theme.contrastWarnings.isEmpty {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityLabel(s.t(
                            "有 \(theme.contrastWarnings.count) 个颜色对比度偏低",
                            "\(theme.contrastWarnings.count) colors have low contrast"
                        ))
                }
                if selected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(MXTheme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(selected)
        .accessibilityHint(s.t(
            "点按选中到\(theme.isDark ? "深色" : "浅色")外观，长按可复制、编辑与导出",
            "Tap to select for the \(theme.isDark ? "dark" : "light") appearance; long-press to duplicate, edit and export"
        ))
        .contextMenu {
            if !theme.isBuiltIn {
                Button {
                    editingTheme = theme
                } label: {
                    Label(s.t("编辑颜色", "Edit Colors"),
                          systemImage: "paintpalette")
                }
            }
            Button {
                duplicate(theme)
            } label: {
                Label(s.t("复制为我的主题", "Duplicate as Mine"),
                      systemImage: "plus.square.on.square")
            }
            Button {
                export(theme, xcodeFormat: true)
            } label: {
                Label(s.t("导出 .xccolortheme（给 Xcode）",
                          "Export .xccolortheme (for Xcode)"),
                      systemImage: "square.and.arrow.up")
            }
            Button {
                export(theme, xcodeFormat: false)
            } label: {
                Label(s.t("导出 JSON", "Export JSON"),
                      systemImage: "doc.text")
            }
            if !theme.isBuiltIn {
                Button(role: .destructive) {
                    deleteCandidate = theme
                } label: {
                    Label(s.t("删除", "Delete"), systemImage: "trash")
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if !theme.isBuiltIn {
                Button {
                    editingTheme = theme
                } label: {
                    Label(s.t("编辑", "Edit"), systemImage: "paintpalette")
                }
                .tint(MXTheme.accent)
                Button(role: .destructive) {
                    deleteCandidate = theme
                } label: {
                    Label(s.t("删除", "Delete"), systemImage: "trash")
                }
            } else {
                Button {
                    duplicate(theme)
                } label: {
                    Label(s.t("复制", "Duplicate"),
                          systemImage: "plus.square.on.square")
                }
                .tint(MXTheme.accent)
            }
        }
    }

    /// 一排色点：背景底 + 关键字/字符串/注释/类型，
    /// 不打开预览也能分辨主题气质。
    private func swatches(_ theme: MXEditorTheme) -> some View {
        HStack(spacing: 3) {
            ForEach(
                [MXSyntaxRole.keyword, .string, .comment, .type],
                id: \.self
            ) { role in
                Circle()
                    .fill(theme.color(for: role).swiftUIColor)
                    .frame(width: 10, height: 10)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background(
            theme.background.swiftUIColor,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(MXTheme.separator.opacity(0.6), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }

    // MARK: - 动作

    private func createTheme(isDark: Bool) {
        do {
            let base = isDark
                ? s.t("我的深色主题", "My Dark Theme")
                : s.t("我的浅色主题", "My Light Theme")
            let theme = try store.create(
                name: store.uniqueName(basedOn: base), isDark: isDark
            )
            store.select(id: theme.id)
            editingTheme = theme
        } catch let error as MXEditorThemeError {
            message = error.message(chinese: chinese)
        } catch {
            message = error.localizedDescription
        }
    }

    private func duplicate(_ theme: MXEditorTheme) {
        do {
            let copy = try store.duplicate(
                id: theme.id,
                name: s.t("\(theme.name) 副本", "\(theme.name) Copy")
            )
            store.select(id: copy.id)
            editingTheme = copy
        } catch let error as MXEditorThemeError {
            message = error.message(chinese: chinese)
        } catch {
            message = error.localizedDescription
        }
    }

    private func export(_ theme: MXEditorTheme, xcodeFormat: Bool) {
        do {
            let data = xcodeFormat
                ? try MXEditorThemeCodec.exportXcodeThemeData(theme)
                : try MXEditorThemeCodec.exportJSONData(theme)
            exportDocument = MXThemeDocument(data: data)
            exportFileName = theme.name
            exportContentType = xcodeFormat
                ? (UTType(filenameExtension: "xccolortheme") ?? .data)
                : .json
            showExporter = true
        } catch {
            message = error.localizedDescription
        }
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
                let theme = try store.importTheme(
                    data: data, fileName: url.lastPathComponent
                )
                message = s.t(
                    "已导入并选中主题「\(theme.name)」"
                        + "（\(theme.isDark ? "深色" : "浅色")外观）。"
                        + "Xcode 主题里 MiniXcode 不认的键已忽略，"
                        + "缺失颜色用默认主题补齐。",
                    "Imported and selected \"\(theme.name)\" "
                        + "for the \(theme.isDark ? "dark" : "light") appearance. "
                        + "Keys MiniXcode doesn't use were ignored; "
                        + "missing colors were filled from the default theme."
                )
            } catch let error as MXEditorThemeError {
                message = error.message(chinese: chinese)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private static var importableTypes: [UTType] {
        var types: [UTType] = [.json, .data]
        if let type = UTType(filenameExtension: "xccolortheme") {
            types.insert(type, at: 0)
        }
        return types
    }
}

// MARK: - 主题预览（真高亮）

/// 用编辑器同一套 SwiftHighlighter 渲染示例代码，
/// 预览色与真编辑器逐色一致，不另维护一份假预览。
struct MXThemePreview: View {
    var theme: MXEditorTheme
    var fontSize: Double = AppSettings.defaultEditorFontSize

    static let sampleCode = """
        struct ContentView: View {
            // 问候计数
            @State private var count = 42
            var body: some View {
                Text("Hello, MiniXcode")
            }
        }
        """

    var body: some View {
        Text(attributedSample)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(theme.background.swiftUIColor)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        MXTheme.separator.opacity(0.6), lineWidth: 0.5
                    )
            )
            .clipShape(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .accessibilityLabel(theme.name)
    }

    private var attributedSample: AttributedString {
        let highlighted = SwiftHighlighter.highlight(
            Self.sampleCode, currentLine: 3,
            fontSize: fontSize, theme: theme
        )
        return AttributedString(highlighted)
    }
}

// MARK: - 单个主题编辑

/// 编辑一个自定义主题：名字、明暗、九个角色逐个取色。
/// 草稿先在本地改，预览实时跟随，点保存才入库；
/// 对比度警告实时列出但不拦保存。
private struct ThemeEditView: View {
    @ObservedObject var store: MXEditorThemeStore
    var onSaved: (MXEditorTheme) -> Void
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var draft: MXEditorTheme
    @State private var errorMessage: String?

    init(
        store: MXEditorThemeStore, theme: MXEditorTheme,
        onSaved: @escaping (MXEditorTheme) -> Void
    ) {
        self.store = store
        self.onSaved = onSaved
        _draft = State(initialValue: theme)
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MXThemePreview(theme: draft)
                        .listRowInsets(EdgeInsets(
                            top: 8, leading: 8, bottom: 8, trailing: 8
                        ))
                } header: {
                    Text(s.t("预览", "Preview"))
                }

                Section {
                    TextField(
                        s.t("主题名", "Theme name"), text: $draft.name
                    )
                    .autocorrectionDisabled()
                    Picker(
                        s.t("外观", "Appearance"),
                        selection: $draft.isDark
                    ) {
                        Text(s.t("浅色", "Light")).tag(false)
                        Text(s.t("深色", "Dark")).tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(s.t("名称与外观", "Name & Appearance"))
                } footer: {
                    Text(s.t(
                        "外观决定它用于浅色还是深色外观；改外观后保存会选中到新外观。",
                        "Appearance decides whether it applies to light or dark; saving after a change selects it for the new appearance."
                    ))
                }

                Section {
                    ForEach(MXSyntaxRole.allCases, id: \.self) { role in
                        roleRow(role)
                    }
                } header: {
                    Text(s.t("颜色", "Colors"))
                } footer: {
                    Text(s.t(
                        "点色块用取色器选，或直接改十六进制（如 #FD5C9E，可带透明度 #4D451F8C）。",
                        "Tap a swatch to use the color picker, or edit the hex value (e.g. #FD5C9E, with alpha #4D451F8C)."
                    ))
                }

                if !draft.contrastWarnings.isEmpty {
                    Section {
                        ForEach(
                            draft.contrastWarnings, id: \.role
                        ) { warning in
                            Label(
                                s.t(
                                    "\(warning.role.title(chinese: true))与背景对比度 \(String(format: "%.1f", warning.ratio))，低于建议的 \(String(format: "%.1f", warning.minimum))，可能看不清。",
                                    "\(warning.role.title(chinese: false)) contrast \(String(format: "%.1f", warning.ratio)) is below the recommended \(String(format: "%.1f", warning.minimum)) and may be hard to read."
                                ),
                                systemImage: "exclamationmark.triangle"
                            )
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        }
                    } header: {
                        Text(s.t("对比度提醒", "Contrast Warnings"))
                    } footer: {
                        Text(s.t(
                            "只是提醒，不拦保存——配色是你的自由。",
                            "Warnings only; saving is never blocked — the palette is yours."
                        ))
                    }
                }
            }
            .navigationTitle(draft.name.isEmpty
                ? s.t("编辑主题", "Edit Theme") : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("保存", "Save")) { save() }
                }
            }
            .alert(
                s.t("编辑主题", "Edit Theme"),
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button(s.t("好", "OK"), role: .cancel) {
                    errorMessage = nil
                }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func roleRow(_ role: MXSyntaxRole) -> some View {
        HStack(spacing: 12) {
            Text(role.title(chinese: chinese))
            Spacer()
            HexColorField(
                color: draft.color(for: role),
                chinese: chinese
            ) { newColor in
                draft = draft.setting(newColor, for: role)
            }
            ColorPicker(
                role.title(chinese: chinese),
                selection: colorBinding(role),
                supportsOpacity: role == .currentLine
            )
            .labelsHidden()
            .accessibilityLabel(role.title(chinese: chinese))
        }
    }

    private func colorBinding(_ role: MXSyntaxRole) -> Binding<Color> {
        Binding(
            get: { draft.color(for: role).swiftUIColor },
            set: { newValue in
                draft = draft.setting(
                    MXThemeColor(color: newValue), for: role
                )
            }
        )
    }

    private func save() {
        do {
            let saved = try store.update(draft)
            onSaved(saved)
            dismiss()
        } catch let error as MXEditorThemeError {
            errorMessage = error.message(chinese: chinese)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// 十六进制颜色输入：回车/失焦提交，写错了明说并恢复原值，
/// 不静默吞掉也不把草稿改成错色。
private struct HexColorField: View {
    var color: MXThemeColor
    var chinese: Bool
    var onCommit: (MXThemeColor) -> Void

    @State private var text: String = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("#RRGGBB", text: $text)
            .font(.system(.footnote, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .frame(width: 96)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.characters)
            .focused($focused)
            .foregroundStyle(invalid ? Color.red : Color.secondary)
            .onAppear { text = color.hexString }
            .onChange(of: color) { newColor in
                if !focused { text = newColor.hexString }
            }
            .onSubmit { commit() }
            .onChange(of: focused) { isFocused in
                if !isFocused { commit() }
            }
            .accessibilityLabel(chinese ? "十六进制颜色" : "Hex color")
            .accessibilityValue(text)
    }

    private func commit() {
        guard text != color.hexString else {
            invalid = false
            return
        }
        if let parsed = MXThemeColor(hex: text) {
            invalid = false
            text = parsed.hexString
            onCommit(parsed)
        } else {
            invalid = true
            text = color.hexString
        }
    }
}

// MARK: - 颜色桥接与导出文档

extension MXThemeColor {
    /// 从 SwiftUI Color（取色器结果）取分量。
    init(color: Color) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        _ = UIColor(color).getRed(
            &red, green: &green, blue: &blue, alpha: &alpha
        )
        self.init(
            red: Double(red), green: Double(green),
            blue: Double(blue), alpha: Double(alpha)
        )
    }
}

/// fileExporter 用的主题文件包装（.xccolortheme / JSON 共用）。
struct MXThemeDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .json] }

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

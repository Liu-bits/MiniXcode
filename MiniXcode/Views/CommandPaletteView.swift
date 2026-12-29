import SwiftUI

/// 命令面板 / 快速打开文件 / 键盘快捷键总览（三页签共用一个弹层）。
///
/// - 命令页：搜索全部命令（中文/英文/拼音别名/快捷键文本都可搜），
///   空查询置顶最近使用；不可用的命令置灰并明说原因，不藏不假装。
/// - 文件页（⌘⇧O）：按文件名/路径模糊匹配，点按打开到活动窗格。
/// - 快捷键页：按分类列全部命令与快捷键（登记表单一数据源，
///   与真实绑定同源），无快捷键的明说靠触摸入口；点按可直接执行。
///
/// 触摸优先：没有外接键盘也能全程点按完成；有键盘时
/// ↑/↓ 移动选中、回车执行选中（或第一条可用）命令、Esc 关闭。
struct CommandPaletteView: View {
    /// 宿主当前状态（决定哪些命令可用及置灰原因）。
    let context: MXCommandContext
    /// 快速打开候选文件（项目全部文件，宿主传入）。
    let files: [FileNode]
    /// 已打开标签的 file id（文件页空查询时置顶这一组）。
    let openTabIDs: [UUID]
    /// 最近使用（宿主持有并持久化，这里只读展示）。
    let recents: MXCommandRecents
    /// 执行命令（宿主负责分发并记录最近使用）。
    let onRunCommand: (MXCommandID) -> Void
    /// 打开文件（宿主决定打开到哪个窗格/窗口）。
    let onOpenFile: (FileNode) -> Void

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var mode: MXCommandPaletteMode
    @State private var query = ""
    @State private var selectedCommandID: MXCommandID?
    @State private var selectedFileID: UUID?
    @FocusState private var searchFocused: Bool

    init(
        context: MXCommandContext,
        files: [FileNode],
        openTabIDs: [UUID] = [],
        recents: MXCommandRecents,
        initialMode: MXCommandPaletteMode = .commands,
        onRunCommand: @escaping (MXCommandID) -> Void,
        onOpenFile: @escaping (FileNode) -> Void
    ) {
        self.context = context
        self.files = files
        self.openTabIDs = openTabIDs
        self.recents = recents
        self.onRunCommand = onRunCommand
        self.onOpenFile = onOpenFile
        _mode = State(initialValue: initialMode)
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                modePicker
                searchBar
                Divider()
                content
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .background { paletteKeyboardShortcuts }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear {
            resetSelection()
            // 不自动聚焦搜索框：触摸设备上会弹软键盘盖住列表。
            // 点搜索框即可输入；↑/↓ 与 Esc 不依赖焦点。
        }
        .onChange(of: mode) { _ in
            query = ""
            resetSelection()
        }
        .onChange(of: query) { _ in resetSelection() }
    }

    private var navigationTitle: String {
        switch mode {
        case .commands: return s.t("命令面板", "Command Palette")
        case .files: return s.t("快速打开文件", "Quick Open File")
        case .shortcuts: return s.t("键盘快捷键", "Keyboard Shortcuts")
        }
    }

    // MARK: - 页签与搜索

    private var modePicker: some View {
        Picker(s.t("模式", "Mode"), selection: $mode) {
            Label(s.t("命令", "Commands"), systemImage: "command")
                .tag(MXCommandPaletteMode.commands)
            Label(s.t("文件", "Files"), systemImage: "doc.text")
                .tag(MXCommandPaletteMode.files)
            Label(s.t("快捷键", "Shortcuts"), systemImage: "keyboard")
                .tag(MXCommandPaletteMode.shortcuts)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private var searchPlaceholder: String {
        switch mode {
        case .commands:
            return s.t("搜索命令，如 保存 / rename / ⌘S",
                       "Search commands, e.g. save / ⌘S")
        case .files:
            return s.t("搜索文件名或路径", "Search file name or path")
        case .shortcuts:
            return s.t("搜索命令或快捷键", "Search commands or shortcuts")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.caption)
                .accessibilityHidden(true)
            TextField(searchPlaceholder, text: $query)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($searchFocused)
                .onSubmit { runSelected() }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.t("清除搜索", "Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MXTheme.sidebarBackground)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    /// ↑/↓ 移动选中、Esc 关闭。回车走搜索框 onSubmit。
    private var paletteKeyboardShortcuts: some View {
        Group {
            Button("") { moveSelection(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: [])
            Button("") { moveSelection(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: [])
            Button("") { dismiss() }
                .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .commands: commandList
        case .files: fileList
        case .shortcuts: shortcutList
        }
    }

    // MARK: 命令页

    /// 命令页当前展示顺序（键盘选中与回车执行都按这份顺序）。
    private var visibleCommands: [MXCommand] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            // 空查询：最近使用置顶，其余按分类登记顺序，
            // 最近里已出现的命令不在下面重复。
            let recentCommands = recents.commands
            let recentIDs = Set(recentCommands.map(\.id))
            let rest = MXCommandRegistry.groupedForOverview(query: "")
                .flatMap(\.commands)
                .filter { !recentIDs.contains($0.id) }
            return recentCommands + rest
        }
        return MXCommandRegistry.search(query: query, context: context)
    }

    private var commandList: some View {
        let visible = visibleCommands
        return Group {
            if visible.isEmpty {
                emptyState(
                    systemImage: "command",
                    title: s.t("没有匹配的命令", "No matching commands"),
                    message: s.t(
                        "换个说法试试：中文、英文、拼音或快捷键（如 ⌘S）都可搜。",
                        "Try Chinese, English, pinyin or a shortcut like ⌘S."
                    )
                )
            } else {
                ScrollViewReader { proxy in
                    List {
                        if query.trimmingCharacters(
                            in: .whitespaces
                        ).isEmpty {
                            commandSections
                        } else {
                            ForEach(visible) { command in
                                commandRow(command)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: selectedCommandID) { selected in
                        if let selected {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                proxy.scrollTo(selected, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    /// 空查询时的分组：最近使用 + 各分类。
    @ViewBuilder
    private var commandSections: some View {
        let recentCommands = recents.commands
        if !recentCommands.isEmpty {
            Section {
                ForEach(recentCommands) { command in
                    commandRow(command)
                }
            } header: {
                Label(s.t("最近使用", "Recently Used"),
                      systemImage: "clock.arrow.circlepath")
            }
        }
        let recentIDs = Set(recentCommands.map(\.id))
        ForEach(
            MXCommandRegistry.groupedForOverview(query: "")
        ) { group in
            let commands = group.commands.filter {
                !recentIDs.contains($0.id)
            }
            if !commands.isEmpty {
                Section {
                    ForEach(commands) { command in
                        commandRow(command)
                    }
                } header: {
                    Label(group.category.title(chinese: chinese),
                          systemImage: group.category.systemImage)
                }
            }
        }
    }

    // MARK: 快捷键总览页

    private var shortcutList: some View {
        let groups = MXCommandRegistry.groupedForOverview(query: query)
        return Group {
            if groups.isEmpty {
                emptyState(
                    systemImage: "keyboard",
                    title: s.t("没有匹配的快捷键", "No matching shortcuts"),
                    message: s.t(
                        "换个说法试试：命令名或快捷键（如 ⌘⇧P）都可搜。",
                        "Try a command name or a shortcut like ⌘⇧P."
                    )
                )
            } else {
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.commands) { command in
                                commandRow(command)
                            }
                        } header: {
                            Label(
                                group.category.title(chinese: chinese),
                                systemImage: group.category.systemImage
                            )
                        }
                    }
                    Section {
                        Text(s.t(
                            "快捷键供外接键盘加速，每条命令都有触摸入口，"
                                + "在总览或命令面板（⇧⌘P）里点按也可直接执行。"
                                + "置灰的命令是当前状态下不可用，原因写在标题下。",
                            "Shortcuts speed up an external keyboard; every "
                                + "command also has a touch entry and can be "
                                + "tapped here or in the palette (⇧⌘P). "
                                + "Dimmed commands are unavailable right "
                                + "now, with the reason under the title."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: 文件页

    /// 文件页当前展示顺序。
    private var visibleFiles: [FileNode] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            // 空查询：已打开标签置顶，其余按路径排序。
            let openIDs = Set(openTabIDs)
            let open = openTabIDs.compactMap { id in
                files.first { $0.id == id }
            }
            let rest = files
                .filter { !openIDs.contains($0.id) }
                .sorted { $0.relativePath < $1.relativePath }
            return open + rest
        }
        let indices = MXQuickOpen.rank(
            paths: files.map(\.relativePath), query: query
        )
        return indices.map { files[$0] }
    }

    private var fileList: some View {
        let visible = visibleFiles
        return Group {
            if files.isEmpty {
                emptyState(
                    systemImage: "doc.text",
                    title: s.t("项目里还没有文件", "No files in this project"),
                    message: s.t(
                        "先新建或打开项目，文件会出现在这里。",
                        "Create or open a project first."
                    )
                )
            } else if visible.isEmpty {
                emptyState(
                    systemImage: "doc.text.magnifyingglass",
                    title: s.t("没有匹配的文件", "No matching files"),
                    message: s.t(
                        "按文件名或路径片段搜索，如 ContentView 或 Views/。",
                        "Search by file name or path fragment."
                    )
                )
            } else {
                ScrollViewReader { proxy in
                    List {
                        if query.trimmingCharacters(
                            in: .whitespaces
                        ).isEmpty, !openTabIDs.isEmpty {
                            Section {
                                ForEach(
                                    visible.filter {
                                        openTabIDs.contains($0.id)
                                    }
                                ) { file in
                                    fileRow(file)
                                }
                            } header: {
                                Label(s.t("已打开", "Open Tabs"),
                                      systemImage: "rectangle.stack")
                            }
                            Section {
                                ForEach(
                                    visible.filter {
                                        !openTabIDs.contains($0.id)
                                    }
                                ) { file in
                                    fileRow(file)
                                }
                            } header: {
                                Label(s.t("全部文件", "All Files"),
                                      systemImage: "folder")
                            }
                        } else {
                            ForEach(visible) { file in
                                fileRow(file)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: selectedFileID) { selected in
                        if let selected {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                proxy.scrollTo(selected, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    private func fileRow(_ file: FileNode) -> some View {
        let isSelected = selectedFileID == file.id
        return Button {
            open(file)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: file.fileExtension == "swift"
                    ? "swift" : "doc.text")
                    .foregroundStyle(file.fileExtension == "swift"
                        ? Color.orange : Color.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(file.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if file.isDirty {
                            Circle().fill(Color.secondary)
                                .frame(width: 5, height: 5)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(file.relativePath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if openTabIDs.contains(file.id) {
                    Text(s.t("已打开", "Open"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(file.id)
        .listRowBackground(
            isSelected ? MXTheme.selection : Color.clear
        )
        .accessibilityLabel(
            file.relativePath
                + (file.isDirty
                    ? s.t("，未保存", ", unsaved") : "")
        )
        .mxAccessibilitySelected(isSelected)
    }

    // MARK: 命令行

    private func commandRow(_ command: MXCommand) -> some View {
        let unmet = command.unmetRequirement(in: context)
        let isAvailable = unmet == nil
        let isSelected = selectedCommandID == command.id
            && mode == .commands
        let subtitle: String = {
            if let unmet {
                return unmet.unmetReason(chinese: chinese)
            }
            return command.detail(chinese: chinese)
        }()
        return Button {
            guard isAvailable else { return }
            run(command)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: command.systemImage)
                    .foregroundStyle(isAvailable
                        ? MXTheme.accent : Color.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(command.title(chinese: chinese))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isAvailable
                            ? Color.primary : Color.secondary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(unmet == nil
                                ? Color.secondary : Color.orange)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if let shortcut = command.shortcut {
                    MXShortcutCaps(shortcut: shortcut)
                        .opacity(isAvailable ? 1 : 0.45)
                } else if mode == .shortcuts {
                    Text(s.t("触摸入口", "Touch only"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(command.id)
        .listRowBackground(
            isSelected ? MXTheme.selection : Color.clear
        )
        .accessibilityLabel(accessibilityLabel(
            for: command, unmet: unmet
        ))
        .mxAccessibilitySelected(isSelected)
    }

    private func accessibilityLabel(
        for command: MXCommand,
        unmet: MXCommandRequirement?
    ) -> String {
        var parts = [command.title(chinese: chinese)]
        if let shortcut = command.shortcut {
            parts.append(shortcut.spokenText)
        }
        if let unmet {
            parts.append(s.t("当前不可用：", "Unavailable: ")
                + unmet.unmetReason(chinese: chinese))
        } else if !command.detail(chinese: chinese).isEmpty {
            parts.append(command.detail(chinese: chinese))
        }
        return parts.joined(separator: "，")
    }

    private func emptyState(
        systemImage: String, title: String, message: String
    ) -> some View {
        MXEmptyState(
            systemImage: systemImage,
            title: title,
            message: message
        )
    }

    // MARK: - 选中与执行

    private func resetSelection() {
        switch mode {
        case .commands:
            selectedCommandID = visibleCommands.first {
                $0.isAvailable(in: context)
            }?.id
        case .files:
            selectedFileID = visibleFiles.first?.id
        case .shortcuts:
            selectedCommandID = nil
        }
    }

    /// ↑/↓ 在当前页签的展示顺序里移动，跳过不可用命令。
    private func moveSelection(by delta: Int) {
        switch mode {
        case .commands:
            let available = visibleCommands.filter {
                $0.isAvailable(in: context)
            }
            guard !available.isEmpty else { return }
            let current = available.firstIndex {
                $0.id == selectedCommandID
            } ?? (delta > 0 ? -1 : 0)
            let next = min(
                max(0, current + delta), available.count - 1
            )
            selectedCommandID = available[next].id
        case .files:
            let visible = visibleFiles
            guard !visible.isEmpty else { return }
            let current = visible.firstIndex {
                $0.id == selectedFileID
            } ?? (delta > 0 ? -1 : 0)
            let next = min(max(0, current + delta), visible.count - 1)
            selectedFileID = visible[next].id
        case .shortcuts:
            break
        }
    }

    /// 回车：执行选中项（命令页选中恒为可用命令，
    /// 见 resetSelection / moveSelection 的过滤）。
    private func runSelected() {
        switch mode {
        case .commands:
            let target = visibleCommands.first {
                $0.id == selectedCommandID
                    && $0.isAvailable(in: context)
            } ?? visibleCommands.first {
                $0.isAvailable(in: context)
            }
            if let target { run(target) }
        case .files:
            let target = visibleFiles.first {
                $0.id == selectedFileID
            } ?? visibleFiles.first
            if let target { open(target) }
        case .shortcuts:
            break
        }
    }

    private func run(_ command: MXCommand) {
        // 先关弹层再执行：命令可能要开另一个弹层（构建/Git 等）
        // 或把焦点还给编辑器（查找栏），同帧叠弹层会被吞。
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            onRunCommand(command.id)
        }
    }

    private func open(_ file: FileNode) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            onOpenFile(file)
        }
    }
}

// MARK: - 快捷键键帽

/// 快捷键的键帽式显示，如 [⇧][⌘][P]。
struct MXShortcutCaps: View {
    let shortcut: MXShortcut

    var body: some View {
        HStack(spacing: 3) {
            ForEach(
                Array(shortcut.displayCaps.enumerated()),
                id: \.offset
            ) { _, cap in
                Text(cap)
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(
                            cornerRadius: 4, style: .continuous
                        )
                        .fill(MXTheme.sidebarBackground)
                    )
                    .overlay(
                        RoundedRectangle(
                            cornerRadius: 4, style: .continuous
                        )
                        .strokeBorder(
                            MXTheme.separator.opacity(0.7),
                            lineWidth: 0.5
                        )
                    )
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 注册表快捷键 → SwiftUI 绑定

extension MXShortcut {
    /// SwiftUI 主键。登记表里没有的键位不硬凑。
    var keyEquivalent: KeyEquivalent {
        switch key {
        case .character(let character):
            return KeyEquivalent(character)
        case .returnKey: return .return
        case .escape: return .escape
        case .space: return .space
        case .leftArrow: return .leftArrow
        case .rightArrow: return .rightArrow
        case .upArrow: return .upArrow
        case .downArrow: return .downArrow
        }
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.control) { result.insert(.control) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.command) { result.insert(.command) }
        return result
    }
}

extension View {
    /// 把注册表里登记的快捷键绑到这个视图（通常是隐藏按钮）。
    /// 命令没有登记快捷键时原样返回——总览与真实绑定同源，
    /// 改键只改 MXCommandRegistry 一处。
    @ViewBuilder
    func mxKeyboardShortcut(_ id: MXCommandID) -> some View {
        if let shortcut = MXCommandRegistry.command(for: id)?.shortcut {
            keyboardShortcut(
                shortcut.keyEquivalent,
                modifiers: shortcut.eventModifiers
            )
        } else {
            self
        }
    }
}

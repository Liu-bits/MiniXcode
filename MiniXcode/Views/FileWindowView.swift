import SwiftUI
import UIKit

/// 独立文件窗口（iPad 多窗口）：一个窗口只编辑一个文件，
/// 与工作区窗口共享同一编辑缓冲（FileNode 是同一份，
/// 一边改另一边立刻看到、脏标记同步），但光标行、大纲、
/// 跳转请求各自独立。文件被删/项目切换后窗口明说文件不在了，
/// 不留一个编辑空气的空编辑器。
/// 命令面板/快捷键总览同样可用（工具栏 ⌘ 图标或 ⇧⌘P）：
/// 编辑器命令路由到本窗口，工作区专属命令置灰并说明
/// 「在工作区窗口中使用」，不点了没反应。
struct FileWindowView: View {
    @ObservedObject var store: WorkspaceStore
    /// 项目相对路径（WindowGroup for: String.self 的值）。
    let path: String

    @Environment(\.openWindow) private var openWindow
    private var supportsMultipleScenes: Bool { UIApplication.shared.supportsMultipleScenes }
    @State private var currentLine: Int?
    @State private var jumpRequest: DefinitionJumpRequest?
    @State private var showOutline = false
    @State private var showHelp = false
    @State private var showCommandPalette = false
    @State private var commandPaletteMode: MXCommandPaletteMode = .commands
    @State private var commandRecents = MXCommandRecents.load()
    @State private var editorCommand: EditorCommandRequest?
    @State private var editorCommandToken = 0

    private var node: FileNode? { store.node(atPath: path) }

    var body: some View {
        NavigationStack {
            Group {
                if let node {
                    VStack(spacing: 0) {
                        if !node.isFolder {
                            EditorBreadcrumbBar(
                                file: node,
                                currentLine: currentLine,
                                onJump: { jump(to: $0, in: node) },
                                onOpenOutline: { showOutline = true }
                            )
                            Divider()
                        }
                        fileContent(node)
                    }
                } else {
                    missingState
                }
            }
            .navigationTitle(node?.name ?? "文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if let node, node.isDirty {
                        Button {
                            store.save(node)
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .accessibilityLabel("保存 \(node.name)")
                    }
                    if node != nil, node?.isFolder != true {
                        Button {
                            showOutline = true
                        } label: {
                            Image(systemName: "list.bullet.indent")
                        }
                        .accessibilityLabel("文件大纲（符号导航）")
                    }
                    Button {
                        openCommandPalette(mode: .commands)
                    } label: {
                        Image(systemName: "command")
                    }
                    .accessibilityLabel("命令面板（快速打开文件、快捷键总览）")
                    Button {
                        openWindow(id: MiniXcodeSceneID.workspace)
                    } label: {
                        Image(systemName: "rectangle.on.rectangle")
                    }
                    .accessibilityLabel("打开工作区窗口")
                }
            }
        }
        .tint(MXTheme.accent)
        .background {
            if !showCommandPalette && !showOutline && !showHelp {
                windowKeyboardShortcuts
            }
        }
        .sheet(isPresented: $showCommandPalette) {
            CommandPaletteView(
                context: commandContext,
                files: store.allFiles,
                openTabIDs: node.map { [$0.id] } ?? [],
                recents: commandRecents,
                initialMode: commandPaletteMode,
                onRunCommand: { runCommand($0) },
                onOpenFile: { file in
                    // 本窗口只编辑一个文件：选别的文件就新开
                    // 文件窗口，不抢工作区选中。
                    if file.relativePath != path {
                        openWindow(value: file.relativePath)
                    }
                }
            )
        }
        .sheet(isPresented: $showOutline) {
            if let node {
                OutlineView(
                    filePath: node.relativePath,
                    content: node.content,
                    currentLine: currentLine,
                    projectFiles: store.fileSnapshots
                ) { entry in
                    jump(to: entry, in: node)
                }
            }
        }
        .sheet(isPresented: $showHelp) {
            HelpView()
        }
    }

    @ViewBuilder
    private func fileContent(_ node: FileNode) -> some View {
        if node.isFolder,
           node.name.lowercased().hasSuffix(".xcassets") {
            AssetCatalogView(store: store, catalogPath: node.relativePath)
        } else if !node.isFolder, node.relativePath == "Info.plist" {
            InfoPlistView(store: store, node: node)
        } else if !node.isFolder, node.fileExtension == "entitlements" {
            EntitlementsView(store: store, node: node)
        } else if !node.isFolder, node.fileExtension == "xcstrings" {
            LocalizationView(store: store, node: node)
        } else if !node.isFolder {
            EditorView(
                file: node,
                breakpointLines: store.breakpointLines(for: node),
                pausedLine: pausedLine(for: node),
                onToggleBreakpoint: { line in
                    store.toggleBreakpoint(node: node, line: line)
                },
                onContentChanged: {
                    store.objectWillChange.send()
                },
                projectFiles: store.fileSnapshots,
                definitionJump: jumpRequest,
                onJumpToDefinition: { symbol in
                    jumpToDefinition(symbol)
                },
                onApplyRefactorChanges: { changes, summary in
                    store.applyRefactorChanges(changes, summary: summary)
                },
                currentLine: $currentLine,
                commandRequest: editorCommand,
                isActivePane: !showCommandPalette && !showOutline
                    && !showHelp
            )
        } else {
            MXEmptyState(
                systemImage: "folder",
                title: "这是文件夹",
                message: "在工作区里选一个文件打开。"
            )
            .background(MXTheme.editorBackground)
        }
    }

    private var missingState: some View {
        MXEmptyState(
            systemImage: "doc.questionmark",
            title: "「\(path)」已不在当前项目中",
            message: "文件可能已被删除，或工作区切换了项目。"
                + "这个窗口可以关掉了。"
        ) {
            Button {
                openWindow(id: MiniXcodeSceneID.workspace)
            } label: {
                Label("打开工作区窗口", systemImage: "rectangle.on.rectangle")
            }
            .buttonStyle(.borderedProminent)
        }
        .background(MXTheme.editorBackground)
    }

    // MARK: - 命令面板 / 快捷键分发

    private var isEditableTextFile: Bool {
        guard let node, !node.isFolder else { return false }
        if node.relativePath == "Info.plist" { return false }
        if node.fileExtension == "xcstrings" { return false }
        if node.fileExtension == "entitlements" { return false }
        return true
    }

    /// 命令可用条件快照：isWorkspace 为假，工作区专属命令
    /// 在面板里置灰并说明原因。
    private var commandContext: MXCommandContext {
        var context = MXCommandContext()
        context.hasProject = store.currentProject != nil
        context.hasFile = node != nil && node?.isFolder != true
        context.hasEditableFile = isEditableTextFile
        context.isSwiftFile = isEditableTextFile
            && (node?.fileExtension == "swift"
                || node?.fileExtension.isEmpty == true)
        context.isCodeFile = isEditableTextFile
            && EditorAssist.supportsCodeAssist(
                fileExtension: node?.fileExtension ?? ""
            )
        context.isFormattableFile = isEditableTextFile
            && MXCodeFormatter.supports(
                fileExtension: node?.fileExtension ?? ""
            )
        context.supportsLineComments = isEditableTextFile
            && MXSourceLanguage.supportsLineComments(
                fileExtension: node?.fileExtension ?? ""
            )
        context.isCurrentFileDirty = node?.isDirty == true
        context.hasAnyDirtyFile = store.allFiles.contains { $0.isDirty }
        context.isBuildActive = store.buildState.isActive
        context.isBuildIdle = !store.buildState.isActive
        context.canStartDebug = store.debugger.state.canStart
        context.isDebugRunning = store.debugger.state == .running
        context.isDebugPaused = store.debugger.state.isPaused
        context.supportsMultipleScenes = supportsMultipleScenes
        context.isPreviewable = context.isSwiftFile
            && node.map {
                SwiftUIPreview.hasPreviewable(content: $0.content)
            } == true
        return context
    }

    private func openCommandPalette(mode: MXCommandPaletteMode) {
        commandPaletteMode = mode
        commandRecents = MXCommandRecents.load()
        showCommandPalette = true
    }

    /// 命令执行入口（穷举 switch，与工作区分发同一口径）：
    /// 本窗口能执行的真执行，工作区专属的已由上下文置灰，
    /// 不会从面板点进来；快捷键只绑本窗口能执行的几条。
    private func runCommand(_ id: MXCommandID) {
        if !id.isMeta {
            commandRecents.record(id)
            commandRecents.save()
        }
        if id.isEditorCommand {
            editorCommandToken += 1
            editorCommand = EditorCommandRequest(
                commandID: id, token: editorCommandToken
            )
            return
        }
        switch id {
        case .commandPalette:
            openCommandPalette(mode: .commands)
        case .quickOpenFile:
            openCommandPalette(mode: .files)
        case .shortcutOverview:
            openCommandPalette(mode: .shortcuts)
        case .saveFile:
            if let node { store.save(node) }
        case .saveAllFiles:
            store.saveAllDirty()
        case .fileOutline:
            if node != nil, node?.isFolder != true {
                showOutline = true
            }
        case .newWorkspaceWindow:
            if supportsMultipleScenes {
                openWindow(id: MiniXcodeSceneID.workspace)
            }
        case .openHelp:
            // 帮助是内置文档，本窗口直接打开，不必回工作区。
            showHelp = true
        case .closeTab, .nextTab, .previousTab,
             .openProjects, .newFileFromTemplate,
             .exportProjectZip, .importProjectZip,
             .openSlots, .openBuild, .openDestination,
             .openDiagnostics, .openMemoryGraph, .openThreadInspector,
             .openNetworkInspector, .openEnergyInspector,
             .openLaunchInspector,
             .openGit, .openPackages,
             .openSchemes, .openSettings, .openThemeEditor,
             .replayOnboarding,
             .openFileInNewWindow,
             .projectSearch, .todoMarkers, .lintProject,
             .run, .archive, .stop, .debugStart, .debugPause,
             .debugContinue, .debugStepOver, .debugStepInto,
             .debugStepOut,
             .toggleSplit, .splitSideBySide, .splitStacked,
             .swapPanes, .toggleSplitAxis, .toggleConsole,
             .toggleNavigator, .toggleInspector:
            // 工作区专属：上下文已置灰说明，不在这里假装执行。
            break
        case .findInFile, .findNext, .findPrevious,
             .goToLine, .goToDefinition, .quickHelp,
             .addDocComment, .toggleLineComment, .formatDocument, .formatSelection,
             .lintCurrentFile,
             .renameSymbol, .extractMethod,
             .extractHints, .showCompletion, .dismissCompletion,
             .openSnippetLibrary, .createSnippetFromSelection,
             .nextSnippetPlaceholder,
             .toggleBreakpoint,
             .foldCurrentBlock, .unfoldCurrentBlock,
             .foldAllBlocks, .unfoldAllBlocks,
             .previewEditorOnly, .previewSplit, .previewOnly:
            // 编辑器命令已在上面路由，不会走到这里。
            break
        }
    }

    /// 本窗口绑定的快捷键：面板三件套 + 保存/全部保存/大纲/帮助。
    /// 其余工作区快捷键不在这里绑，避免按了没反应。
    private var windowKeyboardShortcuts: some View {
        Group {
            ForEach(windowShortcutCommandIDs, id: \.self) { id in
                Button("") { runCommand(id) }
                    .mxKeyboardShortcut(id)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private var windowShortcutCommandIDs: [MXCommandID] {
        [.commandPalette, .quickOpenFile, .shortcutOverview,
         .saveFile, .saveAllFiles, .fileOutline, .openHelp]
    }

    private func pausedLine(for node: FileNode) -> Int? {
        guard store.debugger.state.isPaused,
              let location = store.debugger.currentLocation,
              location.filePath == node.relativePath else { return nil }
        return location.line
    }

    /// 大纲/面包屑跳转：当前文件直接定位；全项目范围下
    /// 跨文件时新开窗口（或回退到工作区主窗格）。
    private func jump(to entry: OutlineEntry, in node: FileNode) {
        let targetPath = FileOutline.jumpTargetPath(
            for: entry, fallback: node.relativePath
        )
        if targetPath == node.relativePath {
            currentLine = entry.line
            jumpRequest = store.makeJumpRequest(
                filePath: node.relativePath,
                range: entry.nameRange,
                line: entry.line
            )
            return
        }
        if let symbol = entry.symbol {
            if supportsMultipleScenes {
                openWindow(value: symbol.filePath)
            } else {
                store.jumpToDefinition(symbol)
            }
        }
    }

    /// 跳转定义：同文件在本窗口跳；跨文件在支持多窗口时
    /// 新开一个文件窗口（不抢工作区选中），不支持时
    /// 回退到工作区主窗格跳转。
    private func jumpToDefinition(_ symbol: ProjectSymbol) {
        guard let target = store.node(forSymbol: symbol) else {
            store.lastError = "定义所在文件 \(symbol.filePath) 已不在项目中。"
            return
        }
        if target.relativePath == path {
            currentLine = symbol.line
            jumpRequest = store.makeJumpRequest(
                filePath: symbol.filePath,
                range: symbol.nameRange,
                line: symbol.line
            )
        } else if supportsMultipleScenes {
            openWindow(value: symbol.filePath)
        } else {
            store.jumpToDefinition(symbol)
        }
    }
}

/// 场景 id（MiniXcodeApp 的 WindowGroup 与 openWindow 共用，
/// 避免字符串写错一处就开不出窗口）。
enum MiniXcodeSceneID {
    static let workspace = "workspace"
    static let file = "file"
}

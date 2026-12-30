import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// MiniXcode 工作区：还原官方 Xcode 布局，按 sizeClass + 宽度自适应。
///
/// - iPad 横屏（regular/regular 且宽）：三栏 NavigationSplitView
///   文件树 / 编辑器（+底部控制台）/ 检查器，顶部运行工具栏。
/// - iPhone 横屏（vertical compact）或窄窗：两栏 文件树 / 编辑器，
///   检查器改走弹层。
/// - 竖屏（horizontal compact）：单文件，先选文件、点开进编辑器、可退回。
///
/// 分屏编辑：编辑器列可左右/上下分两个窗格（EditorLayoutState
/// 状态机，状态在本视图即每个场景一份，多窗口互不抢副窗格）。
/// 主窗格选中/标签/光标在 store（检查器/诊断/调试跟随主窗格），
/// 副窗格独立文件/标签/光标；文件树点选打开到活动窗格。
/// 每窗格上方有面包屑（路径 › 当前符号链）与文件大纲入口。
/// 命令面板/快速打开/快捷键总览（工具栏 ⌘ 图标或 ⇧⌘P）在此
/// 分发：工作区命令直接执行，编辑器命令路由到活动窗格。
struct WorkspaceView: View {
    /// App 持有并注入（见 MiniXcodeApp），这里只观察，
    /// 视图重建不会重置项目/槽位/调试状态。
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.openWindow) private var openWindow
    private var supportsMultipleScenes: Bool { UIApplication.shared.supportsMultipleScenes }

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// 两栏布局的导航器开关（iPhone 横屏 / iPad 竖屏）。
    /// NavigationSplitView 在 compact 宽度会自动折叠成单栏，
    /// 这里用固定 HStack 保证横屏手机始终是真正的两栏。
    @State private var showTwoColumnSidebar = true
    @State private var showConsole = true
    /// 竖屏单文件首次进入时自动收起底部控制台，把空间留给编辑器。
    @State private var consoleAutoHidden = false
    @State private var showSlots = false
    @State private var showBuild = false
    /// 运行目标页（模拟器占位 + 真机目标说明）。
    @State private var showDestination = false
    @State private var showDiagnostics = false
    /// 诊断页初始段（0 测试 / 1 性能 / 2 崩溃 / 3 内存图）。
    @State private var diagnosticsTab = 0
    @State private var showGit = false
    @State private var showPackageScheme = false
    @State private var packageSchemeTab = 0
    @State private var showSettings = false
    /// 编辑器主题编辑器弹层（命令面板直达，设置里也有入口）。
    @State private var showThemeEditor = false
    /// 内置帮助文档弹层（工具栏问号 / 命令面板 / 设置 / 引导直达）。
    @State private var showHelp = false
    /// 帮助深链文章 id（引导相关文章直达时用，普通打开为 nil）。
    @State private var helpInitialTopicID: String?
    /// 首次引导全屏盖：首次打开自动弹，设置/命令面板可重看。
    @State private var showOnboarding = false
    /// 引导直达动作：等全屏盖 onDismiss 后再执行，
    /// 避免盖子还没收完就弹 sheet 被吞。
    @State private var pendingOnboardingAction: MXOnboardingAction?
    @State private var showProjects = false
    /// 命令面板触发的 ZIP 动作：打开项目页后立刻执行。
    @State private var projectsZipAction: ProjectsZipAction?
    @State private var showInspectorSheet = false
    @State private var portraitShowingEditor = false
    /// 分屏布局（副窗格/方向/比例/活动窗格），每场景一份。
    @State private var layout = EditorLayoutState()
    /// 副窗格待执行的跳转（大纲/定义），与主窗格的
    /// store.pendingDefinitionJump 分开，互不误触发。
    @State private var secondaryJump: DefinitionJumpRequest?
    @State private var showMoreActions = false
    @State private var showProjectSearch = false
    @State private var projectSearchTab = 0
    /// 全项目 Lint 结果页 + 最新报告（修复/重查后同步）。
    @State private var showLintProject = false
    @State private var lintProjectReport: MXLintReport?
    @State private var isLintingProject = false
    @State private var lintProjectFlag: MXCancellationFlag?
    @State private var lintProjectGeneration = 0
    @State private var showQuickOpen = false
    /// 文件模板库弹层（⌘N / 命令面板；文件树 + 菜单
    /// 另有一份同页弹层，各自独立呈现）。
    @State private var showFileTemplates = false
    @State private var showOutline = false
    @State private var outlineSide: EditorPaneSide = .primary
    @State private var outlineFileID: UUID?
    @State private var editorWidth: CGFloat = 0
    @State private var dividerDragStartFraction: Double?
    /// 当前布局模式（命令可用条件用：导航器/检查器开关
    /// 在哪种布局下有意义）。body 里随尺寸变化同步。
    @State private var currentLayoutMode: LayoutMode = .twoColumn
    // 命令面板：显隐/初始页签/最近使用/编辑器命令路由。
    @State private var showCommandPalette = false
    @State private var commandPaletteMode: MXCommandPaletteMode = .commands
    @State private var commandRecents = MXCommandRecents.load()
    @State private var primaryEditorCommand: EditorCommandRequest?
    @State private var secondaryEditorCommand: EditorCommandRequest?
    @State private var editorCommandToken = 0

    private enum LayoutMode: Equatable {
        case threeColumn   // iPad 横屏
        case twoColumn     // iPhone 横屏 / 窄窗
        case singleColumn  // 竖屏
    }

    private func layoutMode(width: CGFloat, height: CGFloat) -> LayoutMode {
        // 竖屏手机：横向 compact 且高大于宽 → 单文件
        if horizontalSizeClass == .compact, height >= width {
            return .singleColumn
        }
        // iPad 横屏：双 regular 且足够宽 → 三栏
        if horizontalSizeClass == .regular,
           verticalSizeClass == .regular,
           width >= 1024, width > height {
            return .threeColumn
        }
        // 其余（iPhone 横屏 vertical compact、iPad 竖屏/分屏窄窗）→ 两栏
        return .twoColumn
    }

    var body: some View {
        GeometryReader { proxy in
            let mode = layoutMode(width: proxy.size.width, height: proxy.size.height)
            Group {
                switch mode {
                case .threeColumn:
                    threeColumnLayout
                case .twoColumn:
                    twoColumnLayout
                case .singleColumn:
                    singleColumnLayout
                }
            }
            .onAppear {
                currentLayoutMode = mode
                applyInitialConsoleVisibility(for: mode)
            }
            .onChange(of: mode) { newMode in
                currentLayoutMode = newMode
                applyInitialConsoleVisibility(for: newMode)
            }
        }
        .tint(MXTheme.accent)
        .onAppear {
            // 首次打开（或引导大改版后）自动弹引导；
            // 看完/跳过/直达都会记完成版本，只自动弹一次。
            if settings.needsOnboarding, !showOnboarding,
               !showSlots, !showProjects {
                showOnboarding = true
            }
        }
        .background {
            // 弹层打开时不响应根级快捷键，避免在 Git/设置页
            // 按 ⌘R 在弹层后面启动构建、Esc 双重触发。
            if !anySheetPresented { workspaceKeyboardShortcuts }
        }
        .overlay(alignment: .bottom) {
            if isLintingProject {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(settings.strings.t(
                        "正在检查项目…", "Checking project…"
                    ))
                        .font(.caption)
                    Button(settings.strings.t("取消", "Cancel")) {
                        cancelLintProject()
                    }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .mxGlassCapsule()
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showSlots) {
            SlotsView(store: store)
        }
        .sheet(isPresented: $showProjects, onDismiss: {
            projectsZipAction = nil
        }) {
            ProjectsView(store: store, initialZipAction: projectsZipAction)
        }
        .sheet(isPresented: $showBuild) {
            BuildView(store: store)
        }
        .sheet(isPresented: $showDestination) {
            DestinationView(store: store) {
                showDestination = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showBuild = true }
            }
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView(store: store, initialTab: diagnosticsTab)
        }
        .sheet(isPresented: $showGit) {
            GitView(store: store)
        }
        .sheet(isPresented: $showPackageScheme) {
            PackageSchemeView(store: store, initialTab: packageSchemeTab)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                store: store,
                onOpenCommandPalette: { mode in
                    // 设置本身是弹层：先关它再开目标页，
                    // 否则两个根 sheet 同时为真会互相吞。
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        openCommandPalette(mode: mode)
                    }
                },
                onOpenHelp: {
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        helpInitialTopicID = nil
                        showHelp = true
                    }
                },
                onReplayOnboarding: {
                    showSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        showOnboarding = true
                    }
                }
            )
        }
        .sheet(isPresented: $showHelp) {
            HelpView(initialTopicID: helpInitialTopicID)
        }
        .sheet(isPresented: $showThemeEditor) {
            ThemeEditorView()
        }
        .fullScreenCover(isPresented: $showOnboarding, onDismiss: {
            if let action = pendingOnboardingAction {
                pendingOnboardingAction = nil
                performOnboardingAction(action)
            }
        }) {
            OnboardingView { action in
                // 先记完成再关盖：跳过/看完/直达都算完成，
                // 不再自动弹（设置里可手动重看）。
                settings.markOnboardingCompleted()
                pendingOnboardingAction = action
                showOnboarding = false
            }
        }
        .sheet(isPresented: $showCommandPalette) {
            CommandPaletteView(
                context: commandContext,
                files: store.allFiles,
                openTabIDs: activePaneTabIDs,
                recents: commandRecents,
                initialMode: commandPaletteMode,
                onRunCommand: { runCommand($0) },
                onOpenFile: { node in
                    openFile(node)
                    portraitShowingEditor = true
                }
            )
        }
        .sheet(isPresented: $showProjectSearch) {
            ProjectSearchView(
                store: store,
                initialTab: projectSearchTab,
                // 竖屏单栏跳转后切到编辑器（其余布局无此状态，
                // 设置了也无害，旋转到竖屏时正好停在目标文件）。
                onJump: { portraitShowingEditor = true }
            )
        }
        .sheet(isPresented: $showLintProject) {
            if let lintProjectReport {
                LintView(
                    title: "Lint 检查 · 全项目",
                    initialReport: lintProjectReport,
                    isProjectScope: true,
                    onJump: { issue in
                        if store.jumpToLocation(
                            filePath: issue.filePath,
                            range: issue.range,
                            line: issue.line
                        ) {
                            portraitShowingEditor = true
                        } else {
                            store.lastError =
                                "文件 \(issue.filePath) 已不在项目中。"
                        }
                    },
                    onFix: { issue, flag in
                        await fixLintProjectIssueAsync(issue, flag: flag)
                    },
                    onFixAll: { flag in
                        await fixAllLintProjectIssuesAsync(flag: flag)
                    },
                    onRerun: { flag in
                        await runLintProjectAsync(flag: flag)
                    }
                )
            }
        }
        .sheet(isPresented: $showFileTemplates) {
            FileTemplateLibraryView(
                projectName: store.currentProject?.name ?? "",
                canCreate: store.currentProject != nil,
                existingPaths: Set(
                    store.allFiles.map(\.relativePath)
                )
            ) { path, content, template in
                let created = store.addFile(
                    path: path,
                    content: content,
                    templateTitle: template.title(chinese: true)
                )
                if created {
                    // 竖屏单栏生成后切到编辑器（其余布局无害）。
                    portraitShowingEditor = true
                }
                return created
            }
        }
        .sheet(isPresented: $showQuickOpen) {
            QuickOpenView(
                store: store,
                onOpen: { portraitShowingEditor = true },
                // 当前项目文件按活动窗格路由（分屏副窗格活动时
                // 打开到副窗格，与文件树点选口径一致）。
                onOpenCurrentFile: { node in openFile(node) }
            )
        }
        .sheet(isPresented: $showOutline) {
            if let file = outlineFileID.flatMap({ store.node(id: $0) }) {
                OutlineView(
                    filePath: file.relativePath,
                    content: file.content,
                    currentLine: outlineSide == .primary
                        ? store.currentLine
                        : layout.secondary.currentLine,
                    projectFiles: store.fileSnapshots
                ) { entry in
                    jumpInPane(to: entry, side: outlineSide)
                }
            } else {
                Text("文件已不在项目中")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: store.allNodeIDs) { validIDs in
            // 文件被删/文件树重建后，副窗格标签与选中同步清理，
            // 不留指向不存在文件的窗格。
            layout.prune(validFileIDs: validIDs)
        }
        .onChange(of: store.currentProject?.id) { _ in
            // 换项目：旧项目副窗格整体重置。
            layout.reset()
            secondaryJump = nil
        }
        .alert("出错", isPresented: Binding(
            get: { store.lastError != nil },
            set: { if !$0 { store.lastError = nil } }
        )) {
            Button("好", role: .cancel) { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
        .sheet(isPresented: $showInspectorSheet) {
            NavigationStack {
                InspectorView(
                    store: store,
                    // 检查器本身是弹层：先关掉它再呈现目标页，
                    // 否则两个根 sheet 同时为真，目标页会被吞或
                    // 等检查器手动关闭后才突然冒出来。
                    onOpenBuild: {
                        showInspectorSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showBuild = true }
                    },
                    onOpenDiagnostics: {
                        showInspectorSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showDiagnostics = true }
                    },
                    onOpenPackageScheme: { tab in
                        packageSchemeTab = tab
                        showInspectorSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            showPackageScheme = true
                        }
                    },
                    onOpenDestination: {
                        showInspectorSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            showDestination = true
                        }
                    },
                    onOpenSlots: {
                        showInspectorSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showSlots = true }
                    }
                )
                    .navigationTitle("检查器")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showInspectorSheet = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showMoreActions) {
            WorkspaceMoreActionsView(
                store: store,
                isThreeColumn: currentLayoutMode == .threeColumn,
                supportsMultipleScenes: supportsMultipleScenes,
                onRun: {
                    showConsole = true
                    store.run()
                },
                onStop: { store.stop() },
                onCommandPalette: { openCommandPalette(mode: .commands) },
                onConsole: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showConsole.toggle()
                    }
                },
                onProjects: { showProjects = true },
                onPackageScheme: {
                    packageSchemeTab = 1
                    showPackageScheme = true
                },
                onDestination: { showDestination = true },
                onSave: { store.saveSelected() },
                onInspector: { showInspectorSheet = true },
                onBuild: { showBuild = true },
                onDiagnostics: {
                    diagnosticsTab = 0
                    showDiagnostics = true
                },
                onGit: { showGit = true },
                onSlots: { showSlots = true },
                onNewWindow: supportsMultipleScenes
                    ? { openWindow(id: MiniXcodeSceneID.workspace) } : nil,
                onOpenFileWindow: supportsMultipleScenes
                    ? store.selectedFile.flatMap { file -> (() -> Void)? in
                        file.isFolder ? nil : { openWindow(value: file.relativePath) }
                    }
                    : nil,
                onHelp: {
                    helpInitialTopicID = nil
                    showHelp = true
                },
                onSettings: { showSettings = true }
            )
            .presentationDetents([.medium, .large])
        }
        .onOpenURL { url in
            handleIncomingURL(url)
        }
    }

    /// 从「文件」App 或分享面板用 MiniXcode 打开文件：
    /// .aea/.xip 直接解析并自动提取，证书/描述文件走签名导入，
    /// .zip 走项目导入；不认识的类型明确报错，不静默吞掉。
    private func handleIncomingURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "aea", "xip":
            store.importArchive(url: url)
            showSlots = true
        case "zip":
            store.importProjectZip(from: url)
            showProjects = true
        case "cer", "crt", "p12", "pfx", "mobileprovision":
            store.importSigningMaterial(url: url)
            showSlots = true
        default:
            let message = "不支持打开 .\(ext.isEmpty ? "未知" : ext) 文件。"
            store.lastError = message
            store.log(.warning, message)
        }
    }

    // MARK: - 三种布局

    /// 文件树（三种布局共用）：点选路由到活动窗格，
    /// 长按可分屏/新窗口打开，副窗格文件有标记。
    private func fileTree(
        onSelectFile: ((FileNode) -> Void)? = nil
    ) -> some View {
        let newWindowHandler: ((FileNode) -> Void)? =
            supportsMultipleScenes
            ? { node in
                store.noteFileOpened(node)
                openWindow(value: node.relativePath)
            }
            : nil
        return FileTreeView(
            store: store,
            onSelectFile: onSelectFile,
            onOpenProjects: { showProjects = true },
            onOpenFile: { node in openFile(node) },
            onOpenInSplit: { node in openInSplit(node) },
            onOpenInNewWindow: newWindowHandler,
            secondaryFileID: layout.isSplit
                ? layout.secondary.fileID : nil,
            onOpenProjectSearch: { tab in
                projectSearchTab = tab
                showProjectSearch = true
            },
            onOpenQuickOpen: { showQuickOpen = true }
        )
    }

    private var threeColumnLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            fileTree()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } content: {
            editorColumn
                .navigationSplitViewColumnWidth(min: 420, ideal: 640)
        } detail: {
            InspectorView(
                store: store,
                onOpenBuild: { showBuild = true },
                onOpenDiagnostics: { showDiagnostics = true },
                onOpenPackageScheme: { tab in
                    packageSchemeTab = tab
                    showPackageScheme = true
                },
                onOpenDestination: { showDestination = true },
                onOpenSlots: { showSlots = true }
            )
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar { runToolbar(mode: .threeColumn) }
    }

    private var twoColumnSidebarWidth: CGFloat {
        horizontalSizeClass == .compact ? 200 : 240
    }

    /// 两栏布局：文件树 + 编辑器并排。不用 NavigationSplitView，
    /// 因为它在 compact 宽度（iPhone 横屏）会折叠成单栏，
    /// 达不到 Xcode 式两栏并排。
    private var twoColumnLayout: some View {
        NavigationStack {
            HStack(spacing: 0) {
                if showTwoColumnSidebar {
                    fileTree()
                        .frame(width: twoColumnSidebarWidth)
                    Divider()
                }
                editorColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(store.projectName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { runToolbar(mode: .twoColumn) }
        }
    }

    /// 竖屏单栏默认收起控制台；iPhone 横屏两栏高度很矮，
    /// 也默认收起控制台，把空间留给编辑器，可随时从工具栏打开。
    private func applyInitialConsoleVisibility(for mode: LayoutMode) {
        let tightHeight = mode == .twoColumn
            && verticalSizeClass == .compact
        guard mode == .singleColumn || tightHeight else { return }
        guard !consoleAutoHidden else { return }
        consoleAutoHidden = true
        showConsole = false
    }

    private var singleColumnLayout: some View {
        NavigationStack {
            Group {
                if portraitShowingEditor {
                    editorColumn
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button {
                                    portraitShowingEditor = false
                                } label: {
                                    Label("文件", systemImage: "chevron.left")
                                }
                            }
                        }
                } else {
                    fileTree(
                        onSelectFile: { _ in portraitShowingEditor = true }
                    )
                }
            }
            .navigationTitle(portraitShowingEditor ? (store.selectedFile?.name ?? store.projectName) : store.projectName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { runToolbar(mode: .singleColumn) }
        }
    }

    // MARK: - 编辑器列（分屏窗格 + 底部控制台）

    private var secondaryFile: FileNode? {
        layout.secondary.fileID.flatMap { store.node(id: $0) }
    }

    private var defaultSplitAxis: EditorSplitAxis {
        editorWidth >= 760 ? .sideBySide : .stacked
    }

    private var editorColumn: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                splitArea(size: proxy.size)
                    .onAppear { editorWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { width in
                        editorWidth = width
                    }
            }
            if showConsole {
                Divider()
                ConsoleView(store: store, isVisible: $showConsole)
                    .frame(height: 220)
            }
        }
    }

    @ViewBuilder
    private func splitArea(size: CGSize) -> some View {
        if !layout.isSplit {
            pane(side: .primary)
        } else if layout.axis == .sideBySide {
            HStack(spacing: 0) {
                pane(side: .primary)
                    .frame(width: max(
                        0, (size.width - 10) * CGFloat(layout.fraction)
                    ))
                splitDivider(total: size.width, vertical: true)
                pane(side: .secondary)
            }
        } else {
            VStack(spacing: 0) {
                pane(side: .primary)
                    .frame(height: max(
                        0, (size.height - 10) * CGFloat(layout.fraction)
                    ))
                splitDivider(total: size.height, vertical: false)
                pane(side: .secondary)
            }
        }
    }

    /// 可拖分隔条：拖动改比例（状态机钳制 0.2–0.8，
    /// 任一窗格都不会被拖没）。
    private func splitDivider(total: CGFloat, vertical: Bool) -> some View {
        ZStack {
            Rectangle()
                .fill(MXTheme.separator.opacity(0.6))
                .frame(
                    width: vertical ? 1 : nil,
                    height: vertical ? nil : 1
                )
            Capsule()
                .fill(Color.secondary.opacity(0.5))
                .frame(
                    width: vertical ? 4 : 36,
                    height: vertical ? 36 : 4
                )
        }
        .frame(
            width: vertical ? 10 : nil,
            height: vertical ? nil : 10
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dividerDragStartFraction == nil {
                        dividerDragStartFraction = layout.fraction
                    }
                    guard total > 0,
                          let start = dividerDragStartFraction
                    else { return }
                    let delta = vertical
                        ? value.translation.width
                        : value.translation.height
                    layout.setFraction(
                        start + Double(delta / total)
                    )
                }
                .onEnded { _ in dividerDragStartFraction = nil }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("分屏比例")
        .accessibilityValue("主窗格占 \(Int(layout.fraction * 100))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                layout.setFraction(layout.fraction + 0.05)
            case .decrement:
                layout.setFraction(layout.fraction - 0.05)
            @unknown default:
                break
            }
        }
    }

    /// 一个窗格：窗格头（分屏时）+ 标签栏 + 面包屑 + 内容。
    /// 点窗格任意处把它设为活动窗格（文件树点选打开到活动窗格）。
    private func pane(side: EditorPaneSide) -> some View {
        let file = side == .primary ? store.selectedFile : secondaryFile
        return VStack(spacing: 0) {
            if layout.isSplit {
                paneHeader(side: side, file: file)
                Divider()
            }
            tabBar(side: side)
            Divider()
            if let file, !file.isFolder {
                EditorBreadcrumbBar(
                    file: file,
                    currentLine: side == .primary
                        ? store.currentLine
                        : layout.secondary.currentLine,
                    onJump: { entry in
                        jumpInPane(to: entry, file: file, side: side)
                    },
                    onOpenOutline: {
                        outlineSide = side
                        outlineFileID = file.id
                        showOutline = true
                    }
                )
                Divider()
            }
            paneContent(file: file, side: side)
        }
        .overlay(alignment: .top) {
            if layout.isSplit, layout.activePane == side {
                Rectangle()
                    .fill(MXTheme.accent)
                    .frame(height: 2)
            }
        }
        // 只有分屏时才需要抢焦点；不分屏时挂手势会干扰
        // 编辑器与窗格内按钮的点击。
        .simultaneousGesture(
            TapGesture().onEnded {
                if layout.isSplit { layout.focus(side) }
            },
            including: layout.isSplit ? .all : .none
        )
    }

    private func paneHeader(
        side: EditorPaneSide, file: FileNode?
    ) -> some View {
        let isActive = layout.activePane == side
        return HStack(spacing: 6) {
            Circle()
                .fill(isActive ? MXTheme.accent : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(side.label)
                .font(.caption.weight(isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
            Text(file?.name ?? "未打开文件")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if side == .secondary {
                if let file, file.isDirty {
                    Button {
                        store.save(file)
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("保存 \(file.name)")
                }
                Menu {
                    Button {
                        swapPanes()
                    } label: {
                        Label("交换主副窗格",
                              systemImage: "arrow.left.arrow.right")
                    }
                    Button {
                        layout.setAxis(layout.axis == .sideBySide
                            ? .stacked : .sideBySide)
                    } label: {
                        Label(
                            layout.axis == .sideBySide
                                ? "改为上下分屏" : "改为左右分屏",
                            systemImage: layout.axis == .sideBySide
                                ? "rectangle.split.1x2"
                                : "rectangle.split.2x1"
                        )
                    }
                    Divider()
                    Button {
                        layout.closeSplit()
                    } label: {
                        Label("关闭分屏（保留主窗格）",
                              systemImage: "rectangle")
                    }
                    Button {
                        if let kept = layout.closeSplitKeepingSecondary() {
                            store.applyPrimaryPane(kept)
                        }
                    } label: {
                        Label("关闭分屏（保留副窗格）",
                              systemImage: "rectangle.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption)
                }
                .accessibilityLabel("副窗格操作")
                Button {
                    layout.closeSplit()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭分屏")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(MXTheme.sidebarBackground.opacity(0.7))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(side.label)\(isActive ? "，当前活动窗格" : "")"
        )
        .accessibilityAddTraits(.isButton)
        .mxAccessibilitySelected(isActive)
        .accessibilityAction { layout.focus(side) }
    }

    @ViewBuilder
    private func paneContent(
        file: FileNode?, side: EditorPaneSide
    ) -> some View {
        if let file, file.isFolder,
           file.name.lowercased().hasSuffix(".xcassets") {
            // 资源目录：集合列表 + 颜色/槽位编辑（Xcode 式）。
            AssetCatalogView(store: store, catalogPath: file.relativePath)
        } else if let file, !file.isFolder,
                  file.relativePath == "Info.plist" {
            // 只有宿主根目录 Info.plist 走表单（保存会同步
            // Bundle ID 回项目记录）；扩展的 Info.plist 在
            // 子目录，走文本编辑，不冒充宿主的。
            InfoPlistView(store: store, node: file)
        } else if let file, !file.isFolder,
                  file.fileExtension == "entitlements" {
            EntitlementsView(store: store, node: file)
        } else if let file, !file.isFolder,
                  file.fileExtension == "xcstrings" {
            LocalizationView(store: store, node: file)
        } else if let file, !file.isFolder {
            EditorView(
                file: file,
                breakpointLines: store.breakpointLines(for: file),
                pausedLine: pausedLine(for: file),
                onToggleBreakpoint: { line in
                    store.toggleBreakpoint(node: file, line: line)
                },
                onContentChanged: {
                    // 脏标记圆点/保存按钮在 WorkspaceView 层，
                    // 文件内容变化要转发一次刷新。
                    store.objectWillChange.send()
                },
                projectFiles: store.fileSnapshots,
                definitionJump: side == .primary
                    ? store.pendingDefinitionJump : secondaryJump,
                onJumpToDefinition: { symbol in
                    jumpToDefinition(symbol, from: side)
                },
                onApplyRefactorChanges: { changes, summary in
                    store.applyRefactorChanges(changes, summary: summary)
                },
                currentLine: side == .primary
                    ? $store.currentLine
                    : Binding(
                        get: { layout.secondary.currentLine },
                        set: { layout.setSecondaryCurrentLine($0) }
                    ),
                commandRequest: side == .primary
                    ? primaryEditorCommand : secondaryEditorCommand,
                isActivePane: (!layout.isSplit
                    || layout.activePane == side)
                    && !anySheetPresented
            )
        } else if side == .secondary {
            secondaryEmptyState
        } else {
            MXEmptyState(
                systemImage: store.currentProject == nil
                    ? nil : "doc.text.magnifyingglass",
                title: emptyEditorTitle,
                message: emptyEditorText,
                showBrandMark: store.currentProject == nil
            ) {
                VStack(spacing: 10) {
                    if store.currentProject == nil {
                        Button {
                            showProjects = true
                        } label: {
                            Label("新建 / 打开项目",
                                  systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        if !store.recentProjects.isEmpty {
                            Button {
                                showQuickOpen = true
                            } label: {
                                Label("最近项目 / 最近文件",
                                      systemImage: "clock.arrow.circlepath")
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        Button {
                            showQuickOpen = true
                        } label: {
                            Label("快速打开文件",
                                  systemImage: "bolt")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if !store.toolchainReady {
                        Button {
                            showSlots = true
                        } label: {
                            Label("导入 Xcode 安装包",
                                  systemImage: "shippingbox")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .background(MXTheme.editorBackground)
        }
    }

    private var secondaryEmptyState: some View {
        MXEmptyState(
            systemImage: "rectangle.split.2x1",
            title: "副窗格还没有打开文件",
            message: "副窗格是活动窗格时，在文件树点选文件会打开到这里；"
                + "也可以从下面选一个。"
        ) {
            Menu {
                ForEach(store.allFiles) { node in
                    Button {
                        layout.openInSecondary(fileID: node.id)
                    } label: {
                        Label(node.relativePath,
                              systemImage: node.fileExtension == "swift"
                                ? "swift" : "doc.text")
                    }
                }
            } label: {
                Label("选择文件打开", systemImage: "doc.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.allFiles.isEmpty)
        }
        .background(MXTheme.editorBackground)
    }

    private var emptyEditorTitle: String {
        if store.currentProject == nil { return "还没有项目" }
        return store.selectedFile?.isFolder == true
            ? "这是文件夹" : "还没有打开文件"
    }

    private var emptyEditorText: String {
        if store.currentProject == nil {
            return "新建一个 SwiftUI 模板项目，或打开已有项目，"
                + "就可以开始写代码。"
        }
        return store.selectedFile?.isFolder == true
            ? "在左侧选一个文件开始编辑。"
            : "在左侧文件树里选一个文件开始编辑。"
    }

    private func pausedLine(for file: FileNode) -> Int? {
        guard store.debugger.state.isPaused,
              let location = store.debugger.currentLocation,
              location.filePath == file.relativePath else { return nil }
        return location.line
    }

    // MARK: 分屏路由 / 跳转

    /// 文件树点选：打开到活动窗格。副窗格活动时普通文件夹
    /// 只展开不打开（没有可编辑内容），.xcassets 可以打开。
    private func openFile(_ node: FileNode) {
        if layout.isSplit, layout.activePane == .secondary {
            if node.isFolder,
               !node.name.lowercased().hasSuffix(".xcassets") {
                return
            }
            layout.openInSecondary(fileID: node.id)
            store.noteFileOpened(node)
        } else {
            layout.focus(.primary)
            store.select(node)
        }
    }

    private func openInSplit(_ node: FileNode) {
        store.noteFileOpened(node)
        layout.openSplit(
            fileID: node.id,
            axis: layout.isSplit ? layout.axis : defaultSplitAxis
        )
    }

    private func swapPanes() {
        guard let newPrimary = layout.swapPanes(
            primary: store.primaryPaneState
        ) else { return }
        store.applyPrimaryPane(newPrimary)
    }

    /// 大纲/面包屑跳转：在所在窗格内定位，不动另一窗格。
    private func jumpInPane(
        to entry: OutlineEntry, file: FileNode? = nil, side: EditorPaneSide
    ) {
        let currentPath = file?.relativePath
            ?? outlineFileID.flatMap { store.node(id: $0)?.relativePath }
            ?? (side == .primary
                ? store.selectedFile?.relativePath
                : secondaryFile?.relativePath)
            ?? ""
        let targetPath = FileOutline.jumpTargetPath(
            for: entry, fallback: currentPath
        )
        guard let target = store.allFiles.first(where: {
            $0.relativePath == targetPath
        }) else { return }
        let request = store.makeJumpRequest(
            filePath: target.relativePath,
            range: entry.nameRange,
            line: entry.line
        )
        if side == .primary {
            // 跨文件时真正打开目标文件并定位；同文件也走同一路径，
            // 保证选中与高亮一致。
            _ = store.jumpToLocation(
                filePath: target.relativePath, range: entry.nameRange,
                line: entry.line
            )
        } else {
            layout.focus(.secondary)
            layout.openInSecondary(fileID: target.id)
            layout.setSecondaryCurrentLine(entry.line)
            secondaryJump = request
        }
    }



    /// 跳转定义：主窗格走 store 既有流程；副窗格在副窗格内
    /// 打开定义文件并定位，不抢主窗格选中。
    private func jumpToDefinition(
        _ symbol: ProjectSymbol, from side: EditorPaneSide
    ) {
        guard side == .secondary else {
            store.jumpToDefinition(symbol)
            return
        }
        guard let node = store.node(forSymbol: symbol) else {
            store.lastError = "定义所在文件 \(symbol.filePath) 已不在项目中。"
            return
        }
        layout.openInSecondary(fileID: node.id)
        layout.setSecondaryCurrentLine(symbol.line)
        secondaryJump = store.makeJumpRequest(
            filePath: symbol.filePath,
            range: symbol.nameRange,
            line: symbol.line
        )
    }

    // MARK: - 命令面板 / 快捷键分发

    /// 是否有任意弹层打开（快捷键响应开关）。
    private var anySheetPresented: Bool {
        showSlots || showProjects || showBuild || showDestination
            || showDiagnostics
            || showGit || showPackageScheme || showSettings
            || showThemeEditor
            || showHelp || showOnboarding
            || showProjectSearch || showOutline || showInspectorSheet
            || showMoreActions
            || showCommandPalette || showQuickOpen
            || showFileTemplates || showLintProject
    }

    /// 活动窗格当前文件（未分屏即主窗格文件）。
    private var activePaneFile: FileNode? {
        if layout.isSplit, layout.activePane == .secondary {
            return secondaryFile
        }
        return store.selectedFile
    }

    private var activePaneTabIDs: [UUID] {
        if layout.isSplit, layout.activePane == .secondary {
            return layout.secondary.tabIDs
        }
        return store.openTabIDs
    }

    /// 活动窗格内容是不是可编辑文本（.xcassets/Info.plist/
    /// 文案表/Entitlements 有自己的表单视图，编辑器命令不适用）。
    private func isEditableTextFile(_ file: FileNode?) -> Bool {
        guard let file, !file.isFolder else { return false }
        if file.relativePath == "Info.plist" { return false }
        if file.fileExtension == "xcstrings" { return false }
        if file.fileExtension == "entitlements" { return false }
        return true
    }

    /// 命令可用条件快照：全部按真实状态填写，
    /// 面板置灰原因与这里一一对应。
    private var commandContext: MXCommandContext {
        var context = MXCommandContext()
        let file = activePaneFile
        context.isWorkspace = true
        context.hasProject = store.currentProject != nil
        context.hasFile = file != nil && file?.isFolder != true
        context.hasEditableFile = isEditableTextFile(file)
        context.isSwiftFile = context.hasEditableFile
            && (file?.fileExtension == "swift"
                || file?.fileExtension.isEmpty == true)
        context.isCodeFile = context.hasEditableFile
            && EditorAssist.supportsCodeAssist(
                fileExtension: file?.fileExtension ?? ""
            )
        context.isFormattableFile = context.hasEditableFile
            && MXCodeFormatter.supports(
                fileExtension: file?.fileExtension ?? ""
            )
        context.supportsLineComments = context.hasEditableFile
            && MXSourceLanguage.supportsLineComments(
                fileExtension: file?.fileExtension ?? ""
            )
        context.isCurrentFileDirty = file?.isDirty == true
        context.hasAnyDirtyFile = store.allFiles.contains { $0.isDirty }
        context.isBuildActive = store.buildState.isActive
        context.isBuildIdle = !store.buildState.isActive
        context.canStartDebug = store.debugger.state.canStart
        context.isDebugRunning = store.debugger.state == .running
        context.isDebugPaused = store.debugger.state.isPaused
        context.isSplit = layout.isSplit
        context.hasMultipleTabs = activePaneTabIDs.count > 1
        context.supportsMultipleScenes = supportsMultipleScenes
        context.isPreviewable = context.isSwiftFile
            && file.map {
                SwiftUIPreview.hasPreviewable(content: $0.content)
            } == true
        context.isNavigatorToggleable = currentLayoutMode != .singleColumn
        context.isInspectorToggleable = currentLayoutMode != .threeColumn
        return context
    }

    private func openCommandPalette(mode: MXCommandPaletteMode) {
        commandPaletteMode = mode
        // 每次打开都读最新最近使用（文件窗口也可能刚执行过命令）。
        commandRecents = MXCommandRecents.load()
        showCommandPalette = true
    }

    /// 首次引导的直达动作（引导盖 onDismiss 后执行）。
    private func performOnboardingAction(
        _ action: MXOnboardingAction
    ) {
        switch action {
        case .openProjects:
            showProjects = true
        case .newFileFromTemplate:
            showFileTemplates = true
        case .openSlots:
            showSlots = true
        case .openHelp:
            helpInitialTopicID = nil
            showHelp = true
        case .openCommandPalette:
            openCommandPalette(mode: .commands)
        }
    }

    /// 命令执行入口：命令面板点按与键盘快捷键共用。
    /// 穷举 switch——注册表新增命令时这里不补分发就编译不过，
    /// 不会出现总览里有、点了没反应的命令。
    private func runCommand(_ id: MXCommandID) {
        if !id.isMeta {
            commandRecents.record(id)
            commandRecents.save()
        }
        if id.isEditorCommand {
            sendEditorCommand(id)
            return
        }
        switch id {
        case .commandPalette:
            openCommandPalette(mode: .commands)
        case .quickOpenFile:
            // 带最近文件/跨项目记录的快速打开（QuickOpenView）；
            // 命令面板里的文件页签仍可从面板内切换。
            showQuickOpen = true
        case .shortcutOverview:
            openCommandPalette(mode: .shortcuts)
        case .saveFile:
            if let file = activePaneFile { store.save(file) }
        case .saveAllFiles:
            store.saveAllDirty()
        case .closeTab:
            closeActiveTab()
        case .nextTab:
            cycleTab(by: 1)
        case .previousTab:
            cycleTab(by: -1)
        case .openProjects:
            showProjects = true
        case .newFileFromTemplate:
            showFileTemplates = true
        case .exportProjectZip:
            projectsZipAction = .exportCurrentProject
            showProjects = true
        case .importProjectZip:
            projectsZipAction = .importZip
            showProjects = true
        case .openSlots:
            showSlots = true
        case .openBuild:
            showBuild = true
        case .openDestination:
            showDestination = true
        case .archive:
            showConsole = true
            store.archive()
        case .openDiagnostics:
            diagnosticsTab = 0
            showDiagnostics = true
        case .openMemoryGraph:
            diagnosticsTab = 3
            showDiagnostics = true
        case .openThreadInspector:
            diagnosticsTab = 4
            showDiagnostics = true
        case .openNetworkInspector:
            diagnosticsTab = 5
            showDiagnostics = true
        case .openEnergyInspector:
            diagnosticsTab = 6
            showDiagnostics = true
        case .openLaunchInspector:
            diagnosticsTab = 7
            showDiagnostics = true
        case .openGit:
            showGit = true
        case .openPackages:
            packageSchemeTab = 0
            showPackageScheme = true
        case .openSchemes:
            packageSchemeTab = 1
            showPackageScheme = true
        case .openSettings:
            showSettings = true
        case .openThemeEditor:
            showThemeEditor = true
        case .openHelp:
            helpInitialTopicID = nil
            showHelp = true
        case .replayOnboarding:
            showOnboarding = true
        case .newWorkspaceWindow:
            if supportsMultipleScenes {
                openWindow(id: MiniXcodeSceneID.workspace)
            }
        case .openFileInNewWindow:
            if supportsMultipleScenes,
               let file = activePaneFile, !file.isFolder {
                openWindow(value: file.relativePath)
            }
        case .projectSearch:
            projectSearchTab = 0
            showProjectSearch = true
        case .todoMarkers:
            projectSearchTab = 1
            showProjectSearch = true
        case .lintProject:
            startLintProject()
        case .fileOutline:
            openActiveOutline()
        case .run:
            showConsole = true
            store.run()
        case .stop:
            store.stop()
        case .debugStart:
            showConsole = true
            store.startDebugSession()
        case .debugPause:
            store.pauseDebug()
        case .debugContinue:
            store.resumeDebug()
        case .debugStepOver:
            store.stepDebug(.over)
        case .debugStepInto:
            store.stepDebug(.into)
        case .debugStepOut:
            store.stepDebug(.out)
        case .toggleSplit:
            if layout.isSplit {
                layout.closeSplit()
            } else {
                layout.openSplit(
                    fileID: store.selectedFileID,
                    axis: defaultSplitAxis
                )
            }
        case .splitSideBySide:
            layout.openSplit(
                fileID: activePaneFile?.id ?? store.selectedFileID,
                axis: .sideBySide
            )
        case .splitStacked:
            layout.openSplit(
                fileID: activePaneFile?.id ?? store.selectedFileID,
                axis: .stacked
            )
        case .swapPanes:
            swapPanes()
        case .toggleSplitAxis:
            layout.setAxis(layout.axis == .sideBySide
                ? .stacked : .sideBySide)
        case .toggleConsole:
            withAnimation(.easeInOut(duration: 0.2)) {
                showConsole.toggle()
            }
        case .toggleNavigator:
            toggleNavigator()
        case .toggleInspector:
            if currentLayoutMode != .threeColumn {
                showInspectorSheet = true
            }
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
            // 编辑器命令已在上面路由到活动窗格，不会走到这里；
            // 显式列出保持 switch 穷举，注册表新增命令时
            // 这里不补分发就编译不过。
            break
        }
    }

    /// 编辑器命令路由到活动窗格；竖屏先切到编辑器，
    /// 请求由 EditorView 挂载后消费（token 去重）。
    private func sendEditorCommand(_ id: MXCommandID) {
        portraitShowingEditor = true
        editorCommandToken += 1
        let request = EditorCommandRequest(
            commandID: id, token: editorCommandToken
        )
        if layout.isSplit, layout.activePane == .secondary {
            secondaryEditorCommand = request
        } else {
            primaryEditorCommand = request
        }
    }

    private func openActiveOutline() {
        let side = layout.isSplit ? layout.activePane : .primary
        let file = side == .primary ? store.selectedFile : secondaryFile
        guard let file, !file.isFolder else { return }
        outlineSide = side
        outlineFileID = file.id
        showOutline = true
    }

    // MARK: - 全项目 Lint

    /// 命令面板触发全项目检查：后台扫描，底部显示忙碌条与取消。
    private func startLintProject() {
        guard !isLintingProject else { return }
        lintProjectFlag?.cancel()
        lintProjectGeneration &+= 1
        let generation = lintProjectGeneration
        let files = store.fileSnapshots
        let config = settings.lintConfiguration
        let flag = MXCancellationFlag()
        lintProjectFlag = flag
        isLintingProject = true
        store.log(.info, "正在检查项目…")
        Task { @MainActor in
            let report = await Task.detached(priority: .userInitiated) {
                MXCodeLinter.lintProject(
                    files: files, configuration: config,
                    shouldCancel: { flag.isCancelled }
                )
            }.value
            guard generation == lintProjectGeneration,
                  !flag.isCancelled else { return }
            isLintingProject = false
            lintProjectReport = report
            store.log(.info, "项目检查完成：\(report.issues.count) 处问题。")
            showLintProject = true
        }
    }

    private func cancelLintProject() {
        lintProjectGeneration &+= 1
        lintProjectFlag?.cancel()
        lintProjectFlag = nil
        isLintingProject = false
        store.log(.info, "已取消项目检查。")
    }

    /// 结果页里的重查/修复后重查：扫描放后台，回主线程更新报告。
    @MainActor
    private func runLintProjectAsync(
        flag: MXCancellationFlag
    ) async -> MXLintReport {
        let files = store.fileSnapshots
        let config = settings.lintConfiguration
        let report = await Task.detached(priority: .userInitiated) {
            MXCodeLinter.lintProject(
                files: files, configuration: config,
                shouldCancel: { flag.isCancelled }
            )
        }.value
        guard !flag.isCancelled else { return report }
        lintProjectReport = report
        return report
    }

    /// 修复单条并保存该文件（与全项目替换同口径）；
    /// 文件已删或原文已变返回 nil，结果页如实提示。
    @MainActor
    private func fixLintProjectIssueAsync(
        _ issue: MXLintIssue, flag: MXCancellationFlag
    ) async -> MXLintReport? {
        guard let node = store.allFiles.first(where: {
            $0.relativePath == issue.filePath
        }) else { return nil }
        let outcome = MXCodeLinter.applyFixes(
            issues: [issue], to: node.content
        )
        guard outcome.appliedIssueCount == 1 else { return nil }
        node.content = outcome.text
        store.save(node)
        return await runLintProjectAsync(flag: flag)
    }

    /// 修复全部：按文件分组应用，改过的文件逐个保存；
    /// 原文变化/重叠跳过并计数，不假装全修好。
    @MainActor
    private func fixAllLintProjectIssuesAsync(
        flag: MXCancellationFlag
    ) async -> (report: MXLintReport, applied: Int, skipped: Int) {
        let issues = lintProjectReport?.issues ?? []
        var applied = 0
        var skipped = 0
        let byFile = Dictionary(grouping: issues) { $0.filePath }
        for (path, fileIssues) in byFile {
            guard let node = store.allFiles.first(where: {
                $0.relativePath == path
            }) else {
                skipped += fileIssues.filter(\.isFixable).count
                continue
            }
            let outcome = MXCodeLinter.applyFixes(
                issues: fileIssues, to: node.content
            )
            applied += outcome.appliedIssueCount
            skipped += outcome.skippedIssueCount
            if outcome.appliedIssueCount > 0 {
                node.content = outcome.text
                store.save(node)
            }
        }
        let report = await runLintProjectAsync(flag: flag)
        return (report, applied, skipped)
    }

    private func closeActiveTab() {
        if layout.isSplit, layout.activePane == .secondary {
            guard let file = secondaryFile else { return }
            // 与副窗格标签 × 一致：关前先保存脏文件。
            if file.isDirty { store.save(file) }
            layout.closeSecondaryTab(fileID: file.id)
        } else if let file = store.selectedFile {
            store.closeTab(id: file.id)
        }
    }

    /// 活动窗格标签循环切换（⌘⇧] / ⌘⇧[）。
    private func cycleTab(by delta: Int) {
        let tabIDs = activePaneTabIDs
        guard tabIDs.count > 1,
              let currentID = activePaneFile?.id,
              let index = tabIDs.firstIndex(of: currentID)
        else { return }
        let nextIndex = (index + delta + tabIDs.count) % tabIDs.count
        guard let node = store.node(id: tabIDs[nextIndex]) else { return }
        selectTab(
            node,
            side: layout.isSplit ? layout.activePane : .primary
        )
    }

    private func toggleNavigator() {
        switch currentLayoutMode {
        case .threeColumn:
            withAnimation {
                columnVisibility = columnVisibility == .all
                    ? .doubleColumn : .all
            }
        case .twoColumn:
            withAnimation {
                showTwoColumnSidebar.toggle()
            }
        case .singleColumn:
            break  // 竖屏单栏没有导航器开关，命令已置灰说明
        }
    }

    /// 工作区级键盘快捷键（触摸入口是工具栏与命令面板，
    /// 不依赖键盘）。绑定从 MXCommandRegistry 读，
    /// 与快捷键总览同源；挂在根视图，竖屏文件列表里也能用。
    /// 编辑器命令的快捷键在 EditorView（只挂活动窗格）。
    private var workspaceKeyboardShortcuts: some View {
        Group {
            ForEach(workspaceShortcutCommandIDs, id: \.self) { id in
                Button("") { runCommand(id) }
                    .mxKeyboardShortcut(id)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// 本窗口绑定的快捷键命令：登记表里有快捷键的非编辑器命令。
    private var workspaceShortcutCommandIDs: [MXCommandID] {
        MXCommandRegistry.all
            .filter { !$0.id.isEditorCommand && $0.shortcut != nil }
            .map(\.id)
    }

    // MARK: 标签栏（主/副窗格各一份）

    private func tabBar(side: EditorPaneSide) -> some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if side == .primary {
                        ForEach(store.openTabIDs, id: \.self) { id in
                            if let node = store.allFiles.first(
                                where: { $0.id == id }
                            ) {
                                tab(for: node, side: side)
                            }
                        }
                        if store.openTabIDs.isEmpty {
                            Text("无打开的文件")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                        }
                    } else {
                        ForEach(layout.secondary.tabIDs, id: \.self) { id in
                            if let node = store.node(id: id) {
                                tab(for: node, side: side)
                            }
                        }
                        if layout.secondary.tabIDs.isEmpty {
                            Text("无打开的文件")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            if side == .secondary {
                Menu {
                    ForEach(store.allFiles) { node in
                        Button {
                            layout.openInSecondary(fileID: node.id)
                        } label: {
                            Label(node.relativePath,
                                  systemImage: node.fileExtension == "swift"
                                    ? "swift" : "doc.text")
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.semibold))
                        .frame(width: 26, height: 26)
                }
                .accessibilityLabel("在副窗格打开文件")
                .disabled(store.allFiles.isEmpty)
            } else if !layout.isSplit {
                splitMenu
            }
        }
        .background(MXTheme.sidebarBackground.opacity(0.7))
    }

    /// 未分屏时主窗格标签栏尾部的分屏入口：
    /// 副窗格默认打开主窗格当前文件（对照两处），
    /// 再在文件树点选即可换文件。
    private var splitMenu: some View {
        Menu {
            Button {
                layout.openSplit(
                    fileID: store.selectedFileID, axis: .sideBySide
                )
            } label: {
                Label("左右分屏", systemImage: "rectangle.split.2x1")
            }
            Button {
                layout.openSplit(
                    fileID: store.selectedFileID, axis: .stacked
                )
            } label: {
                Label("上下分屏", systemImage: "rectangle.split.1x2")
            }
            if supportsMultipleScenes {
                Divider()
                Button {
                    openWindow(id: MiniXcodeSceneID.workspace)
                } label: {
                    Label("新建工作区窗口",
                          systemImage: "rectangle.on.rectangle")
                }
                if let file = store.selectedFile, !file.isFolder {
                    Button {
                        openWindow(value: file.relativePath)
                    } label: {
                        Label("当前文件在新窗口打开",
                              systemImage: "doc.on.doc")
                    }
                }
            }
        } label: {
            Image(systemName: "rectangle.split.2x1")
                .font(.subheadline)
                .frame(width: 30, height: 26)
        }
        .accessibilityLabel("分屏编辑")
        .disabled(store.currentProject == nil)
    }

    private func tab(for node: FileNode, side: EditorPaneSide) -> some View {
        let isActive = side == .primary
            ? store.selectedFileID == node.id
            : layout.secondary.fileID == node.id
        return HStack(spacing: 5) {
            Image(systemName: node.fileExtension == "swift" ? "swift" : "doc.text")
                .font(.caption)
                .foregroundStyle(node.fileExtension == "swift" ? Color.orange : Color.secondary)
            Text(node.name)
                .font(.caption.weight(isActive ? .semibold : .regular))
                .lineLimit(1)
            if node.isDirty {
                Circle().fill(Color.secondary).frame(width: 5, height: 5)
                    .accessibilityHidden(true)
            }
            Button {
                if side == .primary {
                    store.closeTab(id: node.id)
                } else {
                    // 副窗格关标签先保存脏文件，与主窗格口径一致；
                    // 同一文件在主窗格还开着也不受影响。
                    if node.isDirty { store.save(node) }
                    layout.closeSecondaryTab(fileID: node.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭 \(node.name)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? MXTheme.editorBackground : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isActive ? MXTheme.separator.opacity(0.5) : Color.clear, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { selectTab(node, side: side) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(node.name) 标签\(node.isDirty ? "，未保存" : "")"
        )
        .accessibilityAddTraits(.isButton)
        .mxAccessibilitySelected(isActive)
        .accessibilityAction { selectTab(node, side: side) }
    }

    private func selectTab(_ node: FileNode, side: EditorPaneSide) {
        if side == .primary {
            layout.focus(.primary)
            store.select(node)
        } else {
            layout.selectSecondaryTab(fileID: node.id)
        }
    }

    // MARK: - 顶部运行工具栏（Xcode 式）

    @ToolbarContentBuilder
    private func runToolbar(mode: LayoutMode) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            if mode != .singleColumn {
                Button {
                    withAnimation {
                        if mode == .threeColumn {
                            columnVisibility = columnVisibility == .all
                                ? .doubleColumn : .all
                        } else {
                            showTwoColumnSidebar.toggle()
                        }
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .accessibilityLabel("显示/隐藏导航器")
            }
            // 竖屏单文件也保留最常用的运行/停止 + 调试入口。
            runControls

            if mode == .threeColumn {
                Button {
                    showProjects = true
                } label: {
                    Image(systemName: "folder")
                }
                .accessibilityLabel("项目管理")

                Button {
                    store.saveSelected()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .disabled(store.selectedFile?.isDirty != true)
                .accessibilityLabel("保存当前文件")
            }
        }

        if mode != .singleColumn {
            ToolbarItem(placement: .principal) {
                schemeDestinationPicker
            }
        }

        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if store.buildState == .building {
                ProgressView().controlSize(.small)
            }
            if mode == .threeColumn {
                Text(store.buildState.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                showBuild = true
            } label: {
                Image(systemName: "hammer")
                    .overlay(alignment: .topTrailing) {
                        if store.build.diagnosticSummary.errorCount > 0 {
                            Circle().fill(Color.red)
                                .frame(width: 7, height: 7)
                                .offset(x: 3, y: -3)
                        }
                    }
            }
            .accessibilityLabel(
                store.build.diagnosticSummary.errorCount > 0
                    ? "构建（诊断 / 日志 / IPA 产物），"
                        + "\(store.build.diagnosticSummary.errorCount) 个错误"
                    : "构建（诊断 / 日志 / IPA 产物）"
            )

            if mode != .singleColumn {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showConsole.toggle() }
                } label: {
                    Image(systemName: "terminal")
                }
                .accessibilityLabel("显示/隐藏控制台")
            }
        }

        // 尾部只留最常用的构建/控制台/命令面板 + 「…」菜单。
        // 以前 12 项平铺，系统会自动折叠出一个不可靠的溢出菜单，
        // 手机上更是挤成一团。现在所有次要入口都在显式菜单里。
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if mode != .singleColumn {
                Button {
                    openCommandPalette(mode: .commands)
                } label: {
                    Image(systemName: "command")
                }
                .accessibilityLabel("命令面板（快速打开文件、快捷键总览）")
            }

            // 工具栏里的 Menu 在 iOS 26 的导航栏里偶发点了没反应；
            // 改成明确的按钮打开二级「更多」页，每个动作都是真按钮。
            Button {
                showMoreActions = true
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多")
            .accessibilityHint("打开更多操作页面")
        }
    }

    private var runControls: some View {
        HStack(spacing: 2) {
            Button {
                showConsole = true
                store.run()
            } label: {
                Image(systemName: "play.fill")
                    .foregroundStyle(.green)
            }
            .disabled(store.buildState.isActive)
            .accessibilityLabel("运行")

            Button {
                store.stop()
            } label: {
                Image(systemName: "stop.fill")
            }
            .disabled(!store.buildState.isActive && !store.debugger.state.isActive)
            .accessibilityLabel("停止")

            Menu {
                Button {
                    showConsole = true
                    store.startDebugSession()
                } label: {
                    Label("启动调试会话", systemImage: "play.circle")
                }
                .disabled(!store.debugger.state.canStart)
                Button {
                    store.pauseDebug()
                } label: {
                    Label("暂停", systemImage: "pause.fill")
                }
                .disabled(store.debugger.state != .running)
                Button {
                    store.resumeDebug()
                } label: {
                    Label("继续", systemImage: "play.fill")
                }
                .disabled(!store.debugger.state.canContinue)
                Divider()
                Button {
                    store.stepDebug(.over)
                } label: {
                    Label("单步跳过", systemImage: "arrow.turn.down.right")
                }
                .disabled(!store.debugger.state.canStep)
                Button {
                    store.stepDebug(.into)
                } label: {
                    Label("单步进入", systemImage: "arrow.down.to.line")
                }
                .disabled(!store.debugger.state.canStep)
                Button {
                    store.stepDebug(.out)
                } label: {
                    Label("单步跳出", systemImage: "arrow.up.to.line")
                }
                .disabled(!store.debugger.state.canStep)
            } label: {
                Image(systemName: "ant")
            }
            .accessibilityLabel("调试控制")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .mxGlassCapsule()
    }

    private var schemeDestinationPicker: some View {
        HStack(spacing: 6) {
            Menu {
                if let project = store.currentProject {
                    Section("Scheme") {
                        ForEach(project.schemes) { scheme in
                            Button {
                                store.selectScheme(id: scheme.id)
                            } label: {
                                if scheme.id == store.selectedScheme?.id {
                                    Label(
                                        "\(scheme.name)（\(scheme.summaryText)）",
                                        systemImage: "checkmark"
                                    )
                                } else {
                                    Text("\(scheme.name)（\(scheme.summaryText)）")
                                }
                            }
                        }
                    }
                    Button {
                        packageSchemeTab = 1
                        showPackageScheme = true
                    } label: {
                        Label("编辑 Scheme…", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        packageSchemeTab = 0
                        showPackageScheme = true
                    } label: {
                        Label(
                            "包依赖（\(store.packageDependencies.count)）…",
                            systemImage: "cube.box"
                        )
                    }
                    Divider()
                }
                if store.projectStore.projects.isEmpty {
                    Text("还没有项目")
                }
                ForEach(store.projectStore.projects) { project in
                    Button {
                        store.selectProject(id: project.id)
                    } label: {
                        if project.id == store.currentProject?.id {
                            Label(project.name, systemImage: "checkmark")
                        } else {
                            Text(project.name)
                        }
                    }
                }
                Divider()
                Button("项目管理…") { showProjects = true }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "hammer")
                        .font(.caption)
                    Text(store.scheme)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
            }
            Text("›")
                .foregroundStyle(.secondary)
            Menu {
                ForEach(
                    RunDestination.selectableTargets, id: \.kind
                ) { target in
                    Button {
                        store.destination = target.kind.storageValue
                    } label: {
                        if store.destination == target.kind.storageValue {
                            Label(
                                target.displayName(chinese: true)
                                    + "（真机目标）",
                                systemImage: "checkmark"
                            )
                        } else {
                            Label(
                                target.displayName(chinese: true)
                                    + "（真机目标）",
                                systemImage: target.kind.systemImage
                            )
                        }
                    }
                }
                Divider()
                // 模拟器先放着：不禁用、不点了没反应，
                // 点开诚实占位页说明原因与替代路径。
                Button {
                    showDestination = true
                } label: {
                    Label("模拟器（暂不支持）…",
                          systemImage: "iphone.slash")
                }
                Button {
                    showDestination = true
                } label: {
                    Label("真机目标说明…", systemImage: "info.circle")
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "iphone")
                        .font(.caption)
                    Text(store.destination)
                        .font(.subheadline)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .mxGlassCapsule()
    }
}

// MARK: - 更多操作（工具栏「…」二级页）

/// 工具栏三点按钮打开的二级操作页：把次要入口从主界面收进这里，
/// 每一项都是真实按钮（不用 toolbar Menu，避开 iOS 26 导航栏菜单
/// 偶发点击无响应），动作前先关页再在主循环下一拍呈现目标页。
private struct WorkspaceMoreActionsView: View {
    @ObservedObject var store: WorkspaceStore
    var isThreeColumn: Bool
    var supportsMultipleScenes: Bool
    var onRun: () -> Void
    var onStop: () -> Void
    var onCommandPalette: () -> Void
    var onConsole: () -> Void
    var onProjects: () -> Void
    var onPackageScheme: () -> Void
    var onDestination: () -> Void
    var onSave: () -> Void
    var onInspector: () -> Void
    var onBuild: () -> Void
    var onDiagnostics: () -> Void
    var onGit: () -> Void
    var onSlots: () -> Void
    var onNewWindow: (() -> Void)?
    var onOpenFileWindow: (() -> Void)?
    var onHelp: () -> Void
    var onSettings: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("运行与构建") {
                    Button {
                        perform(onRun)
                    } label: {
                        Label("运行", systemImage: "play.fill")
                    }
                    .disabled(store.buildState.isActive)
                    Button {
                        perform(onStop)
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                    }
                    .disabled(!store.buildState.isActive && !store.debugger.state.isActive)
                    Button {
                        perform(onBuild)
                    } label: {
                        Label(
                            store.build.diagnosticSummary.errorCount > 0
                                ? "构建（\(store.build.diagnosticSummary.errorCount) 个错误）"
                                : "构建（诊断 / 日志 / 产物）",
                            systemImage: "hammer"
                        )
                    }
                    Button {
                        perform(onCommandPalette)
                    } label: {
                        Label("命令面板", systemImage: "command")
                    }
                }
                Section("项目与文件") {
                    Button {
                        perform(onProjects)
                    } label: {
                        Label("项目管理", systemImage: "folder")
                    }
                    Button {
                        perform(onSave)
                    } label: {
                        Label("保存当前文件", systemImage: "square.and.arrow.down")
                    }
                    .disabled(store.selectedFile?.isDirty != true)
                    Button {
                        perform(onPackageScheme)
                    } label: {
                        Label("Scheme 与包依赖", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        perform(onDestination)
                    } label: {
                        Label("运行目标", systemImage: "iphone")
                    }
                    if supportsMultipleScenes {
                        if let onNewWindow {
                            Button {
                                perform(onNewWindow)
                            } label: {
                                Label("新建工作区窗口",
                                      systemImage: "rectangle.on.rectangle")
                            }
                        }
                        if let onOpenFileWindow {
                            Button {
                                perform(onOpenFileWindow)
                            } label: {
                                Label("当前文件在新窗口打开",
                                      systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
                Section("面板") {
                    if !isThreeColumn {
                        Button {
                            perform(onInspector)
                        } label: {
                            Label("检查器", systemImage: "sidebar.right")
                        }
                    }
                    Button {
                        perform(onConsole)
                    } label: {
                        Label("显示 / 隐藏控制台", systemImage: "terminal")
                    }
                }
                Section("工具") {
                    Button {
                        perform(onDiagnostics)
                    } label: {
                        Label(
                            (store.testRunner.lastRecord?.summary.failedCount ?? 0) > 0
                                ? "诊断（有测试失败）"
                                : "诊断（测试 / 性能 / 崩溃日志 / 内存图）",
                            systemImage: "stethoscope"
                        )
                    }
                    Button {
                        perform(onGit)
                    } label: {
                        Label(
                            store.gitRepository != nil && !store.gitStatus.isEmpty
                                ? "本地 Git（有未提交改动）"
                                : "本地 Git（提交 / 差异 / 分支）",
                            systemImage: "arrow.triangle.branch"
                        )
                    }
                    Button {
                        perform(onSlots)
                    } label: {
                        Label(
                            store.toolchainReady ? "工具链与签名（已就绪）" : "工具链与签名",
                            systemImage: store.toolchainReady
                                ? "shippingbox.fill" : "shippingbox"
                        )
                    }
                }
                Section("其他") {
                    Button {
                        perform(onHelp)
                    } label: {
                        Label("帮助文档", systemImage: "questionmark.circle")
                    }
                    Button {
                        perform(onSettings)
                    } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                }
            }
            .navigationTitle("更多")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    /// 先关二级页，等关闭动画完成后再呈现目标页，避免两个 sheet
    /// 同时提交导致目标页被系统吞掉。
    private func perform(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            action()
        }
    }
}

// MARK: - 检查器（Xcode 右栏 Utilities）

struct InspectorView: View {
    @ObservedObject var store: WorkspaceStore
    var onOpenBuild: () -> Void = {}
    var onOpenDiagnostics: () -> Void = {}
    /// 打开包依赖/Scheme 页，参数是页签（0 包依赖，1 Scheme）。
    var onOpenPackageScheme: (Int) -> Void = { _ in }
    /// 打开运行目标页（模拟器占位 + 真机目标说明）。
    var onOpenDestination: () -> Void = {}
    /// 打开工具链/签名材料导入页。
    var onOpenSlots: () -> Void = {}
    @State private var tab = 0
    @State private var buildNotice: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("检查器", selection: $tab) {
                Label("文件", systemImage: "doc.text")
                    .labelStyle(.iconOnly).tag(0)
                Label("签名", systemImage: "checkmark.seal")
                    .labelStyle(.iconOnly).tag(1)
                Label("调试", systemImage: "ant")
                    .labelStyle(.iconOnly).tag(2)
                Label("构建", systemImage: "hammer")
                    .labelStyle(.iconOnly).tag(3)
                Label("诊断", systemImage: "stethoscope")
                    .labelStyle(.iconOnly).tag(4)
            }
            .pickerStyle(.segmented)
            .padding(10)
            Divider()
            Group {
                switch tab {
                case 1: signingPane
                case 2: debuggerPane
                case 3: buildPane
                case 4: diagnosticsPane
                default: fileInspector
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(MXTheme.sidebarBackground)
        .alert(
            "提示",
            isPresented: Binding(
                get: { buildNotice != nil },
                set: { if !$0 { buildNotice = nil } }
            )
        ) {
            Button("好", role: .cancel) { buildNotice = nil }
        } message: {
            Text(buildNotice ?? "")
        }
    }

    private var fileInspector: some View {
        Form {
            if let file = store.selectedFile {
                Section("文件") {
                    LabeledContent("名称", value: file.name)
                    LabeledContent("路径", value: file.relativePath.isEmpty ? "项目根" : file.relativePath)
                    LabeledContent("类型", value: file.isFolder ? "文件夹" : (file.fileExtension.isEmpty ? "文件" : ".\(file.fileExtension)"))
                    if !file.isFolder {
                        LabeledContent("行数", value: "\(EditorSearch.lineCount(in: file.content))")
                        LabeledContent("断点", value: "\(store.breakpointLines(for: file).count) 个")
                        LabeledContent("状态", value: file.isDirty ? "未保存" : "已保存")
                    }
                }
            } else {
                Section {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.text")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                        Text("未选择文件")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("在文件树中选择文件查看信息")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
            if let project = store.currentProject {
                Section("项目") {
                    LabeledContent("名称", value: project.name)
                    LabeledContent("Bundle ID", value: project.bundleIdentifier)
                    LabeledContent("最低系统", value: "iOS \(project.minimumOSVersion)+")
                    LabeledContent("模板", value: project.template.displayName)
                }
                Section("Scheme 与包依赖") {
                    if let scheme = store.selectedScheme {
                        LabeledContent("Scheme", value: scheme.name)
                        LabeledContent("Run", value: scheme.summaryText)
                        LabeledContent(
                            "Archive",
                            value: scheme.archiveConfiguration.displayName
                        )
                    }
                    LabeledContent(
                        "SPM 包依赖",
                        value: "\(store.packageDependencies.count) 个"
                    )
                    Button {
                        onOpenPackageScheme(1)
                    } label: {
                        Label("编辑 Scheme…", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        onOpenPackageScheme(0)
                    } label: {
                        Label("管理包依赖…", systemImage: "cube.box")
                    }
                    Button {
                        onOpenDestination()
                    } label: {
                        Label("运行目标（模拟器 / 真机说明）…",
                              systemImage: "iphone")
                    }
                    Text("真机目标是构建标签、非已配对设备；"
                        + "模拟器暂不支持，点开看原因与替代路径。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var signingPane: some View {
        Form {
            Section("签名状态") {
                HStack(spacing: 8) {
                    if store.signingManager.loginState.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Text(store.signingManager.loginState.displayText)
                        .font(.subheadline)
                }
                if store.signingManager.loginState.isAwaitingTwoFactor {
                    Text("请打开工具链页，在「签名」区输入 6 位双重认证验证码。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(store.signingManager.serviceNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("签名材料") {
                ForEach(store.signingManager.slots) { slot in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(slot.kind.displayName)
                            Spacer()
                            Text(slot.isInstalled
                                ? (slot.displayName.isEmpty ? "已安装" : slot.displayName)
                                : "未安装")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if slot.isInstalled {
                            if let bundleID = slot.bundleIdentifier {
                                Text("Bundle ID：\(bundleID)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if let expiry = slot.effectiveExpiry(
                                isPaidDeveloper: store.signingManager
                                    .loginState.isPaidDeveloper
                            ) {
                                Text("到期：\(expiry.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.subheadline)
                }
                Text(store.signingManager.renewalAssessment().message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    onOpenSlots()
                } label: {
                    Label("打开工具链「签名」区登录 / 管理证书…", systemImage: "person.crop.circle.badge.checkmark")
                }
                Text("在工具链页的「签名」区用 Apple ID 邮箱和密码登录，登录成功后会自动申请开发证书和描述文件；已有证书可在「高级：导入已有证书」里手动导入。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var debuggerPane: some View {
        Form {
            Section("调试会话") {
                LabeledContent("状态", value: store.debugger.state.displayText)
                if let location = store.debugger.currentLocation {
                    LabeledContent("位置", value: "\(location.filePath):\(location.line)")
                }
                HStack {
                    Button("启动") { store.startDebugSession() }
                        .disabled(!store.debugger.state.canStart)
                    Button("暂停") { store.pauseDebug() }
                        .disabled(store.debugger.state != .running)
                    Button("继续") { store.resumeDebug() }
                        .disabled(!store.debugger.state.canContinue)
                    Button("停止") { store.stop() }
                        .disabled(!store.debugger.state.isActive)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                HStack {
                    Button("单步跳过") { store.stepDebug(.over) }
                    Button("单步进入") { store.stepDebug(.into) }
                    Button("单步跳出") { store.stepDebug(.out) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.debugger.state.canStep)
                Text(store.debugger.backendNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("断点（\(store.debugger.breakpoints.count)）") {
                if store.debugger.breakpoints.isEmpty {
                    Text("在编辑器左侧行号区点击添加断点。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.debugger.breakpoints) { breakpoint in
                    HStack {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(breakpoint.isEnabled ? MXTheme.breakpoint : Color.secondary)
                        Text("\(breakpoint.filePath):\(breakpoint.line)")
                            .font(MXTheme.codeFont())
                            .lineLimit(1)
                        Spacer()
                        Text("命中 \(breakpoint.hitCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            store.debugger.setBreakpointEnabled(
                                id: breakpoint.id, isEnabled: !breakpoint.isEnabled
                            )
                        } label: {
                            Image(systemName: breakpoint.isEnabled ? "checkmark.circle" : "circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("断点 \(breakpoint.filePath):\(breakpoint.line)")
                        .mxAccessibilityToggleValue(breakpoint.isEnabled)
                    }
                }
                .onDelete { offsets in
                    for index in offsets
                    where store.debugger.breakpoints.indices.contains(index) {
                        store.debugger.removeBreakpoint(
                            id: store.debugger.breakpoints[index].id
                        )
                    }
                }
            }
            Section("调用栈") {
                if store.debugger.callStack.isEmpty {
                    Text("运行并在断点暂停后，这里显示调用栈。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.debugger.callStack) { frame in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(frame.functionName)
                            .font(MXTheme.codeFont())
                        if let location = frame.location {
                            Text("\(location.filePath):\(location.line)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("变量") {
                if store.debugger.variables.isEmpty {
                    Text("暂停后这里显示变量快照。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.debugger.variables) { variable in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(variable.name).font(MXTheme.codeFont())
                        Text(variable.typeName)
                            .font(MXTheme.codeFont(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(variable.valueDescription)
                            .font(MXTheme.codeFont())
                            .lineLimit(1)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var buildPane: some View {
        Form {
            Section("构建") {
                LabeledContent("状态", value: store.build.pipelineState.displayText)
                LabeledContent(
                    "诊断",
                    value: "\(store.build.diagnosticSummary.errorCount) 错误 · "
                        + "\(store.build.diagnosticSummary.warningCount) 警告"
                )
                LabeledContent("IPA 产物", value: "\(store.build.artifacts.count) 个")
                LabeledContent("Archive 归档", value: "\(store.build.archives.count) 个")
                LabeledContent("运行目标", value: store.destination)
                LabeledContent(
                    "本机构建",
                    value: store.build.capabilities.canCompileSwift
                        ? "支持" : "暂不支持"
                )
                Text(store.build.capabilities.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let project = store.currentProject,
                   BuildCoordinator.containsCFamilySources(in: project) {
                    Text(BuildCoordinator.cFamilyBuildUnsupportedMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // ViewBuilder 直接子视图上限 10：按钮收进 Group，
                // Section 子视图 11 -> 8，避免 buildBlock 无匹配重载。
                Group {
                    Button {
                        onOpenBuild()
                    } label: {
                        Label("打开构建页（诊断 / 日志 / 导出）", systemImage: "hammer")
                    }
                    Button {
                        if !store.run(), let message = store.lastError {
                            store.lastError = nil
                            buildNotice = message
                        }
                    } label: {
                        Label("立即构建", systemImage: "play.fill")
                    }
                    .disabled(store.build.isBuilding || store.currentProject == nil)
                    Button {
                        if store.archive() {
                            onOpenBuild()
                        } else if let message = store.lastError {
                            store.lastError = nil
                            buildNotice = message
                        }
                    } label: {
                        Label("Archive 归档…", systemImage: "archivebox")
                    }
                    .disabled(store.build.isBuilding || store.currentProject == nil)
                    Button {
                        onOpenDestination()
                    } label: {
                        Label("运行目标说明…", systemImage: "iphone")
                    }
                }
            }
            if !store.build.sortedDiagnostics.isEmpty {
                Section("最近诊断") {
                    ForEach(store.build.sortedDiagnostics.prefix(5)) { diagnostic in
                        Button {
                            _ = store.openDiagnostic(diagnostic)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(diagnostic.message)
                                    .font(.subheadline)
                                    .foregroundStyle(
                                        diagnostic.severity == .error
                                            ? Color.red : Color.primary
                                    )
                                    .multilineTextAlignment(.leading)
                                Text(diagnostic.displayText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var diagnosticsPane: some View {
        Form {
            Section("单元测试") {
                LabeledContent("已发现用例",
                               value: "\(store.testRunner.discovered.count) 个")
                if let record = store.testRunner.lastRecord {
                    LabeledContent(
                        "最近结果",
                        value: "\(record.summary.passedCount) 通过 · "
                            + "\(record.summary.failedCount) 失败 · "
                            + "\(record.summary.skippedCount) 跳过"
                    )
                } else {
                    Text("还没有测试结果。导入 Xcode / Actions 测试日志后显示在这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("性能日志") {
                if let sample = store.performance.latestSample {
                    LabeledContent(
                        "常驻内存",
                        value: sample.residentMemoryBytes.map {
                            ByteCountFormatter.string(
                                fromByteCount: $0, countStyle: .memory
                            )
                        } ?? "不可用"
                    )
                    LabeledContent(
                        "CPU",
                        value: sample.cpuPercent.map {
                            String(format: "%.1f%%", $0)
                        } ?? "需第二次采样"
                    )
                }
                LabeledContent("历史记录",
                               value: "\(store.performance.sessions.count) 段")
                if store.performance.isRecording {
                    Text("正在记录性能…")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Section("崩溃日志") {
                LabeledContent("已导入",
                               value: "\(store.crashLogs.reports.count) 份")
                if let latest = store.crashLogs.reports.first {
                    Text(latest.summaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Section {
                Button {
                    onOpenDiagnostics()
                } label: {
                    Label("打开诊断页（测试 / 性能 / 崩溃）",
                          systemImage: "stethoscope")
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

// MARK: - 项目管理

/// 命令面板打开项目页时要立刻执行的 ZIP 动作。
enum ProjectsZipAction {
    case importZip
    case exportCurrentProject
}

/// 项目列表/新建/切换/删除。数据在 ProjectStore，选中即切工作区文件树。
/// 顶部「最近打开」按打开顺序（与修改时间无关），重开项目
/// 恢复该项目最近打开的文件；滑删最近条目只清记录不删项目。
/// 底部可从 ZIP 导入项目、把任意项目导出为 ZIP（长按项目行也可）。
struct ProjectsView: View {
    @ObservedObject var store: WorkspaceStore
    /// 命令面板触发时带入，出现后立刻执行一次。
    var initialZipAction: ProjectsZipAction?
    @Environment(\.dismiss) private var dismiss

    @State private var newProjectName = "MyApp"
    @State private var template: ProjectTemplateKind = .swiftUIApp
    @State private var githubRepoInput = ""
    @State private var githubBranch = ""
    @State private var showClearRecentsConfirm = false
    @State private var createError: String?
    @State private var showZipImporter = false
    @State private var zipExportDocument: ZipFileDocument?
    @State private var zipExportFileName = "Project.zip"
    @State private var showZipExporter = false
    /// 本页发起过 ZIP 导入（成功回到 idle 时关弹层进工作区）。
    @State private var zipImportStarted = false
    @State private var initialZipActionConsumed = false

    var body: some View {
        NavigationStack {
            List {
                if !store.recentProjects.isEmpty {
                    Section {
                        ForEach(
                            store.recentProjects
                        ) { item in
                            Button {
                                if store.openRecentProject(
                                    id: item.project.id
                                ) {
                                    dismiss()
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "clock")
                                        .foregroundStyle(.secondary)
                                    VStack(
                                        alignment: .leading, spacing: 2
                                    ) {
                                        Text(item.project.name)
                                            .foregroundStyle(.primary)
                                        Text("\(item.project.files.count) 个文件 · "
                                            + RecentTimeText.text(
                                                for: item.entry
                                                    .lastOpenedAt
                                            )
                                            + "打开")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if item.project.id
                                        == store.currentProject?.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(MXTheme.accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .mxAccessibilitySelected(
                                item.project.id
                                    == store.currentProject?.id
                            )
                        }
                        .onDelete { offsets in
                            let recents = store.recentProjects
                            for index in offsets
                            where recents.indices.contains(index) {
                                store.recentItems.removeProject(
                                    id: recents[index].project.id
                                )
                            }
                        }
                    } header: {
                        HStack {
                            Text("最近打开")
                            Spacer()
                            Button("清除") {
                                showClearRecentsConfirm = true
                            }
                            .font(.caption)
                            .textCase(nil)
                        }
                    } footer: {
                        Text("按打开顺序排，与修改时间无关；"
                            + "左滑移除只清记录，不删项目。")
                    }
                }

                Section("全部项目") {
                    if store.projectStore.projects.isEmpty {
                        Text("还没有项目，在下面新建一个。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.projectStore.projects) { project in
                        Button {
                            store.selectProject(id: project.id)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.name)
                                        .foregroundStyle(.primary)
                                    Text("\(project.bundleIdentifier) · iOS \(project.minimumOSVersion)+ · \(project.files.count) 个文件")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if project.id == store.currentProject?.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(MXTheme.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .mxAccessibilitySelected(
                            project.id == store.currentProject?.id
                        )
                        .contextMenu {
                            Button {
                                exportZip(projectID: project.id)
                            } label: {
                                Label("导出为 ZIP…",
                                      systemImage: "archivebox")
                            }
                            Button(role: .destructive) {
                                store.deleteProject(id: project.id)
                            } label: {
                                Label("删除项目", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets
                        where store.projectStore.projects.indices.contains(index) {
                            store.deleteProject(
                                id: store.projectStore.projects[index].id
                            )
                        }
                    }
                }

                Section {
                    TextField("项目名", text: $newProjectName)
                        .autocorrectionDisabled()
                    Picker("模板", selection: $template) {
                        ForEach(ProjectTemplateKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    Button("创建项目") {
                        if store.createProject(name: newProjectName, template: template) {
                            dismiss()
                        } else {
                            createError = store.lastError ?? "创建项目失败。"
                            store.lastError = nil
                        }
                    }
                } header: {
                    Text("新建")
                } footer: {
                    Text(template.detail)
                }

                Section {
                    TextField("owner/repo，如 Liu-bits/PocketCommit", text: $githubRepoInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    TextField("分支（留空用默认分支）", text: $githubBranch)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    switch store.githubImportState {
                    case .idle:
                        Button {
                            store.importGitHubRepo(
                                input: githubRepoInput,
                                branch: githubBranch.isEmpty ? nil : githubBranch
                            )
                        } label: {
                            Label("拉取文件树并存为项目", systemImage: "arrow.down.circle")
                        }
                        .disabled(githubRepoInput
                            .trimmingCharacters(in: .whitespaces).isEmpty)
                    case .importing(let message):
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(message)
                                .font(.subheadline)
                                .lineLimit(2)
                        }
                    case .failed(let message):
                        Label(message, systemImage: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                        Button("重试") {
                            store.importGitHubRepo(
                                input: githubRepoInput,
                                branch: githubBranch.isEmpty ? nil : githubBranch
                            )
                        }
                        .disabled(githubRepoInput
                            .trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text("从 GitHub 导入")
                } footer: {
                    Text("与 PocketCommit 打通：在 PocketCommit 里登录 GitHub、看 Actions、"
                        + "下 IPA，在这里填 owner/repo 把仓库拉下来编辑。"
                        + "免登录拉取，只支持公开仓库（限额 60 次/小时）；"
                        + "二进制与超大文件会跳过并在控制台汇报数量。")
                }

                Section {
                    switch store.zipImportState {
                    case .idle:
                        Button {
                            showZipImporter = true
                        } label: {
                            Label("从 ZIP 导入项目…",
                                  systemImage: "tray.and.arrow.down")
                        }
                    case .importing(let message):
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(message)
                                .font(.subheadline)
                                .lineLimit(2)
                        }
                    case .failed(let message):
                        Label(message, systemImage: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                        Button {
                            showZipImporter = true
                        } label: {
                            Label("重新选择 ZIP…",
                                  systemImage: "tray.and.arrow.down")
                        }
                    }
                    Button {
                        if let project = store.currentProject {
                            exportZip(projectID: project.id)
                        }
                    } label: {
                        Label(
                            store.currentProject.map {
                                "导出「\($0.name)」为 ZIP…"
                            } ?? "导出当前项目为 ZIP…",
                            systemImage: "archivebox"
                        )
                    }
                    .disabled(store.currentProject == nil)
                } header: {
                    Text("ZIP 导入 / 导出")
                } footer: {
                    Text("导入：GitHub 下载的源码包、Finder 压缩包、"
                        + "MiniXcode 导出的 ZIP 都可以；只导入文本文件，"
                        + "二进制/超大/.git 等跳过并在控制台汇报数量，"
                        + "空文件夹不保留。导出：全部文件打包为标准 ZIP"
                        + "（长按上面任意项目也可导出），含 "
                        + ".minixcode/project.json 元数据（Bundle ID / "
                        + "依赖 / Scheme，含启动参数与环境变量，"
                        + "分享前请检查）；重新导入可完整还原，"
                        + "解压到电脑就是普通源码文件夹。")
                }
            }
            .fileImporter(
                isPresented: $showZipImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    zipImportStarted = true
                    store.importProjectZip(from: url)
                case .failure(let error):
                    // 用户取消不算错误，不弹提示。
                    if (error as? CocoaError)?.code != .userCancelled {
                        createError = error.localizedDescription
                    }
                }
            }
            .fileExporter(
                isPresented: $showZipExporter,
                document: zipExportDocument,
                contentType: .zip,
                defaultFilename: zipExportFileName
            ) { result in
                if case .failure(let error) = result,
                   (error as? CocoaError)?.code != .userCancelled {
                    createError = error.localizedDescription
                }
            }
            .onChange(of: store.githubImportState) { state in
                // 导入成功回到 idle 且当前项目就是刚导入的 → 关掉弹层进工作区。
                if state == .idle, store.currentProject != nil,
                   !githubRepoInput.isEmpty {
                    githubRepoInput = ""
                    githubBranch = ""
                    dismiss()
                }
            }
            .onChange(of: store.zipImportState) { state in
                // 本页发起的 ZIP 导入成功 → 关掉弹层进工作区；
                // 失败留在本页看错误，可重新选择。
                if state == .idle, zipImportStarted {
                    zipImportStarted = false
                    dismiss()
                } else if case .failed = state {
                    zipImportStarted = false
                }
            }
            .onAppear {
                // 清失效最近条目，列表不出现已删项目。
                store.pruneRecentItems()
                consumeInitialZipAction()
            }
            .confirmationDialog(
                "清除最近记录？",
                isPresented: $showClearRecentsConfirm,
                titleVisibility: .visible
            ) {
                Button("清除最近项目与文件", role: .destructive) {
                    store.recentItems.clearAll()
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("只清打开记录，不删项目和文件本身。")
            }
            .alert("操作失败", isPresented: Binding(
                get: { createError != nil },
                set: { if !$0 { createError = nil } }
            )) {
                Button("好", role: .cancel) { createError = nil }
            } message: {
                Text(createError ?? "")
            }
            .navigationTitle("项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    /// 命令面板带入的 ZIP 动作：弹层出现后执行一次。
    /// 延一拍再弹文件选择/导出器，避免与 sheet 呈现打架。
    private func consumeInitialZipAction() {
        guard let action = initialZipAction,
              !initialZipActionConsumed else { return }
        initialZipActionConsumed = true
        DispatchQueue.main.async {
            switch action {
            case .importZip:
                showZipImporter = true
            case .exportCurrentProject:
                if let project = store.currentProject {
                    exportZip(projectID: project.id)
                }
            }
        }
    }

    /// 打包指定项目并打开导出器（存到「文件」/分享）。
    private func exportZip(projectID: UUID) {
        guard let exported = store.makeProjectZip(
            projectID: projectID
        ) else {
            createError = store.lastError ?? "导出项目失败。"
            store.lastError = nil
            return
        }
        zipExportDocument = ZipFileDocument(data: exported.data)
        zipExportFileName = exported.fileName
        showZipExporter = true
    }
}

/// fileExporter 用的 ZIP 文档包装（与 BuildView 的
/// IPAFileDocument 同口径，导出时写出内存数据）。
struct ZipFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

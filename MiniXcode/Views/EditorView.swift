import SwiftUI
import UIKit

/// 代码编辑器：行号 + 断点槽 + Swift / C / C++ 语法高亮 + 当前行高亮 +
/// 查找/替换栏 + 跳转行 + 代码补全 + 跳转定义 + 文档注释生成
/// （⌥⌘/）+ 快速帮助（⌃⌘?）+ SwiftUI 预览分屏 +
/// 代码折叠（行号槽箭头/右上角菜单/⌥⌘←→）+ 括号匹配高亮 +
/// 自动缩进（回车继承/加级、成对括号展开、闭括号与 case 标签退格对齐）+
/// 重构（重命名符号跨文件预览/逐条勾选、提取方法分析、长函数提取提示）+
/// 代码格式化（⇧⌥F 全文/⌃I 选区重新缩进、JSON 美化，见 CodeFormatter）+
/// Lint 检查（⌥⌘L 当前文件，26 条规则/可修复项一键修复，见 CodeLint）+
/// 代码片段库（⇧⌘L 浏览/插入/自建、选区存为片段、占位符跳转）+
/// 编辑器主题（浅/深两槽、预置/自定义配色，见 EditorTheme）。
/// 命令面板/快捷键总览的编辑器命令经 commandRequest 路由到活动窗格
/// 执行（见 CommandPalette 服务层登记表，快捷键绑定与总览同源）。
/// 补全/定义/快速帮助走 SymbolIndex 本地索引（关键字/静态表/
/// 项目符号，无类型推断；快速帮助的签名与文档注释由
/// DeclarationParser/DocCommentParser 解析源码）；文档注释生成
/// 走 DocCommentGenerator；预览走 SwiftUIPreview 本地解释渲染子集。
///
/// 底层是 UITextView（不折行、横向滚动，和 Xcode 默认一致），
/// 左侧行号/断点槽是 SwiftUI 视图，按滚动偏移同步，且只物化
/// 可见窗口内的行（见 EditorMetrics.visibleGutterLines），
/// 大文件滚动时不为每一行建视图。
/// 行高固定（EditorMetrics），所以槽位与每一行严格对齐。
/// 查找/替换/跳转的纯逻辑在 EditorSearch，折叠/括号/缩进的纯逻辑在
/// EditorAssist，这里只管 UI 与选区桥接。折叠时 UITextView 显示的是
/// EditorAssist.FoldProjection 投影文本（可见行子序列），file.content
/// 始终是完整源码；光标/选区/匹配区间在桥接层做源码↔显示坐标换算，
/// 折叠状态按编辑器实例持有、切文件清空、不持久化。
struct EditorView: View {
    @ObservedObject var file: FileNode
    /// 片段库（补全候选与插入共用同一份，含用户自建片段）。
    @ObservedObject private var snippetStore = MXSnippetStore.shared
    /// 主题库：浅/深两槽选择，改主题后编辑器即时重绘。
    @ObservedObject private var themeStore = MXEditorThemeStore.shared
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme

    /// 当前外观实际生效的编辑器主题（浅/深槽按外观取）。
    private var editorTheme: MXEditorTheme {
        themeStore.resolvedTheme(isDark: colorScheme == .dark)
    }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 实际编辑器字号：设置字号叠加系统动态字体（见 MXTheme）。
    /// 编辑区与行号槽必须共用这一个值，否则槽位错位。
    private var effectiveEditorFontSize: Double {
        MXTheme.scaledEditorFontSize(
            base: settings.editorFontSize,
            dynamicTypeSize: dynamicTypeSize
        )
    }
    /// 断点行号（真相源 DebuggerEngine，由 WorkspaceView 传入）。
    var breakpointLines: Set<Int> = []
    /// 调试暂停的执行行（与光标行分开高亮）。
    var pausedLine: Int? = nil
    var onToggleBreakpoint: (Int) -> Void = { _ in }
    var onContentChanged: () -> Void = { }
    /// 项目全部文件快照（符号索引/预览跨文件展开用）。
    var projectFiles: [ProjectFileSnapshot] = []
    /// 待执行的跳转定义（WorkspaceStore 发出，token 去重消费）。
    var definitionJump: DefinitionJumpRequest?
    var onJumpToDefinition: (ProjectSymbol) -> Void = { _ in }
    /// 应用重构改动（WorkspaceStore 核对原文后写回并保存）；
    /// 未接线时如实报错，不假装已改。
    var onApplyRefactorChanges:
        ([RefactorFileChange], String) -> RefactorApplyOutcome = { _, _ in
            RefactorApplyOutcome(
                errorMessage: "重构未接线到工作区，改动未应用。"
            )
        }
    @Binding var currentLine: Int?
    /// 命令面板发来的编辑器命令（token 去重消费）。
    var commandRequest: EditorCommandRequest?
    /// 是否活动窗格：分屏时只有活动窗格绑键盘快捷键，
    /// 否则 ⌘F 会在两个窗格同时打开查找栏。
    var isActivePane: Bool = true
    @State private var scrollOffsetY: CGFloat = 0

    // 查找/替换
    @State private var showFindBar = false
    @State private var showReplaceRow = false
    @State private var findQuery = ""
    @State private var replaceText = ""
    @State private var caseSensitive = false
    @State private var wholeWord = false
    @State private var currentMatchIndex: Int?
    @State private var replaceMessage: String?
    @FocusState private var findFieldFocused: Bool
    /// 查找结果（大文件放后台算，见 matchRequest task）。
    @State private var matchResults: [NSRange] = []
    @State private var matchLoading = false
    /// 文件内容每次变化 +1，作为查找 task 的重跑键（不比较整串内容）。
    @State private var contentGeneration = 0

    // 跳转行
    @State private var showGoToLine = false
    @State private var goToLineText = ""

    // 选区请求（查找跳转/跳转行/补全插入/跳转定义 → UITextView）
    @State private var selectionRequest: SelectionRequest?
    @State private var selectionToken = 0

    // 补全 / 跳转定义 / 预览
    @State private var cursorOffset = 0
    @State private var symbolIndex = SymbolIndex.empty
    @State private var indexRebuildTask: Task<Void, Never>?
    @State private var forceCompletion = false
    @State private var completionDismissed = false
    /// 只有真打字（UITextView textViewDidChange）或 ⌃Space 才弹
    /// 补全条，点选已有代码不打扰。
    @State private var completionArmed = false
    @State private var lastAppliedCompletionText: String?
    @State private var definitionCandidates: [ProjectSymbol] = []
    @State private var showDefinitionPicker = false
    @State private var definitionMessage: String?
    // 文档注释生成 / 快速帮助
    @State private var quickHelpResult: QuickHelpResult?
    @State private var showQuickHelp = false
    @State private var docMessage: String?
    @State private var docMessageTitle = "文档注释"
    @State private var lastConsumedJumpToken = 0
    @State private var lastConsumedCommandToken = 0
    @State private var previewable = false
    @State private var previewMode: PreviewMode = .editor

    // 重构：选区（源码坐标，提取方法用）+ 重命名/提取/提示弹层
    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var renameTarget: ProjectSymbol?
    @State private var renameScope: NSRange?
    @State private var renameText = ""
    @State private var renamePlan: SymbolRenamePlan?
    @State private var renameSelectedIDs: Set<String> = []
    @State private var showRename = false
    @State private var renameCandidates: [ProjectSymbol] = []
    @State private var showRenamePicker = false
    @State private var extractSelection: NSRange?
    @State private var extractName = ""
    @State private var extractPlan: ExtractMethodPlan?
    @State private var showExtract = false
    @State private var extractHintList: [ExtractMethodHint] = []
    @State private var showExtractHints = false
    @State private var refactorMessage: String?

    // 代码片段库：弹层开关 + 选区存为片段时预填的正文
    @State private var showSnippetLibrary = false

    // Lint 检查：结果页开关 + 最新报告（修复/重查后同步更新，
    // 修复全部以这份为准，不按旧报告的偏移乱改）。
    @State private var showLint = false
    @State private var lintReport: MXLintReport?
    @State private var snippetDraftBody: String?

    // 代码折叠：已折叠块的头行号集合（真相源在这里，CodeTextView
    // 编辑文本时经 binding 平移它）。区域/投影/括号匹配按内容缓存，
    // 滚动重绘只命中缓存，不逐帧遮罩全文。
    @State private var collapsedFoldLines: Set<Int> = []
    @State private var assistCache = EditorAssistCache()
    /// 无折叠时用防抖后的折叠区域：打字过程中不逐键做整文件遮罩扫描，
    /// 停顿约 150ms 后再刷新行号槽箭头。
    @State private var deferredFoldRegions: [EditorAssist.FoldRegion] = []
    @State private var isLintingFile = false
    @State private var lintFileFlag: MXCancellationFlag?
    @State private var lintFileGeneration = 0

    enum PreviewMode {
        case editor, split, preview
    }

    struct SelectionRequest: Equatable {
        var range: NSRange
        var token: Int
        var focusEditor: Bool
    }

    private var lineCount: Int {
        EditorSearch.lineCount(in: file.content)
    }

    /// 一次查找的全部输入。内容变化经 contentGeneration 参与相等判断，
    /// 不在 body 里逐字比较整份源码。
    private struct MatchRequest: Equatable {
        var fileID: UUID
        var generation: Int
        var active: Bool
        var query: String
        var caseSensitive: Bool
        var wholeWord: Bool
    }

    private var matchRequest: MatchRequest {
        MatchRequest(
            fileID: file.id, generation: contentGeneration,
            active: showFindBar, query: findQuery,
            caseSensitive: caseSensitive, wholeWord: wholeWord
        )
    }

    /// 同步查找的文本上限（UTF-16）。再大就防抖后放后台线程，
    /// 避免长文件里每敲一个字符都卡住主线程。
    private static let syncFindLengthLimit = 180_000

    private var matches: [NSRange] {
        guard showFindBar else { return [] }
        return matchResults
    }

    private var activeMatchRange: NSRange? {
        guard let currentMatchIndex, matches.indices.contains(currentMatchIndex)
        else { return nil }
        return matches[currentMatchIndex]
    }

    // MARK: - 折叠 / 括号匹配（EditorAssist 纯逻辑 + 内容缓存）

    private var codeAssistEnabled: Bool {
        EditorAssist.supportsCodeAssist(fileExtension: file.fileExtension)
    }

    private var foldRegions: [EditorAssist.FoldRegion] {
        guard codeAssistEnabled else { return [] }
        if collapsedFoldLines.isEmpty { return deferredFoldRegions }
        return freshFoldRegions
    }

    /// 精确的当前折叠区域：折叠动作/跳转展开时现算，不受防抖影响。
    private var freshFoldRegions: [EditorAssist.FoldRegion] {
        guard codeAssistEnabled else { return [] }
        return assistCache.regions(content: file.content)
    }

    private var effectiveCollapsedFoldLines: Set<Int> {
        EditorAssist.prunedCollapsed(
            collapsedFoldLines, regions: foldRegions
        )
    }

    private var projection: EditorAssist.FoldProjection {
        assistCache.projection(
            content: file.content,
            collapsed: effectiveCollapsedFoldLines,
            regions: foldRegions
        )
    }

    /// 光标旁括号的配对/落单（源码坐标）；非代码文件不高亮。
    private var bracketMatch: EditorAssist.BracketMatch? {
        guard codeAssistEnabled, previewMode != .preview else { return nil }
        return assistCache.bracketMatch(
            content: file.content, cursorOffset: cursorOffset
        )
    }

    /// 成对括号的显示坐标区间（任一端被折叠藏住时只给可见的那端）。
    private var bracketDisplayRanges: [NSRange] {
        guard let bracketMatch,
              case .pair(let open, let close) = bracketMatch else {
            return []
        }
        return [open, close].compactMap {
            projection.displayRange(
                forSourceRange: NSRange(location: $0, length: 1)
            )
        }
    }

    private var unmatchedBracketDisplayRange: NSRange? {
        guard let bracketMatch,
              case .unmatched(let offset) = bracketMatch else { return nil }
        return projection.displayRange(
            forSourceRange: NSRange(location: offset, length: 1)
        )
    }

    private var displayMatchRanges: [NSRange] {
        matches.compactMap { projection.displayRange(forSourceRange: $0) }
    }

    private var displayActiveMatchRange: NSRange? {
        activeMatchRange.flatMap {
            projection.displayRange(forSourceRange: $0)
        }
    }

    private var displayCurrentLine: Int? {
        currentLine.flatMap { projection.displayLine(forSourceLine: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showFindBar {
                findBar
                Divider()
            }
            contentArea
            if !completionItems.isEmpty {
                Divider()
                completionBar
            }
        }
        .background(editorTheme.background.swiftUIColor)
        .overlay(alignment: .topTrailing) {
            if !showFindBar {
                editorToolButtons
            }
        }
        .overlay(alignment: .bottom) {
            if isLintingFile {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(settings.strings.t(
                        "正在检查当前文件…", "Checking current file…"
                    ))
                        .font(.caption)
                    Button(settings.strings.t("取消", "Cancel")) {
                        cancelLintFile()
                    }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .mxGlassCapsule()
                .padding(.bottom, 12)
            }
        }
        .background {
            // 自身弹层（重命名/提取/快速帮助等）打开时不响应，
            // Esc 留给关闭弹层，不在后面误关补全。
            if isActivePane && !anyEditorSheetPresented {
                keyboardShortcuts
            }
        }
        .task(id: file.id) {
            // 切换文件立即给出折叠区域（不等防抖），行号槽箭头马上可用；
            // 即使两个文件内容恰好相同也能刷新。大文件扫描放后台，
            // 避免切文件时主线程被整文件遮罩扫描卡住。
            let content = file.content
            let enabled = codeAssistEnabled
            let regions = await Task.detached(priority: .userInitiated) {
                enabled ? EditorAssist.foldRegions(in: content) : []
            }.value
            guard !Task.isCancelled else { return }
            deferredFoldRegions = regions
            // 按文件路径恢复的折叠状态，随当前区域清理失效行号。
            collapsedFoldLines = EditorAssist.prunedCollapsed(
                collapsedFoldLines, regions: regions
            )
        }
        .task(id: file.content) {
            // 打字时持续取消；停手 150ms 后才扫一次折叠区域。
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            // 大文件扫描放后台，主线程只接收结果，避免敲字卡顿。
            let content = file.content
            let enabled = codeAssistEnabled
            let regions = await Task.detached(priority: .utility) {
                enabled ? EditorAssist.foldRegions(in: content) : []
            }.value
            guard !Task.isCancelled else { return }
            deferredFoldRegions = regions
            if !collapsedFoldLines.isEmpty {
                let pruned = EditorAssist.prunedCollapsed(
                    collapsedFoldLines, regions: regions
                )
                if pruned != collapsedFoldLines {
                    collapsedFoldLines = pruned
                }
            }
        }
        .alert("跳转到行", isPresented: $showGoToLine) {
            TextField("行号（1–\(lineCount)）", text: $goToLineText)
                .keyboardType(.numberPad)
            Button("跳转") { performGoToLine() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("输入行号，超出范围自动钳到首/末行。")
        }
        .onChange(of: findQuery) { _ in resetMatchCursor() }
        .onChange(of: caseSensitive) { _ in resetMatchCursor() }
        .onChange(of: wholeWord) { _ in resetMatchCursor() }
        .task(id: matchRequest) { await refreshMatches(for: matchRequest) }
        .onChange(of: file.id) { _ in
            currentMatchIndex = nil
            replaceMessage = nil
            completionDismissed = false
            forceCompletion = false
            completionArmed = false
            // 光标偏移/定义候选是上一个文件的，残留会让补全
            // 上下文按旧偏移算、定义选择器指向旧文件符号。
            cursorOffset = 0
            selectionRange = NSRange(location: 0, length: 0)
            definitionCandidates = []
            showDefinitionPicker = false
            quickHelpResult = nil
            showQuickHelp = false
            renameTarget = nil
            renamePlan = nil
            showSnippetLibrary = false
            snippetDraftBody = nil
            showLint = false
            lintReport = nil
            cancelLintFile()
            extractPlan = nil
            extractSelection = nil
            // 折叠头行号是上一个文件的，带过去会误折新文件的块；
            // 新文件的折叠状态按路径从持久化存储恢复。
            deferredFoldRegions = []
            collapsedFoldLines = EditorAssist.loadCollapsedFoldLines(
                for: file.relativePath
            )
            rebuildIndex()
            // 预览模式切到不可预览的文件（如 .txt）时回到编辑，
            // 否则整页停在预览画布上。
            if !previewable {
                previewMode = .editor
            }
            applyDefinitionJumpIfNeeded()
        }
        .onChange(of: collapsedFoldLines) { _ in
            // 折叠状态按文件路径持久化，重开同一文件可恢复。
            EditorAssist.saveCollapsedFoldLines(
                collapsedFoldLines, for: file.relativePath
            )
        }
        .onChange(of: file.content) { newValue in
            // 查找结果随内容重算（大文件防抖，见 refreshMatches）。
            contentGeneration &+= 1
            // 自己插入补全造成的变化不重新弹补全条。
            if newValue != lastAppliedCompletionText {
                completionDismissed = false
                forceCompletion = false
            }
            // 清理失效的折叠头行（外部改动/删掉闭括号后），
            // 避免旧行号日后恰好对上新块被误折。无折叠时不扫描全文。
            if !collapsedFoldLines.isEmpty {
                let pruned = effectiveCollapsedFoldLines
                if pruned != collapsedFoldLines {
                    collapsedFoldLines = pruned
                }
            }
        }
        .onChange(of: projectFiles) { _ in
            scheduleIndexRebuild()
        }
        .onChange(of: definitionJump) { _ in
            applyDefinitionJumpIfNeeded()
        }
        .onChange(of: commandRequest) { _ in
            applyCommandRequestIfNeeded()
        }
        .onChange(of: pausedLine) { newValue in
            // 调试暂停到新行时展开藏它的折叠，执行行必须可见；
            // 暂停期间手动折叠不触发这里（值没变），不跟用户抢。
            if let newValue { revealLine(newValue) }
        }
        .onAppear {
            rebuildIndex()
            applyDefinitionJumpIfNeeded()
            // 恢复该文件上次的折叠状态（路径为键）。
            collapsedFoldLines = EditorAssist.loadCollapsedFoldLines(
                for: file.relativePath
            )
            // 命令面板在竖屏文件列表里执行编辑器命令时，
            // 编辑器是切过来后才挂载的，请求要在这里消费。
            applyCommandRequestIfNeeded()
        }
        .sheet(isPresented: $showDefinitionPicker) {
            definitionPicker
        }
        .sheet(isPresented: $showQuickHelp) {
            if let quickHelpResult {
                QuickHelpView(result: quickHelpResult) { symbol in
                    showQuickHelp = false
                    onJumpToDefinition(symbol)
                }
            }
        }
        .alert(
            docMessageTitle,
            isPresented: Binding(
                get: { docMessage != nil },
                set: { if !$0 { docMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { docMessage = nil }
        } message: {
            Text(docMessage ?? "")
        }
        .alert(
            "跳转到定义",
            isPresented: Binding(
                get: { definitionMessage != nil },
                set: { if !$0 { definitionMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { definitionMessage = nil }
        } message: {
            Text(definitionMessage ?? "")
        }
        .sheet(isPresented: $showRenamePicker) {
            renamePicker
        }
        .sheet(isPresented: $showRename) {
            renameSheet
        }
        .sheet(isPresented: $showExtract) {
            extractSheet
        }
        .sheet(isPresented: $showExtractHints) {
            extractHintsSheet
        }
        .sheet(isPresented: $showLint) {
            if let lintReport {
                LintView(
                    title: "Lint 检查 · \(file.name)",
                    initialReport: lintReport,
                    isProjectScope: false,
                    onJump: { issue in
                        revealLine(issue.line)
                        selectSourceRange(issue.range)
                    },
                    onFix: { issue, flag in
                        await fixLintIssueAsync(issue, flag: flag)
                    },
                    onFixAll: { flag in
                        await fixAllLintIssuesAsync(flag: flag)
                    },
                    onRerun: { flag in
                        await runLintAsync(flag: flag)
                    }
                )
            }
        }
        .sheet(isPresented: $showSnippetLibrary) {
            SnippetLibraryView(
                store: snippetStore,
                canInsert: true,
                draftBody: $snippetDraftBody
            ) { snippet in
                insertSnippet(snippet)
            }
        }
        .alert(
            "重构",
            isPresented: Binding(
                get: { refactorMessage != nil },
                set: { if !$0 { refactorMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { refactorMessage = nil }
        } message: {
            Text(refactorMessage ?? "")
        }
    }

    // MARK: - 内容区（编辑 / 分屏 / 预览）

    @ViewBuilder
    private var contentArea: some View {
        switch previewMode {
        case .editor:
            editorPane
        case .preview:
            previewPane
        case .split:
            GeometryReader { proxy in
                if proxy.size.width > 680 {
                    HStack(spacing: 0) {
                        editorPane
                            .frame(width: proxy.size.width * 0.58)
                        Divider()
                        previewPane
                    }
                } else {
                    VStack(spacing: 0) {
                        editorPane
                            .frame(height: proxy.size.height * 0.55)
                        Divider()
                        previewPane
                    }
                }
            }
        }
    }

    private var editorPane: some View {
        HStack(spacing: 0) {
            gutter
            Divider()
            CodeTextView(
                text: Binding(
                    get: { file.content },
                    set: { newValue in
                        let wasDirty = file.isDirty
                        file.content = newValue
                        // 只在未保存 → 未保存第一次出现时通知工作区，
                        // 不要每敲一个字都让整个工作区重绘一遍。
                        if !wasDirty && file.isDirty {
                            onContentChanged()
                        }
                    }
                ),
                currentLine: $currentLine,
                cursorOffset: $cursorOffset,
                selectionRange: $selectionRange,
                scrollOffsetY: $scrollOffsetY,
                collapsedFoldLines: $collapsedFoldLines,
                // 字号必须与行号槽用同一设置，否则改字号后槽位错位。
                fontSize: effectiveEditorFontSize,
                theme: editorTheme,
                fileExtension: file.fileExtension,
                projection: projection,
                codeAssistEnabled: codeAssistEnabled,
                displayCurrentLine: displayCurrentLine,
                matchRanges: displayMatchRanges,
                activeMatchRange: displayActiveMatchRange,
                bracketRanges: bracketDisplayRanges,
                unmatchedBracketRange: unmatchedBracketDisplayRange,
                selectionRequest: selectionRequest,
                onTextEdited: {
                    completionArmed = true
                    completionDismissed = false
                }
            )
        }
    }

    private var previewPane: some View {
        PreviewView(
            filePath: file.relativePath,
            content: file.content,
            projectFiles: projectFiles
        )
    }

    private func previewModeButton(
        _ mode: PreviewMode, title: String, systemImage: String
    ) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                previewMode = mode
            }
        } label: {
            if previewMode == mode {
                Label(title, systemImage: "checkmark")
            } else {
                Label(title, systemImage: systemImage)
            }
        }
    }

    // MARK: - 符号索引 / 补全 / 跳转定义

    private func rebuildIndex() {
        symbolIndex = SymbolIndex.build(files: projectFiles)
        previewable = file.fileExtension == "swift"
            && SwiftUIPreview.hasPreviewable(content: file.content)
    }

    /// 输入时防抖重建索引（补全用稍旧索引无妨，避免每键全项目扫描）。
    private func scheduleIndexRebuild() {
        indexRebuildTask?.cancel()
        indexRebuildTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            rebuildIndex()
        }
    }

    private var completionContext: CompletionContext? {
        guard previewMode != .preview,
              file.fileExtension == "swift" || file.fileExtension.isEmpty
        else { return nil }
        return CompletionEngine.context(
            in: file.content, cursorOffset: cursorOffset,
            force: forceCompletion
        )
    }

    private var completionItems: [CompletionItem] {
        guard !completionDismissed,
              completionArmed || forceCompletion,
              let context = completionContext
        else { return [] }
        let items = CompletionEngine.completions(
            for: context, index: symbolIndex,
            snippets: snippetStore.allSnippets
        )
        // 只剩与已输入完全相同的一个候选时不打扰。
        if items.count == 1, items[0].label == context.prefix,
           !forceCompletion {
            return []
        }
        return items
    }

    private var completionBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(completionItems) { item in
                        Button {
                            applyCompletion(item)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: item.systemImage)
                                    .font(.caption)
                                    .foregroundStyle(MXTheme.accent)
                                Text(item.label)
                                    .font(.callout.weight(.medium))
                                Text(item.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(
                                    cornerRadius: 8, style: .continuous
                                )
                                .fill(MXTheme.selection)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            "补全 \(item.label)，\(item.detail)"
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            Button {
                completionDismissed = true
                forceCompletion = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("关闭补全")
        }
        .background(MXTheme.sidebarBackground.opacity(0.85))
    }

    private func applyCompletion(_ item: CompletionItem) {
        guard let context = completionContext else { return }
        let result = CompletionEngine.applying(
            item, to: file.content, replacing: context.range
        )
        // 补全插入可能带换行（片段），折叠头行按行增量平移：
        // 用等长换行的占位串表达增量，adjustCollapsed 只数换行。
        let lineDelta = EditorSearch.lineCount(in: result.text)
            - EditorSearch.lineCount(in: file.content)
        if lineDelta != 0 {
            collapsedFoldLines = EditorAssist.adjustCollapsed(
                collapsedFoldLines, replacing: context.range,
                with: String(repeating: "\n", count: max(0, lineDelta)),
                in: file.content
            )
        }
        lastAppliedCompletionText = result.text
        file.content = result.text
        onContentChanged()
        if let snippetID = item.snippetID {
            snippetStore.recordUse(id: snippetID)
        }
        completionDismissed = true
        forceCompletion = false
        completionArmed = false
        cursorOffset = result.selection.location
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: result.selection, token: selectionToken,
            focusEditor: true
        )
    }

    // MARK: - 代码片段库

    /// 从片段库插入：替换当前选区（无选区插在光标处），
    /// 后续行按光标行缩进平移，插入后选中第一个占位符。
    /// 最近使用已由片段库记录，这里只管把代码落进文件。
    private func insertSnippet(_ snippet: MXCodeSnippet) {
        if previewMode == .preview {
            previewMode = .editor
        }
        let rawRange = selectionRange.length > 0
            ? selectionRange
            : NSRange(location: cursorOffset, length: 0)
        let textLength = (file.content as NSString).length
        let rangeLocation = min(max(0, rawRange.location), textLength)
        let range = NSRange(
            location: rangeLocation,
            length: min(
                max(0, rawRange.length), textLength - rangeLocation
            )
        )
        let insertionLine = EditorSearch.lineNumber(
            forOffset: range.location, in: file.content
        )
        revealLine(insertionLine)
        let insertion = MXSnippetInserter.insert(
            body: snippet.body, into: file.content, replacing: range
        )
        collapsedFoldLines = EditorAssist.adjustCollapsed(
            collapsedFoldLines, replacing: range,
            with: (insertion.text as NSString).substring(with: NSRange(
                location: range.location,
                length: (insertion.text as NSString).length
                    - ((file.content as NSString).length - range.length)
            )),
            in: file.content
        )
        lastAppliedCompletionText = insertion.text
        file.content = insertion.text
        onContentChanged()
        completionArmed = false
        completionDismissed = true
        forceCompletion = false
        selectionRange = insertion.selection
        selectSourceRange(insertion.selection)
    }

    /// 选区（或光标行）存为片段：正文去共同缩进后预填进
    /// 片段库的新建表单，标题/触发词由用户填。
    private func createSnippetFromSelection() {
        let raw: String
        if selectionRange.length > 0 {
            let ns = file.content as NSString
            let location = min(
                max(0, selectionRange.location), ns.length
            )
            let length = min(
                max(0, selectionRange.length), ns.length - location
            )
            raw = ns.substring(with: NSRange(
                location: location, length: length
            ))
        } else {
            let lines = file.content.components(separatedBy: "\n")
            let line = min(max(1, currentLine ?? 1), lines.count)
            raw = lines[line - 1]
        }
        let body = MXSnippetInserter.dedented(raw)
        guard !body.isEmpty else {
            docMessageTitle = "代码片段"
            docMessage = "先选中要存为片段的代码，或把光标放到有代码的行上。"
            return
        }
        snippetDraftBody = body
        showSnippetLibrary = true
    }

    /// 跳到下一个 <#占位符#> 并选中（到文末绕回开头）。
    private func jumpToNextSnippetPlaceholder() {
        let selection = selectionRange.length > 0
            || selectionRange.location == cursorOffset
            ? selectionRange
            : NSRange(location: cursorOffset, length: 0)
        guard let next = MXSnippetInserter.nextPlaceholder(
            in: file.content, selection: selection
        ) else {
            docMessageTitle = "代码片段"
            docMessage = "当前文件里没有 <#占位符#>。插入带占位符的片段后，用它逐个跳。"
            return
        }
        if previewMode == .preview {
            previewMode = .editor
        }
        revealLine(EditorSearch.lineNumber(
            forOffset: next.location, in: file.content
        ))
        selectionRange = next
        selectSourceRange(next)
    }

    private func performGoToDefinition() {
        guard let found = EditorWord.word(
            at: cursorOffset, in: file.content
        ) else {
            definitionMessage = "先把光标放到一个符号上，再跳转到定义。"
            return
        }
        // 索引可能防抖未更新，跳转前用最新快照重建一次保证准。
        rebuildIndex()
        let candidates = symbolIndex.definitions(
            of: found.word, preferringFile: file.relativePath
        )
        switch candidates.count {
        case 0:
            definitionMessage = "项目内未找到「\(found.word)」的定义。"
                + "本地索引只含项目符号，系统框架符号不在内。"
        case 1:
            onJumpToDefinition(candidates[0])
        default:
            definitionCandidates = candidates
            showDefinitionPicker = true
        }
    }

    // MARK: - 文档注释生成 / 快速帮助

    private var isSwiftSourceFile: Bool {
        file.fileExtension == "swift" || file.fileExtension.isEmpty
    }

    /// ⌥⌘/：在光标所在声明上方插入文档注释模板（已有 /// 只补
    /// 缺失条目，已完整则选中首个未填占位符）。插入后选中
    /// <#Description#> 占位符，打字即覆盖。
    private func performAddDocComment() {
        guard isSwiftSourceFile else {
            docMessageTitle = "文档注释"
            docMessage = "文档注释生成只对 Swift 文件可用。"
            return
        }
        switch DocCommentGenerator.generate(
            in: file.content, cursorOffset: cursorOffset
        ) {
        case .noDeclaration:
            docMessageTitle = "文档注释"
            docMessage = "先把光标放到声明行（类型/func/init/var/"
                + "let/enum case 等），或其属性行、已有文档注释行上，"
                + "再生成文档注释。光标在函数体/类型体内不生成。"
        case .alreadyComplete(let selection, let name, _):
            if let selection {
                selectSourceRange(selection)
            } else {
                docMessageTitle = "文档注释"
                docMessage = "「\(name)」已有完整文档注释，"
                    + "没有缺失条目。"
            }
        case .inserted(let edit, _, _), .updated(let edit, _, _, _):
            applyDocEdit(edit)
        }
    }

    private func applyDocEdit(_ edit: EditorAssist.TextEdit) {
        // 目标行被折叠藏住时先展开，插入的注释必须可见；
        // 再按行增量平移其余折叠头行。
        let editLine = EditorSearch.lineNumber(
            forOffset: edit.range.location, in: file.content
        )
        revealLine(editLine)
        collapsedFoldLines = EditorAssist.adjustCollapsed(
            collapsedFoldLines, replacing: edit.range,
            with: edit.replacement, in: file.content
        )
        let newText = edit.applying(to: file.content)
        lastAppliedCompletionText = newText
        file.content = newText
        onContentChanged()
        completionArmed = false
        completionDismissed = true
        selectSourceRange(edit.selection)
    }

    private func selectSourceRange(_ range: NSRange) {
        cursorOffset = range.location
        currentLine = EditorSearch.lineNumber(
            forOffset: range.location, in: file.content
        )
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: range, token: selectionToken, focusEditor: true
        )
    }

    // MARK: - 行注释

    private var canToggleLineComment: Bool {
        MXSourceLanguage.supportsLineComments(fileExtension: file.fileExtension)
    }

    /// ⌘/：切换选区（无选区时当前行）的 // 行注释。
    private func performToggleLineComment() {
        if previewMode == .preview {
            previewMode = .editor
        }
        guard canToggleLineComment else {
            docMessageTitle = "行注释"
            docMessage = "当前文件类型不支持 // 行注释。"
            return
        }
        let selection = selectionRange.length > 0
            || selectionRange.location == cursorOffset
            ? selectionRange
            : NSRange(location: cursorOffset, length: 0)
        guard let edit = EditorAssist.toggleLineComment(
            in: file.content, selection: selection,
            fileExtension: file.fileExtension
        ) else {
            docMessageTitle = "行注释"
            docMessage = "先把光标放到要注释的代码行，或选中多行代码。"
            return
        }
        let newText = edit.applying(to: file.content)
        lastAppliedCompletionText = newText
        file.content = newText
        onContentChanged()
        completionArmed = false
        completionDismissed = true
        forceCompletion = false
        selectionRange = edit.selection
        selectSourceRange(edit.selection)
    }

    // MARK: - 代码格式化

    private var canFormatCurrentFile: Bool {
        MXCodeFormatter.supports(fileExtension: file.fileExtension)
    }

    /// ⇧⌥F 全文 / ⌃I 选区格式化。只动空白（JSON 美化除外），
    /// 字符串/注释内容不改；无改动或不支持/JSON 不合法时
    /// 如实弹窗说明，不点了没反应。格式化后选区按服务层
    /// 映射恢复；行数变了（空行折叠/JSON 重组）清折叠，
    /// 行数不变时折叠头行仍对得上，保留。
    private func performFormat(selectionOnly: Bool) {
        if previewMode == .preview {
            previewMode = .editor
        }
        let scope: MXCodeFormatScope = selectionOnly
            ? .selection(
                selectionRange.length > 0
                    ? selectionRange
                    : NSRange(location: cursorOffset, length: 0)
            )
            : .document
        do {
            let result = try MXCodeFormatter.format(
                text: file.content,
                fileExtension: file.fileExtension,
                scope: scope,
                cursor: NSRange(location: cursorOffset, length: 0),
                options: settings.codeFormatOptions
            )
            guard result.didChange else {
                docMessageTitle = "代码格式化"
                docMessage = result.warnings.isEmpty
                    ? "已经是格式化状态，没有需要改动的行。"
                    : "没有需要改动的行。\n"
                        + result.warnings.joined(separator: "\n")
                return
            }
            let lineCountChanged = EditorSearch.lineCount(
                in: result.text
            ) != EditorSearch.lineCount(in: file.content)
            if lineCountChanged {
                collapsedFoldLines = []
            }
            lastAppliedCompletionText = result.text
            file.content = result.text
            onContentChanged()
            completionArmed = false
            completionDismissed = true
            forceCompletion = false
            let restored = result.selection
            selectionRange = restored
            selectSourceRange(restored)
            if !result.warnings.isEmpty {
                docMessageTitle = "代码格式化"
                docMessage = "已格式化 \(result.changedLineCount) 行。\n"
                    + result.warnings.joined(separator: "\n")
            }
        } catch let error as MXCodeFormatError {
            docMessageTitle = "代码格式化"
            docMessage = error.message(
                chinese: settings.language.isChinese
            )
        } catch {
            docMessageTitle = "代码格式化"
            docMessage = "格式化失败，未做任何改动："
                + error.localizedDescription
        }
    }

    // MARK: - Lint 检查

    /// ⌥⌘L / 工具栏盾牌按钮：检查当前文件并打开结果页。
    /// 配置 = 设置页规则开关与行长阈值，叠加项目
    /// .swiftlint.yml 子集（有则报告里标明）。
    private func performLint() {
        guard isSwiftFile else {
            docMessageTitle = "Lint 检查"
            docMessage = "Lint 检查只对 Swift 文件可用。"
            return
        }
        guard !isLintingFile else { return }
        if previewMode == .preview {
            previewMode = .editor
        }
        lintFileFlag?.cancel()
        lintFileGeneration &+= 1
        let generation = lintFileGeneration
        let base = settings.lintConfiguration
        let files = projectFiles
        let content = file.content
        let path = file.relativePath
        let flag = MXCancellationFlag()
        lintFileFlag = flag
        isLintingFile = true
        Task { @MainActor in
            let report = await Task.detached(priority: .userInitiated) {
                let resolved = MXCodeLinter.configuration(
                    base: base, projectFiles: files
                )
                var scanned = MXCodeLinter.lint(
                    text: content,
                    filePath: path,
                    configuration: resolved.configuration
                )
                scanned.usedSwiftLintConfig = resolved.usedYAML
                return scanned
            }.value
            guard generation == lintFileGeneration,
                  !flag.isCancelled else { return }
            isLintingFile = false
            lintReport = report
            showLint = true
        }
    }

    private func cancelLintFile() {
        lintFileGeneration &+= 1
        lintFileFlag?.cancel()
        lintFileFlag = nil
        isLintingFile = false
    }

    /// 结果页里的重新检查/修复后重查放到后台，主线程只收结果。
    @MainActor
    private func runLintAsync(flag: MXCancellationFlag) async -> MXLintReport {
        let base = settings.lintConfiguration
        let files = projectFiles
        let content = file.content
        let path = file.relativePath
        let report = await Task.detached(priority: .userInitiated) {
            let resolved = MXCodeLinter.configuration(
                base: base, projectFiles: files
            )
            var scanned = MXCodeLinter.lint(
                text: content,
                filePath: path,
                configuration: resolved.configuration
            )
            scanned.usedSwiftLintConfig = resolved.usedYAML
            return scanned
        }.value
        guard !flag.isCancelled else { return report }
        lintReport = report
        return report
    }

    @MainActor
    private func fixLintIssueAsync(
        _ issue: MXLintIssue, flag: MXCancellationFlag
    ) async -> MXLintReport? {
        let outcome = MXCodeLinter.applyFixes(
            issues: [issue], to: file.content
        )
        guard outcome.appliedIssueCount == 1 else { return nil }
        applyLintText(outcome.text)
        return await runLintAsync(flag: flag)
    }

    @MainActor
    private func fixAllLintIssuesAsync(
        flag: MXCancellationFlag
    ) async -> (report: MXLintReport, applied: Int, skipped: Int) {
        let issues = lintReport?.issues ?? []
        let outcome = MXCodeLinter.applyFixes(
            issues: issues, to: file.content
        )
        if outcome.appliedIssueCount > 0 {
            applyLintText(outcome.text)
        }
        let report = await runLintAsync(flag: flag)
        return (report, outcome.appliedIssueCount, outcome.skippedIssueCount)
    }

    /// Lint 修复只改编辑缓冲（与格式化一致，不自动保存）；
    /// 行数变了清折叠，避免旧折叠头行号对不上新文本。
    private func applyLintText(_ newText: String) {
        if EditorSearch.lineCount(in: newText)
            != EditorSearch.lineCount(in: file.content) {
            collapsedFoldLines = []
        }
        lastAppliedCompletionText = newText
        file.content = newText
        onContentChanged()
        completionArmed = false
        completionDismissed = true
        forceCompletion = false
    }

    /// 快速帮助：光标处符号的签名 + 文档注释弹层。
    /// 索引用含当前文件未保存内容的最新快照重建，保证准。
    private func performQuickHelp() {
        guard isSwiftSourceFile else {
            docMessageTitle = "快速帮助"
            docMessage = "快速帮助只对 Swift 文件可用。"
            return
        }
        var files = projectFiles
        if let index = files.firstIndex(
            where: { $0.path == file.relativePath }
        ) {
            files[index].content = file.content
        } else {
            files.append(ProjectFileSnapshot(
                path: file.relativePath, content: file.content
            ))
        }
        let index = SymbolIndex.build(files: files)
        symbolIndex = index
        let result = QuickHelp.lookup(
            cursorOffset: cursorOffset,
            currentPath: file.relativePath,
            files: files, index: index
        )
        if case .noSymbol = result {
            docMessageTitle = "快速帮助"
            docMessage = "先把光标放到一个符号上，再查看快速帮助。"
            return
        }
        quickHelpResult = result
        showQuickHelp = true
    }

    private var definitionPicker: some View {
        NavigationStack {
            List(definitionCandidates) { symbol in
                Button {
                    showDefinitionPicker = false
                    onJumpToDefinition(symbol)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: symbol.kind.systemImage)
                            .foregroundStyle(MXTheme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(symbol.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            if !symbol.detail.isEmpty {
                                Text(symbol.detail)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Text("\(symbol.kind.label) · "
                                + symbol.locationText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .navigationTitle("选择定义")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showDefinitionPicker = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// 消费 WorkspaceStore 的跳转请求：选中符号名并滚到可见。
    private func applyDefinitionJumpIfNeeded() {
        guard let jump = definitionJump,
              jump.filePath == file.relativePath,
              jump.token != lastConsumedJumpToken else { return }
        lastConsumedJumpToken = jump.token
        revealLine(jump.line)
        currentLine = jump.line
        cursorOffset = jump.range.location
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: jump.range, token: selectionToken, focusEditor: true
        )
    }

    // MARK: - 重构（重命名符号 / 提取方法 / 提取提示）

    private var isSwiftFile: Bool {
        file.fileExtension == "swift" || file.fileExtension.isEmpty
    }

    /// 最新文件快照：projectFiles 可能防抖未刷新，当前文件
    /// 一律用编辑缓冲原文替换，保证计划偏移与原文一致。
    private var refactorSnapshots: [ProjectFileSnapshot] {
        var snapshots = projectFiles
        if let index = snapshots.firstIndex(where: {
            $0.path == file.relativePath
        }) {
            snapshots[index].content = file.content
        } else {
            snapshots.append(ProjectFileSnapshot(
                path: file.relativePath, content: file.content
            ))
        }
        return snapshots
    }

    private func beginRename() {
        guard isSwiftFile else {
            refactorMessage = "重命名符号只支持 Swift 文件。"
            return
        }
        guard let found = EditorWord.word(
            at: cursorOffset, in: file.content
        ) else {
            refactorMessage = "先把光标放到要重命名的符号上。"
            return
        }
        rebuildIndex()
        let targets = Refactoring.renameTargets(
            word: found.word, index: symbolIndex,
            preferringFile: file.relativePath
        )
        switch targets.count {
        case 1:
            openRename(target: targets[0], scope: nil)
        case 0:
            // 参数/for/if let/闭包参数不在索引里，单独找局部绑定。
            if let binding = Refactoring.localBinding(
                named: found.word, filePath: file.relativePath,
                content: file.content, cursorOffset: cursorOffset
            ) {
                openRename(target: binding.symbol, scope: binding.scope)
            } else {
                refactorMessage = "项目内未找到「\(found.word)」的声明，"
                    + "无法重命名。本地索引只含项目符号，"
                    + "系统框架符号不在内。"
            }
        default:
            renameCandidates = targets
            showRenamePicker = true
        }
    }

    private func openRename(target: ProjectSymbol, scope: NSRange?) {
        renameTarget = target
        renameScope = scope
        renameText = target.name
        renameSelectedIDs = []
        renamePlan = nil
        refreshRenamePlan()
        showRename = true
    }

    private func refreshRenamePlan() {
        guard let renameTarget else { return }
        let previousUnchecked = Set(
            (renamePlan?.occurrences.map(\.id) ?? [])
        ).subtracting(renameSelectedIDs)
        let plan = Refactoring.renamePlan(
            files: refactorSnapshots, target: renameTarget,
            newName: renameText, scopeRange: renameScope
        )
        renamePlan = plan
        renameSelectedIDs = Set(plan.occurrences.map(\.id))
            .subtracting(previousUnchecked)
    }

    private func applyRename() {
        guard let plan = renamePlan, plan.canApply,
              !renameSelectedIDs.isEmpty else { return }
        let outcome = onApplyRefactorChanges(
            plan.changes(selectedOccurrenceIDs: renameSelectedIDs),
            "重命名「\(plan.oldName)」→「\(plan.newName)」"
        )
        if let error = outcome.errorMessage {
            refactorMessage = error
            return
        }
        showRename = false
        rebuildIndex()
        let message = "已重命名「\(plan.oldName)」→「\(plan.newName)」："
            + "\(outcome.appliedFileCount) 个文件共 "
            + "\(outcome.appliedEditCount) 处，已保存。"
            + "可在本地 Git 里看差异，不满意可丢弃改动。"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            refactorMessage = message
        }
    }

    private var renamePicker: some View {
        NavigationStack {
            List(renameCandidates) { symbol in
                Button {
                    showRenamePicker = false
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + 0.35
                    ) {
                        openRename(target: symbol, scope: nil)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: symbol.kind.systemImage)
                            .foregroundStyle(MXTheme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(symbol.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            if !symbol.detail.isEmpty {
                                Text(symbol.detail)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Text("\(symbol.kind.label) · "
                                + symbol.locationText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .navigationTitle("选择要重命名的声明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showRenamePicker = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func issueRow(_ issue: RefactorIssue) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: issue.severity == .blocker
                ? "xmark.octagon.fill"
                : issue.severity == .warning
                    ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(issue.severity == .blocker
                    ? Color.red
                    : issue.severity == .warning
                        ? Color.orange : Color.secondary)
                .accessibilityLabel(issue.severity == .blocker
                    ? "阻断问题"
                    : issue.severity == .warning ? "警告" : "提示")
            Text(issue.message)
                .font(.callout)
        }
    }

    private var renameSheet: some View {
        NavigationStack {
            List {
                if let plan = renamePlan {
                    Section {
                        HStack {
                            Text(plan.oldName)
                                .font(.body.monospaced())
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.secondary)
                            TextField("新名字", text: $renameText)
                                .font(.body.monospaced())
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .onChange(of: renameText) { _ in
                                    refreshRenamePlan()
                                }
                        }
                        Text("\(plan.target.kind.label) · "
                            + plan.target.locationText
                            + "。本地索引无类型推断，"
                            + "请逐条核对下面将改的位置。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !plan.issues.isEmpty {
                        Section("提示") {
                            ForEach(plan.issues) { issueRow($0) }
                        }
                    }
                    Section(
                        "将改 \(plan.occurrences.count) 处"
                            + "（已选 \(renameSelectedIDs.count)）"
                    ) {
                        ForEach(plan.occurrences) { occurrence in
                            Button {
                                if renameSelectedIDs
                                    .contains(occurrence.id) {
                                    renameSelectedIDs
                                        .remove(occurrence.id)
                                } else {
                                    renameSelectedIDs
                                        .insert(occurrence.id)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: renameSelectedIDs
                                        .contains(occurrence.id)
                                        ? "checkmark.square.fill"
                                        : "square")
                                        .foregroundStyle(MXTheme.accent)
                                    VStack(
                                        alignment: .leading, spacing: 2
                                    ) {
                                        Text(occurrence.lineText)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text("\(occurrence.kind.label) · "
                                            + occurrence.locationText)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "\(occurrence.lineText)，"
                                    + occurrence.locationText
                            )
                            .mxAccessibilityToggleValue(
                                renameSelectedIDs.contains(occurrence.id)
                            )
                        }
                    }
                }
            }
            .navigationTitle("重命名符号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showRename = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("重命名") { applyRename() }
                        .disabled(
                            renamePlan?.canApply != true
                                || renameSelectedIDs.isEmpty
                        )
                }
            }
        }
        .presentationDetents([.large])
    }

    private func beginExtract(selection: NSRange? = nil) {
        guard isSwiftFile else {
            refactorMessage = "提取方法只支持 Swift 文件。"
            return
        }
        let chosen: NSRange
        if let selection {
            chosen = selection
        } else if selectionRange.length > 0 {
            chosen = selectionRange
        } else if let currentLine {
            // 没选中代码时按当前行提取，计划里会提示收益不大。
            let start = EditorSearch.offsetForLine(
                currentLine, in: file.content
            )
            chosen = NSRange(location: start, length: 1)
        } else {
            refactorMessage = "先选中要提取的代码行。"
            return
        }
        extractSelection = chosen
        extractName = ""
        extractPlan = nil
        refreshExtractPlan()
        showExtract = true
    }

    private func refreshExtractPlan() {
        guard let extractSelection else { return }
        extractPlan = Refactoring.extractMethodPlan(
            filePath: file.relativePath, content: file.content,
            selection: extractSelection, methodName: extractName
        )
    }

    private func applyExtract() {
        guard let plan = extractPlan, plan.canApply else { return }
        let outcome = onApplyRefactorChanges(
            plan.changes, "提取方法 \(plan.methodName)"
        )
        if let error = outcome.errorMessage {
            refactorMessage = error
            return
        }
        showExtract = false
        // 行数变了，旧折叠头行号会错位，清空折叠防误折。
        collapsedFoldLines = []
        currentLine = plan.startLine
        cursorOffset = plan.callNameRange.location
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: plan.callNameRange, token: selectionToken,
            focusEditor: true
        )
        rebuildIndex()
        let message = "已提取方法 \(plan.methodName)"
            + "（第 \(plan.startLine)–\(plan.endLine) 行），已保存。"
            + "可在本地 Git 里看差异，不满意可丢弃改动。"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            refactorMessage = message
        }
    }

    private var extractSheet: some View {
        NavigationStack {
            List {
                if let plan = extractPlan {
                    Section {
                        TextField(
                            plan.nameSuggestions.first
                                .map { "方法名（建议：\($0)）" }
                                ?? "方法名",
                            text: $extractName
                        )
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: extractName) { _ in
                            refreshExtractPlan()
                        }
                        if plan.nameSuggestions.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(
                                        plan.nameSuggestions, id: \.self
                                    ) { suggestion in
                                        Button(suggestion) {
                                            extractName = suggestion
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                        Text("第 \(plan.startLine)–\(plan.endLine) 行"
                            + "（选区已扩展到整行）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("分析") {
                        if plan.parameters.isEmpty {
                            Text("无参数：选区不依赖外层局部变量。")
                                .font(.callout)
                        } else {
                            ForEach(plan.parameters, id: \.name) { param in
                                Text("参数 \(param.name): "
                                    + (param.typeName ?? "<#Type#> 待补"))
                                    .font(.callout.monospaced())
                            }
                        }
                        if let returnName = plan.returnName {
                            Text("返回值 \(returnName): "
                                + (plan.returnTypeName ?? "<#Type#> 待补"))
                                .font(.callout.monospaced())
                        }
                        if plan.isAsync || plan.isThrowing {
                            Text("新方法标记："
                                + [plan.isAsync ? "async" : nil,
                                   plan.isThrowing ? "throws" : nil]
                                    .compactMap { $0 }
                                    .joined(separator: " "))
                                .font(.callout)
                        }
                    }
                    if !plan.issues.isEmpty {
                        Section("提示") {
                            ForEach(plan.issues) { issueRow($0) }
                        }
                    }
                    if !plan.methodText.isEmpty {
                        Section("预览") {
                            Text(plan.callText
                                .trimmingCharacters(in: .whitespaces))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Text(plan.methodText)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("提取方法")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showExtract = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提取") { applyExtract() }
                        .disabled(extractPlan?.canApply != true)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func beginExtractHints() {
        guard isSwiftFile else {
            refactorMessage = "提取提示只支持 Swift 文件。"
            return
        }
        extractHintList = Refactoring.extractHints(
            filePath: file.relativePath, content: file.content
        )
        showExtractHints = true
    }

    private var extractHintsSheet: some View {
        NavigationStack {
            Group {
                if extractHintList.isEmpty {
                    MXEmptyState(
                        systemImage: "checkmark.circle",
                        title: "没有超过 40 行的函数",
                        message: "选中一段语句后，可从重构菜单直接提取方法。",
                        tint: .green
                    )
                } else {
                    List(extractHintList) { hint in
                        Button {
                            openHint(hint)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "function")
                                    .foregroundStyle(MXTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hint.message)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                    Text(hint.hasSuggestion
                                        ? "点按选中建议块并预览提取"
                                        : "点按跳到该函数")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("提取方法提示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showExtractHints = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func openHint(_ hint: ExtractMethodHint) {
        showExtractHints = false
        if hint.hasSuggestion {
            let start = EditorSearch.offsetForLine(
                hint.suggestedStartLine, in: file.content
            )
            let endLineStart = EditorSearch.offsetForLine(
                hint.suggestedEndLine, in: file.content
            )
            let ns = file.content as NSString
            var end = endLineStart
            while end < ns.length, ns.character(at: end) != 0x0A {
                end += 1
            }
            let range = NSRange(
                location: start, length: max(1, end - start)
            )
            revealLine(hint.suggestedStartLine)
            currentLine = hint.suggestedStartLine
            selectionToken += 1
            selectionRequest = SelectionRequest(
                range: range, token: selectionToken, focusEditor: false
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                beginExtract(selection: range)
            }
        } else {
            revealLine(hint.functionLine)
            currentLine = hint.functionLine
            selectionToken += 1
            selectionRequest = SelectionRequest(
                range: NSRange(
                    location: EditorSearch.offsetForLine(
                        hint.functionLine, in: file.content
                    ),
                    length: 0
                ),
                token: selectionToken, focusEditor: true
            )
        }
    }

    // MARK: - 代码折叠动作

    /// 点行号槽箭头：折叠/展开以该行为头的全部块。
    /// 折叠时光标若落在被藏行，把光标挪到头行行首，不留看不见的光标。
    private func toggleFold(atHeadLine headLine: Int) {
        if collapsedFoldLines.contains(headLine) {
            collapsedFoldLines.remove(headLine)
            return
        }
        let regions = freshFoldRegions
        guard regions.contains(where: { $0.startLine == headLine }) else {
            return
        }
        collapsedFoldLines.insert(headLine)
        if let currentLine,
           regions.contains(where: {
               $0.startLine == headLine && $0.hides(line: currentLine)
           }) {
            self.currentLine = headLine
            cursorOffset = EditorSearch.offsetForLine(
                headLine, in: file.content
            )
            selectionToken += 1
            selectionRequest = SelectionRequest(
                range: NSRange(location: cursorOffset, length: 0),
                token: selectionToken, focusEditor: false
            )
        }
    }

    private func foldCurrentBlock() {
        guard let line = currentLine,
              let target = EditorAssist.foldTarget(
                  atLine: line, regions: freshFoldRegions,
                  collapsed: effectiveCollapsedFoldLines, folding: true
              ) else { return }
        toggleFold(atHeadLine: target.startLine)
    }

    private func unfoldCurrentBlock() {
        guard let line = currentLine,
              let target = EditorAssist.foldTarget(
                  atLine: line, regions: freshFoldRegions,
                  collapsed: effectiveCollapsedFoldLines, folding: false
              ) else { return }
        collapsedFoldLines.remove(target.startLine)
    }

    private func foldAllBlocks() {
        let regions = freshFoldRegions
        collapsedFoldLines = Set(regions.map(\.startLine))
        if let currentLine, !projection.isSourceLineVisible(currentLine) {
            // 全折后光标行被藏：挪到藏它的头行。
            let heads = EditorAssist.collapsedHeadsHiding(
                line: currentLine, regions: regions,
                collapsed: collapsedFoldLines
            )
            if let head = heads.min() {
                self.currentLine = head
                cursorOffset = EditorSearch.offsetForLine(
                    head, in: file.content
                )
                selectionToken += 1
                selectionRequest = SelectionRequest(
                    range: NSRange(location: cursorOffset, length: 0),
                    token: selectionToken, focusEditor: false
                )
            }
        }
    }

    private func unfoldAllBlocks() {
        collapsedFoldLines = []
    }

    /// 跳转/查找目标落在折叠区时先展开藏它的块，保证目标可见。
    private func revealLine(_ line: Int) {
        let heads = EditorAssist.collapsedHeadsHiding(
            line: line, regions: freshFoldRegions,
            collapsed: effectiveCollapsedFoldLines
        )
        if !heads.isEmpty {
            collapsedFoldLines.subtract(heads)
        }
    }

    // MARK: - 查找/替换栏

    /// 编辑器右上角工具条：只留最常用的查找/跳转行，
    /// 其余工具收进「…」菜单。以前九组图标平铺，
    /// 窄屏会被裁到屏幕外，点不到也看不见。
    private var editorToolButtons: some View {
        HStack(spacing: 2) {
            Button {
                showFindBar = true
                findFieldFocused = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("查找")
            Button {
                goToLineText = currentLine.map(String.init) ?? ""
                showGoToLine = true
            } label: {
                Image(systemName: "list.number")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("跳转到行")
            Menu {
                Button {
                    performGoToDefinition()
                } label: {
                    Label("跳转到定义", systemImage: "arrow.right.circle")
                }
                if isSwiftSourceFile {
                    Button {
                        performQuickHelp()
                    } label: {
                        Label("快速帮助", systemImage: "questionmark.circle")
                    }
                    Button {
                        performAddDocComment()
                    } label: {
                        Label("添加文档注释", systemImage: "text.badge.plus")
                    }
                }
                if isSwiftFile {
                    Divider()
                    Button {
                        beginRename()
                    } label: {
                        Label("重命名符号…", systemImage: "pencil")
                    }
                    Button {
                        beginExtract()
                    } label: {
                        Label(
                            selectionRange.length > 0
                                ? "提取方法（选中代码）…"
                                : "提取方法（当前行）…",
                            systemImage: "function"
                        )
                    }
                    Button {
                        beginExtractHints()
                    } label: {
                        Label("提取方法提示（长函数）…",
                              systemImage: "lightbulb")
                    }
                    Divider()
                    Button {
                        performLint()
                    } label: {
                        Label("Lint 检查当前文件",
                              systemImage: "checkmark.shield")
                    }
                }
                if canToggleLineComment {
                    Divider()
                    Button {
                        performToggleLineComment()
                    } label: {
                        Label("切换行注释", systemImage: "text.bubble")
                    }
                }
                if canFormatCurrentFile {
                    Divider()
                    Button {
                        performFormat(selectionOnly: false)
                    } label: {
                        Label("格式化文档", systemImage: "text.alignleft")
                    }
                    Button {
                        performFormat(selectionOnly: true)
                    } label: {
                        Label(
                            selectionRange.length > 0
                                ? "格式化选区"
                                : "格式化当前行",
                            systemImage: "text.indent"
                        )
                    }
                }
                Divider()
                Button {
                    snippetDraftBody = nil
                    showSnippetLibrary = true
                } label: {
                    Label("代码片段库…", systemImage: "curlybraces")
                }
                Button {
                    createSnippetFromSelection()
                } label: {
                    Label(
                        selectionRange.length > 0
                            ? "将选区存为片段…"
                            : "将当前行存为片段…",
                        systemImage: "plus.square.on.square"
                    )
                }
                Button {
                    jumpToNextSnippetPlaceholder()
                } label: {
                    Label("下一个占位符", systemImage: "text.cursor")
                }
                if codeAssistEnabled {
                    Divider()
                    Button {
                        foldCurrentBlock()
                    } label: {
                        Label("折叠当前代码块",
                              systemImage: "chevron.up.chevron.down")
                    }
                    Button {
                        unfoldCurrentBlock()
                    } label: {
                        Label("展开当前代码块",
                              systemImage: "arrow.up.and.down")
                    }
                    Button {
                        foldAllBlocks()
                    } label: {
                        Label("全部折叠",
                              systemImage: "rectangle.compress.vertical")
                    }
                    .disabled(foldRegions.isEmpty)
                    Button {
                        unfoldAllBlocks()
                    } label: {
                        Label("全部展开",
                              systemImage: "rectangle.expand.vertical")
                    }
                    .disabled(effectiveCollapsedFoldLines.isEmpty)
                }
                if previewable || previewMode != .editor {
                    Divider()
                    previewModeButton(.editor, title: "仅编辑",
                                      systemImage: "pencil")
                    previewModeButton(.split, title: "编辑 + 预览分屏",
                                      systemImage: "rectangle.split.2x1")
                    previewModeButton(.preview, title: "仅预览",
                                      systemImage: "eye")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("更多编辑工具")
        }
        .font(.subheadline)
        .mxGlassCapsule()
        .padding(8)
    }

    private var findBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .accessibilityHidden(true)
                TextField("查找", text: $findQuery)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($findFieldFocused)
                    .onSubmit { jumpToMatch(forward: true) }
                Text(matchCountText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44)
                Button { jumpToMatch(forward: false) } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(matches.isEmpty)
                .accessibilityLabel("上一个匹配")
                Button { jumpToMatch(forward: true) } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(matches.isEmpty)
                .accessibilityLabel("下一个匹配")
                Menu {
                    Toggle("区分大小写", isOn: $caseSensitive)
                    Toggle("全词匹配", isOn: $wholeWord)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(
                            caseSensitive || wholeWord ? MXTheme.accent : .secondary
                        )
                }
                .accessibilityLabel("查找选项")
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showReplaceRow.toggle()
                    }
                } label: {
                    Image(systemName: "arrow.2.squarepath")
                        .foregroundStyle(showReplaceRow ? MXTheme.accent : .secondary)
                }
                .accessibilityLabel("显示替换")
                .mxAccessibilityToggleValue(showReplaceRow)
                Button { closeFindBar() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("关闭查找")
            }
            if showReplaceRow {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.2.squarepath")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    TextField("替换为", text: $replaceText)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("替换") { replaceCurrentMatch() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(activeMatchRange == nil)
                    Button("全部替换") { replaceAllMatches() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(matches.isEmpty)
                    if let replaceMessage {
                        Text(replaceMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(MXTheme.sidebarBackground.opacity(0.7))
    }

    private var matchCountText: String {
        if findQuery.isEmpty { return "" }
        if matchLoading { return "查找中…" }
        if matches.isEmpty { return "无结果" }
        if let currentMatchIndex, matches.indices.contains(currentMatchIndex) {
            return "\(currentMatchIndex + 1)/\(matches.count)"
        }
        return "\(matches.count) 处"
    }

    private func resetMatchCursor() {
        replaceMessage = nil
        currentMatchIndex = nil
        matchLoading = false
    }

    /// 关闭查找栏并把焦点交回编辑器，光标留在当前匹配（没选过就留在原处）。
    private func closeFindBar() {
        let target = activeMatchRange.map {
            NSRange(location: $0.location, length: $0.length)
        } ?? NSRange(location: cursorOffset, length: 0)
        showFindBar = false
        currentMatchIndex = nil
        replaceMessage = nil
        matchLoading = false
        matchResults = []
        findFieldFocused = false
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: target, token: selectionToken, focusEditor: true
        )
    }

    /// 查找结果：小文件同步算（命中 EditorAssistCache 缓存），
    /// 大文件先防抖再放后台线程，不阻塞主线程。
    private func refreshMatches(for request: MatchRequest) async {
        guard request.active, !request.query.isEmpty else {
            matchResults = []
            matchLoading = false
            currentMatchIndex = nil
            return
        }
        let content = file.content
        let found: [NSRange]
        matchLoading = false
        if (content as NSString).length <= Self.syncFindLengthLimit {
            found = assistCache.matches(
                content: content, query: request.query,
                caseSensitive: request.caseSensitive,
                wholeWord: request.wholeWord
            )
        } else {
            matchLoading = true
            // 打字过程中不每次按键扫全文，停手后再算。
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let query = request.query
            let caseSensitive = request.caseSensitive
            let wholeWord = request.wholeWord
            found = await Task.detached(priority: .userInitiated) {
                EditorSearch.matches(
                    of: query, in: content,
                    caseSensitive: caseSensitive, wholeWord: wholeWord
                )
            }.value
            guard !Task.isCancelled else { return }
        }
        matchLoading = false
        matchResults = found
        if found.isEmpty {
            currentMatchIndex = nil
        } else if let index = currentMatchIndex, found.indices.contains(index) {
            // 保留用户当前停留的第几个匹配。
        } else {
            currentMatchIndex = 0
        }
    }

    private func jumpToMatch(forward: Bool) {
        let found = matches
        guard !found.isEmpty else { return }
        let baseOffset: Int
        if let active = activeMatchRange {
            baseOffset = forward ? active.location + 1 : active.location
        } else {
            baseOffset = EditorSearch.offsetForLine(
                currentLine ?? 1, in: file.content
            )
        }
        guard let index = EditorSearch.nextMatchIndex(
            in: found, afterOffset: baseOffset, forward: forward
        ) else { return }
        selectMatch(at: index, in: found)
    }

    private func selectMatch(at index: Int, in found: [NSRange]) {
        guard found.indices.contains(index) else { return }
        currentMatchIndex = index
        let range = found[index]
        let matchLine = EditorSearch.lineNumber(
            forOffset: range.location, in: file.content
        )
        revealLine(matchLine)
        currentLine = matchLine
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: range, token: selectionToken, focusEditor: false
        )
    }

    private func replaceCurrentMatch() {
        guard let range = activeMatchRange,
              let result = EditorSearch.replaceMatch(
                  in: file.content, range: range, query: findQuery,
                  replacement: replaceText, caseSensitive: caseSensitive
              ) else { return }
        collapsedFoldLines = EditorAssist.adjustCollapsed(
            collapsedFoldLines, replacing: range,
            with: replaceText, in: file.content
        )
        file.content = result.text
        onContentChanged()
        replaceMessage = "已替换 1 处"
        let remaining = matches
        if remaining.isEmpty {
            currentMatchIndex = nil
        } else {
            let next = EditorSearch.nextMatchIndex(
                in: remaining, afterOffset: result.cursorOffset, forward: true
            ) ?? 0
            selectMatch(at: next, in: remaining)
        }
    }

    private func replaceAllMatches() {
        let result = EditorSearch.replaceAll(
            in: file.content, query: findQuery, replacement: replaceText,
            caseSensitive: caseSensitive, wholeWord: wholeWord
        )
        guard result.count > 0 else {
            replaceMessage = "没有可替换的匹配"
            return
        }
        if EditorSearch.lineCount(in: result.text)
            != EditorSearch.lineCount(in: file.content) {
            collapsedFoldLines = []
        }
        file.content = result.text
        onContentChanged()
        currentMatchIndex = nil
        replaceMessage = "已替换 \(result.count) 处"
    }

    private func performGoToLine() {
        guard let line = Int(goToLineText.trimmingCharacters(in: .whitespaces))
        else { return }
        let clamped = min(max(1, line), lineCount)
        revealLine(clamped)
        let offset = EditorSearch.offsetForLine(clamped, in: file.content)
        currentLine = clamped
        selectionToken += 1
        selectionRequest = SelectionRequest(
            range: NSRange(location: offset, length: 0),
            token: selectionToken,
            focusEditor: true
        )
    }

    private var anyEditorSheetPresented: Bool {
        showDefinitionPicker || showQuickHelp || showRenamePicker
            || showRename || showExtract || showExtractHints
            || showGoToLine || showSnippetLibrary || showLint
    }

    /// 命令面板请求消费：token 去重，同一请求只执行一次。
    private func applyCommandRequestIfNeeded() {
        guard let commandRequest,
              commandRequest.token != lastConsumedCommandToken
        else { return }
        lastConsumedCommandToken = commandRequest.token
        executeEditorCommand(commandRequest.commandID)
    }

    /// 编辑器命令的唯一执行入口：键盘快捷键与命令面板共用，
    /// 两条路径行为一致。非编辑器命令不该路由到这里，
    /// 收到也如实忽略（宿主分发按 isEditorCommand 区分）。
    private func executeEditorCommand(_ id: MXCommandID) {
        switch id {
        case .findInFile:
            showFindBar = true
            findFieldFocused = true
        case .findNext:
            jumpToMatch(forward: true)
        case .findPrevious:
            jumpToMatch(forward: false)
        case .goToLine:
            goToLineText = currentLine.map(String.init) ?? ""
            showGoToLine = true
        case .goToDefinition:
            performGoToDefinition()
        case .quickHelp:
            performQuickHelp()
        case .addDocComment:
            performAddDocComment()
        case .toggleLineComment:
            performToggleLineComment()
        case .formatDocument:
            performFormat(selectionOnly: false)
        case .formatSelection:
            performFormat(selectionOnly: true)
        case .lintCurrentFile:
            performLint()
        case .renameSymbol:
            beginRename()
        case .extractMethod:
            beginExtract()
        case .extractHints:
            beginExtractHints()
        case .showCompletion:
            completionDismissed = false
            forceCompletion = true
        case .dismissCompletion:
            completionDismissed = true
            forceCompletion = false
        case .openSnippetLibrary:
            snippetDraftBody = nil
            showSnippetLibrary = true
        case .createSnippetFromSelection:
            createSnippetFromSelection()
        case .nextSnippetPlaceholder:
            jumpToNextSnippetPlaceholder()
        case .toggleBreakpoint:
            // 光标行未知（还没点过编辑区）时落在首行并同步
            // 当前行高亮，不在看不见的行上悄悄打断点。
            let line = currentLine ?? 1
            currentLine = line
            onToggleBreakpoint(line)
        case .foldCurrentBlock:
            foldCurrentBlock()
        case .unfoldCurrentBlock:
            unfoldCurrentBlock()
        case .foldAllBlocks:
            foldAllBlocks()
        case .unfoldAllBlocks:
            unfoldAllBlocks()
        case .previewEditorOnly:
            withAnimation(.easeInOut(duration: 0.15)) {
                previewMode = .editor
            }
        case .previewSplit:
            withAnimation(.easeInOut(duration: 0.15)) {
                previewMode = .split
            }
        case .previewOnly:
            withAnimation(.easeInOut(duration: 0.15)) {
                previewMode = .preview
            }
        default:
            break
        }
    }

    /// iPad 外接键盘快捷键（触摸入口是右上角按钮与命令面板，
    /// 不依赖键盘）。绑定从 MXCommandRegistry 读，与快捷键
    /// 总览同源；只挂活动窗格（见 body 的 isActivePane）。
    private var keyboardShortcuts: some View {
        Group {
            ForEach(editorShortcutCommandIDs, id: \.self) { id in
                Button("") { executeEditorCommand(id) }
                    .mxKeyboardShortcut(id)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// 本编辑器绑定的快捷键命令（登记表里有快捷键的编辑器命令）。
    /// 预览模式切换没有快捷键，只走命令面板/眼睛菜单。
    private var editorShortcutCommandIDs: [MXCommandID] {
        MXCommandRegistry.all
            .filter { $0.id.isEditorCommand && $0.shortcut != nil }
            .map(\.id)
    }

    // MARK: - 行号 + 断点槽 + 折叠箭头

    private var gutter: some View {
        let totalLines = projection.lineCount
        let gutterWidth = EditorMetrics.gutterWidth(
            fontSize: effectiveEditorFontSize, lineCount: totalLines
        )
        let lineNumberWidth = EditorMetrics.lineNumberWidth(
            fontSize: effectiveEditorFontSize, lineCount: totalLines
        )
        return GeometryReader { proxy in
            // 只建可见窗口内的行号行（上下各留缓冲，滚动时不露白）：
            // 千行文件此前每帧滚动都要重建全部行视图。窗口首行用
            // 顶部留白补齐它在全文中的位置，再整体按滚动偏移平移，
            // 与逐行全量渲染的对齐结果完全一致。
            let lineHeight = EditorMetrics.lineHeight(
                fontSize: effectiveEditorFontSize
            )
            // 窗口按显示行数算（折叠藏掉的行不占高），
            // 再把显示行映射回源码行号渲染，行号因此跳号。
            let currentProjection = projection
            let visibleRows = EditorMetrics.visibleGutterLines(
                lineCount: currentProjection.displayLineCount,
                scrollOffsetY: scrollOffsetY,
                viewportHeight: proxy.size.height,
                lineHeight: lineHeight
            )
            // 折叠头行查表只建一次，逐行渲染不重复扫区域列表。
            let headRegions = Dictionary(
                foldRegions.map { ($0.startLine, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let foldedHeads = effectiveCollapsedFoldLines
            VStack(spacing: 0) {
                ForEach(visibleRows, id: \.self) { row in
                    let line = currentProjection
                        .sourceLine(forDisplayLine: row)
                    gutterRow(
                        line: line,
                        foldRegion: headRegions[line],
                        isFolded: foldedHeads.contains(line),
                        gutterWidth: gutterWidth,
                        lineNumberWidth: lineNumberWidth
                    )
                }
            }
            .padding(
                .top,
                EditorMetrics.topInset
                    + CGFloat(visibleRows.lowerBound - 1) * lineHeight
            )
            .offset(y: -scrollOffsetY)
            .frame(width: gutterWidth, height: proxy.size.height, alignment: .top)
            .clipped()
        }
        .frame(width: gutterWidth)
        .background(editorTheme.gutterColor.swiftUIColor)
    }

    private func gutterRow(
        line: Int,
        foldRegion: EditorAssist.FoldRegion?,
        isFolded: Bool,
        gutterWidth: CGFloat,
        lineNumberWidth: CGFloat
    ) -> some View {
        let hasBreakpoint = breakpointLines.contains(line)
        let isCurrent = currentLine == line
        let isPaused = pausedLine == line
        return HStack(spacing: 2) {
            // 折叠箭头：可折行显示 chevron，点击折叠/展开该块；
            // 已折叠时箭头朝右且行号变强调色，提示下方藏了行。
            // 非代码文件/不可折行留空列，槽宽不随文件跳动。
            if let foldRegion {
                Button {
                    toggleFold(atHeadLine: line)
                } label: {
                    Image(systemName: isFolded
                        ? "chevron.right" : "chevron.down")
                        .font(.system(size: max(9, effectiveEditorFontSize * 9 / 13), weight: .semibold))
                        .foregroundStyle(isFolded
                            ? MXTheme.accent : Color.secondary)
                        .frame(
                            width: 16,
                            height: EditorMetrics.lineHeight(
                                fontSize: effectiveEditorFontSize
                            )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFolded
                    ? "展开第 \(line) 行代码块（藏了 \(foldRegion.hiddenLineCount) 行）"
                    : "折叠第 \(line) 行代码块（藏 \(foldRegion.hiddenLineCount) 行）")
            } else {
                Color.clear.frame(width: 16)
            }

            // 断点槽：点击打/取消断点
            Button {
                onToggleBreakpoint(line)
            } label: {
                ZStack {
                    if hasBreakpoint {
                        // Xcode 式蓝色断点标记
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(MXTheme.breakpoint)
                            .frame(width: 24, height: 14)
                    }
                    Color.clear.frame(width: 26, height: EditorMetrics.lineHeight(fontSize: effectiveEditorFontSize))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasBreakpoint ? "移除第 \(line) 行断点" : "在第 \(line) 行添加断点")

            Text("\(line)")
                .font(.system(size: max(11, effectiveEditorFontSize * 11 / 13), design: .monospaced))
                .fontWeight(isCurrent || isPaused || isFolded
                    ? .bold : .regular)
                .foregroundStyle(isFolded
                    ? MXTheme.accent
                    : (isCurrent || isPaused
                        ? editorTheme.plain.swiftUIColor
                        : editorTheme.gutterTextColor.swiftUIColor))
                .frame(width: lineNumberWidth, alignment: .trailing)
        }
        .padding(.trailing, 6)
        .frame(
            width: gutterWidth,
            height: EditorMetrics.lineHeight(fontSize: effectiveEditorFontSize)
        )
        .background(
            isPaused
                ? editorTheme.currentLine.swiftUIColor
                : (isCurrent
                    ? editorTheme.currentLine.swiftUIColor.opacity(0.65)
                    : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

enum EditorMetrics {
    static let topInset: CGFloat = 8
    static let leftInset: CGFloat = 8
    /// 超过这个 UTF-16 长度的文件在连续输入时延后高亮（约 0.15 秒），
    /// 避免每次按键都在主线程全量重扫 + 重设属性造成卡顿。
    static let deferredHighlightThreshold = 120_000

    /// 行高随设置字号等比缩放（13pt → 19，与 AppSettings.editorLineHeight 一致）。
    static func lineHeight(fontSize: Double) -> CGFloat {
        CGFloat((fontSize * 19.0 / 13.0).rounded())
    }

    /// 行号列宽随字号缩放（13pt 时 30，与旧固定值一致），
    /// 动态字体放大后行号不再被截断。
    static func lineNumberWidth(fontSize: Double, lineCount: Int = 1) -> CGFloat {
        // 行号超过当前位数时自动加宽，四位数起不再被裁掉。
        let digits = max(2, String(max(1, lineCount)).count)
        let digitWidth = CGFloat(fontSize) * 7.8 / 13
        return max(30, CGFloat(digits) * digitWidth + 10)
    }

    static func gutterWidth(fontSize: Double, lineCount: Int = 1) -> CGFloat {
        // 折叠箭头 16 + 间距 2 + 断点槽 26 + 间距 2 + 行号列 + 尾边距 6。
        52 + lineNumberWidth(fontSize: fontSize, lineCount: lineCount)
    }

    /// 行号槽当前需要物化的行区间（1 起，闭区间）：与视口相交
    /// 的行，上下各扩 `buffer` 行。scrollOffsetY 为 UITextView
    /// 的 contentOffset.y（下拉回弹时可为负，滚过文末时可超过
    /// 内容高度），结果始终钳在 [1, lineCount] 内且非空。
    /// 第 i 行在内容坐标中的纵向区间是
    /// [topInset + (i-1)*lineHeight, topInset + i*lineHeight)。
    static func visibleGutterLines(
        lineCount: Int,
        scrollOffsetY: CGFloat,
        viewportHeight: CGFloat,
        lineHeight: CGFloat,
        buffer: Int = 10
    ) -> ClosedRange<Int> {
        let total = max(1, lineCount)
        guard lineHeight > 0 else { return 1...total }
        let firstVisible = Int(floor(
            (scrollOffsetY - topInset) / lineHeight
        )) + 1
        let lastVisible = Int(ceil(
            (scrollOffsetY - topInset + viewportHeight) / lineHeight
        ))
        let lower = min(max(1, firstVisible - buffer), total)
        let upper = max(min(total, lastVisible + buffer), lower)
        return lower...upper
    }
}

// MARK: - 折叠/括号缓存（按内容命中，避免滚动重绘逐帧遮罩全文）

private final class EditorAssistCache {
    private var regionsContent: String?
    private var cachedRegions: [EditorAssist.FoldRegion] = []
    private var projectionContent: String?
    private var projectionCollapsed: Set<Int> = []
    private var cachedProjection: EditorAssist.FoldProjection?
    private var bracketContent: String?
    private var bracketCursor = -1
    private var cachedBracket: EditorAssist.BracketMatch?
    private var matchContent: String?
    private var matchQuery = ""
    private var matchCaseSensitive = false
    private var matchWholeWord = false
    private var cachedMatches: [NSRange] = []

    func regions(content: String) -> [EditorAssist.FoldRegion] {
        if regionsContent == content { return cachedRegions }
        let regions = EditorAssist.foldRegions(in: content)
        regionsContent = content
        cachedRegions = regions
        return regions
    }

    func projection(
        content: String, collapsed: Set<Int>,
        regions: [EditorAssist.FoldRegion]
    ) -> EditorAssist.FoldProjection {
        if projectionContent == content,
           projectionCollapsed == collapsed,
           let cachedProjection {
            return cachedProjection
        }
        let projection = EditorAssist.projection(
            text: content, collapsed: collapsed, regions: regions
        )
        projectionContent = content
        projectionCollapsed = collapsed
        cachedProjection = projection
        return projection
    }

    func bracketMatch(
        content: String, cursorOffset: Int
    ) -> EditorAssist.BracketMatch? {
        if bracketContent == content, bracketCursor == cursorOffset {
            return cachedBracket
        }
        let match = EditorAssist.bracketMatch(
            in: content, cursorOffset: cursorOffset
        )
        bracketContent = content
        bracketCursor = cursorOffset
        cachedBracket = match
        return match
    }

    /// 查找结果缓存：光标移动/选区变化会重算编辑器 body，
    /// 查询与文本都没变时直接复用，不再每次重新扫描全文。
    func matches(
        content: String, query: String,
        caseSensitive: Bool, wholeWord: Bool
    ) -> [NSRange] {
        if matchContent == content,
           matchQuery == query,
           matchCaseSensitive == caseSensitive,
           matchWholeWord == wholeWord {
            return cachedMatches
        }
        let result = EditorSearch.matches(
            of: query, in: content,
            caseSensitive: caseSensitive, wholeWord: wholeWord
        )
        matchContent = content
        matchQuery = query
        matchCaseSensitive = caseSensitive
        matchWholeWord = wholeWord
        cachedMatches = result
        return result
    }
}

// MARK: - UITextView 桥接
//
// text 是完整源码，UITextView 里显示的是 projection.displayText
// （折叠时为可见行子序列，无折叠时与源码相同）。currentLine /
// cursorOffset / selectionRequest 都是源码坐标，match/bracket 区间
// 是显示坐标（EditorView 已换算）。编辑分三条路：
// 1. 回车/Tab/闭括号/case 冒号/缩进退格：shouldChange 拦截，
//    按 EditorAssist 的自动缩进编辑在源码坐标上程序化应用；
// 2. 其余编辑（含粘贴、自动更正）：放行系统编辑，didChange 时
//    把显示坐标的编辑映射回源码（无折叠时即原文直通）；
// 3. 输入法组字（markedTextRange 非空）：不拦截，避免打断组字，
//    didChange 用显示文本 diff 兜底映射。
// 单字符编辑恰好跨折叠边界（在收尾行行首退格之类）不删被藏代码，
// 改为展开该折叠，让用户看见后再删；明确选中多行跨折叠删除则
// 连被藏代码一起删，与 Xcode 一致。

private struct CodeTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var currentLine: Int?
    @Binding var cursorOffset: Int
    /// 当前选区（源码坐标；提取方法按它定选区）。
    @Binding var selectionRange: NSRange
    @Binding var scrollOffsetY: CGFloat
    @Binding var collapsedFoldLines: Set<Int>
    var fontSize: Double = AppSettings.defaultEditorFontSize
    /// 当前编辑器主题（背景/语法色/当前行都走它）。
    var theme: MXEditorTheme = .defaultDark
    var fileExtension: String = "swift"
    var projection: EditorAssist.FoldProjection
    var codeAssistEnabled: Bool = true
    /// 当前行高亮用的显示行号（源码行被折叠藏住时为 nil）。
    var displayCurrentLine: Int?
    var matchRanges: [NSRange] = []
    var activeMatchRange: NSRange? = nil
    var bracketRanges: [NSRange] = []
    var unmatchedBracketRange: NSRange? = nil
    var selectionRequest: EditorView.SelectionRequest? = nil
    var onTextEdited: () -> Void = { }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.accessibilityLabel = "代码编辑器"
        // 字号由 SwiftUI 侧按动态字体缩放后传入（effectiveEditorFontSize），
        // 不再让 UIKit 二次缩放 attributedText，避免与行号槽错位。
        textView.adjustsFontForContentSizeCategory = false
        textView.backgroundColor = theme.background.uiColor
        textView.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.textColor = theme.plain.uiColor
        textView.tintColor = UIColor(MXTheme.accent)
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.spellCheckingType = .no
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.textContainerInset = UIEdgeInsets(
            top: EditorMetrics.topInset, left: EditorMetrics.leftInset,
            bottom: EditorMetrics.topInset, right: EditorMetrics.leftInset
        )
        // 不折行：容器无限宽，横向滚动，每条逻辑行 = 一条视觉行，槽位才能对齐
        textView.textContainer.widthTracksTextView = false
        textView.textContainer.size = CGSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.attributedText = highlightedText()
        textView.typingAttributes = typingAttributes
        return textView
    }

    private var typingAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        let lineHeight = EditorMetrics.lineHeight(fontSize: fontSize)
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        return [
            .font: UIFont.monospacedSystemFont(
                ofSize: fontSize, weight: .regular
            ),
            .foregroundColor: theme.plain.uiColor,
            .paragraphStyle: paragraph,
        ]
    }

    private func highlightedText() -> NSAttributedString {
        SwiftHighlighter.highlight(
            projection.displayText, currentLine: displayCurrentLine,
            fontSize: fontSize, theme: theme,
            matchRanges: matchRanges, activeMatchRange: activeMatchRange,
            bracketRanges: bracketRanges,
            unmatchedBracketRange: unmatchedBracketRange,
            fileExtension: fileExtension
        )
    }

    /// 就地更新属性，不替换文本。
    /// 替换 attributedText 会重置 UIKit 的选区与滚动状态，
    /// 每敲一个字都重设一次就是卡顿和闪烁的根源。
    private func applyHighlight(
        _ highlighted: NSAttributedString, to textView: UITextView
    ) {
        let storage = textView.textStorage
        guard storage.length == highlighted.length else {
            let selection = textView.selectedRange
            textView.attributedText = highlighted
            textView.selectedRange = clamped(selection, in: textView)
            return
        }
        // Only touch colors and fonts. Keeping the existing paragraph
        // style avoids invalidating layout for the whole document on each
        // keystroke; new characters already inherit it via
        // typingAttributes, so line height stays aligned with the gutter.
        storage.beginEditing()
        highlighted.enumerateAttributes(
            in: NSRange(location: 0, length: highlighted.length)
        ) { attributes, range, _ in
            var changes: [NSAttributedString.Key: Any] = [:]
            if let color = attributes[.foregroundColor] {
                changes[.foregroundColor] = color
            }
            if let font = attributes[.font] {
                changes[.font] = font
            }
            if let background = attributes[.backgroundColor] {
                changes[.backgroundColor] = background
            } else {
                storage.removeAttribute(.backgroundColor, range: range)
            }
            storage.addAttributes(changes, range: range)
        }
        storage.endEditing()
    }

    /// Fast path for cursor / search / bracket changes: repaint only the
    /// affected background and bold-font ranges instead of re-running the
    /// lexer and rewriting every attribute in the whole document.
    private func applyOverlayChange(
        in textView: UITextView, coordinator: Coordinator
    ) {
        let storage = textView.textStorage
        let text = textView.text ?? ""
        var touched: [NSRange] = []
        func addLine(_ line: Int?) {
            if let line, let range = lineRange(for: line, in: text),
               range.length > 0 {
                touched.append(range)
            }
        }
        addLine(coordinator.lastDisplayCurrentLine)
        addLine(displayCurrentLine)
        touched.append(contentsOf: coordinator.lastMatchRanges)
        touched.append(contentsOf: matchRanges)
        if let range = coordinator.lastActiveMatchRange { touched.append(range) }
        if let range = activeMatchRange { touched.append(range) }
        touched.append(contentsOf: coordinator.lastBracketRanges)
        touched.append(contentsOf: bracketRanges)
        if let range = coordinator.lastUnmatchedBracketRange {
            touched.append(range)
        }
        if let range = unmatchedBracketRange { touched.append(range) }
        guard !touched.isEmpty else { return }

        let regularFont = UIFont.monospacedSystemFont(
            ofSize: fontSize, weight: .regular
        )
        let boldFont = UIFont.monospacedSystemFont(
            ofSize: fontSize, weight: .bold
        )
        storage.beginEditing()
        for raw in touched {
            let safe = clamped(raw, in: textView)
            if safe.length > 0 {
                storage.removeAttribute(.backgroundColor, range: safe)
            }
        }
        // Remove old bracket bold from ranges that are no longer brackets.
        var oldBold = coordinator.lastBracketRanges
        if let range = coordinator.lastUnmatchedBracketRange {
            oldBold.append(range)
        }
        for raw in oldBold {
            let safe = clamped(raw, in: textView)
            if safe.length > 0 {
                storage.addAttribute(.font, value: regularFont, range: safe)
            }
        }
        if let current = displayCurrentLine,
           let range = lineRange(for: current, in: text),
           range.length > 0 {
            storage.addAttribute(
                .backgroundColor, value: theme.currentLine.uiColor, range: range
            )
        }
        for range in matchRanges {
            let safe = clamped(range, in: textView)
            if safe.length > 0 {
                storage.addAttribute(
                    .backgroundColor,
                    value: UIColor.systemYellow.withAlphaComponent(0.35),
                    range: safe
                )
            }
        }
        if let activeMatchRange {
            let safe = clamped(activeMatchRange, in: textView)
            if safe.length > 0 {
                storage.addAttribute(
                    .backgroundColor,
                    value: UIColor.systemOrange.withAlphaComponent(0.55),
                    range: safe
                )
            }
        }
        for range in bracketRanges {
            let safe = clamped(range, in: textView)
            if safe.length > 0 {
                storage.addAttributes([
                    .backgroundColor: UIColor.systemBlue.withAlphaComponent(0.28),
                    .font: boldFont,
                ], range: safe)
            }
        }
        if let unmatchedBracketRange {
            let safe = clamped(unmatchedBracketRange, in: textView)
            if safe.length > 0 {
                storage.addAttributes([
                    .backgroundColor: UIColor.systemRed.withAlphaComponent(0.35),
                    .font: boldFont,
                ], range: safe)
            }
        }
        storage.endEditing()
    }

    private func lineRange(for line: Int, in text: String) -> NSRange? {
        guard line >= 1 else { return nil }
        let ns = text as NSString
        var current = 1
        var start = 0
        while current < line {
            let search = NSRange(location: start, length: ns.length - start)
            let newline = ns.range(of: "\n", range: search)
            guard newline.location != NSNotFound else { return nil }
            start = newline.location + 1
            current += 1
        }
        let rest = NSRange(location: start, length: ns.length - start)
        let newline = ns.range(of: "\n", range: rest)
        let end = newline.location == NSNotFound ? ns.length : newline.location
        return NSRange(location: start, length: end - start)
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let needsTextSync = textView.text != projection.displayText
        let styleChanged =
            coordinator.lastFontSize != fontSize
            || coordinator.lastTheme != theme
        // 查找/括号变化需要重新上色；光标行变化只走增量底色更新。
        let overlayChanged =
            coordinator.lastMatchRanges != matchRanges
            || coordinator.lastActiveMatchRange != activeMatchRange
            || coordinator.lastBracketRanges != bracketRanges
            || coordinator.lastUnmatchedBracketRange != unmatchedBracketRange
        let needsFullHighlight = needsTextSync || styleChanged
        if needsFullHighlight {
            coordinator.cancelPendingHighlight()
            // 显示文本换了（折叠/展开/外部改动）时选区按旧投影映射到
            // 源码再映射到新投影，光标不跳到无关位置；仅高亮变化时
            // 选区原样保留。
            let selection: NSRange
            if needsTextSync {
                let oldSourceRange = coordinator.lastProjection
                    .sourceRange(forDisplayRange: textView.selectedRange)
                let start = projection.nearestDisplayOffset(
                    forSourceOffset: oldSourceRange.location
                )
                let end = projection.nearestDisplayOffset(
                    forSourceOffset: oldSourceRange.location
                        + oldSourceRange.length
                )
                selection = NSRange(
                    location: min(start, end), length: abs(end - start)
                )
            } else {
                selection = textView.selectedRange
            }
            textView.backgroundColor = theme.background.uiColor
            // Never reset textColor on every SwiftUI update: on UITextView
            // that overwrites every foreground color in attributedText and
            // wipes syntax highlighting.
            if needsTextSync || styleChanged {
                textView.textColor = theme.plain.uiColor
            }
            if styleChanged {
                textView.font = UIFont.monospacedSystemFont(
                    ofSize: fontSize, weight: .regular
                )
            }
            if needsTextSync || styleChanged {
                // Replacing attributed text resets paragraph style and font;
                // do it only on real text/font/theme changes.
                textView.attributedText = highlightedText()
            } else {
                applyHighlight(highlightedText(), to: textView)
            }
            textView.typingAttributes = typingAttributes
            textView.selectedRange = clamped(selection, in: textView)
        } else {
            textView.backgroundColor = theme.background.uiColor
            if overlayChanged
                || coordinator.lastDisplayCurrentLine != displayCurrentLine {
                applyOverlayChange(in: textView, coordinator: coordinator)
            }
        }
        coordinator.lastDisplayCurrentLine = displayCurrentLine
        coordinator.lastMatchRanges = matchRanges
        coordinator.lastActiveMatchRange = activeMatchRange
        coordinator.lastBracketRanges = bracketRanges
        coordinator.lastUnmatchedBracketRange = unmatchedBracketRange
        coordinator.lastFontSize = fontSize
        coordinator.lastTheme = theme
        coordinator.lastProjection = projection
        coordinator.lastDisplayText = projection.displayText
        coordinator.pendingProjection = nil
        // 查找跳转/跳转行/跳转定义：请求是源码坐标，换算到显示坐标
        // 后选中并滚到可见（查找时不抢键盘焦点，跳转时聚焦编辑器）。
        // 目标行被折叠藏住时 EditorView 已先展开，这里再兜底钳制。
        if let request = selectionRequest,
           request.token != coordinator.lastSelectionToken {
            coordinator.lastSelectionToken = request.token
            let start = projection.nearestDisplayOffset(
                forSourceOffset: request.range.location
            )
            let end = projection.nearestDisplayOffset(
                forSourceOffset: request.range.location + request.range.length
            )
            let range = clamped(
                NSRange(location: min(start, end), length: abs(end - start)),
                in: textView
            )
            textView.selectedRange = range
            textView.scrollRangeToVisible(range)
            if request.focusEditor {
                textView.becomeFirstResponder()
            }
        }
    }

    private func clamped(_ range: NSRange, in textView: UITextView) -> NSRange {
        let length = (textView.text as NSString).length
        let location = min(max(0, range.location), length)
        let size = min(max(0, range.length), length - location)
        return NSRange(location: location, length: size)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeTextView
        var lastDisplayCurrentLine: Int?
        var lastMatchRanges: [NSRange] = []
        var lastActiveMatchRange: NSRange?
        var lastBracketRanges: [NSRange] = []
        var lastUnmatchedBracketRange: NSRange?
        var lastSelectionToken = 0
        var lastFontSize: Double
        var lastTheme: MXEditorTheme
        /// 与 textView 当前显示文本对应的投影（选区映射用）。
        var lastProjection: EditorAssist.FoldProjection
        var lastDisplayText: String
        /// 程序化编辑后、SwiftUI 下一轮 updateUIView 前的新投影；
        /// 连续快速打字时 shouldChange 靠它算坐标，不等 SwiftUI 刷新。
        var pendingProjection: EditorAssist.FoldProjection?
        /// 放行系统编辑时记录的显示坐标编辑，didChange 映射回源码。
        var pendingDisplayEdit: (range: NSRange, replacement: String)?
        /// 大文件延后高亮任务：连续输入只跑最后一次。
        private var pendingHighlightWorkItem: DispatchWorkItem?
        /// 合并滚动回调：一帧只同步一次滚动偏移到 SwiftUI 行号槽。
        private var scrollUpdateScheduled = false

        init(_ parent: CodeTextView) {
            self.parent = parent
            self.lastDisplayCurrentLine = parent.displayCurrentLine
            self.lastFontSize = parent.fontSize
            self.lastTheme = parent.theme
            self.lastProjection = parent.projection
            self.lastDisplayText = parent.projection.displayText
        }

        private var effectiveProjection: EditorAssist.FoldProjection {
            pendingProjection ?? parent.projection
        }

        // MARK: 编辑拦截（自动缩进 / 折叠边界保护）

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText replacement: String
        ) -> Bool {
            // 输入法组字中不拦截（回车确认组字等交给系统），
            // didChange 用 diff 兜底把显示编辑映射回源码。
            guard textView.markedTextRange == nil else {
                pendingDisplayEdit = nil
                return true
            }
            let projection = effectiveProjection
            let source = parent.text
            let sourceRange = projection.sourceRange(
                forDisplayRange: range
            )
            // 单字符编辑跨折叠边界：源码区间比显示区间长得多，
            // 说明中间藏着被折叠的代码。不静默删掉它，展开折叠。
            if range.length == 1, sourceRange.length > 1 {
                let startLine = EditorSearch.lineNumber(
                    forOffset: sourceRange.location, in: source
                )
                let endLine = EditorSearch.lineNumber(
                    forOffset: sourceRange.location + sourceRange.length,
                    in: source
                )
                let heads = Set(projection.hiddenLineHeads
                    .filter { startLine < $0.key && $0.key < endLine }
                    .values)
                if !heads.isEmpty {
                    parent.collapsedFoldLines.subtract(heads)
                    return false
                }
            }

            // Tab 跳片段占位符：仅当选区正好是一个 <#占位符#>
            // （刚插入片段/刚跳到它）或光标落在占位符里时，
            // Tab 跳到下一个占位符并选中；其余情况 Tab 照常
            // 缩进，不因为文件别处有占位符就抢走缩进。
            if replacement == "\t" {
                let placeholders = MXSnippetInserter
                    .placeholderRanges(in: source)
                let onPlaceholder = placeholders.contains {
                    $0 == sourceRange
                        || (sourceRange.length == 0
                            && sourceRange.location > $0.location
                            && sourceRange.location
                                < $0.location + $0.length)
                }
                if onPlaceholder,
                   let next = MXSnippetInserter.nextPlaceholder(
                       in: source, selection: sourceRange
                   ),
                   next != sourceRange {
                    let line = EditorSearch.lineNumber(
                        forOffset: next.location, in: source
                    )
                    let heads = EditorAssist.collapsedHeadsHiding(
                        line: line,
                        regions: parent.codeAssistEnabled
                            ? EditorAssist.foldRegions(in: source)
                            : [],
                        collapsed: parent.collapsedFoldLines
                    )
                    if !heads.isEmpty {
                        parent.collapsedFoldLines.subtract(heads)
                    }
                    let displayStart = projection
                        .nearestDisplayOffset(
                            forSourceOffset: next.location
                        )
                    let displayEnd = projection
                        .nearestDisplayOffset(
                            forSourceOffset: next.location
                                + next.length
                        )
                    textView.selectedRange = NSRange(
                        location: min(displayStart, displayEnd),
                        length: abs(displayEnd - displayStart)
                    )
                    textView.scrollRangeToVisible(
                        textView.selectedRange
                    )
                    return false
                }
            }

            var edit: EditorAssist.TextEdit?
            if replacement == "\n" {
                edit = EditorAssist.newlineEdit(
                    in: source, selection: sourceRange
                )
            } else if replacement == "\t" {
                edit = EditorAssist.tabEdit(
                    in: source, selection: sourceRange
                )
            } else if replacement.count == 1,
                      let character = replacement.first,
                      parent.codeAssistEnabled {
                if "}])".contains(character) {
                    edit = EditorAssist.closingBracketEdit(
                        in: source, selection: sourceRange,
                        bracket: character
                    )
                } else if character == ":" {
                    edit = EditorAssist.caseColonEdit(
                        in: source, selection: sourceRange
                    )
                }
            } else if replacement.isEmpty, range.length == 1,
                      textView.selectedRange.length == 0,
                      range.location + 1 == textView.selectedRange.location {
                // 退格（区别于外接键盘的向前删除）：缩进里整级删。
                edit = EditorAssist.backspaceEdit(
                    in: source, deletingRange: sourceRange
                )
            }
            if let edit {
                applySourceEdit(edit, in: textView)
                return false
            }
            pendingDisplayEdit = (range, replacement)
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            let newDisplay = textView.text ?? ""
            let projection = effectiveProjection
            if projection.isIdentity, pendingProjection == nil {
                // 无折叠直通：显示即源码。
                pendingDisplayEdit = nil
                parent.text = newDisplay
                parent.onTextEdited()
                updateCursor(textView)
                // 重新高亮并恢复光标（匹配/括号区间随即由
                // updateUIView 按新文本与光标刷新）。
                if newDisplay.utf16.count > EditorMetrics.deferredHighlightThreshold {
                    scheduleDeferredHighlight(for: textView, text: newDisplay)
                } else {
                    cancelPendingHighlight()
                    parent.applyHighlight(
                        SwiftHighlighter.highlight(
                            newDisplay, currentLine: parent.displayCurrentLine,
                            fontSize: parent.fontSize, theme: parent.theme,
                            matchRanges: parent.matchRanges,
                            activeMatchRange: parent.activeMatchRange,
                            bracketRanges: parent.bracketRanges,
                            unmatchedBracketRange: parent.unmatchedBracketRange,
                            fileExtension: parent.fileExtension
                        ),
                        to: textView
                    )
                }
                lastDisplayText = newDisplay
                return
            }
            // 有折叠：把这次显示编辑映射回源码再程序化应用，
            // file.content 始终保持完整源码。
            let displayEdit: (range: NSRange, replacement: String)
            if let pending = pendingDisplayEdit,
               applying(pending, to: lastDisplayText) == newDisplay {
                displayEdit = pending
            } else {
                displayEdit = Self.diff(
                    from: lastDisplayText, to: newDisplay
                )
            }
            pendingDisplayEdit = nil
            let sourceRange = projection.sourceRange(
                forDisplayRange: displayEdit.range
            )
            let sourceCursor = projection.sourceOffset(
                forDisplayOffset: textView.selectedRange.location
            )
            applySourceEdit(
                EditorAssist.TextEdit(
                    range: sourceRange,
                    replacement: displayEdit.replacement,
                    selection: NSRange(
                        location: sourceRange.location
                            + (displayEdit.replacement as NSString).length,
                        length: 0
                    )
                ),
                in: textView,
                sourceCursorOffset: sourceCursor,
                displaySelectionOverride: textView.selectedRange
            )
        }

        func cancelPendingHighlight() {
            pendingHighlightWorkItem?.cancel()
            pendingHighlightWorkItem = nil
        }

        /// 大文件输入时合并高亮：停手约 0.15 秒后只做一次全量着色，
        /// 输入过程中保留 UIKit 继承的输入属性，不卡主线程。
        private func scheduleDeferredHighlight(
            for textView: UITextView, text: String
        ) {
            cancelPendingHighlight()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView, textView.text == text else {
                    return
                }
                self.pendingHighlightWorkItem = nil
                self.parent.applyHighlight(
                    SwiftHighlighter.highlight(
                        text, currentLine: self.parent.displayCurrentLine,
                        fontSize: self.parent.fontSize,
                        theme: self.parent.theme,
                        matchRanges: self.parent.matchRanges,
                        activeMatchRange: self.parent.activeMatchRange,
                        bracketRanges: self.parent.bracketRanges,
                        unmatchedBracketRange: self.parent.unmatchedBracketRange,
                        fileExtension: self.parent.fileExtension
                    ),
                    to: textView
                )
                self.lastDisplayText = text
            }
            pendingHighlightWorkItem = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + 0.15, execute: work
            )
        }

        /// 在源码坐标上应用一次编辑：平移折叠头行、重算投影、
        /// 同步绑定与显示。匹配/括号高亮先清空，updateUIView
        /// 按新文本刷新（last* 已重置，保证它会重绘）。
        private func applySourceEdit(
            _ edit: EditorAssist.TextEdit, in textView: UITextView,
            sourceCursorOffset: Int? = nil,
            displaySelectionOverride: NSRange? = nil
        ) {
            cancelPendingHighlight()
            let source = parent.text
            let newSource = edit.applying(to: source)
            guard newSource != source else { return }
            let adjusted = EditorAssist.adjustCollapsed(
                parent.collapsedFoldLines, replacing: edit.range,
                with: edit.replacement, in: source
            )
            let regions = parent.codeAssistEnabled
                ? EditorAssist.foldRegions(in: newSource) : []
            let pruned = EditorAssist.prunedCollapsed(
                adjusted, regions: regions
            )
            let newProjection = EditorAssist.projection(
                text: newSource, collapsed: pruned, regions: regions
            )
            let displayUnchanged =
                newProjection.displayText == (textView.text ?? "")
            pendingProjection = newProjection
            lastProjection = newProjection
            lastDisplayText = newProjection.displayText
            parent.collapsedFoldLines = pruned
            parent.text = newSource
            parent.onTextEdited()

            let cursorSource = sourceCursorOffset ?? edit.selection.location
            let cursorLine = EditorSearch.lineNumber(
                forOffset: cursorSource, in: newSource
            )
            let displayLine = newProjection.displayLine(
                forSourceLine: cursorLine
            )
            let highlighted = SwiftHighlighter.highlight(
                newProjection.displayText, currentLine: displayLine,
                fontSize: parent.fontSize, theme: parent.theme,
                fileExtension: parent.fileExtension
            )
            if displayUnchanged {
                parent.applyHighlight(highlighted, to: textView)
            } else {
                textView.attributedText = highlighted
            }
            if let displaySelectionOverride, displayUnchanged {
                textView.selectedRange = clamped(
                    displaySelectionOverride, in: textView
                )
            } else {
                let start = newProjection.nearestDisplayOffset(
                    forSourceOffset: edit.selection.location
                )
                let end = newProjection.nearestDisplayOffset(
                    forSourceOffset: edit.selection.location
                        + edit.selection.length
                )
                textView.selectedRange = clamped(
                    NSRange(
                        location: min(start, end),
                        length: abs(end - start)
                    ),
                    in: textView
                )
            }
            lastDisplayCurrentLine = displayLine
            lastMatchRanges = []
            lastActiveMatchRange = nil
            lastBracketRanges = []
            lastUnmatchedBracketRange = nil
            syncCursor(
                sourceRange: NSRange(location: cursorSource, length: 0),
                in: newSource
            )
        }

        private func applying(
            _ edit: (range: NSRange, replacement: String), to text: String
        ) -> String {
            EditorAssist.TextEdit(
                range: edit.range, replacement: edit.replacement,
                selection: NSRange(location: 0, length: 0)
            ).applying(to: text)
        }

        /// 两段显示文本的单处编辑 diff（公共前缀/后缀），
        /// 输入法组字等没记录到 shouldChange 编辑时的兜底。
        private static func diff(
            from old: String, to new: String
        ) -> (range: NSRange, replacement: String) {
            let oldUnits = Array(old.utf16)
            let newUnits = Array(new.utf16)
            var prefix = 0
            while prefix < min(oldUnits.count, newUnits.count),
                  oldUnits[prefix] == newUnits[prefix] {
                prefix += 1
            }
            var suffix = 0
            while suffix < min(oldUnits.count, newUnits.count) - prefix,
                  oldUnits[oldUnits.count - 1 - suffix]
                    == newUnits[newUnits.count - 1 - suffix] {
                suffix += 1
            }
            let replacement = (new as NSString).substring(
                with: NSRange(
                    location: prefix,
                    length: newUnits.count - prefix - suffix
                )
            )
            return (
                NSRange(
                    location: prefix,
                    length: oldUnits.count - prefix - suffix
                ),
                replacement
            )
        }

        private func clamped(
            _ range: NSRange, in textView: UITextView
        ) -> NSRange {
            let length = (textView.text as NSString).length
            let location = min(max(0, range.location), length)
            let size = min(max(0, range.length), length - location)
            return NSRange(location: location, length: size)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            updateCursor(textView)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let offset = scrollView.contentOffset.y
            guard abs(offset - parent.scrollOffsetY) > 0.5 else { return }
            guard !scrollUpdateScheduled else { return }
            scrollUpdateScheduled = true
            DispatchQueue.main.async { [weak self, weak scrollView] in
                guard let self else { return }
                self.scrollUpdateScheduled = false
                guard let scrollView else { return }
                let latest = scrollView.contentOffset.y
                if abs(latest - self.parent.scrollOffsetY) > 0.5 {
                    self.parent.scrollOffsetY = latest
                }
            }
        }

        private func updateCursor(_ textView: UITextView) {
            // 选区整体映射回源码坐标（折叠时跨被藏行也算，
            // 提取方法会按整行扩展并做括号配平检查）。
            let sourceRange = effectiveProjection.sourceRange(
                forDisplayRange: textView.selectedRange
            )
            syncCursor(sourceRange: sourceRange, in: parent.text)
        }

        private func syncCursor(sourceRange: NSRange, in source: String) {
            let sourceLength = (source as NSString).length
            let clampedOffset = min(
                max(0, sourceRange.location), sourceLength
            )
            let clampedRange = NSRange(
                location: clampedOffset,
                length: min(
                    max(0, sourceRange.length),
                    sourceLength - clampedOffset
                )
            )
            let line = EditorSearch.lineNumber(
                forOffset: clampedOffset, in: source
            )
            guard parent.currentLine != line
                || parent.cursorOffset != clampedOffset
                || parent.selectionRange != clampedRange else { return }
            // 选区变化可能在 SwiftUI 更新周期内回调（updateUIView 改
            // attributedText 时），同步写 @State 会报
            // "Modifying state during view update"，延到下一轮主循环。
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.parent.currentLine != line {
                    self.parent.currentLine = line
                }
                if self.parent.cursorOffset != clampedOffset {
                    self.parent.cursorOffset = clampedOffset
                }
                if self.parent.selectionRange != clampedRange {
                    self.parent.selectionRange = clampedRange
                }
            }
        }
    }
}

// MARK: - 语法高亮（Swift / C / C++ / 其他）

enum SwiftHighlighter {
    static func highlight(
        _ source: String,
        currentLine: Int?,
        fontSize: Double = AppSettings.defaultEditorFontSize,
        theme: MXEditorTheme = .defaultDark,
        matchRanges: [NSRange] = [],
        activeMatchRange: NSRange? = nil,
        bracketRanges: [NSRange] = [],
        unmatchedBracketRange: NSRange? = nil,
        fileExtension: String = ""
    ) -> NSAttributedString {
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = EditorMetrics.lineHeight(fontSize: fontSize)
        paragraph.maximumLineHeight = EditorMetrics.lineHeight(fontSize: fontSize)

        let result = NSMutableAttributedString(string: source, attributes: [
            .font: font,
            .foregroundColor: theme.plain.uiColor,
            .paragraphStyle: paragraph
        ])
        let fullRange = NSRange(location: 0, length: result.length)
        guard fullRange.length > 0 else { return result }

        // 单次扫描词法着色（注释/字符串整段跳过，不再跑 8 条正则）。
        // 大文件每敲一个字只做一次线性扫描，滚动不再触发重高亮。
        let language = MXSourceLanguage.detect(fileExtension: fileExtension)
        for run in SwiftSyntaxLexer.coloredRuns(
            in: source, theme: theme, language: language
        ) {
            result.addAttribute(
                .foregroundColor, value: run.color, range: run.range
            )
        }

        if let currentLine {
            let lineRange = rangeOfLine(currentLine, in: source)
            if lineRange.location != NSNotFound, lineRange.length > 0 {
                result.addAttribute(
                    .backgroundColor,
                    value: theme.currentLine.uiColor,
                    range: lineRange
                )
            }
        }

        // 查找匹配底色盖在当前行之上：普通匹配浅黄，当前匹配橙色。
        // 区间先钳制，文本刚编辑、匹配还没刷新时也不会越界崩。
        for range in matchRanges {
            if let safe = clamped(range, length: result.length) {
                result.addAttribute(
                    .backgroundColor,
                    value: UIColor.systemYellow.withAlphaComponent(0.35),
                    range: safe
                )
            }
        }
        if let activeMatchRange,
           let safe = clamped(activeMatchRange, length: result.length) {
            result.addAttribute(
                .backgroundColor,
                value: UIColor.systemOrange.withAlphaComponent(0.55),
                range: safe
            )
        }

        // 括号匹配盖在查找底色之上：成对括号蓝色底 + 加粗，
        // 落单括号红色底 + 加粗，一眼看出没配上。
        let boldFont = UIFont.monospacedSystemFont(
            ofSize: fontSize, weight: .bold
        )
        for range in bracketRanges {
            if let safe = clamped(range, length: result.length) {
                result.addAttributes([
                    .backgroundColor: UIColor.systemBlue
                        .withAlphaComponent(0.28),
                    .font: boldFont,
                ], range: safe)
            }
        }
        if let unmatchedBracketRange,
           let safe = clamped(unmatchedBracketRange, length: result.length) {
            result.addAttributes([
                .backgroundColor: UIColor.systemRed
                    .withAlphaComponent(0.35),
                .font: boldFont,
            ], range: safe)
        }
        return result
    }

    private static func clamped(_ range: NSRange, length: Int) -> NSRange? {
        guard range.location >= 0, range.location < length, range.length > 0
        else { return nil }
        let size = min(range.length, length - range.location)
        return NSRange(location: range.location, length: size)
    }

    private static func rangeOfLine(_ line: Int, in source: String) -> NSRange {
        let ns = source as NSString
        var current = 1
        var start = 0
        while current < line {
            let searchRange = NSRange(location: start, length: ns.length - start)
            let newline = ns.range(of: "\n", range: searchRange)
            guard newline.location != NSNotFound else { return NSRange(location: NSNotFound, length: 0) }
            start = newline.location + 1
            current += 1
        }
        let rest = NSRange(location: start, length: ns.length - start)
        let newline = ns.range(of: "\n", range: rest)
        let end = newline.location == NSNotFound ? ns.length : newline.location
        return NSRange(location: start, length: end - start)
    }
}

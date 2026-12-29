import Foundation

// MARK: - 命令面板 / 键盘快捷键总览（纯逻辑，UI 在 CommandPaletteView）
//
// 单一数据源原则：每条命令的标题、分类、快捷键、可用条件只在
// MXCommandRegistry 里登记一次。快捷键总览从这里读显示，
// WorkspaceView / EditorView 的隐藏快捷键按钮也从这里读绑定
// （见 CommandPaletteView.swift 的 mxKeyboardShortcut），
// 总览里写的键和真实能按的键不会各写一份慢慢漂移。
//
// 诚实边界：这里只登记「已经接通真实动作」的命令。命令能不能
// 在当前状态下执行由 MXCommandContext 判定，不可用时给出原因
// （面板里置灰并明说），不藏起来假装没有、也不点了没反应。
// 外接键盘不是前提：面板有触摸入口（工具栏 ⌘ 图标），
// 每条命令点按即可执行，快捷键只是加速。

/// 命令面板弹层的三个页签。
public enum MXCommandPaletteMode: String, CaseIterable, Equatable {
    /// 命令面板：搜索并执行命令（含最近使用）。
    case commands
    /// 快速打开文件（⌘⇧O）：按文件名/路径模糊匹配。
    case files
    /// 键盘快捷键总览：按分类列全部命令与快捷键。
    case shortcuts
}

// MARK: - 快捷键

/// 修饰键集合。显示顺序按 Apple 惯例：⌃ ⌥ ⇧ ⌘。
public struct MXShortcutModifiers: OptionSet, Equatable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = MXShortcutModifiers(rawValue: 1 << 0)
    public static let option = MXShortcutModifiers(rawValue: 1 << 1)
    public static let shift = MXShortcutModifiers(rawValue: 1 << 2)
    public static let command = MXShortcutModifiers(rawValue: 1 << 3)

    /// 显示用符号串，如 [.command, .shift] → "⇧⌘"。
    public var displayText: String {
        var text = ""
        if contains(.control) { text += "⌃" }
        if contains(.option) { text += "⌥" }
        if contains(.shift) { text += "⇧" }
        if contains(.command) { text += "⌘" }
        return text
    }

    /// 逐个修饰键的符号（总览里做成一个个键帽）。
    public var displaySymbols: [String] {
        var symbols: [String] = []
        if contains(.control) { symbols.append("⌃") }
        if contains(.option) { symbols.append("⌥") }
        if contains(.shift) { symbols.append("⇧") }
        if contains(.command) { symbols.append("⌘") }
        return symbols
    }

    /// VoiceOver 朗读，如 "Control Command"。
    public var spokenText: String {
        var parts: [String] = []
        if contains(.control) { parts.append("Control") }
        if contains(.option) { parts.append("Option") }
        if contains(.shift) { parts.append("Shift") }
        if contains(.command) { parts.append("Command") }
        return parts.joined(separator: " ")
    }

    /// 搜索用文本：符号与英文名都可搜（"⌘⇧p" / "cmd shift p"）。
    public var searchText: String {
        var parts: [String] = []
        if contains(.control) { parts.append("control ctrl ⌃") }
        if contains(.option) { parts.append("option alt ⌥") }
        if contains(.shift) { parts.append("shift ⇧") }
        if contains(.command) { parts.append("command cmd ⌘") }
        return parts.joined(separator: " ")
    }
}

/// 一条键盘快捷键：修饰键 + 主键。
public struct MXShortcut: Equatable, Hashable {
    public enum Key: Equatable, Hashable {
        case character(Character)
        case returnKey
        case escape
        case space
        case leftArrow
        case rightArrow
        case upArrow
        case downArrow

        /// 主键显示文本（字母统一大写，和 Xcode 总览一致）。
        public var displayText: String {
            switch self {
            case .character(let character):
                return String(character).uppercased()
            case .returnKey: return "↩"
            case .escape: return "Esc"
            case .space: return "Space"
            case .leftArrow: return "←"
            case .rightArrow: return "→"
            case .upArrow: return "↑"
            case .downArrow: return "↓"
            }
        }

        public var spokenText: String {
            switch self {
            case .character(let character):
                return String(character).uppercased()
            case .returnKey: return "Return"
            case .escape: return "Escape"
            case .space: return "Space"
            case .leftArrow: return "Left Arrow"
            case .rightArrow: return "Right Arrow"
            case .upArrow: return "Up Arrow"
            case .downArrow: return "Down Arrow"
            }
        }
    }

    public var modifiers: MXShortcutModifiers
    public var key: Key

    public init(_ modifiers: MXShortcutModifiers, _ key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    /// 完整显示，如 "⇧⌘P"、"⌃⌘J"、"Esc"。
    public var displayText: String {
        modifiers.displayText + key.displayText
    }

    /// 键帽拆分，如 ["⇧", "⌘", "P"]。
    public var displayCaps: [String] {
        modifiers.displaySymbols + [key.displayText]
    }

    /// VoiceOver 朗读，如 "Shift Command P"。
    public var spokenText: String {
        let modifierText = modifiers.spokenText
        return modifierText.isEmpty
            ? key.spokenText
            : modifierText + " " + key.spokenText
    }

    /// 搜索文本：显示串 + 修饰键英文名 + 主键，
    /// 搜 "⌘⇧P"、"cmd shift p"、"shift command p" 都能命中。
    public var searchText: String {
        displayText + " " + modifiers.searchText + " " + key.displayText
    }
}

// MARK: - 命令分类

public enum MXCommandCategory: String, CaseIterable, Equatable {
    case workspace
    case find
    case navigation
    case editing
    case folding
    case buildDebug
    case view

    public func title(chinese: Bool) -> String {
        switch self {
        case .workspace: return chinese ? "工作区" : "Workspace"
        case .find: return chinese ? "查找" : "Find"
        case .navigation: return chinese ? "导航" : "Navigation"
        case .editing: return chinese ? "编辑与重构" : "Editing & Refactoring"
        case .folding: return chinese ? "代码折叠" : "Code Folding"
        case .buildDebug: return chinese ? "构建与调试" : "Build & Debug"
        case .view: return chinese ? "视图" : "View"
        }
    }

    public var systemImage: String {
        switch self {
        case .workspace: return "folder"
        case .find: return "magnifyingglass"
        case .navigation: return "arrow.right.circle"
        case .editing: return "pencil"
        case .folding: return "chevron.up.chevron.down"
        case .buildDebug: return "hammer"
        case .view: return "eye"
        }
    }

    /// 总览/面板空查询时的分类顺序（声明顺序）。
    public var sortOrder: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}

// MARK: - 命令可用条件

/// 命令执行前必须满足的条件。宿主（工作区/文件窗口）把当前
/// 状态填进 MXCommandContext，面板据此置灰并显示原因。
public enum MXCommandRequirement: String, CaseIterable, Equatable, Hashable {
    /// 在工作区窗口中（单文件窗口没有项目/构建等弹层）。
    case workspace
    case project
    /// 活动窗格打开了一个文件（非文件夹）。
    case file
    /// 活动窗格是可编辑文本文件（非 .xcassets/Info.plist/文案表/Entitlements）。
    case editableFile
    case swiftFile
    case codeFile
    /// 当前文件类型支持 `//` 行注释。
    case lineCommentable
    /// 当前文件类型支持代码格式化（见 MXCodeFormatter）。
    case formattableFile
    /// 当前文件有未保存改动。
    case dirtyFile
    /// 项目里有任意未保存文件。
    case anyDirtyFile
    case buildIdle
    case buildActive
    case debugCanStart
    case debugRunning
    case debugPaused
    case split
    case multipleTabs
    case multipleScenes
    case previewable
    /// 当前布局有可显隐的导航器（竖屏单栏没有）。
    case navigatorToggleable
    /// 当前布局检查器走弹层（三栏时常驻，无需开关）。
    case inspectorToggleable

    /// 不满足时给用户看的原因（面板置灰行尾/副标题）。
    public func unmetReason(chinese: Bool) -> String {
        switch self {
        case .workspace:
            return chinese ? "在工作区窗口中使用" : "Use in a workspace window"
        case .project:
            return chinese ? "先新建或打开项目" : "Open a project first"
        case .file:
            return chinese ? "先打开一个文件" : "Open a file first"
        case .editableFile:
            return chinese ? "当前不是可编辑文本文件" : "Not an editable text file"
        case .swiftFile:
            return chinese ? "只对 Swift 文件可用" : "Swift files only"
        case .codeFile:
            return chinese ? "只对代码文件可用" : "Code files only"
        case .lineCommentable:
            return chinese
                ? "当前文件类型不支持 // 行注释"
                : "This file type doesn't support // comments"
        case .formattableFile:
            return chinese
                ? "当前文件类型不支持格式化"
                : "This file type can't be formatted"
        case .dirtyFile:
            return chinese ? "没有未保存改动" : "No unsaved changes"
        case .anyDirtyFile:
            return chinese ? "没有未保存文件" : "No unsaved files"
        case .buildIdle:
            return chinese ? "正在构建/运行" : "Build or run in progress"
        case .buildActive:
            return chinese ? "没有正在运行的任务" : "Nothing is running"
        case .debugCanStart:
            return chinese ? "调试会话进行中" : "Debug session in progress"
        case .debugRunning:
            return chinese ? "调试未在运行" : "Debugger is not running"
        case .debugPaused:
            return chinese ? "调试未暂停" : "Debugger is not paused"
        case .split:
            return chinese ? "先开启分屏" : "Enable split editor first"
        case .multipleTabs:
            return chinese ? "只有一个标签" : "Only one tab open"
        case .multipleScenes:
            return chinese ? "此设备不支持多窗口" : "Multiple windows unsupported"
        case .previewable:
            return chinese ? "当前文件无 SwiftUI 预览" : "No SwiftUI preview in this file"
        case .navigatorToggleable:
            return chinese ? "竖屏单栏无导航器开关" : "No navigator toggle in portrait"
        case .inspectorToggleable:
            return chinese ? "三栏布局检查器常驻" : "Inspector is pinned in three-column layout"
        }
    }

    /// 多个条件都不满足时先报哪个（越靠前越根本）。
    public var priority: Int {
        switch self {
        case .workspace: return 0
        case .project: return 1
        case .file: return 2
        case .editableFile: return 3
        case .swiftFile, .codeFile, .lineCommentable, .formattableFile: return 4
        case .navigatorToggleable, .inspectorToggleable: return 5
        case .multipleScenes: return 6
        case .split: return 7
        case .multipleTabs: return 8
        case .previewable: return 9
        case .dirtyFile, .anyDirtyFile: return 10
        case .buildIdle, .buildActive: return 11
        case .debugCanStart, .debugRunning, .debugPaused: return 12
        }
    }
}

/// 宿主当前状态快照。全部默认 false，宿主按真实状态填写，
/// 漏填只会让命令置灰并说明原因，不会点了没反应。
public struct MXCommandContext: Equatable {
    public var isWorkspace = false
    public var hasProject = false
    public var hasFile = false
    public var hasEditableFile = false
    public var isSwiftFile = false
    public var isCodeFile = false
    public var isFormattableFile = false
    public var supportsLineComments = false
    public var isCurrentFileDirty = false
    public var hasAnyDirtyFile = false
    public var isBuildIdle = true
    public var isBuildActive = false
    public var canStartDebug = false
    public var isDebugRunning = false
    public var isDebugPaused = false
    public var isSplit = false
    public var hasMultipleTabs = false
    public var supportsMultipleScenes = false
    public var isPreviewable = false
    public var isNavigatorToggleable = false
    public var isInspectorToggleable = false

    public init() {}

    public func satisfies(_ requirement: MXCommandRequirement) -> Bool {
        switch requirement {
        case .workspace: return isWorkspace
        case .project: return hasProject
        case .file: return hasFile
        case .editableFile: return hasEditableFile
        case .swiftFile: return isSwiftFile
        case .codeFile: return isCodeFile
        case .lineCommentable: return supportsLineComments
        case .formattableFile: return isFormattableFile
        case .dirtyFile: return isCurrentFileDirty
        case .anyDirtyFile: return hasAnyDirtyFile
        case .buildIdle: return isBuildIdle
        case .buildActive: return isBuildActive
        case .debugCanStart: return canStartDebug
        case .debugRunning: return isDebugRunning
        case .debugPaused: return isDebugPaused
        case .split: return isSplit
        case .multipleTabs: return hasMultipleTabs
        case .multipleScenes: return supportsMultipleScenes
        case .previewable: return isPreviewable
        case .navigatorToggleable: return isNavigatorToggleable
        case .inspectorToggleable: return isInspectorToggleable
        }
    }
}

// MARK: - 命令定义

/// 命令 id。rawValue 持久化进「最近使用」，改名会让旧记录
/// 被 prune 丢弃（无害），不要复用旧 id 表示新命令。
public enum MXCommandID: String, CaseIterable, Equatable, Hashable {
    // 面板自身（meta，不进最近使用）
    case commandPalette
    case quickOpenFile
    case shortcutOverview
    // 工作区
    case saveFile
    case saveAllFiles
    case closeTab
    case nextTab
    case previousTab
    case openProjects
    case newFileFromTemplate
    case exportProjectZip
    case importProjectZip
    case openSlots
    case openBuild
    case openDestination
    case openDiagnostics
    case openMemoryGraph
    case openThreadInspector
    case openNetworkInspector
    case openEnergyInspector
    case openLaunchInspector
    case openGit
    case openPackages
    case openSchemes
    case openSettings
    case openThemeEditor
    case openHelp
    case replayOnboarding
    case newWorkspaceWindow
    case openFileInNewWindow
    // 查找
    case findInFile
    case findNext
    case findPrevious
    case projectSearch
    case todoMarkers
    // 导航
    case goToLine
    case goToDefinition
    case quickHelp
    case fileOutline
    // 编辑与重构
    case addDocComment
    case toggleLineComment
    case formatDocument
    case formatSelection
    case lintCurrentFile
    case lintProject
    case renameSymbol
    case extractMethod
    case extractHints
    case showCompletion
    case dismissCompletion
    case openSnippetLibrary
    case createSnippetFromSelection
    case nextSnippetPlaceholder
    case toggleBreakpoint
    // 折叠
    case foldCurrentBlock
    case unfoldCurrentBlock
    case foldAllBlocks
    case unfoldAllBlocks
    // 构建与调试
    case run
    case archive
    case stop
    case debugStart
    case debugPause
    case debugContinue
    case debugStepOver
    case debugStepInto
    case debugStepOut
    // 视图
    case toggleSplit
    case splitSideBySide
    case splitStacked
    case swapPanes
    case toggleSplitAxis
    case toggleConsole
    case toggleNavigator
    case toggleInspector
    case previewEditorOnly
    case previewSplit
    case previewOnly

    /// 打开面板自身的命令不进「最近使用」（否则最近列表
    /// 永远被它们占着，且点它们只是重开面板）。
    public var isMeta: Bool {
        switch self {
        case .commandPalette, .quickOpenFile, .shortcutOverview:
            return true
        default:
            return false
        }
    }

    /// 是否由活动窗格的 EditorView 执行（其余由宿主窗口执行）。
    public var isEditorCommand: Bool {
        switch self {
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
            return true
        default:
            return false
        }
    }
}

/// 一条命令的登记信息。
public struct MXCommand: Identifiable, Equatable {
    public let id: MXCommandID
    public let titleZH: String
    public let titleEN: String
    /// 副标题：说明作用范围/诚实边界，没有就为空串。
    public let detailZH: String
    public let detailEN: String
    public let category: MXCommandCategory
    /// nil 表示没有快捷键，靠触摸入口/命令面板执行。
    public let shortcut: MXShortcut?
    /// 搜索别名：英文词、拼音、口语说法。
    public let keywords: [String]
    public let systemImage: String
    public let requirements: Set<MXCommandRequirement>

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }

    public func detail(chinese: Bool) -> String {
        chinese ? detailZH : detailEN
    }

    /// 当前状态下第一个未满足的条件（按 priority），
    /// nil 表示可执行。
    public func unmetRequirement(
        in context: MXCommandContext
    ) -> MXCommandRequirement? {
        requirements
            .filter { !context.satisfies($0) }
            .min { $0.priority < $1.priority }
    }

    public func isAvailable(in context: MXCommandContext) -> Bool {
        unmetRequirement(in: context) == nil
    }
}

/// 宿主把编辑器命令发给活动窗格 EditorView 的请求
/// （token 去重消费，与 DefinitionJumpRequest 同一模式：
/// 弹层关闭后编辑器才挂载时 onAppear 也能消费到）。
public struct EditorCommandRequest: Equatable {
    public var commandID: MXCommandID
    public var token: Int

    public init(commandID: MXCommandID, token: Int) {
        self.commandID = commandID
        self.token = token
    }
}

/// 总览/面板空查询时的一组命令（一个分类）。
public struct MXCommandGroup: Identifiable, Equatable {
    public let category: MXCommandCategory
    public let commands: [MXCommand]
    public var id: MXCommandCategory { category }

    public init(category: MXCommandCategory, commands: [MXCommand]) {
        self.category = category
        self.commands = commands
    }
}

// MARK: - 注册表

public enum MXCommandRegistry {

    private static func cmd(
        _ id: MXCommandID,
        _ titleZH: String, _ titleEN: String,
        detailZH: String = "", detailEN: String = "",
        category: MXCommandCategory,
        shortcut: MXShortcut? = nil,
        keywords: [String] = [],
        systemImage: String,
        requirements: Set<MXCommandRequirement> = []
    ) -> MXCommand {
        MXCommand(
            id: id, titleZH: titleZH, titleEN: titleEN,
            detailZH: detailZH, detailEN: detailEN,
            category: category, shortcut: shortcut,
            keywords: keywords, systemImage: systemImage,
            requirements: requirements
        )
    }

    /// 全部命令（登记顺序即总览/面板空查询时的组内顺序）。
    public static let all: [MXCommand] = [
        // MARK: 工作区
        cmd(.commandPalette, "命令面板", "Command Palette",
            detailZH: "搜索并执行任意命令，也可点工具栏 ⌘ 图标打开",
            detailEN: "Search and run any command; also via the toolbar ⌘ button",
            category: .workspace,
            shortcut: MXShortcut([.command, .shift], .character("p")),
            keywords: ["palette", "mingling", "命令"],
            systemImage: "command"),
        cmd(.quickOpenFile, "快速打开文件", "Quick Open File",
            detailZH: "最近文件与当前项目文件模糊匹配，可跨项目打开；面板文件页签则打开到活动窗格",
            detailEN: "Recent and current-project files, cross-project; the palette Files tab opens in the active pane",
            category: .workspace,
            shortcut: MXShortcut([.command, .shift], .character("o")),
            keywords: ["open quickly", "kuaisu", "打开文件"],
            systemImage: "doc.text.magnifyingglass",
            requirements: [.project]),
        cmd(.shortcutOverview, "键盘快捷键总览", "Keyboard Shortcuts",
            detailZH: "按分类列全部命令与快捷键，点按可直接执行",
            detailEN: "All commands and shortcuts by category; tap to run",
            category: .workspace,
            shortcut: MXShortcut([.control, .command], .character("/")),
            keywords: ["shortcuts", "kuaijiejian", "快捷键", "键盘"],
            systemImage: "keyboard"),
        cmd(.saveFile, "保存当前文件", "Save File",
            category: .workspace,
            shortcut: MXShortcut([.command], .character("s")),
            keywords: ["save", "baocun", "保存"],
            systemImage: "square.and.arrow.down",
            requirements: [.file, .dirtyFile]),
        cmd(.saveAllFiles, "保存全部文件", "Save All",
            category: .workspace,
            shortcut: MXShortcut([.option, .command], .character("s")),
            keywords: ["save all", "baocun quanbu"],
            systemImage: "square.and.arrow.down.on.square",
            requirements: [.project, .anyDirtyFile]),
        cmd(.closeTab, "关闭当前标签", "Close Tab",
            detailZH: "关闭前先保存未保存改动",
            detailEN: "Saves unsaved changes first",
            category: .workspace,
            shortcut: MXShortcut([.command], .character("w")),
            keywords: ["close tab", "guanbi biaoqian"],
            systemImage: "xmark",
            requirements: [.workspace, .file]),
        cmd(.nextTab, "下一个标签", "Next Tab",
            category: .workspace,
            shortcut: MXShortcut([.command, .shift], .character("]")),
            keywords: ["next tab", "xiayige biaoqian"],
            systemImage: "chevron.right",
            requirements: [.workspace, .multipleTabs]),
        cmd(.previousTab, "上一个标签", "Previous Tab",
            category: .workspace,
            shortcut: MXShortcut([.command, .shift], .character("[")),
            keywords: ["previous tab", "shangyige biaoqian"],
            systemImage: "chevron.left",
            requirements: [.workspace, .multipleTabs]),
        cmd(.openProjects, "项目管理", "Projects",
            detailZH: "新建、切换、导入项目",
            detailEN: "Create, switch and import projects",
            category: .workspace,
            keywords: ["projects", "xiangmu"],
            systemImage: "folder",
            requirements: [.workspace]),
        cmd(.newFileFromTemplate, "新建文件（模板）",
            "New File from Template",
            detailZH: "打开文件模板库：内置与自建模板按分类搜索，填文件名生成并打开；可新建、收藏、导入导出 .mxfiletemplate",
            detailEN: "Open the file template library: built-in and custom templates by category, name the file to create and open it; create, favorite, import/export .mxfiletemplate",
            category: .workspace,
            shortcut: MXShortcut([.command], .character("n")),
            keywords: ["new file", "template", "xinjian wenjian",
                       "新建文件", "文件模板", "模板", "muban"],
            systemImage: "doc.badge.plus",
            requirements: [.workspace, .project]),
        cmd(.exportProjectZip, "导出项目为 ZIP", "Export Project as ZIP",
            detailZH: "当前项目全部文件打包为 .zip（含元数据），存到「文件」分享或备份",
            detailEN: "Pack the current project into a .zip (with metadata) for Files, sharing or backup",
            category: .workspace,
            keywords: ["zip", "export", "daochu", "导出", "打包", "备份"],
            systemImage: "archivebox",
            requirements: [.workspace, .project]),
        cmd(.importProjectZip, "从 ZIP 导入项目", "Import Project from ZIP",
            detailZH: "选一个 .zip 存为本地项目（文本文件导入，二进制跳过并计数）",
            detailEN: "Pick a .zip to import as a local project (text files only; binaries skipped and counted)",
            category: .workspace,
            keywords: ["zip", "import", "daoru", "导入", "解压"],
            systemImage: "tray.and.arrow.down",
            requirements: [.workspace]),
        cmd(.openSlots, "工具链与签名", "Toolchain & Signing",
            detailZH: "导入 Xcode 安装包、提取 SDK、签名材料",
            detailEN: "Import Xcode archive, extract SDK, signing material",
            category: .workspace,
            keywords: ["toolchain", "sdk", "工具链", "xip", "aea"],
            systemImage: "shippingbox",
            requirements: [.workspace]),
        cmd(.openBuild, "构建页", "Build",
            detailZH: "诊断、构建日志与 IPA 产物",
            detailEN: "Diagnostics, build log and IPA artifacts",
            category: .workspace,
            keywords: ["build", "goujian", "ipa", "日志"],
            systemImage: "hammer",
            requirements: [.workspace]),
        cmd(.openDestination, "运行目标（模拟器 / 真机说明）",
            "Destination (Simulator / Device)",
            detailZH: "模拟器暂不支持的原因与替代路径、真机目标说明，可选真机目标",
            detailEN: "Why the simulator is unsupported, alternatives, "
                + "and physical-device destination notes",
            category: .workspace,
            keywords: ["destination", "simulator", "moniqi", "模拟器",
                       "真机", "目标设备", "device"],
            systemImage: "iphone",
            requirements: [.workspace]),
        cmd(.openDiagnostics, "诊断页", "Diagnostics",
            detailZH: "单元测试、性能日志、崩溃日志、内存图、线程提示、网络提示、能耗提示、启动性能提示",
            detailEN: "Unit tests, performance log, crash logs, memory graph, threading, networking, energy and launch hints",
            category: .workspace,
            keywords: ["diagnostics", "zhenduan", "测试", "崩溃", "线程", "网络", "能耗", "启动"],
            systemImage: "stethoscope",
            requirements: [.workspace]),
        cmd(.openMemoryGraph, "内存图 / 引用循环提示",
            "Memory Graph / Retain-Cycle Hints",
            detailZH: "静态扫描项目引用图：强引用环、强 delegate、存储闭包捕获 self、Timer/通知/Combine 滞留（非运行时堆快照）",
            detailEN: "Static reference graph: strong cycles, strong delegates, stored closures capturing self, timer/notification/Combine retention (not a runtime heap snapshot)",
            category: .workspace,
            keywords: ["memory", "memory graph", "neicun", "内存", "内存图",
                       "引用循环", "retain cycle", "泄漏", "leak", "arc",
                       "weak", "delegate"],
            systemImage: "memorychip",
            requirements: [.workspace, .project]),
        cmd(.openThreadInspector, "线程检查器提示",
            "Thread Inspector Hints",
            detailZH: "静态扫描并发形态：@MainActor/actor/Task/队列/锁清单，主线程死锁、后台改 UI/@Published、阻塞、全局可变状态提示（非运行时线程检查器）",
            detailEN: "Static concurrency scan: @MainActor/actor/Task/queue/lock sites, main-thread deadlock, off-main UI/@Published, blocking and global mutable state hints (not a runtime thread inspector)",
            category: .workspace,
            keywords: ["thread", "thread inspector", "xiancheng",
                       "线程", "线程检查器", "并发", "concurrency",
                       "mainactor", "actor", "task", "detached",
                       "死锁", "deadlock", "数据竞争", "data race",
                       "sendable"],
            systemImage: "arrow.triangle.branch",
            requirements: [.workspace, .project]),
        cmd(.openNetworkInspector, "网络检查器提示",
            "Network Inspector Hints",
            detailZH: "静态扫描网络形态：URLSession/URLRequest/任务/端点清单，明文端点、硬编码凭据、任务未 resume、丢状态码/错误、证书信任绕过提示（非运行时抓包）",
            detailEN: "Static networking scan: URLSession/URLRequest/task/endpoint sites, cleartext endpoints, hardcoded credentials, unresumed tasks, discarded status/errors and trust bypass hints (not runtime capture)",
            category: .workspace,
            keywords: ["network", "network inspector", "wangluo",
                       "网络", "网络检查器", "urlsession", "urlrequest",
                       "http", "https", "ats", "api", "请求",
                       "endpoint", "端点", "抓包"],
            systemImage: "network",
            requirements: [.workspace, .project]),
        cmd(.openEnergyInspector, "能耗检查器提示",
            "Energy Inspector Hints",
            detailZH: "静态扫描能耗形态：定时器/显示/定位/运动/后台/采集/蓝牙/动画清单，高频定时器、忙等轮询、最高精度定位、传感器高频、常亮与无限动画提示（非运行时耗电测量）",
            detailEN: "Static energy scan: timer/display/location/motion/background/capture/bluetooth/animation sites, frequent timers, busy-wait polling, best-accuracy location, high-frequency sensors, kept-awake screen and endless animation hints (not runtime energy measurement)",
            category: .workspace,
            keywords: ["energy", "energy inspector", "nenghao",
                       "能耗", "能耗检查器", "耗电", "battery",
                       "电池", "省电", "timer", "定位", "location"],
            systemImage: "bolt",
            requirements: [.workspace, .project]),
        cmd(.openLaunchInspector, "启动性能提示",
            "Launch Performance Hints",
            detailZH: "静态扫描启动路径：@main/delegate/根视图/一层辅助函数里的同步 IO、阻塞、网络、数据库、解码、SDK 初始化与授权弹框，延后执行的只登记（非启动耗时实测）",
            detailEN: "Static launch-path scan: sync IO, blocking, network, database, decode, SDK init and authorization prompts in @main/delegate/root view/one level of helpers; deferred work is listed only (not measured launch time)",
            category: .workspace,
            keywords: ["launch", "launch performance", "qidong",
                       "启动", "启动性能", "冷启动", "首帧",
                       "cold launch", "first frame", "signpost",
                       "metrickit"],
            systemImage: "play.circle",
            requirements: [.workspace, .project]),
        cmd(.openGit, "本地 Git", "Local Git",
            detailZH: "提交、差异、分支（本地格式，不能直接 push）",
            detailEN: "Commit, diff, branches (local format, no direct push)",
            category: .workspace,
            keywords: ["git", "commit", "提交", "分支"],
            systemImage: "arrow.triangle.branch",
            requirements: [.workspace]),
        cmd(.openPackages, "包依赖", "Package Dependencies",
            detailZH: "SPM 远程包登记与版本规则",
            detailEN: "SPM remote packages and version rules",
            category: .workspace,
            keywords: ["spm", "package", "包依赖"],
            systemImage: "cube.box",
            requirements: [.workspace]),
        cmd(.openSchemes, "Scheme 配置", "Schemes",
            detailZH: "Run/Archive 配置、优化等级、启动参数",
            detailEN: "Run/Archive configuration, optimization, launch arguments",
            category: .workspace,
            keywords: ["scheme", "peizhi"],
            systemImage: "slider.horizontal.3",
            requirements: [.workspace]),
        cmd(.openSettings, "设置", "Settings",
            detailZH: "主题、界面语言、编辑器字号",
            detailEN: "Theme, language, editor font size",
            category: .workspace,
            shortcut: MXShortcut([.command], .character(",")),
            keywords: ["settings", "shezhi", "主题", "字号"],
            systemImage: "gearshape",
            requirements: [.workspace]),
        cmd(.openThemeEditor, "编辑器主题", "Editor Themes",
            detailZH: "浅/深各选一套配色，预置或自定义改色，可导入导出 .xccolortheme",
            detailEN: "Pick a palette per appearance, edit your own colors, import/export .xccolortheme",
            category: .workspace,
            keywords: ["theme", "zhuti", "peise", "主题", "配色", "颜色", "xccolortheme"],
            systemImage: "paintpalette",
            requirements: [.workspace]),
        cmd(.openHelp, "帮助文档", "Help",
            detailZH: "内置帮助：快速上手、编辑、构建、项目管理与常见问题，离线可搜",
            detailEN: "Built-in help: getting started, editing, building, projects and FAQ, searchable offline",
            category: .workspace,
            shortcut: MXShortcut([.command, .shift], .character("/")),
            keywords: ["help", "bangzhu", "wendang", "帮助", "文档", "说明书"],
            systemImage: "questionmark.circle"),
        cmd(.replayOnboarding, "重看首次引导", "Replay Onboarding",
            detailZH: "重新打开首次启动的五步引导（不影响项目与设置）",
            detailEN: "Reopen the five-step first-launch onboarding (projects and settings untouched)",
            category: .workspace,
            keywords: ["onboarding", "yindao", "引导", "新手", "欢迎"],
            systemImage: "flag",
            requirements: [.workspace]),
        cmd(.newWorkspaceWindow, "新建工作区窗口", "New Workspace Window",
            category: .workspace,
            keywords: ["new window", "xin chuangkou", "多窗口"],
            systemImage: "rectangle.on.rectangle",
            requirements: [.multipleScenes]),
        cmd(.openFileInNewWindow, "当前文件在新窗口打开",
            "Open Current File in New Window",
            category: .workspace,
            keywords: ["new window", "xin chuangkou"],
            systemImage: "doc.on.doc",
            requirements: [.workspace, .file, .multipleScenes]),

        // MARK: 查找
        cmd(.findInFile, "在文件中查找", "Find in File",
            category: .find,
            shortcut: MXShortcut([.command], .character("f")),
            keywords: ["find", "chazhao", "查找", "替换"],
            systemImage: "magnifyingglass",
            requirements: [.editableFile]),
        cmd(.findNext, "查找下一个", "Find Next",
            category: .find,
            shortcut: MXShortcut([.command], .character("g")),
            keywords: ["find next", "xiayige"],
            systemImage: "chevron.down",
            requirements: [.editableFile]),
        cmd(.findPrevious, "查找上一个", "Find Previous",
            category: .find,
            shortcut: MXShortcut([.command, .shift], .character("g")),
            keywords: ["find previous", "shangyige"],
            systemImage: "chevron.up",
            requirements: [.editableFile]),
        cmd(.projectSearch, "全项目搜索 / 替换", "Find in Project",
            detailZH: "跨全部文件查找替换，支持正则与包含过滤",
            detailEN: "Search and replace across files, regex supported",
            category: .find,
            shortcut: MXShortcut([.command, .shift], .character("f")),
            keywords: ["search project", "quanxiangmu sousuo", "全局搜索"],
            systemImage: "text.magnifyingglass",
            requirements: [.workspace, .project]),
        cmd(.todoMarkers, "TODO 标记导航", "TODO Markers",
            detailZH: "TODO / FIXME / MARK 等注释标记跨文件跳转",
            detailEN: "Jump across TODO / FIXME / MARK comment markers",
            category: .find,
            keywords: ["todo", "fixme", "mark", "标记"],
            systemImage: "checklist",
            requirements: [.workspace, .project]),

        // MARK: 导航
        cmd(.goToLine, "跳转到行", "Go to Line",
            category: .navigation,
            shortcut: MXShortcut([.command], .character("l")),
            keywords: ["go to line", "tiaozhuan hang", "行号"],
            systemImage: "list.number",
            requirements: [.editableFile]),
        cmd(.goToDefinition, "跳转到定义", "Jump to Definition",
            detailZH: "光标放符号上，跳到项目内定义（本地索引）",
            detailEN: "Jump to the in-project definition (local index)",
            category: .navigation,
            shortcut: MXShortcut([.control, .command], .character("j")),
            keywords: ["definition", "dingyi", "跳转定义"],
            systemImage: "arrow.right.circle",
            requirements: [.editableFile]),
        cmd(.quickHelp, "快速帮助", "Quick Help",
            detailZH: "光标符号的签名与文档注释（本地索引，非 SourceKit）",
            detailEN: "Signature and doc comment for symbol at cursor",
            category: .navigation,
            shortcut: MXShortcut([.control, .command], .character("?")),
            keywords: ["quick help", "bangzhu", "文档"],
            systemImage: "questionmark.circle",
            requirements: [.editableFile, .swiftFile]),
        cmd(.fileOutline, "文件大纲", "File Outline",
            detailZH: "类型 / 成员 / MARK 分组树，点条目跳转",
            detailEN: "Type / member / MARK tree, tap to jump",
            category: .navigation,
            shortcut: MXShortcut([.control, .command], .character("o")),
            keywords: ["outline", "dagang", "符号导航"],
            systemImage: "list.bullet.indent",
            requirements: [.file]),

        // MARK: 编辑与重构
        cmd(.addDocComment, "添加文档注释", "Add Documentation Comment",
            detailZH: "光标放声明行生成 /// 模板，已有注释只补缺失条目",
            detailEN: "Generate a /// template for the declaration at cursor",
            category: .editing,
            shortcut: MXShortcut([.option, .command], .character("/")),
            keywords: ["doc comment", "wendang zhushi", "注释"],
            systemImage: "text.badge.plus",
            requirements: [.editableFile, .swiftFile]),
        cmd(.toggleLineComment, "切换行注释", "Toggle Line Comment",
            detailZH: "给选中行（无选区时当前行）加上或去掉 // 行注释",
            detailEN: "Add or remove // line comments on the selected lines (or the current line)",
            category: .editing,
            shortcut: MXShortcut([.command], .character("/")),
            keywords: ["comment", "uncomment", "toggle comment", "zhushi",
                       "注释", "行注释", "取消注释"],
            systemImage: "text.bubble",
            requirements: [.editableFile, .lineCommentable]),
        cmd(.formatDocument, "格式化文档", "Format Document",
            detailZH: "重新缩进全文并整理空白；JSON 美化保键序。只动空白，不改字符串/注释内容（设置里调缩进风格）",
            detailEN: "Re-indent the whole file and tidy whitespace; JSON pretty-prints keeping key order. Whitespace only — string/comment contents untouched (indent style in Settings)",
            category: .editing,
            shortcut: MXShortcut([.option, .shift], .character("f")),
            keywords: ["format", "reindent", "geshihua", "格式化",
                       "缩进", "对齐", "美化", "json"],
            systemImage: "text.alignleft",
            requirements: [.editableFile, .formattableFile]),
        cmd(.formatSelection, "格式化选区", "Format Selection",
            detailZH: "只重新缩进选区触及的行（无选区格式化光标行），与 Xcode ⌃I 一致",
            detailEN: "Re-indent only the lines the selection touches (cursor line when nothing is selected), like Xcode ⌃I",
            category: .editing,
            shortcut: MXShortcut([.control], .character("i")),
            keywords: ["format selection", "reindent", "geshihua xuanqu",
                       "格式化选区", "缩进选区"],
            systemImage: "text.indent",
            requirements: [.editableFile, .formattableFile]),
        cmd(.lintCurrentFile, "Lint 检查当前文件", "Lint Current File",
            detailZH: "本地静态检查：强制解包/行长/命名/复杂度等 26 条规则，可修复项一键修复（设置里开关规则，认 .swiftlint.yml 子集与 swiftlint:disable 抑制注释）",
            detailEN: "On-device static checks: 26 rules (force unwrap, line length, naming, complexity…), one-tap fixes; rule switches in Settings, .swiftlint.yml subset and swiftlint:disable comments honored",
            category: .editing,
            shortcut: MXShortcut([.option, .command], .character("l")),
            keywords: ["lint", "swiftlint", "jiancha", "检查",
                       "静态检查", "代码检查", "规范"],
            systemImage: "checkmark.shield",
            requirements: [.editableFile, .swiftFile]),
        cmd(.lintProject, "Lint 检查全项目", "Lint Project",
            detailZH: "扫全部 Swift 文件按文件分组，可修复项一键修复并保存（认 .swiftlint.yml 子集）",
            detailEN: "Scan every Swift file grouped by file; fix-all writes and saves (.swiftlint.yml subset honored)",
            category: .editing,
            keywords: ["lint project", "swiftlint", "quanxiangmu jiancha",
                       "全项目检查", "静态检查"],
            systemImage: "checkmark.shield.fill",
            requirements: [.workspace, .project]),
        cmd(.renameSymbol, "重命名符号", "Rename Symbol",
            detailZH: "跨文件预览逐条勾选后应用（本地索引）",
            detailEN: "Cross-file preview, apply per occurrence",
            category: .editing,
            shortcut: MXShortcut([.control, .command], .character("e")),
            keywords: ["rename", "chongmingming", "改名"],
            systemImage: "pencil",
            requirements: [.editableFile, .swiftFile]),
        cmd(.extractMethod, "提取方法", "Extract Method",
            detailZH: "选中代码或当前行，分析参数与返回值后提取",
            detailEN: "Extract selection or current line into a method",
            category: .editing,
            shortcut: MXShortcut([.option, .command], .character("m")),
            keywords: ["extract", "tiqu fangfa"],
            systemImage: "function",
            requirements: [.editableFile, .swiftFile]),
        cmd(.extractHints, "提取方法提示", "Extract Method Hints",
            detailZH: "扫描超过 40 行的函数，建议可提取的整块",
            detailEN: "Scan long functions for extractable blocks",
            category: .editing,
            keywords: ["extract hints", "chang hanshu", "长函数"],
            systemImage: "lightbulb",
            requirements: [.editableFile, .swiftFile]),
        cmd(.showCompletion, "显示代码补全", "Show Completion",
            category: .editing,
            shortcut: MXShortcut([.control], .space),
            keywords: ["completion", "buquan", "补全"],
            systemImage: "text.cursor",
            requirements: [.editableFile]),
        cmd(.dismissCompletion, "关闭代码补全", "Dismiss Completion",
            category: .editing,
            shortcut: MXShortcut([], .escape),
            keywords: ["dismiss completion", "guanbi buquan"],
            systemImage: "xmark.circle",
            requirements: [.editableFile]),
        cmd(.openSnippetLibrary, "代码片段库", "Code Snippet Library",
            detailZH: "浏览/搜索内置与自建片段，点按插入光标处；可新建、收藏、导入导出 .codesnippet",
            detailEN: "Browse built-in and custom snippets and insert at the cursor; create, favorite, import/export .codesnippet",
            category: .editing,
            shortcut: MXShortcut([.command, .shift], .character("l")),
            keywords: ["snippets", "library", "pianduan", "片段", "模板"],
            systemImage: "curlybraces",
            requirements: [.editableFile]),
        cmd(.createSnippetFromSelection, "将选区存为代码片段",
            "Create Snippet from Selection",
            detailZH: "选中代码（或光标行）存入片段库，之后可从库里或补全插入",
            detailEN: "Save the selection (or cursor line) as a snippet for later insertion",
            category: .editing,
            keywords: ["snippet", "create", "pianduan", "存为片段"],
            systemImage: "plus.square.on.square",
            requirements: [.editableFile]),
        cmd(.nextSnippetPlaceholder, "下一个片段占位符",
            "Next Snippet Placeholder",
            detailZH: "跳到下一个 <#占位符#> 并选中（选区正好是占位符时按 Tab 也可以）",
            detailEN: "Jump to and select the next <#placeholder#> (Tab also works while a placeholder is selected)",
            category: .editing,
            keywords: ["placeholder", "zhanweifu", "占位符"],
            systemImage: "text.cursor",
            requirements: [.editableFile]),
        cmd(.toggleBreakpoint, "在光标行切换断点", "Toggle Breakpoint",
            category: .editing,
            shortcut: MXShortcut([.command], .character("\\")),
            keywords: ["breakpoint", "duandian", "断点"],
            systemImage: "bookmark.fill",
            requirements: [.editableFile]),

        // MARK: 代码折叠
        cmd(.foldCurrentBlock, "折叠当前代码块", "Fold Current Block",
            category: .folding,
            shortcut: MXShortcut([.option, .command], .leftArrow),
            keywords: ["fold", "zhedie"],
            systemImage: "chevron.up.chevron.down",
            requirements: [.editableFile, .codeFile]),
        cmd(.unfoldCurrentBlock, "展开当前代码块", "Unfold Current Block",
            category: .folding,
            shortcut: MXShortcut([.option, .command], .rightArrow),
            keywords: ["unfold", "zhankai"],
            systemImage: "arrow.up.and.down",
            requirements: [.editableFile, .codeFile]),
        cmd(.foldAllBlocks, "全部折叠", "Fold All",
            category: .folding,
            shortcut: MXShortcut([.option, .shift, .command], .leftArrow),
            keywords: ["fold all", "quanbu zhedie"],
            systemImage: "rectangle.compress.vertical",
            requirements: [.editableFile, .codeFile]),
        cmd(.unfoldAllBlocks, "全部展开", "Unfold All",
            category: .folding,
            shortcut: MXShortcut([.option, .shift, .command], .rightArrow),
            keywords: ["unfold all", "quanbu zhankai"],
            systemImage: "rectangle.expand.vertical",
            requirements: [.editableFile, .codeFile]),

        // MARK: 构建与调试
        cmd(.run, "运行", "Run",
            detailZH: "保存全部后跑构建流水线（当前版本暂不支持本机编译出 IPA）",
            detailEN: "Save all, then run the build pipeline (local IPA builds are not available in this version yet)",
            category: .buildDebug,
            shortcut: MXShortcut([.command], .character("r")),
            keywords: ["run", "yunxing", "构建", "编译"],
            systemImage: "play.fill",
            requirements: [.workspace, .project, .buildIdle]),
        cmd(.archive, "Archive 归档", "Archive",
            detailZH: "用 Archive 配置构建并组装 .xcarchive，可导出 IPA/ZIP",
            detailEN: "Build with the Archive configuration into an "
                + ".xcarchive; export IPA/ZIP from the Build page",
            category: .buildDebug,
            keywords: ["archive", "guidang", "归档", "xcarchive",
                       "导出", "export", "ipa"],
            systemImage: "archivebox",
            requirements: [.workspace, .project, .buildIdle]),
        cmd(.stop, "停止", "Stop",
            detailZH: "取消构建并停止调试会话",
            detailEN: "Cancel build and stop the debug session",
            category: .buildDebug,
            shortcut: MXShortcut([.command], .character(".")),
            keywords: ["stop", "tingzhi"],
            systemImage: "stop.fill",
            requirements: [.workspace, .buildActive]),
        cmd(.debugStart, "启动调试会话", "Start Debug Session",
            category: .buildDebug,
            keywords: ["debug", "tiaoshi", "调试"],
            systemImage: "ant",
            requirements: [.workspace, .project, .debugCanStart]),
        cmd(.debugPause, "暂停调试", "Pause Debugger",
            category: .buildDebug,
            keywords: ["pause", "zanting"],
            systemImage: "pause.fill",
            requirements: [.workspace, .debugRunning]),
        cmd(.debugContinue, "继续调试", "Continue Debugger",
            category: .buildDebug,
            shortcut: MXShortcut([.control, .command], .character("y")),
            keywords: ["continue", "jixu"],
            systemImage: "play.circle",
            requirements: [.workspace, .debugPaused]),
        cmd(.debugStepOver, "单步跳过", "Step Over",
            category: .buildDebug,
            keywords: ["step over", "danbu"],
            systemImage: "arrow.turn.down.right",
            requirements: [.workspace, .debugPaused]),
        cmd(.debugStepInto, "单步进入", "Step Into",
            category: .buildDebug,
            keywords: ["step into", "danbu"],
            systemImage: "arrow.down.to.line",
            requirements: [.workspace, .debugPaused]),
        cmd(.debugStepOut, "单步跳出", "Step Out",
            category: .buildDebug,
            keywords: ["step out", "danbu"],
            systemImage: "arrow.up.to.line",
            requirements: [.workspace, .debugPaused]),

        // MARK: 视图
        cmd(.toggleSplit, "开 / 关分屏编辑", "Toggle Split Editor",
            detailZH: "副窗格默认打开当前文件对照两处",
            detailEN: "Secondary pane opens the current file by default",
            category: .view,
            shortcut: MXShortcut([.option, .command], .returnKey),
            keywords: ["split", "fenping", "分屏"],
            systemImage: "rectangle.split.2x1",
            requirements: [.workspace, .project]),
        cmd(.splitSideBySide, "左右分屏", "Split Side by Side",
            category: .view,
            keywords: ["split", "zuoyou fenping"],
            systemImage: "rectangle.split.2x1",
            requirements: [.workspace, .project]),
        cmd(.splitStacked, "上下分屏", "Split Stacked",
            category: .view,
            keywords: ["split", "shangxia fenping"],
            systemImage: "rectangle.split.1x2",
            requirements: [.workspace, .project]),
        cmd(.swapPanes, "交换主副窗格", "Swap Panes",
            category: .view,
            keywords: ["swap panes", "jiaohuan chuangge"],
            systemImage: "arrow.left.arrow.right",
            requirements: [.workspace, .split]),
        cmd(.toggleSplitAxis, "切换分屏方向", "Toggle Split Direction",
            detailZH: "左右 ↔ 上下",
            detailEN: "Side by side ↔ stacked",
            category: .view,
            keywords: ["split direction", "fenping fangxiang"],
            systemImage: "rectangle.split.1x2",
            requirements: [.workspace, .split]),
        cmd(.toggleConsole, "显示 / 隐藏控制台", "Toggle Console",
            detailZH: "底部变量 + 控制台 + LLDB 输入区",
            detailEN: "Variables, console and LLDB input area",
            category: .view,
            shortcut: MXShortcut([.command, .shift], .character("y")),
            keywords: ["console", "kongzhitai", "控制台"],
            systemImage: "terminal",
            requirements: [.workspace]),
        cmd(.toggleNavigator, "显示 / 隐藏导航器", "Toggle Navigator",
            detailZH: "左侧文件树栏",
            detailEN: "File tree column",
            category: .view,
            shortcut: MXShortcut([.command], .character("0")),
            keywords: ["navigator", "daohangqi", "文件树", "侧边栏"],
            systemImage: "sidebar.left",
            requirements: [.workspace, .navigatorToggleable]),
        cmd(.toggleInspector, "检查器", "Inspector",
            detailZH: "文件 / 签名 / 调试 / 构建 / 诊断页签",
            detailEN: "File / signing / debug / build / diagnostics tabs",
            category: .view,
            shortcut: MXShortcut([.option, .command], .character("0")),
            keywords: ["inspector", "jianchaqi", "检查器"],
            systemImage: "sidebar.right",
            requirements: [.workspace, .inspectorToggleable]),
        cmd(.previewEditorOnly, "预览：仅编辑", "Preview: Editor Only",
            category: .view,
            keywords: ["preview", "yulan"],
            systemImage: "pencil",
            requirements: [.editableFile, .previewable]),
        cmd(.previewSplit, "预览：编辑 + 预览分屏", "Preview: Split",
            detailZH: "本地解释渲染子集，非编译运行",
            detailEN: "Local interpreted subset, not compiled",
            category: .view,
            keywords: ["preview", "yulan fenping"],
            systemImage: "rectangle.split.2x1",
            requirements: [.editableFile, .previewable]),
        cmd(.previewOnly, "预览：仅预览", "Preview: Preview Only",
            detailZH: "本地解释渲染子集，非编译运行",
            detailEN: "Local interpreted subset, not compiled",
            category: .view,
            keywords: ["preview", "yulan"],
            systemImage: "eye",
            requirements: [.editableFile, .previewable]),
    ]

    public static func command(for id: MXCommandID) -> MXCommand? {
        all.first { $0.id == id }
    }

    /// 快捷键冲突：同一组合键绑了多条命令的组。
    /// 注册表自检用，正常应为空——总览里一键两义会误导用户。
    public static func shortcutConflicts() -> [[MXCommand]] {
        var byShortcut: [MXShortcut: [MXCommand]] = [:]
        for command in all {
            guard let shortcut = command.shortcut else { continue }
            byShortcut[shortcut, default: []].append(command)
        }
        return byShortcut.values
            .filter { $0.count > 1 }
            .sorted { ($0.first?.id.rawValue ?? "") < ($1.first?.id.rawValue ?? "") }
    }

    // MARK: 搜索与排序

    /// 模糊匹配打分：nil 表示不匹配。分值只用于相对排序：
    /// 全等 > 前缀 > 词首 > 子串 > 子序列（连续命中加分）。
    public static func fuzzyScore(query: String, in candidate: String) -> Int? {
        let needle = query.lowercased()
            .trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return 0 }
        let haystack = candidate.lowercased()
        if haystack == needle { return 1000 }
        if haystack.hasPrefix(needle) {
            return 800 - min(50, haystack.count - needle.count)
        }
        // 词首命中：按非字母数字切词，任一词以查询开头。
        let words = haystack.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(needle) }) {
            return 650
        }
        if let range = haystack.range(of: needle) {
            let offset = haystack.distance(
                from: haystack.startIndex, to: range.lowerBound
            )
            return 500 - min(100, offset)
        }
        // 子序列：查询字符按序出现在候选里（如 "rnm" → "Rename"）。
        var score = 200
        var searchStart = haystack.startIndex
        var previousMatchedIndex: String.Index?
        for character in needle {
            guard character != " " else { continue }
            guard let found = haystack[searchStart...]
                .firstIndex(of: character) else { return nil }
            if let previousMatchedIndex,
               haystack.index(after: previousMatchedIndex) == found {
                score += 10  // 连续命中更像真匹配
            }
            if found == haystack.startIndex { score += 20 }
            previousMatchedIndex = found
            searchStart = haystack.index(after: found)
            if searchStart == haystack.endIndex {
                // 候选已耗尽：查询还剩字符则不匹配，
                // 恰好用完则成功（循环自然结束）。
                continue
            }
        }
        return score
    }

    /// 一条命令对查询的得分：标题权重最高，其次别名、
    /// 快捷键文本、分类名。任一字段命中即算匹配。
    public static func score(query: String, for command: MXCommand) -> Int? {
        let fields: [(String, Int)] = [
            (command.titleZH, 60),
            (command.titleEN, 60),
            (command.keywords.joined(separator: " "), 30),
            (command.shortcut?.searchText ?? "", 20),
            (command.category.title(chinese: true), 0),
            (command.category.title(chinese: false), 0),
            (command.detailZH, 0),
            (command.detailEN, 0),
        ]
        var best: Int?
        for (field, bonus) in fields where !field.isEmpty {
            if let fieldScore = fuzzyScore(query: query, in: field) {
                best = max(best ?? Int.min, fieldScore + bonus)
            }
        }
        // 快捷键按词匹配，不要求词序（"cmd shift p" 匹配
        // "⇧⌘P shift command cmd ⌘ P"），避免长英文详情靠
        // 子序列意外胜出。
        if let shortcutText = command.shortcut?.searchText {
            let queryTokens = query.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            let shortcutTokens = Set(
                shortcutText.lowercased()
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(String.init)
            )
            if queryTokens.count > 1,
               queryTokens.allSatisfy({ shortcutTokens.contains($0) }) {
                best = max(best ?? Int.min, 760 + 20)
            }
        }
        return best
    }

    /// 命令面板搜索：空查询返回登记顺序全部命令；
    /// 有查询按（可用优先、得分、分类、登记顺序）排序，
    /// 不可用命令不藏、排后面并由 UI 显示原因，
    /// 回车执行的第一条因此总是可用的。
    public static func search(
        query: String, context: MXCommandContext
    ) -> [MXCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return all }
        let scored: [(command: MXCommand, score: Int, index: Int)] =
            all.enumerated().compactMap { index, command in
                guard let score = score(query: trimmed, for: command)
                else { return nil }
                return (command, score, index)
            }
        return scored.sorted { lhs, rhs in
            let lhsAvailable = lhs.command.isAvailable(in: context)
            let rhsAvailable = rhs.command.isAvailable(in: context)
            if lhsAvailable != rhsAvailable { return lhsAvailable }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.command.category.sortOrder
                != rhs.command.category.sortOrder {
                return lhs.command.category.sortOrder
                    < rhs.command.category.sortOrder
            }
            return lhs.index < rhs.index
        }.map(\.command)
    }

    /// 快捷键总览分组：分类顺序固定，组内登记顺序；
    /// 有查询时只留命中的命令，空分类不出现。
    public static func groupedForOverview(
        query: String
    ) -> [MXCommandGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return MXCommandCategory.allCases.compactMap { category in
            let commands = all.filter { command in
                command.category == category
                    && (trimmed.isEmpty
                        || score(query: trimmed, for: command) != nil)
            }
            return commands.isEmpty
                ? nil
                : MXCommandGroup(category: category, commands: commands)
        }
    }
}

// MARK: - 最近使用

/// 最近执行的命令（命令面板空查询时置顶）。
/// meta 命令（打开面板自身）不记录；上限 8 条；
/// UserDefaults 持久化，旧版本遗留的未知 id 加载时丢弃。
public struct MXCommandRecents: Equatable {
    public static let maxCount = 8
    public static let defaultsKey = "mx.commandPalette.recents.v1"

    public private(set) var ids: [MXCommandID]

    public init(ids: [MXCommandID] = []) {
        var seen: Set<MXCommandID> = []
        self.ids = ids.filter {
            !$0.isMeta && seen.insert($0).inserted
        }.prefix(Self.maxCount).map { $0 }
    }

    public mutating func record(_ id: MXCommandID) {
        guard !id.isMeta else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.maxCount {
            ids.removeLast(ids.count - Self.maxCount)
        }
    }

    /// 最近命令（登记表里查得到的才返回）。
    public var commands: [MXCommand] {
        ids.compactMap { MXCommandRegistry.command(for: $0) }
    }

    public static func load(
        from defaults: UserDefaults = .standard
    ) -> MXCommandRecents {
        let raw = defaults.stringArray(forKey: defaultsKey) ?? []
        return MXCommandRecents(
            ids: raw.compactMap(MXCommandID.init(rawValue:))
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(ids.map(\.rawValue), forKey: Self.defaultsKey)
    }
}

// MARK: - 快速打开文件

/// ⌘⇧O 文件模糊匹配：文件名命中权重高于路径命中，
/// 同分按路径短者优先（更接近根目录的同名文件先出）。
public enum MXQuickOpen {

    /// 返回命中的下标（已排序、已截断到 limit）。
    /// 空查询返回原顺序前 limit 个。
    public static func rank(
        paths: [String], query: String, limit: Int = 50
    ) -> [Int] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return Array(paths.indices.prefix(max(0, limit)))
        }
        let scored: [(index: Int, score: Int)] =
            paths.enumerated().compactMap { index, path in
                let name = (path as NSString).lastPathComponent
                let nameScore = MXCommandRegistry.fuzzyScore(
                    query: trimmed, in: name
                ).map { $0 * 2 }
                let pathScore = MXCommandRegistry.fuzzyScore(
                    query: trimmed, in: path
                )
                guard let best = [nameScore, pathScore]
                    .compactMap({ $0 }).max() else { return nil }
                return (index, best)
            }
        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let lhsPath = paths[lhs.index]
            let rhsPath = paths[rhs.index]
            if lhsPath.count != rhsPath.count {
                return lhsPath.count < rhsPath.count
            }
            return lhsPath < rhsPath
        }.prefix(max(0, limit)).map(\.index)
    }
}

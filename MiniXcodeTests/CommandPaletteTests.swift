import XCTest
@testable import MiniXcode

/// 命令面板 / 键盘快捷键总览的功能测试。
/// 注册表是单一数据源：这里锁住「每条命令登记恰好一次、
/// 快捷键不冲突、搜索排序稳定、不可用原因对得上」，
/// 总览显示与真实绑定同源由 mxKeyboardShortcut 保证，
/// 视图层分发穷举 switch 保证每条命令都有真实动作。
final class CommandPaletteTests: XCTestCase {

    private var fullContext: MXCommandContext {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        context.hasFile = true
        context.hasEditableFile = true
        context.isSwiftFile = true
        context.isCodeFile = true
        context.isFormattableFile = true
        context.supportsLineComments = true
        context.isCurrentFileDirty = true
        context.hasAnyDirtyFile = true
        context.isBuildIdle = true
        context.canStartDebug = true
        context.isSplit = true
        context.hasMultipleTabs = true
        context.supportsMultipleScenes = true
        context.isPreviewable = true
        context.isNavigatorToggleable = true
        context.isInspectorToggleable = true
        return context
    }

    // MARK: - 注册表完整性

    func testEveryCommandIDRegisteredExactlyOnce() {
        let registered = MXCommandRegistry.all.map(\.id)
        XCTAssertEqual(registered.count, MXCommandID.allCases.count)
        XCTAssertEqual(Set(registered), Set(MXCommandID.allCases))
        for id in MXCommandID.allCases {
            XCTAssertNotNil(
                MXCommandRegistry.command(for: id),
                "\(id) 未登记"
            )
        }
    }

    func testNoShortcutConflicts() {
        let conflicts = MXCommandRegistry.shortcutConflicts()
        XCTAssertTrue(
            conflicts.isEmpty,
            "快捷键冲突：\(conflicts.map { $0.map(\.id.rawValue) })"
        )
    }

    func testCommandTitlesAndDetailsBilingual() {
        for command in MXCommandRegistry.all {
            XCTAssertFalse(command.titleZH.isEmpty, "\(command.id)")
            XCTAssertFalse(command.titleEN.isEmpty, "\(command.id)")
            // 副标题要么双语都有，要么都没有，不半截本地化。
            XCTAssertEqual(
                command.detailZH.isEmpty, command.detailEN.isEmpty,
                "\(command.id) 副标题双语不一致"
            )
            XCTAssertFalse(command.systemImage.isEmpty, "\(command.id)")
        }
    }

    func testEditorCommandsRequireEditableFile() {
        // 编辑器命令路由到活动窗格 EditorView，非文本文件
        // （.xcassets/Info.plist/文案表）必须置灰，不能点了没反应。
        for command in MXCommandRegistry.all
        where command.id.isEditorCommand {
            XCTAssertTrue(
                command.requirements.contains(.editableFile),
                "\(command.id) 缺 editableFile 条件"
            )
        }
    }

    func testMetaCommandsHaveShortcutsAndSkipRecents() {
        for id in [MXCommandID.commandPalette, .quickOpenFile,
                   .shortcutOverview] {
            XCTAssertTrue(id.isMeta)
            XCTAssertNotNil(
                MXCommandRegistry.command(for: id)?.shortcut,
                "\(id) 应有快捷键"
            )
        }
    }

    // MARK: - 快捷键显示

    func testShortcutDisplayOrderAndCaps() {
        let palette = MXCommandRegistry.command(for: .commandPalette)
        XCTAssertEqual(palette?.shortcut?.displayText, "⇧⌘P")
        XCTAssertEqual(palette?.shortcut?.displayCaps, ["⇧", "⌘", "P"])

        let foldAll = MXCommandRegistry.command(for: .foldAllBlocks)
        XCTAssertEqual(foldAll?.shortcut?.displayText, "⌥⇧⌘←")

        let quickHelp = MXCommandRegistry.command(for: .quickHelp)
        XCTAssertEqual(quickHelp?.shortcut?.displayText, "⌃⌘?")

        let dismiss = MXCommandRegistry.command(for: .dismissCompletion)
        XCTAssertEqual(dismiss?.shortcut?.displayText, "Esc")
        XCTAssertEqual(dismiss?.shortcut?.spokenText, "Escape")

        let completion = MXCommandRegistry.command(for: .showCompletion)
        XCTAssertEqual(completion?.shortcut?.displayText, "⌃Space")
        XCTAssertEqual(
            completion?.shortcut?.spokenText, "Control Space"
        )
    }

    func testExistingShortcutsUnchanged() {
        // 本次改造前已有的快捷键不能被注册表改掉，
        // 用户肌肉记忆与 README 写的键保持一致。
        let expected: [MXCommandID: String] = [
            .findInFile: "⌘F",
            .findNext: "⌘G",
            .findPrevious: "⇧⌘G",
            .goToLine: "⌘L",
            .goToDefinition: "⌃⌘J",
            .addDocComment: "⌥⌘/",
            .quickHelp: "⌃⌘?",
            .renameSymbol: "⌃⌘E",
            .extractMethod: "⌥⌘M",
            .showCompletion: "⌃Space",
            .foldCurrentBlock: "⌥⌘←",
            .unfoldCurrentBlock: "⌥⌘→",
            .foldAllBlocks: "⌥⇧⌘←",
            .unfoldAllBlocks: "⌥⇧⌘→",
            .toggleSplit: "⌥⌘↩",
            .fileOutline: "⌃⌘O",
            .projectSearch: "⇧⌘F",
        ]
        for (id, display) in expected {
            XCTAssertEqual(
                MXCommandRegistry.command(for: id)?.shortcut?.displayText,
                display, "\(id)"
            )
        }
    }

    // MARK: - 模糊匹配与搜索

    func testFuzzyScoreLevels() {
        XCTAssertEqual(
            MXCommandRegistry.fuzzyScore(query: "save", in: "Save"), 1000
        )
        let prefix = MXCommandRegistry.fuzzyScore(
            query: "save", in: "Save All"
        )
        let substring = MXCommandRegistry.fuzzyScore(
            query: "save", in: "Autosave"
        )
        let subsequence = MXCommandRegistry.fuzzyScore(
            query: "sv", in: "Save"
        )
        XCTAssertNotNil(prefix)
        XCTAssertNotNil(substring)
        XCTAssertNotNil(subsequence)
        XCTAssertGreaterThan(prefix!, substring!)
        XCTAssertGreaterThan(substring!, subsequence!)
        XCTAssertNil(MXCommandRegistry.fuzzyScore(
            query: "xyz", in: "Save"
        ))
        XCTAssertEqual(
            MXCommandRegistry.fuzzyScore(query: "  ", in: "Save"), 0
        )
    }

    func testSearchByChineseEnglishPinyinAndShortcut() {
        let context = fullContext
        XCTAssertEqual(
            MXCommandRegistry.search(query: "保存当前", context: context)
                .first?.id,
            .saveFile
        )
        XCTAssertEqual(
            MXCommandRegistry.search(query: "rename", context: context)
                .first?.id,
            .renameSymbol
        )
        XCTAssertEqual(
            MXCommandRegistry.search(query: "baocun", context: context)
                .first?.id,
            .saveFile
        )
        XCTAssertEqual(
            MXCommandRegistry.search(query: "⇧⌘P", context: context)
                .first?.id,
            .commandPalette
        )
        XCTAssertEqual(
            MXCommandRegistry.search(query: "cmd shift p", context: context)
                .first?.id,
            .commandPalette
        )
        XCTAssertEqual(
            MXCommandRegistry.search(query: "⌘S", context: context)
                .first?.id,
            .saveFile
        )
    }

    func testSearchEmptyReturnsAllAndNoMatchReturnsEmpty() {
        XCTAssertEqual(
            MXCommandRegistry.search(query: "", context: fullContext)
                .map(\.id),
            MXCommandRegistry.all.map(\.id)
        )
        XCTAssertTrue(
            MXCommandRegistry.search(
                query: "不存在的命令xyz", context: fullContext
            ).isEmpty
        )
    }

    func testSearchAvailableBeforeUnavailable() {
        // 没有项目时「运行」不可用：搜「运行」它仍出现
        // （不藏），但排在可用命令之后且带原因，
        // 回车执行的第一条因此总是可用的。
        var context = fullContext
        context.hasProject = false
        let results = MXCommandRegistry.search(
            query: "运行", context: context
        )
        let runIndex = results.firstIndex { $0.id == .run }
        XCTAssertNotNil(runIndex)
        if let runIndex, runIndex > 0 {
            XCTAssertTrue(
                results[..<runIndex].allSatisfy {
                    $0.isAvailable(in: context)
                }
            )
        }
        let run = MXCommandRegistry.command(for: .run)
        XCTAssertEqual(
            run?.unmetRequirement(in: context), .project
        )
    }

    // MARK: - 可用条件

    func testAvailabilityReasons() {
        // 空上下文：保存先报「先打开文件」而不是「没有未保存改动」，
        // 原因按根本程度排序。
        let empty = MXCommandContext()
        XCTAssertEqual(
            MXCommandRegistry.command(for: .saveFile)?
                .unmetRequirement(in: empty),
            .file
        )
        // 单文件窗口：工作区专属命令报窗口原因，
        // 编辑器命令在 Swift 文件上可用。
        var fileWindow = fullContext
        fileWindow.isWorkspace = false
        XCTAssertEqual(
            MXCommandRegistry.command(for: .openGit)?
                .unmetRequirement(in: fileWindow),
            .workspace
        )
        XCTAssertTrue(
            MXCommandRegistry.command(for: .renameSymbol)?
                .isAvailable(in: fileWindow) == true
        )
        // 文件干净时保存不可用且原因准确。
        var clean = fullContext
        clean.isCurrentFileDirty = false
        XCTAssertEqual(
            MXCommandRegistry.command(for: .saveFile)?
                .unmetRequirement(in: clean),
            .dirtyFile
        )
        // 构建中运行不可用、停止可用；空闲时反过来。
        var building = fullContext
        building.isBuildIdle = false
        building.isBuildActive = true
        XCTAssertEqual(
            MXCommandRegistry.command(for: .run)?
                .unmetRequirement(in: building),
            .buildIdle
        )
        XCTAssertTrue(
            MXCommandRegistry.command(for: .stop)?
                .isAvailable(in: building) == true
        )
        XCTAssertEqual(
            MXCommandRegistry.command(for: .stop)?
                .unmetRequirement(in: fullContext),
            .buildActive
        )
    }

    func testEveryRequirementHasReason() {
        for requirement in MXCommandRequirement.allCases {
            XCTAssertFalse(
                requirement.unmetReason(chinese: true).isEmpty,
                "\(requirement)"
            )
            XCTAssertFalse(
                requirement.unmetReason(chinese: false).isEmpty,
                "\(requirement)"
            )
        }
    }

    // MARK: - 总览分组

    func testOverviewGroupingOrderAndFilter() {
        let groups = MXCommandRegistry.groupedForOverview(query: "")
        XCTAssertEqual(
            groups.map(\.category), MXCommandCategory.allCases
        )
        XCTAssertEqual(
            groups.flatMap(\.commands).count,
            MXCommandRegistry.all.count
        )
        for group in groups {
            XCTAssertTrue(group.commands.allSatisfy {
                $0.category == group.category
            })
        }
        let filtered = MXCommandRegistry.groupedForOverview(query: "折叠")
        XCTAssertEqual(filtered.map(\.category), [.folding])
        XCTAssertEqual(filtered.first?.commands.count, 4)
        XCTAssertTrue(
            MXCommandRegistry.groupedForOverview(query: "xyz不存在")
                .isEmpty
        )
    }

    // MARK: - 最近使用

    func testRecentsDedupeCapAndMetaExclusion() {
        var recents = MXCommandRecents()
        recents.record(.saveFile)
        recents.record(.run)
        recents.record(.saveFile)
        XCTAssertEqual(recents.ids, [.saveFile, .run])
        recents.record(.commandPalette)
        recents.record(.shortcutOverview)
        XCTAssertEqual(recents.ids, [.saveFile, .run])

        var many = MXCommandRecents()
        for id in MXCommandID.allCases where !id.isMeta {
            many.record(id)
        }
        XCTAssertEqual(many.ids.count, MXCommandRecents.maxCount)
        XCTAssertEqual(
            many.ids.first,
            MXCommandID.allCases.last { !$0.isMeta }
        )
    }

    func testRecentsPersistenceRoundTripAndPrune() throws {
        let suite = "mx.tests.commandPalette.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var recents = MXCommandRecents()
        recents.record(.findInFile)
        recents.record(.run)
        recents.save(to: defaults)
        XCTAssertEqual(
            MXCommandRecents.load(from: defaults).ids,
            [.run, .findInFile]
        )

        // 旧版本遗留的未知 id 加载时丢弃，不崩不占位。
        defaults.set(
            ["run", "noSuchCommand", "commandPalette", "run"],
            forKey: MXCommandRecents.defaultsKey
        )
        XCTAssertEqual(
            MXCommandRecents.load(from: defaults).ids, [.run]
        )
    }

    // MARK: - 快速打开文件

    func testQuickOpenRanking() {
        let paths = [
            "Sources/App/ContentView.swift",
            "ContentView.swift",
            "Sources/Utils/ContentHelper.swift",
            "README.md",
            "Views/SettingsView.swift",
        ]
        // 文件名前缀命中优先，同名短路径优先。
        XCTAssertEqual(
            MXQuickOpen.rank(paths: paths, query: "ContentView"),
            [1, 0]
        )
        // 路径片段可搜。
        XCTAssertEqual(
            MXQuickOpen.rank(paths: paths, query: "Utils"),
            [2]
        )
        // 大小写不敏感 + 子序列。
        XCTAssertEqual(
            MXQuickOpen.rank(paths: paths, query: "readme"),
            [3]
        )
        XCTAssertTrue(
            MXQuickOpen.rank(paths: paths, query: "不存在").isEmpty
        )
        // 空查询原顺序、limit 截断。
        XCTAssertEqual(
            MXQuickOpen.rank(paths: paths, query: "", limit: 2),
            [0, 1]
        )
        XCTAssertEqual(
            MXQuickOpen.rank(paths: paths, query: "swift", limit: 2)
                .count,
            2
        )
    }
}

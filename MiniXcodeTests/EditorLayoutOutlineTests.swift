import XCTest
@testable import MiniXcode

/// 分屏编辑布局状态机 + 文件大纲/符号导航的功能测试。
/// 全部纯逻辑：布局是值语义变换，大纲来自 SymbolIndex
/// 单文件扫描，不连网不编译。
final class EditorLayoutOutlineTests: XCTestCase {

    // MARK: - 分屏状态机

    func testOpenSplitFocusesSecondaryAndKeepsTabs() {
        var layout = EditorLayoutState()
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertFalse(layout.isSplit)
        XCTAssertEqual(layout.activePane, .primary)

        layout.openSplit(fileID: a, axis: .sideBySide)
        XCTAssertTrue(layout.isSplit)
        XCTAssertEqual(layout.axis, .sideBySide)
        XCTAssertEqual(layout.activePane, .secondary)
        XCTAssertEqual(layout.secondary.fileID, a)
        XCTAssertEqual(layout.secondary.tabIDs, [a])

        // 已分屏时再开：换文件/方向，不丢已有标签。
        layout.openInSecondary(fileID: b)
        layout.openSplit(fileID: c, axis: .stacked)
        XCTAssertEqual(layout.axis, .stacked)
        XCTAssertEqual(layout.secondary.tabIDs, [a, b, c])
        XCTAssertEqual(layout.secondary.fileID, c)

        // 重复打开同一文件不重复加标签。
        layout.openInSecondary(fileID: a)
        XCTAssertEqual(layout.secondary.tabIDs, [a, b, c])
        XCTAssertEqual(layout.secondary.fileID, a)
    }

    func testFocusAndCloseSplit() {
        var layout = EditorLayoutState()
        // 未分屏时聚焦副窗格无效，活动窗格只能是主窗格。
        layout.focus(.secondary)
        XCTAssertEqual(layout.activePane, .primary)

        let a = UUID()
        layout.openSplit(fileID: a, axis: .sideBySide)
        layout.focus(.primary)
        XCTAssertEqual(layout.activePane, .primary)
        layout.focus(.secondary)
        XCTAssertEqual(layout.activePane, .secondary)

        layout.setSecondaryCurrentLine(42)
        layout.closeSplit()
        XCTAssertFalse(layout.isSplit)
        XCTAssertEqual(layout.activePane, .primary)
        XCTAssertNil(layout.secondary.fileID)
        XCTAssertTrue(layout.secondary.tabIDs.isEmpty)
        XCTAssertNil(layout.secondary.currentLine)
    }

    func testCloseSplitKeepingSecondary() {
        var layout = EditorLayoutState()
        XCTAssertNil(layout.closeSplitKeepingSecondary())

        let a = UUID(), b = UUID()
        layout.openSplit(fileID: a, axis: .stacked)
        layout.openInSecondary(fileID: b)
        layout.setSecondaryCurrentLine(7)
        let kept = layout.closeSplitKeepingSecondary()
        XCTAssertEqual(kept?.fileID, b)
        XCTAssertEqual(kept?.tabIDs, [a, b])
        XCTAssertEqual(kept?.currentLine, 7)
        XCTAssertFalse(layout.isSplit)
    }

    func testSecondaryTabsCloseAndCurrentLineReset() {
        var layout = EditorLayoutState()
        let a = UUID(), b = UUID(), c = UUID()
        layout.openSplit(fileID: a, axis: .sideBySide)
        layout.openInSecondary(fileID: b)
        layout.openInSecondary(fileID: c)
        layout.setSecondaryCurrentLine(10)

        // 关非当前标签：选中与光标行不变。
        layout.closeSecondaryTab(fileID: a)
        XCTAssertEqual(layout.secondary.fileID, c)
        XCTAssertEqual(layout.secondary.currentLine, 10)

        // 关当前标签：选中剩余最后一个，光标行清掉。
        layout.closeSecondaryTab(fileID: c)
        XCTAssertEqual(layout.secondary.fileID, b)
        XCTAssertNil(layout.secondary.currentLine)

        // 关到空：分屏保留，窗格为空等选文件。
        layout.closeSecondaryTab(fileID: b)
        XCTAssertNil(layout.secondary.fileID)
        XCTAssertTrue(layout.isSplit)

        // 切标签清光标行（旧文件的行号不能带过去）。
        layout.openInSecondary(fileID: a)
        layout.setSecondaryCurrentLine(3)
        layout.openInSecondary(fileID: b)
        XCTAssertNil(layout.secondary.currentLine)
        // 切回同一文件不重复加标签、光标行保留。
        layout.setSecondaryCurrentLine(5)
        layout.selectSecondaryTab(fileID: b)
        XCTAssertEqual(layout.secondary.currentLine, 5)
        XCTAssertEqual(layout.secondary.tabIDs, [a, b])
    }

    func testSwapPanesExchangesStateAndFocusFollowsContent() {
        var layout = EditorLayoutState()
        let primaryFile = UUID(), secondaryFile = UUID()
        // 未分屏不能交换。
        XCTAssertNil(layout.swapPanes(primary: EditorPaneState(
            fileID: primaryFile, tabIDs: [primaryFile], currentLine: 1
        )))

        layout.openSplit(fileID: secondaryFile, axis: .sideBySide)
        layout.setSecondaryCurrentLine(20)
        // 活动窗格在副窗格，交换后仍聚焦原副窗格那份内容，
        // 它现在到了主窗格，所以 activePane 变 primary。
        let newPrimary = layout.swapPanes(primary: EditorPaneState(
            fileID: primaryFile, tabIDs: [primaryFile], currentLine: 3
        ))
        XCTAssertEqual(newPrimary?.fileID, secondaryFile)
        XCTAssertEqual(newPrimary?.currentLine, 20)
        XCTAssertEqual(layout.secondary.fileID, primaryFile)
        XCTAssertEqual(layout.secondary.currentLine, 3)
        XCTAssertEqual(layout.activePane, .primary)
        XCTAssertTrue(layout.isSplit)
    }

    func testFractionClamping() {
        var layout = EditorLayoutState()
        XCTAssertEqual(layout.fraction, 0.5)
        layout.setFraction(0.65)
        XCTAssertEqual(layout.fraction, 0.65, accuracy: 0.0001)
        layout.setFraction(0.01)
        XCTAssertEqual(layout.fraction, EditorLayoutState.minFraction)
        layout.setFraction(0.99)
        XCTAssertEqual(layout.fraction, EditorLayoutState.maxFraction)
    }

    func testPruneAndReset() {
        var layout = EditorLayoutState()
        let a = UUID(), b = UUID(), gone = UUID()
        layout.openSplit(fileID: a, axis: .sideBySide)
        layout.openInSecondary(fileID: gone)
        layout.openInSecondary(fileID: b)
        layout.setSecondaryCurrentLine(9)

        // 删掉的不是当前文件：只清标签。
        layout.prune(validFileIDs: [a, b])
        XCTAssertEqual(layout.secondary.tabIDs, [a, b])
        XCTAssertEqual(layout.secondary.fileID, b)
        XCTAssertEqual(layout.secondary.currentLine, 9)

        // 当前文件被删：退到剩余标签，光标行清掉。
        layout.prune(validFileIDs: [a])
        XCTAssertEqual(layout.secondary.fileID, a)
        XCTAssertNil(layout.secondary.currentLine)

        // 全没了：窗格空、分屏保留。
        layout.prune(validFileIDs: [])
        XCTAssertNil(layout.secondary.fileID)
        XCTAssertTrue(layout.isSplit)

        layout.reset()
        XCTAssertFalse(layout.isSplit)
        XCTAssertEqual(layout.fraction, 0.5)
    }

    func testOpenInSecondaryOpensSplitWhenNeeded() {
        var layout = EditorLayoutState()
        let a = UUID()
        layout.openInSecondary(fileID: a)
        XCTAssertTrue(layout.isSplit)
        XCTAssertEqual(layout.secondary.fileID, a)
        XCTAssertEqual(layout.activePane, .secondary)
    }

    // MARK: - 文件大纲

    private let outlineSource = """
    import SwiftUI

    // MARK: - 主视图
    struct ContentView: View {
        @State private var count = 0
        var body: some View {
            let local = count + 1
            Text("\\(local)")
        }
        func increment() {
            // MARK: 函数内分组不进大纲
            count += 1
        }
    }

    extension ContentView {
        func reset() {}
    }

    struct Outer {
        struct Inner {
            var value = 1
        }
        var name = ""
    }

    enum Direction {
        case north, south
    }

    let topLevel = 1
    """

    private func outline() -> [OutlineNode] {
        FileOutline.build(
            path: "ContentView.swift", content: outlineSource
        )
    }

    func testOutlineTreeNestingAndExtensionSeparation() {
        let nodes = outline()
        let titles = nodes.map(\.entry.title)
        XCTAssertEqual(
            titles,
            ["主视图", "ContentView", "ContentView", "Outer",
             "Direction", "topLevel"]
        )
        // struct 与 extension 是两个独立节点，成员各归其位。
        let structNode = nodes[1]
        XCTAssertEqual(structNode.entry.symbol?.kind, .struct)
        XCTAssertEqual(
            structNode.children.map(\.entry.title),
            ["count", "body", "increment"]
        )
        let extensionNode = nodes[2]
        XCTAssertEqual(extensionNode.entry.symbol?.kind, .extension)
        XCTAssertEqual(
            extensionNode.children.map(\.entry.title), ["reset"]
        )
        // 嵌套类型与成员层级。
        let outer = nodes[3]
        XCTAssertEqual(
            outer.children.map(\.entry.title), ["Inner", "name"]
        )
        XCTAssertEqual(
            outer.children[0].children.map(\.entry.title), ["value"]
        )
        // enum case 进大纲。
        XCTAssertEqual(
            nodes[4].children.map(\.entry.title), ["north", "south"]
        )
        // 局部变量与函数内 MARK 不进大纲。
        let rows = FileOutline.visibleRows(nodes)
        XCTAssertFalse(rows.contains { $0.node.entry.title == "local" })
        XCTAssertFalse(rows.contains {
            $0.node.entry.title.contains("函数内")
        })
        // MARK 分组在顶层。
        XCTAssertTrue(nodes[0].entry.isMark)
        XCTAssertEqual(FileOutline.symbolCount(nodes), 14)
    }

    func testOutlineSymbolDepthAndContainerPath() {
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(
                path: "ContentView.swift", content: outlineSource
            )
        ])
        let value = index.symbols(named: "value").first
        XCTAssertEqual(value?.depth, 2)
        XCTAssertEqual(value?.containerPath, ["Outer", "Inner"])
        XCTAssertEqual(value?.isOutlineWorthy, true)

        let local = index.symbols(named: "local").first
        XCTAssertEqual(local?.depth, 2)
        XCTAssertEqual(local?.containerPath, ["ContentView"])
        XCTAssertEqual(local?.isOutlineWorthy, false)

        let top = index.symbols(named: "topLevel").first
        XCTAssertEqual(top?.depth, 0)
        XCTAssertEqual(top?.containerPath, [])
        XCTAssertEqual(top?.isOutlineWorthy, true)
    }

    func testOutlineMarkInsideType() {
        let source = """
        struct Settings {
            // MARK: - 外观
            var theme = "dark"
            // MARK: - 语言
            var locale = "zh"
        }
        """
        let nodes = FileOutline.build(path: "S.swift", content: source)
        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(
            nodes[0].children.map(\.entry.title),
            ["外观", "theme", "语言", "locale"]
        )
        XCTAssertTrue(nodes[0].children[0].entry.isMark)
    }

    func testOutlineNonSwiftAndEmpty() {
        XCTAssertTrue(FileOutline.build(
            path: "README.md", content: "struct Fake {}"
        ).isEmpty)
        XCTAssertTrue(FileOutline.build(
            path: "Empty.swift", content: "import Foundation\n"
        ).isEmpty)
        // 注释/字符串里的假声明不进大纲（SymbolIndex 遮罩）。
        let nodes = FileOutline.build(
            path: "A.swift",
            content: "// struct Fake {}\nlet s = \"struct AlsoFake {}\"\n"
        )
        XCTAssertEqual(nodes.map(\.entry.title), ["s"])
    }

    func testOutlineBreadcrumbChain() {
        let nodes = outline()
        // body 声明在第 6 行，体内第 8 行链为 ContentView › body。
        let chain = FileOutline.symbolChain(nodes, atLine: 8)
        XCTAssertEqual(chain.map(\.entry.title), ["ContentView", "body"])
        // increment 体内。
        XCTAssertEqual(
            FileOutline.symbolChain(nodes, atLine: 13)
                .map(\.entry.title),
            ["ContentView", "increment"]
        )
        // extension 成员链走 extension 节点。
        XCTAssertEqual(
            FileOutline.symbolChain(nodes, atLine: 17)
                .map(\.entry.title),
            ["ContentView", "reset"]
        )
        // 嵌套成员。
        XCTAssertEqual(
            FileOutline.symbolChain(nodes, atLine: 22)
                .map(\.entry.title),
            ["Outer", "Inner", "value"]
        )
        // import 区不在任何符号内。
        XCTAssertTrue(FileOutline.symbolChain(nodes, atLine: 1).isEmpty)
        // MARK 行本身不进链（分组不是作用域）。
        XCTAssertTrue(FileOutline.symbolChain(nodes, atLine: 3).isEmpty)
    }

    func testOutlineSearchAndFilter() {
        let nodes = outline()
        // 搜索名字（不分大小写），拍平按行号。
        let hits = FileOutline.search(nodes, query: "count")
        XCTAssertEqual(hits.map(\.node.entry.title), ["count"])
        XCTAssertEqual(hits.first?.depth, 0)
        // 搜容器名能找到成员。
        let innerHits = FileOutline.search(nodes, query: "inner")
        XCTAssertTrue(innerHits.contains {
            $0.node.entry.title == "value"
        })
        XCTAssertTrue(FileOutline.search(nodes, query: "不存在").isEmpty)
        XCTAssertTrue(FileOutline.search(nodes, query: "  ").isEmpty)

        // 类型筛选：只剩类型与 MARK，成员被剪掉。
        let types = FileOutline.filtered(nodes, filter: .types)
        let typeRows = FileOutline.visibleRows(types)
        XCTAssertFalse(typeRows.contains {
            $0.node.entry.title == "count"
        })
        XCTAssertTrue(typeRows.contains {
            $0.node.entry.title == "Inner"
        })
        XCTAssertTrue(typeRows.contains { $0.node.entry.isMark })

        // 成员筛选：类型祖先保留作路标，成员都在。
        let members = FileOutline.filtered(nodes, filter: .members)
        let memberRows = FileOutline.visibleRows(members)
        XCTAssertTrue(memberRows.contains {
            $0.node.entry.title == "count"
        })
        XCTAssertTrue(memberRows.contains {
            $0.node.entry.title == "ContentView"
        })
        // 搜索叠加筛选。
        XCTAssertTrue(FileOutline.search(
            nodes, query: "count", filter: .types
        ).isEmpty)
    }

    func testOutlineVisibleRowsCollapsed() {
        let nodes = outline()
        let all = FileOutline.visibleRows(nodes)
        XCTAssertEqual(all.count, 15) // 14 符号 + 1 MARK
        let structID = nodes[1].id
        let collapsed = FileOutline.visibleRows(
            nodes, collapsed: [structID]
        )
        XCTAssertEqual(collapsed.count, all.count - 3)
        XCTAssertFalse(collapsed.contains {
            $0.node.entry.title == "count"
        })
        let structRow = collapsed.first { $0.id == structID }
        XCTAssertEqual(structRow?.hasChildren, true)
        XCTAssertEqual(structRow?.isCollapsed, true)
        // depth 缩进层级。
        let valueRow = all.first { $0.node.entry.title == "value" }
        XCTAssertEqual(valueRow?.depth, 2)
    }

    func testOutlineUnclosedBodyStillUsable() {
        // 源码写一半（花括号未闭合）大纲不崩，声明照常出现。
        let source = "struct Draft {\n    var title = \"\"\n    func save() {\n"
        let nodes = FileOutline.build(path: "D.swift", content: source)
        XCTAssertTrue(nodes.contains { $0.entry.title == "Draft" })
        let rows = FileOutline.visibleRows(nodes)
        XCTAssertTrue(rows.contains { $0.node.entry.title == "title" })
        XCTAssertTrue(rows.contains { $0.node.entry.title == "save" })
    }
}

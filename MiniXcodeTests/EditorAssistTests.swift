import XCTest
@testable import MiniXcode

/// 编辑器辅助功能测试：代码折叠区域/投影映射、括号匹配高亮的
/// 配对判定、自动缩进编辑（回车/Tab/闭括号/case/退格）。
/// 全部走 EditorAssist 纯逻辑，偏移用子串定位避免手数。
final class EditorAssistTests: XCTestCase {

    private func offset(of needle: String, in text: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    private func cursor(after needle: String, in text: String) -> Int {
        offset(of: needle, in: text) + (needle as NSString).length
    }

    // MARK: - 括号匹配

    func testBracketPairNested() {
        let text = "func f() { g([1, 2]) }"
        // 光标在 [ 右侧，配到 ]。
        let match = EditorAssist.bracketMatch(
            in: text, cursorOffset: cursor(after: "[", in: text)
        )
        XCTAssertEqual(match, .pair(
            open: offset(of: "[", in: text),
            close: offset(of: "]", in: text)
        ))
        // 光标在 } 右侧（刚敲完），配到 {。
        let brace = EditorAssist.bracketMatch(
            in: text, cursorOffset: cursor(after: "}", in: text)
        )
        XCTAssertEqual(brace, .pair(
            open: offset(of: "{", in: text),
            close: offset(of: "}", in: text)
        ))
        // 光标在 { 左侧也配对（看右侧字符）。
        let before = EditorAssist.bracketMatch(
            in: text, cursorOffset: offset(of: "{", in: text)
        )
        XCTAssertEqual(before, brace)
    }

    func testBracketIgnoresStringsAndComments() {
        let text = "let s = \"{\" // }\nlet a = [1]"
        // 字符串/注释里的括号不进配对表。
        let pairs = EditorAssist.bracketPairs(in: text)
        XCTAssertNil(pairs[offset(of: "{", in: text)])
        XCTAssertNil(pairs[offset(of: "}", in: text)])
        XCTAssertEqual(
            pairs[offset(of: "[", in: text)],
            offset(of: "]", in: text)
        )
        // 光标挨着字符串里的 { 不高亮。
        XCTAssertNil(EditorAssist.bracketMatch(
            in: text, cursorOffset: cursor(after: "\"{", in: text)
        ))
    }

    func testBracketUnmatchedAndMismatchRecovery() {
        let open = "func f() {"
        XCTAssertEqual(
            EditorAssist.bracketMatch(
                in: open, cursorOffset: cursor(after: "{", in: open)
            ),
            .unmatched(offset: offset(of: "{", in: open))
        )
        // ([)]：) 与栈顶 [ 不匹配记落单且不弹栈，] 仍与 [ 配对，
        // ( 落单。
        let text = "([)]"
        let pairs = EditorAssist.bracketPairs(in: text)
        XCTAssertEqual(pairs[1], 3)
        XCTAssertEqual(pairs[3], 1)
        XCTAssertNil(pairs[0])
        XCTAssertNil(pairs[2])
        XCTAssertEqual(
            EditorAssist.bracketMatch(in: text, cursorOffset: 3),
            .unmatched(offset: 2)
        )
    }

    func testBracketNotAdjacentReturnsNil() {
        let text = "let value = Array<Int> ()"
        // 尖括号不算括号对（泛型与比较运算符无法区分）。
        XCTAssertNil(EditorAssist.bracketMatch(
            in: text, cursorOffset: cursor(after: ">", in: text)
        ))
        XCTAssertNil(EditorAssist.bracketMatch(
            in: text, cursorOffset: cursor(after: "value", in: text)
        ))
        XCTAssertNil(EditorAssist.bracketMatch(in: "", cursorOffset: 0))
    }

    // MARK: - 折叠区域

    private let nestedSource = """
    struct ContentView: View {
        var body: some View {
            VStack {
                Text("hi")
                Text("bye")
            }
        }
    }
    """

    func testFoldRegionsNested() {
        let regions = EditorAssist.foldRegions(in: nestedSource)
        XCTAssertEqual(regions.count, 3)
        XCTAssertEqual(regions.map(\.startLine), [1, 2, 3])
        XCTAssertEqual(regions.map(\.endLine), [8, 7, 6])
        XCTAssertEqual(regions.map(\.depth), [0, 1, 2])
        XCTAssertEqual(regions[0].hiddenLineCount, 6)
        XCTAssertEqual(regions[2].hiddenLineCount, 2)
    }

    func testFoldRegionsSkipEmptyAndMaskedBraces() {
        // 空块 {\n} 内部无行可藏，不可折；字符串/注释里的 { 不算。
        let text = """
        func empty() {
        }
        let s = "{"
        // {
        func real() {
            print(1)
            print(2)
        }
        """
        let regions = EditorAssist.foldRegions(in: text)
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].startLine, 5)
        XCTAssertEqual(regions[0].endLine, 8)
    }

    func testFoldRegionsElseChain() {
        let text = """
        if a {
            f()
            g()
        } else {
            h()
            i()
        }
        """
        let regions = EditorAssist.foldRegions(in: text)
        XCTAssertEqual(regions.map(\.startLine), [1, 4])
        XCTAssertEqual(regions.map(\.endLine), [4, 7])
        // 折第一块：头行与 } else { 收尾行都保留可见。
        XCTAssertEqual(
            EditorAssist.visibleLines(
                lineCount: 7, regions: regions, collapsed: [1]
            ),
            [1, 4, 5, 6, 7]
        )
    }

    func testVisibleLinesNestedCollapse() {
        let regions = EditorAssist.foldRegions(in: nestedSource)
        // 折最外层：只剩头行与收尾行。
        XCTAssertEqual(
            EditorAssist.visibleLines(
                lineCount: 8, regions: regions, collapsed: [1]
            ),
            [1, 8]
        )
        // 只折内层 VStack：其余行都在。
        XCTAssertEqual(
            EditorAssist.visibleLines(
                lineCount: 8, regions: regions, collapsed: [3]
            ),
            [1, 2, 3, 6, 7, 8]
        )
        // 失效头行号被清理，不误折。
        XCTAssertEqual(
            EditorAssist.prunedCollapsed([3, 99], regions: regions), [3]
        )
    }

    func testFoldTargetAndReveal() {
        let regions = EditorAssist.foldRegions(in: nestedSource)
        // 光标在 Text 行（第 4 行）：折最内层 VStack（头行 3）。
        XCTAssertEqual(
            EditorAssist.foldTarget(
                atLine: 4, regions: regions, collapsed: [], folding: true
            )?.startLine,
            3
        )
        // 光标在头行 2：折该行开的块。
        XCTAssertEqual(
            EditorAssist.foldTarget(
                atLine: 2, regions: regions, collapsed: [], folding: true
            )?.startLine,
            2
        )
        // 已折外层时光标在收尾行 8：展开目标是外层。
        XCTAssertEqual(
            EditorAssist.foldTarget(
                atLine: 8, regions: regions, collapsed: [1], folding: false
            )?.startLine,
            1
        )
        // 第 4 行被外层与 body 层藏住，揭示需展开两者。
        XCTAssertEqual(
            EditorAssist.collapsedHeadsHiding(
                line: 4, regions: regions, collapsed: [1, 2]
            ),
            [1, 2]
        )
        // 收尾行本身可见，不需要展开。
        XCTAssertEqual(
            EditorAssist.collapsedHeadsHiding(
                line: 8, regions: regions, collapsed: [1]
            ),
            []
        )
    }

    func testAdjustCollapsedAfterEdits() {
        let text = "import SwiftUI\n" + nestedSource
        // 在文件头插入一行：头行号整体 +1。
        XCTAssertEqual(
            EditorAssist.adjustCollapsed(
                [2], replacing: NSRange(location: 0, length: 0),
                with: "// header\n", in: text
            ),
            [3]
        )
        // 删掉第一行（含换行）：头行号 -1。
        let firstLineLength = offset(of: "\n", in: text) + 1
        XCTAssertEqual(
            EditorAssist.adjustCollapsed(
                [2],
                replacing: NSRange(location: 0, length: firstLineLength),
                with: "", in: text
            ),
            [1]
        )
        // 在折叠块内部改一行（行数不变）：头行不动。
        let inside = offset(of: "Text(\"hi\")", in: text)
        XCTAssertEqual(
            EditorAssist.adjustCollapsed(
                [2], replacing: NSRange(location: inside, length: 4),
                with: "Label", in: text
            ),
            [2]
        )
        // 在折叠块下方插入行：头行不动。
        XCTAssertEqual(
            EditorAssist.adjustCollapsed(
                [2],
                replacing: NSRange(
                    location: (text as NSString).length, length: 0
                ),
                with: "\n// tail", in: text
            ),
            [2]
        )
        // 删掉头行整行：记录丢弃。
        let headStart = offset(of: "struct", in: text)
        let headEnd = offset(of: "var body", in: text)
        XCTAssertEqual(
            EditorAssist.adjustCollapsed(
                [2],
                replacing: NSRange(
                    location: headStart, length: headEnd - headStart
                ),
                with: "", in: text
            ),
            []
        )
        // 在头行行首插入一行：头行被推下去，记录跟随。
        XCTAssertEqual(
            EditorAssist.adjustCollapsed(
                [2], replacing: NSRange(location: headStart, length: 0),
                with: "// note\n", in: text
            ),
            [3]
        )
    }

    // MARK: - 折叠投影映射

    func testProjectionDisplayAndOffsets() {
        let projection = EditorAssist.projection(
            text: nestedSource, collapsed: [3]
        )
        XCTAssertEqual(projection.visibleSourceLines, [1, 2, 3, 6, 7, 8])
        XCTAssertEqual(
            projection.displayText,
            """
            struct ContentView: View {
                var body: some View {
                    VStack { …
                    }
                }
            }
            """
        )
        XCTAssertFalse(projection.isIdentity)
        // 可见行偏移双向往返一致（第 6 行收尾 } 处）。
        let sourceOffset = offset(of: "        }\n    }", in: nestedSource)
        let displayOffset = projection.displayOffset(
            forSourceOffset: sourceOffset
        )
        XCTAssertNotNil(displayOffset)
        XCTAssertEqual(
            projection.sourceOffset(forDisplayOffset: displayOffset!),
            sourceOffset
        )
        XCTAssertEqual(projection.displayLine(forSourceLine: 6), 4)
        XCTAssertEqual(projection.sourceLine(forDisplayLine: 4), 6)
        // 被藏行：displayOffset 为 nil，nearest 钳到头行（第 3 行）行尾。
        let hiddenOffset = offset(of: "Text(\"hi\")", in: nestedSource)
        XCTAssertNil(projection.displayOffset(
            forSourceOffset: hiddenOffset
        ))
        let headEnd = offset(of: "VStack {", in: nestedSource)
            + ("VStack {" as NSString).length
        XCTAssertEqual(
            projection.nearestDisplayOffset(forSourceOffset: hiddenOffset),
            projection.displayOffset(forSourceOffset: headEnd)
        )
        // 被藏行内的查找匹配不映射（不高亮），可见行匹配正常映射。
        XCTAssertNil(projection.displayRange(
            forSourceRange: NSRange(location: hiddenOffset, length: 4)
        ))
        XCTAssertNotNil(projection.displayRange(
            forSourceRange: NSRange(location: sourceOffset, length: 1)
        ))
    }

    func testProjectionSourceRangeAcrossFold() {
        let projection = EditorAssist.projection(
            text: nestedSource, collapsed: [3]
        )
        // 显示坐标选中头行行尾到收尾行行首（含中间换行），
        // 映射回源码应包含被藏的两行（跨折叠删除语义）。
        let headDisplayEnd = projection.displayOffset(
            forSourceOffset: cursor(after: "VStack {", in: nestedSource)
        )!
        let closingDisplayStart = projection.displayOffset(
            forSourceOffset: offset(of: "        }\n    }", in: nestedSource)
        )!
        let sourceRange = projection.sourceRange(
            forDisplayRange: NSRange(
                location: headDisplayEnd,
                length: closingDisplayStart - headDisplayEnd
            )
        )
        let covered = (nestedSource as NSString).substring(with: sourceRange)
        XCTAssertTrue(covered.contains("Text(\"hi\")"))
        XCTAssertTrue(covered.contains("Text(\"bye\")"))
    }

    func testProjectionIdentity() {
        let projection = EditorAssist.projection(
            text: nestedSource, collapsed: []
        )
        XCTAssertTrue(projection.isIdentity)
        XCTAssertEqual(projection.displayText, nestedSource)
        XCTAssertEqual(projection.visibleSourceLines, Array(1...8))
        XCTAssertEqual(
            projection.displayOffset(forSourceOffset: 10), 10
        )
        XCTAssertEqual(
            projection.sourceOffset(forDisplayOffset: 10), 10
        )
    }

    // MARK: - 缩进单位推断

    func testIndentUnitDetection() {
        XCTAssertEqual(EditorAssist.indentUnit(in: ""), "    ")
        XCTAssertEqual(
            EditorAssist.indentUnit(in: "func f() {\n    g()\n}"), "    "
        )
        XCTAssertEqual(
            EditorAssist.indentUnit(in: "{\n  \"a\": 1,\n    \"b\": 2\n}"),
            "  "
        )
        XCTAssertEqual(
            EditorAssist.indentUnit(in: "func f() {\n\tg()\n\t\th()\n}"),
            "\t"
        )
    }

    // MARK: - 回车自动缩进

    func testNewlineInheritsIndent() {
        let text = "func f() {\n    let a = 1"
        let edit = EditorAssist.newlineEdit(
            in: text,
            selection: NSRange(
                location: (text as NSString).length, length: 0
            )
        )
        XCTAssertEqual(edit.applying(to: text), text + "\n    ")
        XCTAssertEqual(
            edit.selection.location,
            (text as NSString).length + 5
        )
    }

    func testNewlineAfterOpenerAddsLevel() {
        for opener in ["func f() {", "let a = [", "foo("] {
            let text = opener
            let edit = EditorAssist.newlineEdit(
                in: text,
                selection: NSRange(
                    location: (text as NSString).length, length: 0
                )
            )
            XCTAssertEqual(
                edit.applying(to: text), opener + "\n    ",
                "opener: \(opener)"
            )
        }
        // 行内括号净未闭合（续行参数）也加一级。
        let text = "    foo(first,"
        let edit = EditorAssist.newlineEdit(
            in: text,
            selection: NSRange(
                location: (text as NSString).length, length: 0
            )
        )
        XCTAssertEqual(edit.applying(to: text), text + "\n        ")
        // 字符串里的 { 不触发加级。
        let stringText = "    let s = \"{\""
        let stringEdit = EditorAssist.newlineEdit(
            in: stringText,
            selection: NSRange(
                location: (stringText as NSString).length, length: 0
            )
        )
        XCTAssertEqual(
            stringEdit.applying(to: stringText), stringText + "\n    "
        )
    }

    func testNewlineAfterCaseLabel() {
        let text = "switch x {\ncase .a:"
        let edit = EditorAssist.newlineEdit(
            in: text,
            selection: NSRange(
                location: (text as NSString).length, length: 0
            )
        )
        XCTAssertEqual(edit.applying(to: text), text + "\n    ")
    }

    func testNewlineExpandsBracketPair() {
        let text = "func f() {}"
        let edit = EditorAssist.newlineEdit(
            in: text,
            selection: NSRange(
                location: cursor(after: "{", in: text), length: 0
            )
        )
        XCTAssertEqual(
            edit.applying(to: text),
            "func f() {\n    \n}"
        )
        // 光标落在中间行缩进之后。
        XCTAssertEqual(
            edit.selection.location,
            cursor(after: "func f() {\n    ", in: "func f() {\n    \n}")
        )
        // 嵌套缩进：外层缩进保留。
        let nested = "struct A {\n    func f() {}"
        let nestedEdit = EditorAssist.newlineEdit(
            in: nested,
            selection: NSRange(
                location: cursor(after: "func f() {", in: nested),
                length: 0
            )
        )
        XCTAssertEqual(
            nestedEdit.applying(to: nested),
            "struct A {\n    func f() {\n        \n    }"
        )
    }

    func testNewlineAtLineStartAndSelection() {
        // 光标在缩进代码行首回车：上方插入空行，代码缩进不变。
        let text = "func f() {\n    g()\n}"
        let lineStart = offset(of: "    g()", in: text)
        let edit = EditorAssist.newlineEdit(
            in: text, selection: NSRange(location: lineStart, length: 0)
        )
        XCTAssertEqual(
            edit.applying(to: text),
            "func f() {\n\n    g()\n}"
        )
        // 选区替换：缩进按选区起点行算。
        let selected = EditorAssist.newlineEdit(
            in: text,
            selection: NSRange(
                location: offset(of: "g()", in: text), length: 3
            )
        )
        XCTAssertEqual(
            selected.applying(to: text),
            "func f() {\n    \n    \n}"
        )
    }

    // MARK: - 闭括号 / case 冒号对齐

    func testClosingBracketDedents() {
        let text = "func f() {\n        "
        let edit = EditorAssist.closingBracketEdit(
            in: text,
            selection: NSRange(
                location: (text as NSString).length, length: 0
            ),
            bracket: "}"
        )
        XCTAssertEqual(edit?.applying(to: text), "func f() {\n}")
        // 已对齐（缩进与开括号行一致）走默认插入。
        let aligned = "    if a {\n        f()\n    "
        XCTAssertNil(EditorAssist.closingBracketEdit(
            in: aligned,
            selection: NSRange(
                location: (aligned as NSString).length, length: 0
            ),
            bracket: "}"
        ))
        // 行上有代码不拦截。
        let coded = "func f() { g() "
        XCTAssertNil(EditorAssist.closingBracketEdit(
            in: coded,
            selection: NSRange(
                location: (coded as NSString).length, length: 0
            ),
            bracket: "}"
        ))
        // 闭圆括号对齐到开括号行。
        let paren = "foo(\n        a\n        "
        let parenEdit = EditorAssist.closingBracketEdit(
            in: paren,
            selection: NSRange(
                location: (paren as NSString).length, length: 0
            ),
            bracket: ")"
        )
        XCTAssertEqual(parenEdit?.applying(to: paren), "foo(\n        a\n)")
    }

    func testCaseColonDedents() {
        // switch 体内多缩了一级的 case，敲冒号时退回与 switch 齐平。
        let text = "switch x {\n    case .a"
        let edit = EditorAssist.caseColonEdit(
            in: text,
            selection: NSRange(
                location: (text as NSString).length, length: 0
            )
        )
        XCTAssertEqual(edit?.applying(to: text), "switch x {\ncase .a:")
        // 普通三目/字典冒号不拦截。
        let ternary = "let a = b ? c"
        XCTAssertNil(EditorAssist.caseColonEdit(
            in: ternary,
            selection: NSRange(
                location: (ternary as NSString).length, length: 0
            )
        ))
    }

    // MARK: - Tab / 退格

    func testTabInsertAndIndentSelection() {
        let text = "let a = 1"
        let insert = EditorAssist.tabEdit(
            in: text, selection: NSRange(location: 0, length: 0)
        )
        XCTAssertEqual(insert.applying(to: text), "    let a = 1")
        XCTAssertEqual(insert.selection.location, 4)

        // 多行选区整体右移，选区仍选中原代码；空行不加尾随空白。
        let multi = "a\n\nb\nc"
        let edit = EditorAssist.tabEdit(
            in: multi,
            selection: NSRange(location: 0, length: 4)
        )
        XCTAssertEqual(edit.applying(to: multi), "    a\n\n    b\nc")
        XCTAssertEqual(edit.selection, NSRange(location: 4, length: 8))

        // 选区恰好结束在行首：该行不算触及。
        let boundary = "a\nb"
        let boundaryEdit = EditorAssist.tabEdit(
            in: boundary, selection: NSRange(location: 0, length: 2)
        )
        XCTAssertEqual(boundaryEdit.applying(to: boundary), "    a\nb")
    }

    func testBackspaceDeletesIndentLevel() {
        let text = "func f() {\n        "
        let cursor = (text as NSString).length
        let edit = EditorAssist.backspaceEdit(
            in: text,
            deletingRange: NSRange(location: cursor - 1, length: 1)
        )
        XCTAssertEqual(edit?.applying(to: text), "func f() {\n    ")
        XCTAssertEqual(edit?.selection.location, cursor - 4)
        // 恰好一级缩进时整级删回行首。
        let shallow = "    x\n    "
        let shallowEdit = EditorAssist.backspaceEdit(
            in: shallow,
            deletingRange: NSRange(
                location: (shallow as NSString).length - 1, length: 1
            )
        )
        XCTAssertEqual(shallowEdit?.applying(to: shallow), "    x\n")
        // 一级多一个空格时只删那个空格，走默认删除。
        let uneven = "    x\n     "
        XCTAssertNil(EditorAssist.backspaceEdit(
            in: uneven,
            deletingRange: NSRange(
                location: (uneven as NSString).length - 1, length: 1
            )
        ))
        // 不在缩进里（删代码字符）不拦截。
        let coded = "let a = 1"
        XCTAssertNil(EditorAssist.backspaceEdit(
            in: coded,
            deletingRange: NSRange(
                location: (coded as NSString).length - 1, length: 1
            )
        ))
    }

    func testSupportsCodeAssist() {
        XCTAssertTrue(EditorAssist.supportsCodeAssist(
            fileExtension: "swift"
        ))
        XCTAssertTrue(EditorAssist.supportsCodeAssist(
            fileExtension: "JSON"
        ))
        XCTAssertFalse(EditorAssist.supportsCodeAssist(
            fileExtension: "md"
        ))
        XCTAssertFalse(EditorAssist.supportsCodeAssist(
            fileExtension: "txt"
        ))
    }
}

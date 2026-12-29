import XCTest
@testable import MiniXcode

/// 代码格式化测试：花括号语言重新缩进（switch case、成员链、
/// 续行、受保护行）、选区格式化、JSON 真解析美化保键序、
/// XML 标签行、Markdown 空白、设置持久化与命令登记。
/// 全部走 MXCodeFormatter 纯逻辑。
final class CodeFormatterTests: XCTestCase {

    private func format(
        _ text: String, ext: String = "swift",
        scope: MXCodeFormatScope = .document,
        cursor: NSRange? = nil,
        options: MXCodeFormatOptions = MXCodeFormatOptions()
    ) throws -> MXCodeFormatResult {
        try MXCodeFormatter.format(
            text: text, fileExtension: ext, scope: scope,
            cursor: cursor, options: options
        )
    }

    // MARK: - Swift 重新缩进

    func testBasicReindentAndFinalNewline() throws {
        let source = """
        struct A {
        var x: Int
            func f() {
        if x > 0 {
                    print(x)
        } else {
        print(0)
        }
            }
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        struct A {
            var x: Int
            func f() {
                if x > 0 {
                    print(x)
                } else {
                    print(0)
                }
            }
        }

        """)
        XCTAssertTrue(result.didChange)
        XCTAssertEqual(result.indentUnit, "    ")
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testAlreadyFormattedReportsNoChange() throws {
        let source = "struct A {\n    var x: Int\n}\n"
        let result = try format(source)
        XCTAssertEqual(result.text, source)
        XCTAssertEqual(result.changedLineCount, 0)
        XCTAssertFalse(result.didChange)
    }

    func testSwitchCaseAlignsWithSwitchBodyOneLevelIn() throws {
        let source = """
        func f() {
        switch x {
        case .a:
        print(1)
            print(2)
        case .b:
        if y {
        print(3)
        }
        default:
        break
        }
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            switch x {
            case .a:
                print(1)
                print(2)
            case .b:
                if y {
                    print(3)
                }
            default:
                break
            }
        }

        """)
    }

    func testEnumCaseStaysInsideEnum() throws {
        let result = try format("enum E {\ncase a\ncase b(Int)\n}")
        XCTAssertEqual(
            result.text,
            "enum E {\n    case a\n    case b(Int)\n}\n"
        )
    }

    func testNestedSwitch() throws {
        let source = """
        func f() {
        switch a {
        case .x:
        switch b {
        case .y:
        print(1)
        default:
        break
        }
        default:
        break
        }
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            switch a {
            case .x:
                switch b {
                case .y:
                    print(1)
                default:
                    break
                }
            default:
                break
            }
        }

        """)
    }

    func testSwiftUIModifierChainAlignsWithView() throws {
        let source = """
        struct V: View {
        var body: some View {
        VStack {
        Text("hi")
        }
        .padding()
            .background(Color.red)
        }
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        struct V: View {
            var body: some View {
                VStack {
                    Text("hi")
                }
                .padding()
                .background(Color.red)
            }
        }

        """)
    }

    func testExpressionChainIndentsOneLevel() throws {
        let source = """
        func f() {
        let x = value
        .map { $0 + 1 }
        .filter { $0 > 0 }
        print(x)
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            let x = value
                .map { $0 + 1 }
                .filter { $0 > 0 }
            print(x)
        }

        """)
    }

    func testCommentBetweenViewAndModifierKeepsAlignment() throws {
        let source = """
        struct V: View {
        var body: some View {
        Text("hi")
        // 修饰符
        .padding()
        }
        }
        """
        let result = try format(source)
        XCTAssertTrue(result.text.contains(
            "        Text(\"hi\")\n        // 修饰符\n"
                + "        .padding()"
        ), result.text)
    }

    func testArgumentsAndArrayElementsUseBracketDepth() throws {
        let source = """
        func f() {
        foo(
        a: 1,
        b: 2)
        let a = [
        1,
        2]
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            foo(
                a: 1,
                b: 2)
            let a = [
                1,
                2]
        }

        """)
    }

    func testOperatorContinuationAndTernary() throws {
        let source = """
        func f() {
        let x = a +
        b +
        c
        let y = cond
        ? 1
        : 2
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            let x = a +
                b +
                c
            let y = cond
                ? 1
                : 2
        }

        """)
    }

    func testWhereClauseAndGuardContinuation() throws {
        let source = """
        func f<T>(_ x: T)
        where T: Equatable {
        guard let a,
        let b else {
        return
        }
        print(a)
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f<T>(_ x: T)
            where T: Equatable {
            guard let a,
                let b else {
                return
            }
            print(a)
        }

        """)
    }

    func testClosureBodiesAndDoCatch() throws {
        let source = """
        func f() {
        foo { item in
        print(item)
        }
        do {
        try g()
        } catch {
        print(error)
        }
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            foo { item in
                print(item)
            }
            do {
                try g()
            } catch {
                print(error)
            }
        }

        """)
    }

    func testStringsAndCommentsDoNotAffectDepth() throws {
        let source = """
        func f() {
        let s = "}{{{"
        // }}}
        print(s) // {
        }
        """
        let result = try format(source)
        XCTAssertEqual(result.text, """
        func f() {
            let s = "}{{{"
            // }}}
            print(s) // {
        }

        """)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testMultilineStringAndBlockCommentPreserved() throws {
        let source = "func f() {\n"
            + "let s = \"\"\"\n"
            + "  keep   this\n"
            + "     indent\n"
            + "  \"\"\"\n"
            + "/* block\n"
            + "   comment\n"
            + "     aligned */\n"
            + "print(s)\n"
            + "}\n"
        let result = try format(source)
        // 起始行重缩进，内部与收尾行原样（动了就改字符串值）。
        XCTAssertTrue(result.text.contains("    let s = \"\"\"\n"))
        XCTAssertTrue(result.text.contains("  keep   this\n"))
        XCTAssertTrue(result.text.contains("     indent\n"))
        XCTAssertTrue(result.text.contains("  \"\"\"\n"))
        XCTAssertTrue(result.text.contains("   comment\n"))
        XCTAssertTrue(result.text.contains("     aligned */\n"))
        XCTAssertTrue(result.text.contains("    print(s)\n"))
        XCTAssertFalse(result.warnings.isEmpty)
    }

    func testBlankCollapseTrailingTrimAndLeadingBlanks() throws {
        let source = "\n\nfunc f() {   \n\n\n\nprint(1)\t\n}\n\n\n"
        let result = try format(source)
        XCTAssertEqual(result.text, "func f() {\n\n    print(1)\n}\n")
    }

    func testOptionsCanDisableWhitespaceTidying() throws {
        var options = MXCodeFormatOptions()
        options.trimTrailingWhitespace = false
        options.collapseBlankLines = false
        options.ensureFinalNewline = false
        let source = "func f() {   \n\n\nprint(1)\n}"
        let result = try format(source, options: options)
        XCTAssertEqual(
            result.text, "func f() {   \n\n\n    print(1)\n}"
        )
    }

    func testIndentStyleTwoSpacesAndTabAndInfer() throws {
        var two = MXCodeFormatOptions()
        two.indentStyle = .twoSpaces
        XCTAssertEqual(
            try format("struct A {\nvar x: Int\n}", options: two).text,
            "struct A {\n  var x: Int\n}\n"
        )
        var tab = MXCodeFormatOptions()
        tab.indentStyle = .tab
        XCTAssertEqual(
            try format("struct A {\nvar x: Int\n}", options: tab).text,
            "struct A {\n\tvar x: Int\n}\n"
        )
        // 推断：文件已是 2 空格风格，格式化保持 2 空格。
        let inferred = try format(
            "struct A {\n  var x: Int\n  func f() {\nprint(x)\n  }\n}"
        )
        XCTAssertEqual(inferred.indentUnit, "  ")
        XCTAssertTrue(inferred.text.contains("    print(x)"))
    }

    func testUnbalancedBracketsWarnButStillFormat() throws {
        let result = try format("func f() {\nprint(1)\n")
        XCTAssertEqual(result.text, "func f() {\n    print(1)\n")
        XCTAssertTrue(
            result.warnings.contains { $0.contains("不配平") }
        )
    }

    func testCRLFNormalized() throws {
        let result = try format("func f() {\r\nprint(1)\r\n}\r\n")
        XCTAssertEqual(result.text, "func f() {\n    print(1)\n}\n")
    }

    func testEmptyFileUnchanged() throws {
        let result = try format("")
        XCTAssertEqual(result.text, "")
        XCTAssertEqual(result.changedLineCount, 0)
    }

    func testBraceLanguageAndUnsupported() throws {
        let js = try format(
            "function f() {\nif (x) {\nreturn 1;\n}\n}",
            ext: "js"
        )
        XCTAssertEqual(
            js.text,
            "function f() {\n    if (x) {\n        return 1;\n"
                + "    }\n}\n"
        )
        XCTAssertEqual(js.language, .braceCode)
        XCTAssertTrue(MXCodeFormatter.supports(fileExtension: "swift"))
        XCTAssertTrue(MXCodeFormatter.supports(fileExtension: ""))
        XCTAssertTrue(MXCodeFormatter.supports(fileExtension: "json"))
        XCTAssertFalse(MXCodeFormatter.supports(fileExtension: "py"))
        XCTAssertThrowsError(try format("print(1)", ext: "py")) {
            error in
            XCTAssertEqual(
                error as? MXCodeFormatError,
                .unsupportedExtension("py")
            )
        }
    }

    // MARK: - 选区格式化

    func testSelectionOnlyFormatsTouchedLinesWithBaseDepth() throws {
        let source = """
        struct A {
            func f() {
        print(1)
            print(2)
            }
            func g() {
        print(3)
            }
        }
        """
        // 选中 print(1) 一行（第 3 行），其余行一个字不动，
        // 且缩进按嵌套深度算（8 空格），不是从 0 开始。
        let ns = source as NSString
        let range = ns.range(of: "print(1)")
        let result = try format(source, scope: .selection(range))
        let lines = result.text.components(separatedBy: "\n")
        XCTAssertEqual(lines[2], "        print(1)")
        XCTAssertEqual(lines[6], "print(3)")
        // 返回选区覆盖格式化后的整行。
        let selected = (result.text as NSString)
            .substring(with: result.selection)
        XCTAssertEqual(selected, "        print(1)")
    }

    func testSelectionCursorLineWhenEmptySelection() throws {
        let source = "struct A {\nvar x: Int\nvar y: Int\n}\n"
        let offset = (source as NSString).range(of: "var y").location
        let result = try format(
            source,
            scope: .selection(NSRange(location: offset, length: 0))
        )
        XCTAssertEqual(
            result.text,
            "struct A {\nvar x: Int\n    var y: Int\n}\n"
        )
    }

    func testDocumentFormatMapsCursorByLineAndIndent() throws {
        let source = "struct A {\nvar x: Int\n}\n"
        // 光标在 var 的 r 后（列 3），格式化后行首多 4 空格，
        // 光标应跟着平移到列 7。
        let cursor = NSRange(location: 11 + 3, length: 0)
        let result = try format(source, cursor: cursor)
        let lineStart = (result.text as NSString)
            .range(of: "    var").location
        XCTAssertEqual(result.selection.location, lineStart + 7)
        XCTAssertEqual(result.selection.length, 0)
    }

    // MARK: - JSON

    func testJSONPrettyKeepsKeyOrderAndLiterals() throws {
        let source = "{\"b\":1,\"a\":[true,null,\"x\\u0041\",1.50e2],"
            + "\"empty\":{},\"list\":[]}"
        let result = try format(source, ext: "json")
        XCTAssertEqual(result.text, """
        {
          "b": 1,
          "a": [
            true,
            null,
            "x\\u0041",
            1.50e2
          ],
          "empty": {},
          "list": []
        }

        """)
        XCTAssertEqual(result.indentUnit, "  ")
    }

    func testJSONInvalidThrowsAndChangesNothing() {
        for bad in ["{\"a\":}", "[1,]", "{\"a\":1} extra",
                    "{'a':1}", "\"unterminated", "01", "tru"] {
            XCTAssertThrowsError(
                try format(bad, ext: "json"), bad
            ) { error in
                guard case .invalidJSON = error as? MXCodeFormatError
                else {
                    return XCTFail("应为 invalidJSON：\(error)")
                }
            }
        }
    }

    func testJSONSelectionFragment() throws {
        let source = "{\n  \"a\": {\"x\":1,\"y\":2}\n}\n"
        let ns = source as NSString
        let range = ns.range(of: "{\"x\":1,\"y\":2}")
        let result = try format(
            source, ext: "json", scope: .selection(range)
        )
        XCTAssertEqual(result.text, """
        {
          "a": {
            "x": 1,
            "y": 2
          }
        }

        """)
    }

    func testJSONFourSpaceStyleRespected() throws {
        var options = MXCodeFormatOptions()
        options.indentStyle = .fourSpaces
        let result = try format(
            "{\"a\":{\"b\":1}}", ext: "json", options: options
        )
        XCTAssertEqual(
            result.text,
            "{\n    \"a\": {\n        \"b\": 1\n    }\n}\n"
        )
    }

    // MARK: - XML / Markdown

    func testXMLTagLinesReindentedTextPreserved() throws {
        let source = """
        <?xml version="1.0"?>
        <plist>
        <dict>
        <key>Name</key>
        <string>  keep  spaces  </string>
        <array>
        <string>a</string>
        </array>
        </dict>
        </plist>
        """
        let result = try format(source, ext: "plist")
        XCTAssertEqual(result.text, """
        <?xml version="1.0"?>
        <plist>
          <dict>
            <key>Name</key>
            <string>  keep  spaces  </string>
            <array>
              <string>a</string>
            </array>
          </dict>
        </plist>

        """)
    }

    func testMarkdownTrimsButKeepsHardBreakAndFence() throws {
        let source = "# Title   \nline one  \nline two\t\n"
            + "```swift\nlet x = 1   \n```\n"
        let result = try format(source, ext: "md")
        XCTAssertEqual(
            result.text,
            "# Title\nline one  \nline two\n"
                + "```swift\nlet x = 1   \n```\n"
        )
    }

    // MARK: - 设置与命令登记

    func testFormatSettingsPersistAndReset() {
        let suite = "mx.tests.format.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        // 未设置时三项默认开、缩进跟随文件。
        XCTAssertEqual(settings.formatIndentStyle, .infer)
        XCTAssertTrue(settings.formatTrimTrailingWhitespace)
        XCTAssertTrue(settings.formatCollapseBlankLines)
        XCTAssertTrue(settings.formatEnsureFinalNewline)

        settings.formatIndentStyle = .twoSpaces
        settings.formatCollapseBlankLines = false
        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.formatIndentStyle, .twoSpaces)
        XCTAssertFalse(restored.formatCollapseBlankLines)
        XCTAssertEqual(
            restored.codeFormatOptions.indentStyle, .twoSpaces
        )

        restored.resetToDefaults()
        XCTAssertEqual(restored.formatIndentStyle, .infer)
        XCTAssertTrue(restored.formatCollapseBlankLines)
    }

    func testFormatCommandsRegisteredWithShortcuts() {
        let document = MXCommandRegistry.command(for: .formatDocument)
        let selection = MXCommandRegistry.command(for: .formatSelection)
        XCTAssertEqual(document?.shortcut?.displayText, "⌥⇧F")
        XCTAssertEqual(selection?.shortcut?.displayText, "⌃I")
        XCTAssertTrue(MXCommandID.formatDocument.isEditorCommand)
        XCTAssertTrue(MXCommandID.formatSelection.isEditorCommand)
        XCTAssertTrue(
            document?.requirements.contains(.formattableFile) == true
        )
        // 搜「格式化」能找到，搜拼音也能。
        var context = MXCommandContext()
        context.hasEditableFile = true
        context.isFormattableFile = true
        XCTAssertEqual(
            MXCommandRegistry.search(
                query: "格式化文档", context: context
            ).first?.id,
            .formatDocument
        )
        XCTAssertTrue(
            MXCommandRegistry.search(
                query: "geshihua", context: context
            ).contains { $0.id == .formatDocument }
        )
        // 不可格式化文件时置灰原因对得上。
        context.isFormattableFile = false
        XCTAssertEqual(
            document?.unmetRequirement(in: context),
            .formattableFile
        )
    }

    func testHelpTopicExists() {
        let topic = MXHelpGuide.topic(id: "code-formatting")
        XCTAssertNotNil(topic)
        XCTAssertTrue(
            MXHelpGuide.search("格式化").contains {
                $0.id == "code-formatting"
            }
        )
    }
}

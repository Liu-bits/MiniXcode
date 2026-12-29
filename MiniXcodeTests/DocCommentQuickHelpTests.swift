import XCTest
@testable import MiniXcode

/// 文档注释生成 + 快速帮助测试：模板形状（单/多参数、Throws/
/// Returns）、参数解析（标签/默认值/闭包/泛型）、已有文档注释
/// 只补缺失不重复、光标定位边界、文档注释解析与快速帮助查询
/// （重载候选/参数条目/静态表/查不到）。全部走纯逻辑。
final class DocCommentQuickHelpTests: XCTestCase {

    private func offset(of needle: String, in text: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    private func cursor(on needle: String, in text: String) -> Int {
        offset(of: needle, in: text) + 1
    }

    private func generate(
        _ text: String, on needle: String
    ) -> DocCommentResult {
        DocCommentGenerator.generate(
            in: text, cursorOffset: cursor(on: needle, in: text)
        )
    }

    private func insertedEdit(
        _ result: DocCommentResult,
        file: StaticString = #filePath, line: UInt = #line
    ) -> EditorAssist.TextEdit {
        guard case .inserted(let edit, _, _) = result else {
            XCTFail("应为 inserted，实际 \(result)", file: file, line: line)
            return EditorAssist.TextEdit(
                range: NSRange(location: 0, length: 0),
                replacement: "", selection: NSRange(location: 0, length: 0)
            )
        }
        return edit
    }

    private func substring(
        _ range: NSRange, in text: String
    ) -> String {
        (text as NSString).substring(with: range)
    }

    // MARK: - 模板形状

    func testTemplateMultiParamThrowsReturns() {
        let text = "func fetch(id: Int, verbose: Bool) throws -> String {\n"
            + "    \"\"\n}\n"
        let edit = insertedEdit(generate(text, on: "fetch"))
        XCTAssertEqual(
            edit.applying(to: text),
            "/// <#Description#>\n"
                + "/// - Parameters:\n"
                + "///   - id: <#id description#>\n"
                + "///   - verbose: <#verbose description#>\n"
                + "/// - Throws: <#description#>\n"
                + "/// - Returns: <#description#>\n"
                + text
        )
        // 插入后选中首个占位符，打字即覆盖。
        XCTAssertEqual(
            substring(edit.selection, in: edit.applying(to: text)),
            "<#Description#>"
        )
    }

    func testTemplateSingleParamAndVoid() {
        let text = "func save(name: String) {}\n"
        let edit = insertedEdit(generate(text, on: "save"))
        XCTAssertEqual(
            edit.applying(to: text),
            "/// <#Description#>\n"
                + "/// - Parameter name: <#name description#>\n"
                + text
        )
        // 显式 Void 也不带 Returns。
        let voidText = "func ping() -> Void {}\n"
        let voidEdit = insertedEdit(generate(voidText, on: "ping"))
        XCTAssertEqual(
            voidEdit.applying(to: voidText),
            "/// <#Description#>\n" + voidText
        )
    }

    func testTemplateInitSubscriptAndReturnOnly() {
        let initText = "struct S {\n    init(name: String) throws {}\n}\n"
        let initEdit = insertedEdit(generate(initText, on: "init"))
        XCTAssertTrue(initEdit.applying(to: initText).contains(
            "    /// - Parameter name: <#name description#>\n"
                + "    /// - Throws: <#description#>\n"
                + "    init(name: String) throws {}"
        ))
        XCTAssertFalse(
            initEdit.applying(to: initText).contains("- Returns:")
        )

        let subText = "struct S {\n"
            + "    subscript(index: Int) -> String { \"\" }\n}\n"
        let subEdit = insertedEdit(generate(subText, on: "subscript"))
        XCTAssertTrue(subEdit.applying(to: subText).contains(
            "    /// - Parameter index: <#index description#>\n"
                + "    /// - Returns: <#description#>\n"
                + "    subscript(index: Int) -> String"
        ))

        let returnText = "func answer() -> Int { 42 }\n"
        let returnEdit = insertedEdit(generate(returnText, on: "answer"))
        XCTAssertEqual(
            returnEdit.applying(to: returnText),
            "/// <#Description#>\n/// - Returns: <#description#>\n"
                + returnText
        )
    }

    func testTemplateTypeVarAndEnumCaseDescriptionOnly() {
        let structText = "struct Foo: View {\n    var count: Int = 0\n}\n"
        let structEdit = insertedEdit(generate(structText, on: "Foo"))
        XCTAssertEqual(
            structEdit.applying(to: structText),
            "/// <#Description#>\n" + structText
        )
        let varEdit = insertedEdit(generate(structText, on: "count"))
        XCTAssertTrue(varEdit.applying(to: structText).contains(
            "    /// <#Description#>\n    var count: Int = 0"
        ))

        // enum case 带关联值也只有摘要（与 Xcode 一致）。
        let enumText = "enum E {\n    case a(Int), b = 2, c\n}\n"
        let caseEdit = insertedEdit(generate(enumText, on: "case a"))
        XCTAssertTrue(caseEdit.applying(to: enumText).contains(
            "    /// <#Description#>\n    case a(Int), b = 2, c"
        ))
        let declarations = DeclarationParser.declarations(in: enumText)
        let caseDecl = declarations.first { $0.kind == .enumCase }
        XCTAssertEqual(caseDecl?.names, ["a", "b", "c"])
        XCTAssertEqual(caseDecl?.containerName, "E")
    }

    // MARK: - 参数解析

    func testParameterParsingLabelsDefaultsClosures() {
        let text = "func configure(for user: User, _ count: Int = max(1, 2), "
            + "options: [String: Int] = [\"a\": 1, \"b\": 2], "
            + "handler: @escaping (Int, Int) -> Void) {}\n"
        let declaration = DeclarationParser.declarations(in: text).first
        XCTAssertEqual(
            declaration?.parameters.map(\.name),
            ["user", "count", "options", "handler"]
        )
        XCTAssertEqual(
            declaration?.parameters.map(\.label),
            ["for", "_", "options", "handler"]
        )
        XCTAssertEqual(declaration?.parameters[1].type, "Int")
        XCTAssertEqual(
            declaration?.parameters[2].type, "[String: Int]"
        )
        XCTAssertTrue(
            declaration?.parameters[3].type.contains("@escaping") == true
        )
        // 文档模板用内部名。
        let edit = insertedEdit(generate(text, on: "configure"))
        XCTAssertTrue(edit.replacement.contains("///   - user:"))
        XCTAssertTrue(edit.replacement.contains("///   - count:"))
    }

    func testGenericAsyncThrowsWhereClause() {
        let text = "func load<T: Decodable>(_ type: T.Type) async throws "
            + "-> T where T: Sendable { fatalError() }\n"
        let declaration = DeclarationParser.declarations(in: text).first
        XCTAssertEqual(declaration?.parameters.map(\.name), ["type"])
        XCTAssertEqual(declaration?.returnType, "T")
        XCTAssertEqual(declaration?.isThrowing, true)
        XCTAssertEqual(declaration?.needsReturnsEntry, true)
    }

    func testDeclarationStartIncludesModifiersAndAttributes() {
        let text = "class C {\n"
            + "    @Published private(set) var count = 0\n"
            + "    class func make() -> C { C() }\n"
            + "    static func build() {}\n"
            + "    deinit {}\n"
            + "}\n"
        let declarations = DeclarationParser.declarations(in: text)
        let count = declarations.first { $0.name == "count" }
        XCTAssertNotNil(count)
        if let count {
            let start = (text as NSString).substring(
                from: count.startOffset
            )
            XCTAssertTrue(start.hasPrefix("@Published private(set) var"))
        }
        // class func 是函数不是类型声明。
        XCTAssertEqual(
            declarations.first { $0.name == "make" }?.kind, .function
        )
        XCTAssertEqual(
            declarations.first { $0.name == "build" }?.kind, .function
        )
        XCTAssertEqual(
            declarations.first { $0.kind == .deinitializer }?.name,
            "deinit"
        )
    }

    func testOperatorFunctionAndExtensionContainer() {
        let text = "extension String {\n"
            + "    func shout() -> String { self }\n"
            + "}\n"
            + "struct V {\n"
            + "    static func == (lhs: V, rhs: V) -> Bool { true }\n"
            + "}\n"
        let declarations = DeclarationParser.declarations(in: text)
        let shout = declarations.first { $0.name == "shout" }
        XCTAssertEqual(shout?.containerName, "String")
        let equal = declarations.first { $0.name == "==" }
        XCTAssertEqual(equal?.kind, .function)
        XCTAssertEqual(equal?.parameters.map(\.name), ["lhs", "rhs"])
        XCTAssertEqual(equal?.returnType, "Bool")
    }

    // MARK: - 插入位置

    func testInsertAboveAttributeLinesWithIndent() {
        let text = "struct S {\n    @MainActor\n    func run() {}\n}\n"
        let edit = insertedEdit(generate(text, on: "run"))
        XCTAssertEqual(
            edit.applying(to: text),
            "struct S {\n"
                + "    /// <#Description#>\n"
                + "    @MainActor\n"
                + "    func run() {}\n}\n"
        )
        // 光标在属性行上同样定位到该声明。
        let attrEdit = insertedEdit(generate(text, on: "@MainActor"))
        XCTAssertEqual(attrEdit.applying(to: text), edit.applying(to: text))
    }

    func testRegularCommentAboveIsNotDocComment() {
        let text = "// 普通注释\nfunc work() {}\n"
        let edit = insertedEdit(generate(text, on: "work"))
        XCTAssertEqual(
            edit.applying(to: text),
            "// 普通注释\n/// <#Description#>\nfunc work() {}\n"
        )
    }

    func testMultilineSignatureAndProtocolRequirements() {
        let text = "protocol P {\n"
            + "    func first(\n"
            + "        value: Int\n"
            + "    ) -> Int\n"
            + "    func second() -> Int\n"
            + "}\n"
        let declarations = DeclarationParser.declarations(in: text)
        let first = declarations.first { $0.name == "first" }
        XCTAssertEqual(first?.signatureEndLine, 4)
        XCTAssertEqual(first?.parameters.map(\.name), ["value"])
        XCTAssertEqual(first?.returnType, "Int")
        let second = declarations.first { $0.name == "second" }
        XCTAssertEqual(second?.startLine, 5)
        XCTAssertEqual(second?.returnType, "Int")
        // 光标在参数行上定位到 first。
        let edit = insertedEdit(generate(text, on: "value: Int"))
        XCTAssertTrue(edit.replacement.contains("- Parameter value:"))
        XCTAssertTrue(edit.replacement.contains("- Returns:"))
    }

    // MARK: - 已有文档注释

    func testAlreadyCompleteDocComment() {
        let text = "/// 做事。\n"
            + "/// - Parameter a: 甲。\n"
            + "/// - Returns: 结果。\n"
            + "func work(a: Int) -> Bool { true }\n"
        let result = generate(text, on: "work")
        guard case .alreadyComplete(let selection, let name, _) = result
        else { return XCTFail("应为 alreadyComplete，实际 \(result)") }
        XCTAssertNil(selection)
        XCTAssertEqual(name, "work")

        // 有未填占位符时选中它。
        let placeholderText = "/// <#Description#>\n"
            + "/// - Parameter a: 甲。\n"
            + "func work(a: Int) {}\n"
        let placeholderResult = generate(placeholderText, on: "work")
        guard case .alreadyComplete(let placeholderSelection, _, _)
            = placeholderResult, let placeholderSelection
        else { return XCTFail("应选中占位符，实际 \(placeholderResult)") }
        XCTAssertEqual(
            substring(placeholderSelection, in: placeholderText),
            "<#Description#>"
        )
    }

    func testMergeMissingEntriesPreservesExisting() {
        let text = "/// 做事。\n"
            + "/// - Parameter a: 甲。\n"
            + "func work(a: Int, b: String) -> Bool { true }\n"
        let result = generate(text, on: "work")
        guard case .updated(let edit, _, _, let added) = result
        else { return XCTFail("应为 updated，实际 \(result)") }
        XCTAssertEqual(added, ["参数 b", "Returns"])
        XCTAssertEqual(
            edit.applying(to: text),
            "/// 做事。\n"
                + "/// - Parameter a: 甲。\n"
                + "/// - Parameter b: <#b description#>\n"
                + "/// - Returns: <#description#>\n"
                + "func work(a: Int, b: String) -> Bool { true }\n"
        )
        XCTAssertEqual(
            substring(edit.selection, in: edit.applying(to: text)),
            "<#b description#>"
        )
    }

    func testMergeIntoParametersSection() {
        let text = "/// 做事。\n"
            + "/// - Parameters:\n"
            + "///   - a: 甲。\n"
            + "func work(a: Int, b: String) {}\n"
        let result = generate(text, on: "work")
        guard case .updated(let edit, _, _, let added) = result
        else { return XCTFail("应为 updated，实际 \(result)") }
        XCTAssertEqual(added, ["参数 b"])
        let applied = edit.applying(to: text)
        XCTAssertEqual(
            applied,
            "/// 做事。\n"
                + "/// - Parameters:\n"
                + "///   - a: 甲。\n"
                + "///   - b: <#b description#>\n"
                + "func work(a: Int, b: String) {}\n"
        )
        XCTAssertEqual(
            applied.components(separatedBy: "- Parameters:").count - 1, 1
        )
    }

    func testBlockDocCommentUntouched() {
        let text = "/**\n * 做事。\n */\nfunc work(a: Int) {}\n"
        let result = generate(text, on: "work")
        guard case .alreadyComplete = result
        else { return XCTFail("块式文档注释应不改动，实际 \(result)") }
    }

    // MARK: - 光标定位边界

    func testNoDeclarationContexts() {
        let text = "enum E { case a }\n"
            + "func f(e: E) {\n"
            + "    switch e {\n"
            + "    case .a:\n"
            + "        break\n"
            + "    }\n"
            + "    if let x = Optional(1) { print(x) }\n"
            + "}\n"
            + "// func fake() {}\n"
            + "let s = \"\"\"\n"
            + "func fake() {}\n"
            + "\"\"\"\n"
        for needle in ["case .a:", "break", "if let", "// func fake"] {
            XCTAssertEqual(
                generate(text, on: needle), .noDeclaration,
                "光标在「\(needle)」不应生成"
            )
        }
        // 字符串多行内容里的假声明（第二处 func fake）。
        let fakeOffset = (text as NSString).range(
            of: "func fake",
            range: NSRange(
                location: offset(of: "let s", in: text),
                length: (text as NSString).length
                    - offset(of: "let s", in: text)
            )
        ).location
        XCTAssertEqual(
            DocCommentGenerator.generate(
                in: text, cursorOffset: fakeOffset + 1
            ),
            .noDeclaration
        )
        // 空行。
        XCTAssertEqual(
            DocCommentGenerator.generate(
                in: "func a() {}\n\nfunc b() {}\n", cursorOffset: 12
            ),
            .noDeclaration
        )
    }

    // MARK: - 文档注释解析

    func testDocCommentParsing() {
        let content = DocCommentParser.parse(lines: [
            "摘要第一行", "摘要续行", "",
            "讨论段。", "- 无冒号列表项",
            "- Parameters:",
            "  - a: 甲，",
            "    续行说明。",
            "  - b: 乙。",
            "- Throws: 出错时。",
            "- Returns: 结果。",
            "- Note: 注意。",
        ])
        XCTAssertEqual(content.summary, "摘要第一行\n摘要续行")
        XCTAssertEqual(content.discussion, ["讨论段。\n- 无冒号列表项"])
        XCTAssertEqual(content.parameters.map(\.name), ["a", "b"])
        XCTAssertEqual(
            content.parameters.first?.description, "甲， 续行说明。"
        )
        XCTAssertEqual(content.throwsDescription, "出错时。")
        XCTAssertEqual(content.returns, "结果。")
        XCTAssertEqual(content.callouts.first?.title, "Note")
        XCTAssertEqual(content.callouts.first?.body, "注意。")
    }

    func testDocCommentParsingSingularAndBlock() {
        let singular = DocCommentParser.parse(lines: [
            "摘要。", "- Parameter a: 甲。", "- Returns: 结果。",
        ])
        XCTAssertEqual(singular.summary, "摘要。")
        XCTAssertEqual(singular.parameters.first?.name, "a")
        XCTAssertEqual(singular.returns, "结果。")

        let blockLines = DocCommentParser.contentLines(fromBlockLines: [
            "/**", " * 摘要。", " *", " * - Parameter a: 甲。", " */",
        ])
        let block = DocCommentParser.parse(lines: blockLines)
        XCTAssertEqual(block.summary, "摘要。")
        XCTAssertEqual(block.parameters.first?.description, "甲。")

        let oneLine = DocCommentParser.contentLines(
            fromBlockLines: ["/** 摘要。 */"]
        )
        XCTAssertEqual(oneLine, ["摘要。"])
    }

    // MARK: - 快速帮助查询

    private func lookup(
        _ files: [ProjectFileSnapshot], current: String,
        on needle: String, in content: String
    ) -> QuickHelpResult {
        QuickHelp.lookup(
            cursorOffset: cursor(on: needle, in: content),
            currentPath: current, files: files,
            index: SymbolIndex.build(files: files)
        )
    }

    func testQuickHelpEntryFromUsage() {
        let definition = "struct Greeter {\n"
            + "    /// 打招呼。\n"
            + "    /// - Parameter name: 名字。\n"
            + "    /// - Returns: 招呼语。\n"
            + "    func greet(name: String) -> String { name }\n"
            + "}\n"
        let usage = "let g = Greeter()\nlet text = g.greet(name: \"x\")\n"
        let files = [
            ProjectFileSnapshot(path: "Greeter.swift", content: definition),
            ProjectFileSnapshot(path: "Main.swift", content: usage),
        ]
        let result = lookup(
            files, current: "Main.swift", on: "greet(name", in: usage
        )
        guard case .entries(let entries) = result, entries.count == 1
        else { return XCTFail("应为单个条目，实际 \(result)") }
        let entry = entries[0]
        XCTAssertEqual(entry.name, "greet")
        XCTAssertEqual(entry.kind, .function)
        XCTAssertEqual(entry.containerName, "Greeter")
        XCTAssertEqual(
            entry.signature, "func greet(name: String) -> String"
        )
        XCTAssertEqual(entry.doc?.summary, "打招呼。")
        XCTAssertEqual(entry.doc?.parameters.first?.name, "name")
        XCTAssertEqual(entry.doc?.returns, "招呼语。")
        XCTAssertEqual(entry.locationText, "Greeter · Greeter.swift:5")
    }

    func testQuickHelpOverloadsAndExactDeclaration() {
        let content = "func process(value: Int) {}\n"
            + "func process(value: String) {}\n"
            + "let run = process\n"
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: content)
        ]
        // 使用处：两个重载候选。
        let usageResult = QuickHelp.lookup(
            cursorOffset: offset(of: "= process", in: content) + 3,
            currentPath: "A.swift", files: files,
            index: SymbolIndex.build(files: files)
        )
        guard case .entries(let candidates) = usageResult
        else { return XCTFail("应为候选列表，实际 \(usageResult)") }
        XCTAssertEqual(candidates.count, 2)
        XCTAssertTrue(candidates[0].signature.contains("Int"))
        XCTAssertTrue(candidates[1].signature.contains("String"))

        // 光标落在第二个声明名上：只给它自己。
        let secondOffset = offset(
            of: "process(value: String)", in: content
        ) + 1
        let exactResult = QuickHelp.lookup(
            cursorOffset: secondOffset, currentPath: "A.swift",
            files: files, index: SymbolIndex.build(files: files)
        )
        guard case .entries(let exact) = exactResult, exact.count == 1
        else { return XCTFail("应为单个条目，实际 \(exactResult)") }
        XCTAssertTrue(exact[0].signature.contains("String"))
    }

    func testQuickHelpParameterEntry() {
        let content = "/// 打招呼。\n"
            + "/// - Parameter user: 用户名。\n"
            + "func greet(for user: String) {}\n"
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: content)
        ]
        let result = lookup(
            files, current: "A.swift", on: "user: String", in: content
        )
        guard case .entries(let entries) = result, entries.count == 1
        else { return XCTFail("应为参数条目，实际 \(result)") }
        XCTAssertEqual(entries[0].kind, .parameter)
        XCTAssertEqual(entries[0].name, "user")
        XCTAssertEqual(entries[0].signature, "for user: String")
        XCTAssertEqual(entries[0].doc?.summary, "用户名。")
        XCTAssertEqual(entries[0].containerName, "greet")
    }

    func testQuickHelpAvailabilityAndMultilineSignature() {
        let content = "@available(iOS 17, *)\n"
            + "/// 新接口。\n"
            + "func newAPI(\n"
            + "    value: Int\n"
            + ") -> Int { value }\n"
        // @available 写在文档注释上方：可用性仍要摘出单独列，
        // 文档注释仍贴着声明。
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: content)
        ]
        let result = lookup(
            files, current: "A.swift", on: "newAPI", in: content
        )
        guard case .entries(let entries) = result, entries.count == 1
        else { return XCTFail("应为单个条目，实际 \(result)") }
        XCTAssertEqual(entries[0].availability, ["@available(iOS 17, *)"])
        XCTAssertTrue(entries[0].signature.contains("func newAPI("))
        XCTAssertFalse(entries[0].signature.contains("@available"))
        XCTAssertFalse(entries[0].signature.contains("新接口"))
        XCTAssertFalse(entries[0].signature.contains("\n"))
        XCTAssertEqual(entries[0].doc?.summary, "新接口。")
    }

    func testQuickHelpSubscriptKeywordAndNoDoc() {
        let content = "struct Bag {\n"
            + "    subscript(index: Int) -> String { \"\" }\n"
            + "}\n"
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: content)
        ]
        let result = lookup(
            files, current: "A.swift", on: "subscript", in: content
        )
        guard case .entries(let entries) = result, entries.count == 1
        else { return XCTFail("应为 subscript 条目，实际 \(result)") }
        XCTAssertEqual(entries[0].kind, .subscriptDecl)
        XCTAssertNil(entries[0].doc)
        XCTAssertEqual(entries[0].containerName, "Bag")

        // 光标在 func 关键字上给该函数条目。
        let funcContent = "/// 做事。\nfunc work() {}\n"
        let funcFiles = [
            ProjectFileSnapshot(path: "B.swift", content: funcContent)
        ]
        let keywordResult = lookup(
            funcFiles, current: "B.swift", on: "func work",
            in: funcContent
        )
        guard case .entries(let keywordEntries) = keywordResult,
              keywordEntries.count == 1
        else { return XCTFail("应为 work 条目，实际 \(keywordResult)") }
        XCTAssertEqual(keywordEntries[0].name, "work")
        XCTAssertEqual(keywordEntries[0].doc?.summary, "做事。")
    }

    func testQuickHelpBuiltinNotFoundNoSymbol() {
        let content = "let view = VStack { Text(\"hi\") }\n"
            + "let value = unknownXYZ\n"
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: content)
        ]
        let builtin = lookup(
            files, current: "A.swift", on: "VStack", in: content
        )
        guard case .builtin(let name, _) = builtin
        else { return XCTFail("VStack 应为静态表条目，实际 \(builtin)") }
        XCTAssertEqual(name, "VStack")

        XCTAssertEqual(
            lookup(files, current: "A.swift", on: "unknownXYZ",
                   in: content),
            .notFound(name: "unknownXYZ")
        )
        // 光标在等号上：没有符号。
        XCTAssertEqual(
            QuickHelp.lookup(
                cursorOffset: offset(of: "= VStack", in: content),
                currentPath: "A.swift", files: files,
                index: SymbolIndex.build(files: files)
            ),
            .noSymbol
        )
    }
}

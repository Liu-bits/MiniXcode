import XCTest
@testable import MiniXcode

/// 重构（重命名符号 / 提取方法 / 提取提示）的功能测试。
/// 纯逻辑直接喂快照；store 集成用临时目录真建项目、
/// 真应用落盘、真核对过期计划整批中止，不碰用户数据。
final class RefactoringTests: XCTestCase {

    private func snapshot(
        _ path: String, _ content: String
    ) -> ProjectFileSnapshot {
        ProjectFileSnapshot(path: path, content: content)
    }

    private func target(
        _ name: String, in files: [ProjectFileSnapshot],
        container: String? = nil
    ) throws -> ProjectSymbol {
        let index = SymbolIndex.build(files: files)
        let candidates = index.definitions(of: name).filter {
            container == nil || $0.containerName == container
        }
        return try XCTUnwrap(candidates.first, "找不到 \(name) 的声明")
    }

    /// 选中第 start–end 行（1 起）的区间。
    private func lineSelection(
        _ content: String, _ start: Int, _ end: Int
    ) -> NSRange {
        let starts = Refactoring.lineStarts(of: content)
        let location = starts[start - 1]
        let endOffset = end < starts.count
            ? starts[end] - 1 : (content as NSString).length
        return NSRange(location: location, length: endOffset - location)
    }

    // MARK: - 重命名：类型

    func testRenameTypeAcrossFilesSkipsCommentStringAndMember() throws {
        let files = [
            snapshot("A.swift", """
            struct ContentView {
                var body: Int { 1 }
            }
            extension ContentView {
                func reset() {}
            }
            // ContentView in comment
            let label = "ContentView in string"
            """),
            snapshot("B.swift", """
            let view = ContentView()
            let other = thing.ContentView
            """),
            snapshot("README.md", "ContentView in markdown"),
        ]
        let plan = Refactoring.renamePlan(
            files: files,
            target: try target("ContentView", in: files),
            newName: "HomeView"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        // 声明 + extension 声明 + 构造引用；成员访问不算类型引用。
        XCTAssertEqual(plan.occurrences.count, 3)
        XCTAssertEqual(
            plan.occurrences.map(\.kind),
            [.declaration, .declaration, .reference]
        )
        XCTAssertEqual(plan.skipped.commentOrStringCount, 2)
        XCTAssertEqual(plan.skipped.memberAccessCount, 1)
        let changes = plan.changes
        XCTAssertEqual(changes.count, 2)
        XCTAssertTrue(changes[0].newContent.contains("struct HomeView"))
        XCTAssertTrue(changes[0].newContent.contains("extension HomeView"))
        // 注释/字符串里的旧名原样保留并已在计划里计数提示。
        XCTAssertTrue(
            changes[0].newContent.contains("// ContentView in comment"))
        XCTAssertTrue(changes[1].newContent.contains("let view = HomeView()"))
        XCTAssertTrue(
            changes[1].newContent.contains("let other = thing.ContentView"))
    }

    func testRenameMemberWarnsAndSkipsArgumentLabel() throws {
        let files = [snapshot("A.swift", """
        struct Counter {
            var count = 0
            mutating func bump() { count += 1; print(count) }
        }
        struct Other {
            var count = 0
        }
        func show(count: Int) {}
        let counter = Counter()
        print(counter.count)
        show(count: 1)
        """)]
        let plan = Refactoring.renamePlan(
            files: files,
            target: try target("count", in: files, container: "Counter"),
            newName: "total"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        // Counter 声明、体内两处、Other 同名声明、成员访问；
        // 参数标签（声明处与调用处）不改。
        XCTAssertEqual(plan.occurrences.count, 5)
        XCTAssertEqual(plan.skipped.argumentLabelCount, 2)
        XCTAssertTrue(plan.issues.contains {
            $0.severity == .warning && $0.message.contains("同名")
        })
        // 取消勾选 Other 的声明后，它不被改名。
        let otherDeclaration = try XCTUnwrap(plan.occurrences.first {
            $0.kind == .declaration && $0.line == 6
        })
        let selected = Set(plan.occurrences.map(\.id))
            .subtracting([otherDeclaration.id])
        let change = try XCTUnwrap(
            plan.changes(selectedOccurrenceIDs: selected).first
        )
        XCTAssertEqual(change.editCount, 4)
        XCTAssertTrue(change.newContent.contains("var total = 0"))
        XCTAssertTrue(change.newContent.contains("print(counter.total)"))
        XCTAssertTrue(change.newContent.contains("show(count: 1)"))
        // Other.count 声明行仍是旧名（第 6 行）。
        let lines = change.newContent.components(separatedBy: "\n")
        XCTAssertTrue(lines[5].contains("var count = 0"))
    }

    func testRenameFunctionFiltersOverloadsByLabels() throws {
        let files = [snapshot("A.swift", """
        struct Loader {
            func load(id: Int) {}
            func load(name: String) {}
            func run() {
                load(id: 1)
                load(name: "x")
                load(id: 2)
            }
        }
        """)]
        let plan = Refactoring.renamePlan(
            files: files,
            target: try target("load", in: files),
            newName: "fetch"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        // 目标声明 + 两处 id 标签调用；name 重载声明与调用跳过。
        XCTAssertEqual(plan.occurrences.count, 3)
        XCTAssertEqual(plan.skipped.otherOverloadCount, 2)
        let change = try XCTUnwrap(plan.changes.first)
        XCTAssertTrue(change.newContent.contains("func fetch(id: Int)"))
        XCTAssertTrue(change.newContent.contains("fetch(id: 1)"))
        XCTAssertTrue(change.newContent.contains("func load(name: String)"))
        XCTAssertTrue(change.newContent.contains("load(name: \"x\")"))
    }

    func testRenameEnumCaseIncludesMemberAccess() throws {
        let files = [snapshot("A.swift", """
        enum Direction {
            case north, south
        }
        let a = Direction.north
        let b: Direction = .south
        """)]
        let plan = Refactoring.renamePlan(
            files: files,
            target: try target("north", in: files),
            newName: "up"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        XCTAssertEqual(plan.occurrences.count, 2)
        XCTAssertEqual(plan.occurrences.last?.kind, .memberAccess)
        let change = try XCTUnwrap(plan.changes.first)
        XCTAssertTrue(change.newContent.contains("case up, south"))
        XCTAssertTrue(change.newContent.contains("Direction.up"))
    }

    // MARK: - 重命名：局部作用域

    func testRenameLocalVariableStaysInScope() throws {
        let files = [snapshot("A.swift", """
        func compute() {
            var total = 0
            total += 1
            print(total)
        }
        let total = 5
        print(total)
        """)]
        let index = SymbolIndex.build(files: files)
        let local = try XCTUnwrap(index.symbols(named: "total").first {
            $0.depth > $0.containerPath.count
        })
        let plan = Refactoring.renamePlan(
            files: files, target: local, newName: "sum"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        XCTAssertEqual(plan.occurrences.count, 3)
        XCTAssertEqual(plan.skipped.outOfScopeCount, 2)
        let change = try XCTUnwrap(plan.changes.first)
        XCTAssertTrue(change.newContent.contains("var sum = 0"))
        XCTAssertTrue(change.newContent.contains("let total = 5"))
    }

    func testRenameParameterViaLocalBinding() throws {
        let content = """
        struct Greeter {
            func greet(name: String) {
                print(name)
            }
            func other(name: String) {
                print(name)
            }
        }
        """
        let cursor = (content as NSString).range(of: "print(name)").location
        let binding = try XCTUnwrap(Refactoring.localBinding(
            named: "name", filePath: "A.swift",
            content: content, cursorOffset: cursor + 6
        ))
        let plan = Refactoring.renamePlan(
            files: [snapshot("A.swift", content)],
            target: binding.symbol, newName: "title",
            scopeRange: binding.scope
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        XCTAssertEqual(plan.occurrences.count, 2)
        XCTAssertEqual(plan.occurrences.first?.kind, .declaration)
        XCTAssertEqual(plan.skipped.outOfScopeCount, 2)
        let change = try XCTUnwrap(plan.changes.first)
        XCTAssertTrue(change.newContent.contains("func greet(title: String)"))
        XCTAssertTrue(change.newContent.contains("func other(name: String)"))
    }

    func testRenameForLoopBindingViaLocalBinding() throws {
        let content = """
        func show(items: [Int]) {
            for item in items {
                print(item)
            }
        }
        """
        let cursor = (content as NSString).range(of: "print(item)").location
        let binding = try XCTUnwrap(Refactoring.localBinding(
            named: "item", filePath: "A.swift",
            content: content, cursorOffset: cursor + 6
        ))
        let plan = Refactoring.renamePlan(
            files: [snapshot("A.swift", content)],
            target: binding.symbol, newName: "value",
            scopeRange: binding.scope
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        // for 声明 + print；items 不受影响。
        XCTAssertEqual(plan.occurrences.count, 2)
        let change = try XCTUnwrap(plan.changes.first)
        XCTAssertTrue(change.newContent.contains("for value in items"))
        XCTAssertTrue(change.newContent.contains("print(value)"))
    }

    // MARK: - 重命名：校验与冲突

    func testIdentifierValidation() {
        XCTAssertNil(Refactoring.identifierError("validName"))
        XCTAssertNil(Refactoring.identifierError("_private1"))
        XCTAssertNotNil(Refactoring.identifierError("123abc"))
        XCTAssertNotNil(Refactoring.identifierError("class"))
        XCTAssertNotNil(Refactoring.identifierError("has space"))
        XCTAssertNotNil(Refactoring.identifierError(""))
    }

    func testRenameConflictAndSameNameBlocked() throws {
        let files = [snapshot("A.swift", """
        struct Foo {}
        struct Bar {}
        let value = Foo()
        """)]
        let conflict = Refactoring.renamePlan(
            files: files,
            target: try target("Foo", in: files),
            newName: "Bar"
        )
        XCTAssertFalse(conflict.canApply)
        XCTAssertTrue(conflict.issues.contains {
            $0.severity == .blocker && $0.message.contains("重名")
        })
        let same = Refactoring.renamePlan(
            files: files,
            target: try target("Foo", in: files),
            newName: "Foo"
        )
        XCTAssertFalse(same.canApply)
        let invalid = Refactoring.renamePlan(
            files: files,
            target: try target("Foo", in: files),
            newName: "func"
        )
        XCTAssertFalse(invalid.canApply)
    }

    // MARK: - 提取方法

    func testExtractMethodParametersAndReturnValue() {
        let content = """
        struct Calculator {
            func total(price: Int, quantity: Int) -> Int {
                let subtotal = price * quantity
                let taxed = subtotal + 10
                print(taxed)
                return taxed
            }
        }
        """
        let plan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: content,
            selection: lineSelection(content, 3, 4),
            methodName: ""
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        XCTAssertEqual(plan.methodName, "makeTaxed")
        XCTAssertEqual(plan.parameters.map(\.name), ["price", "quantity"])
        XCTAssertEqual(plan.parameters.map(\.typeName), ["Int", "Int"])
        XCTAssertEqual(plan.returnName, "taxed")
        XCTAssertEqual(plan.returnTypeName, "Int")
        XCTAssertTrue(plan.callText.contains(
            "let taxed = makeTaxed(price: price, quantity: quantity)"))
        XCTAssertTrue(plan.methodText.contains(
            "func makeTaxed(price: Int, quantity: Int) -> Int {"))
        XCTAssertTrue(plan.methodText.contains("return taxed"))
        // 新方法插在 total 之后、Calculator 之内。
        XCTAssertTrue(plan.newContent.contains(plan.callText))
        let methodIndex = plan.newContent.range(of: "func makeTaxed")
        let structClose = plan.newContent.range(
            of: "\n}", options: .backwards)
        XCTAssertNotNil(methodIndex)
        XCTAssertNotNil(structClose)
        if let methodIndex, let structClose {
            XCTAssertTrue(methodIndex.lowerBound < structClose.lowerBound)
        }
        // 调用处方法名区间指向新内容里的 makeTaxed。
        let selected = (plan.newContent as NSString)
            .substring(with: plan.callNameRange)
        XCTAssertEqual(selected, "makeTaxed")
        XCTAssertEqual(plan.changes.first?.originalContent, content)
    }

    func testExtractMethodUnknownTypePlaceholder() {
        let content = """
        func show(items: [Int]) {
            for item in items {
                let doubled = item * 2
                print(doubled)
            }
        }
        """
        let plan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: content,
            selection: lineSelection(content, 3, 3),
            methodName: "doubleValue"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        XCTAssertEqual(plan.parameters.map(\.name), ["item"])
        XCTAssertNil(plan.parameters.first?.typeName)
        XCTAssertTrue(plan.methodText.contains("item: <#Type#>"))
        XCTAssertTrue(plan.issues.contains {
            $0.severity == .warning && $0.message.contains("占位")
        })
    }

    func testExtractMethodMutatedInputBlockerAndShadow() {
        let blockerContent = """
        func run() {
            var count = 0
            count += 1
            print(count)
        }
        """
        let blocker = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: blockerContent,
            selection: lineSelection(blockerContent, 3, 3),
            methodName: "bump"
        )
        XCTAssertFalse(blocker.canApply)
        XCTAssertTrue(blocker.issues.contains {
            $0.severity == .blocker && $0.message.contains("inout")
        })

        let shadowContent = """
        func run() {
            var count = 0
            count += 1
            print("done")
        }
        """
        let shadow = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: shadowContent,
            selection: lineSelection(shadowContent, 3, 3),
            methodName: "bump"
        )
        XCTAssertTrue(shadow.canApply, "\(shadow.issues)")
        XCTAssertEqual(shadow.shadowedParameters, ["count"])
        XCTAssertTrue(shadow.methodText.contains("var count = count"))
    }

    func testExtractMethodControlFlowBlockers() {
        let returnContent = """
        func pick() -> Int {
            if true {
                return 1
            }
            return 0
        }
        """
        let returnPlan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: returnContent,
            selection: lineSelection(returnContent, 2, 4),
            methodName: "pickOne"
        )
        XCTAssertFalse(returnPlan.canApply)
        XCTAssertTrue(returnPlan.issues.contains {
            $0.severity == .blocker && $0.message.contains("return")
        })

        // 闭包内的 return 是闭包自己的，不拦。
        let closureContent = """
        func run() {
            let make = { () -> Int in return 1 }
            print(make())
        }
        """
        let closurePlan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: closureContent,
            selection: lineSelection(closureContent, 2, 2),
            methodName: "makeValue"
        )
        XCTAssertTrue(closurePlan.canApply, "\(closurePlan.issues)")

        // break 跳出选区外的循环要拦；整个循环一起选不拦。
        let breakContent = """
        func run() {
            for index in 0..<10 {
                if index > 5 {
                    break
                }
                print(index)
            }
        }
        """
        let breakPlan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: breakContent,
            selection: lineSelection(breakContent, 3, 5),
            methodName: "checkIndex"
        )
        XCTAssertFalse(breakPlan.canApply)
        let wholeLoop = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: breakContent,
            selection: lineSelection(breakContent, 2, 7),
            methodName: "runLoop"
        )
        XCTAssertTrue(wholeLoop.canApply, "\(wholeLoop.issues)")
    }

    func testExtractMethodAsyncThrowsAndMultipleOutputs() {
        let asyncContent = """
        func load() async throws {
            let data = try await fetchData()
            print(data)
        }
        """
        let asyncPlan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: asyncContent,
            selection: lineSelection(asyncContent, 2, 2),
            methodName: "loadData"
        )
        XCTAssertTrue(asyncPlan.canApply, "\(asyncPlan.issues)")
        XCTAssertTrue(asyncPlan.isAsync)
        XCTAssertTrue(asyncPlan.isThrowing)
        XCTAssertTrue(asyncPlan.callText.contains("try await loadData()"))
        XCTAssertTrue(asyncPlan.methodText.contains(
            "func loadData() async throws"))

        let multiContent = """
        func run() {
            let first = 1
            let second = 2
            print(first + second)
        }
        """
        let multiPlan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: multiContent,
            selection: lineSelection(multiContent, 2, 3),
            methodName: "makePair"
        )
        XCTAssertFalse(multiPlan.canApply)
        XCTAssertTrue(multiPlan.issues.contains {
            $0.severity == .blocker && $0.message.contains("多个返回值")
        })
    }

    func testExtractMethodUnbalancedSelectionAndNameSuggestions() {
        let content = """
        func run() {
            // validate input carefully
            let ok = check()
            if ok {
                print(ok)
            }
        }
        """
        let plan = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: content,
            selection: lineSelection(content, 3, 3),
            methodName: ""
        )
        XCTAssertTrue(plan.nameSuggestions.contains("makeOk"))
        XCTAssertTrue(
            plan.nameSuggestions.contains("validateInputCarefully"))

        let unbalanced = Refactoring.extractMethodPlan(
            filePath: "A.swift", content: content,
            selection: lineSelection(content, 4, 5),
            methodName: "showOk"
        )
        XCTAssertFalse(unbalanced.canApply)
        XCTAssertTrue(unbalanced.issues.contains {
            $0.severity == .blocker && $0.message.contains("花括号")
        })
    }

    // MARK: - 提取提示

    func testExtractHintsFindLongFunction() {
        var body: [String] = []
        for block in 0..<9 {
            for line in 0..<5 {
                body.append("        print(\(block * 10 + line))")
            }
            body.append("")
        }
        let content = """
        struct Worker {
            func big() {
        \(body.joined(separator: "\n"))
            }
            func small() {
                print(1)
            }
        }
        """
        let hints = Refactoring.extractHints(
            filePath: "A.swift", content: content
        )
        XCTAssertEqual(hints.count, 1)
        XCTAssertEqual(hints.first?.functionName, "big")
        XCTAssertTrue((hints.first?.bodyLineCount ?? 0) >= 40)
        XCTAssertTrue(hints.first?.hasSuggestion == true)
        if let hint = hints.first {
            XCTAssertTrue(hint.suggestedStartLine > hint.functionLine)
            XCTAssertTrue(
                hint.suggestedEndLine - hint.suggestedStartLine + 1 <= 20)
        }
        // 非 Swift 文件不给提示。
        XCTAssertTrue(Refactoring.extractHints(
            filePath: "README.md", content: content
        ).isEmpty)
    }

    // MARK: - store 应用

    private func makeWorkspace() -> (WorkspaceStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "MiniXcodeTests-\(UUID().uuidString)", isDirectory: true
            )
        let workspace = WorkspaceStore(
            projectStore: ProjectStore(
                storageURL: directory.appendingPathComponent("projects.json")
            ),
            signingManager: SigningManager(),
            debugger: DebuggerEngine(),
            toolchainRoot: directory.appendingPathComponent(
                "Toolchain", isDirectory: true
            )
        )
        return (workspace, directory)
    }

    func testWorkspaceApplyRenameSavesAndStalePlanAborts() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(workspace.createProject(
            name: "Demo", template: .swiftUIApp
        ))
        workspace.addFile(path: "A.swift")
        workspace.addFile(path: "B.swift")
        let fileA = try XCTUnwrap(workspace.allFiles.first {
            $0.relativePath == "A.swift"
        })
        let fileB = try XCTUnwrap(workspace.allFiles.first {
            $0.relativePath == "B.swift"
        })
        fileA.content = "struct Foo {}\n"
        fileB.content = "let value = Foo()\n"

        let files = workspace.fileSnapshots
        let plan = Refactoring.renamePlan(
            files: files,
            target: try target("Foo", in: files),
            newName: "Bar"
        )
        XCTAssertTrue(plan.canApply, "\(plan.issues)")
        let outcome = workspace.applyRefactorChanges(
            plan.changes, summary: "重命名「Foo」→「Bar」"
        )
        XCTAssertNil(outcome.errorMessage)
        XCTAssertEqual(outcome.appliedFileCount, 2)
        XCTAssertEqual(fileA.content, "struct Bar {}\n")
        XCTAssertEqual(fileB.content, "let value = Bar()\n")
        XCTAssertFalse(fileA.isDirty)
        XCTAssertFalse(fileB.isDirty)

        // 预览后改过文件：整批中止，另一个文件也不动。
        let staleFiles = workspace.fileSnapshots
        let stalePlan = Refactoring.renamePlan(
            files: staleFiles,
            target: try target("Bar", in: staleFiles),
            newName: "Baz"
        )
        fileA.content = "struct Bar { var x = 1 }\n"
        let staleOutcome = workspace.applyRefactorChanges(
            stalePlan.changes, summary: "重命名「Bar」→「Baz」"
        )
        XCTAssertNotNil(staleOutcome.errorMessage)
        XCTAssertEqual(fileB.content, "let value = Bar()\n")
    }
}

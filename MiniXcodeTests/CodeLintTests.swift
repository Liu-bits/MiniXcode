import XCTest
@testable import MiniXcode

/// Lint 检查测试：26 条规则的命中与不误报（注释/字符串/
/// 多行字符串内部）、可修复项应用与原文校验、抑制注释、
/// .swiftlint.yml 子集、全项目扫描、设置持久化与命令登记。
/// 全部走 MXCodeLinter 纯逻辑。
final class CodeLintTests: XCTestCase {

    private func lint(
        _ text: String,
        path: String = "A.swift",
        config: MXLintConfiguration = MXLintConfiguration()
    ) -> MXLintReport {
        MXCodeLinter.lint(
            text: text, filePath: path, configuration: config
        )
    }

    private func issues(
        _ report: MXLintReport, _ rule: MXLintRule
    ) -> [MXLintIssue] {
        report.issues.filter { $0.rule == rule }
    }

    func testCleanFileHasNoIssues() {
        let report = lint("""
        import Foundation

        struct A {
            var x: Int
            func f() -> Int {
                x + 1
            }
        }

        """)
        XCTAssertTrue(report.isClean, "\(report.issues)")
        XCTAssertEqual(report.scannedFileCount, 1)
    }

    func testSupportsOnlySwift() {
        XCTAssertTrue(MXCodeLinter.supports(fileExtension: "swift"))
        XCTAssertTrue(MXCodeLinter.supports(fileExtension: ""))
        XCTAssertFalse(MXCodeLinter.supports(fileExtension: "md"))
        XCTAssertFalse(MXCodeLinter.supports(fileExtension: "json"))
    }

    // MARK: - 安全类

    func testForceUnwrapCastTryAndNonMatches() {
        let report = lint("""
        let a = b!
        let c = d as! Int
        let e = try! f()
        let g = h != i
        var outlet: UILabel!
        let s = "x! as! try!"
        // y! as! try!
        let t = try? f()

        """)
        XCTAssertEqual(issues(report, .forceUnwrap).count, 1)
        XCTAssertEqual(issues(report, .forceUnwrap).first?.line, 1)
        XCTAssertEqual(issues(report, .forceCast).count, 1)
        XCTAssertEqual(issues(report, .forceTry).count, 1)
    }

    func testPrintAndTodoOnlyInCodeAndComments() {
        let source = """
        print("hi") // TODO: 修掉
        let s = "TODO: 字符串里的不算"
        // FIXME: 另一个

        """
        let report = lint(source)
        XCTAssertEqual(issues(report, .printStatement).count, 1)
        XCTAssertEqual(issues(report, .todo).count, 2)
        // 测试文件里 print 不报。
        let testReport = lint(source, path: "FooTests.swift")
        XCTAssertEqual(issues(testReport, .printStatement).count, 0)
        XCTAssertEqual(issues(testReport, .todo).count, 2)
    }

    func testEmptyCatchAndFallthrough() {
        let report = lint("""
        func f() {
            do {
                try g()
            } catch {
            }
            do {
                try g()
            } catch {}
            switch x {
            case .a:
                fallthrough
            default:
                break
            }
        }

        """)
        XCTAssertEqual(issues(report, .emptyCatch).count, 2)
        XCTAssertEqual(issues(report, .fallthrough).count, 1)
    }

    // MARK: - 空白类与修复

    func testWhitespaceFixesApplyAll() {
        let source = "let a = 1   \n\n\n\nlet b = 2"
        let report = lint(source)
        XCTAssertEqual(issues(report, .trailingWhitespace).count, 1)
        XCTAssertEqual(issues(report, .verticalWhitespace).count, 2)
        XCTAssertEqual(issues(report, .trailingNewline).count, 1)
        let outcome = MXCodeLinter.applyFixes(
            issues: report.issues, to: source
        )
        XCTAssertEqual(outcome.text, "let a = 1\n\nlet b = 2\n")
        XCTAssertEqual(outcome.appliedIssueCount, 4)
        XCTAssertEqual(outcome.skippedIssueCount, 0)
        XCTAssertTrue(lint(outcome.text).isClean)
    }

    func testMultilineStringInteriorProtected() {
        let source = "let s = \"\"\"\n"
            + "  keep   \n"
            + "\n\n\n"
            + "  \"\"\"\n"
        let report = lint(source)
        XCTAssertEqual(issues(report, .trailingWhitespace).count, 0)
        XCTAssertEqual(issues(report, .verticalWhitespace).count, 0)
    }

    func testMixedIndentationFix() {
        let source = " \tlet a = 1\n"
        let report = lint(source)
        XCTAssertEqual(issues(report, .mixedIndentation).count, 1)
        let outcome = MXCodeLinter.applyFixes(
            issues: report.issues, to: source
        )
        XCTAssertEqual(outcome.text, "     let a = 1\n")
    }

    func testStaleAndOverlappingFixesSkipped() {
        let source = "let a = 1   \n"
        let report = lint(source)
        let issue = try! XCTUnwrap(
            issues(report, .trailingWhitespace).first
        )
        // 原文在检查后被改过：跳过不乱改。
        let changed = "let a = 22   \n"
        let stale = MXCodeLinter.applyFixes(
            issues: [issue], to: changed
        )
        XCTAssertEqual(stale.appliedIssueCount, 0)
        XCTAssertEqual(stale.skippedIssueCount, 1)
        XCTAssertEqual(stale.text, changed)
        // 同一修复重复应用：第二处重叠跳过。
        let twice = MXCodeLinter.applyFixes(
            issues: [issue, issue], to: source
        )
        XCTAssertEqual(twice.appliedIssueCount, 1)
        XCTAssertEqual(twice.skippedIssueCount, 1)
        XCTAssertEqual(twice.text, "let a = 1\n")
    }

    // MARK: - 规模类

    func testLineAndFileLengthThresholds() {
        var config = MXLintConfiguration()
        config.lineLengthWarning = 10
        config.lineLengthError = 20
        config.fileLengthWarning = 3
        config.fileLengthError = 100
        let report = lint(
            "let a = 1234567\nlet b = 12345678901234567890\n"
                + "let c = 1\nlet d = 2\n",
            config: config
        )
        let lineIssues = issues(report, .lineLength)
        XCTAssertEqual(lineIssues.count, 2)
        XCTAssertEqual(lineIssues.first?.severity, .warning)
        XCTAssertEqual(lineIssues.last?.severity, .error)
        XCTAssertEqual(issues(report, .fileLength).count, 1)
    }

    func testFunctionTypeLengthNestingComplexity() {
        var config = MXLintConfiguration()
        config.functionBodyLengthWarning = 2
        config.typeBodyLengthWarning = 2
        config.nestingWarning = 3
        config.cyclomaticComplexityWarning = 2
        let report = lint("""
        struct Big {
            var a: Int
            var b: Int
            var c: Int
            func f() {
                if a > 0 && b > 0 {
                    if c > 0 {
                        print(a)
                    }
                }
                for i in 0..<3 {
                    print(i)
                }
            }
        }

        """, config: config)
        XCTAssertEqual(issues(report, .typeBodyLength).count, 1)
        XCTAssertEqual(issues(report, .functionBodyLength).count, 1)
        XCTAssertEqual(issues(report, .nesting).count, 1)
        XCTAssertEqual(
            issues(report, .cyclomaticComplexity).count, 1
        )
    }

    func testOptionalTypeIsNotTernaryBranch() {
        var config = MXLintConfiguration()
        config.cyclomaticComplexityWarning = 1
        let optionalOnly = lint("""
        func f() {
            let a: Int? = nil
            let b: String? = nil
            _ = a
            _ = b
        }

        """, config: config)
        XCTAssertEqual(
            issues(optionalOnly, .cyclomaticComplexity).count, 0
        )
        let ternary = lint("""
        func f() {
            let a = flag ? 1 : 2
            _ = a
        }

        """, config: config)
        XCTAssertEqual(
            issues(ternary, .cyclomaticComplexity).count, 1
        )
    }

    // MARK: - 风格类与修复

    func testStyleRulesAndFixAll() {
        let source = """
        struct A {
            var x:Int
            func f(a:Int,b: Int) -> Void {
                foo(a,b);
            }
        }
        enum E: String {
            case home = "home"
            case away = "away2"
        }
        static public func g() {}
        fileprivate var y = 1

        """
        let report = lint(source)
        XCTAssertEqual(issues(report, .colonSpacing).count, 2)
        XCTAssertEqual(issues(report, .commaSpacing).count, 2)
        XCTAssertEqual(issues(report, .redundantVoidReturn).count, 1)
        XCTAssertEqual(issues(report, .semicolon).count, 1)
        XCTAssertEqual(
            issues(report, .redundantStringEnumValue).count, 1
        )
        XCTAssertEqual(issues(report, .modifierOrder).count, 1)
        XCTAssertEqual(
            issues(report, .privateOverFileprivate).count, 1
        )
        let outcome = MXCodeLinter.applyFixes(
            issues: report.issues, to: source
        )
        XCTAssertTrue(outcome.text.contains("var x: Int"))
        XCTAssertTrue(
            outcome.text.contains("func f(a: Int, b: Int) {")
        )
        XCTAssertTrue(outcome.text.contains("foo(a, b)"))
        XCTAssertTrue(outcome.text.contains("case home\n"))
        XCTAssertTrue(outcome.text.contains("case away = \"away2\""))
        XCTAssertTrue(
            outcome.text.contains("public static func g()")
        )
        XCTAssertTrue(outcome.text.contains("private var y = 1"))
        XCTAssertEqual(outcome.skippedIssueCount, 0)
    }

    func testOpeningBraceTightAndAllman() {
        let source = "func f(){\n}\nfunc g()\n{\n}\n"
        let report = lint(source)
        let braceIssues = issues(report, .openingBrace)
        XCTAssertEqual(braceIssues.count, 2)
        XCTAssertEqual(braceIssues.filter(\.isFixable).count, 1)
        let outcome = MXCodeLinter.applyFixes(
            issues: braceIssues, to: source
        )
        XCTAssertTrue(outcome.text.hasPrefix("func f() {\n"))
    }

    func testColonSpaceBeforeAndArrowSpacingFix() {
        let source = "var x : Int = 1\n"
            + "func f() ->Int {\n    return 1\n}\n"
        let report = lint(source)
        XCTAssertEqual(issues(report, .colonSpacing).count, 2)
        let outcome = MXCodeLinter.applyFixes(
            issues: report.issues, to: source
        )
        XCTAssertTrue(outcome.text.contains("var x: Int = 1"))
        XCTAssertTrue(outcome.text.contains("func f() -> Int {"))
    }

    func testIdentifierNaming() {
        let report = lint("""
        struct foo {}
        struct Bar {}
        func Baz() {}
        var Qux = 1
        let MAX_COUNT = 10
        class Child: Parent {
            override func Baz2() {}
        }

        """)
        let naming = issues(report, .identifierName)
        XCTAssertEqual(naming.count, 3)
        XCTAssertTrue(
            naming.contains { $0.messageZH.contains("foo") }
        )
        XCTAssertTrue(
            naming.contains { $0.messageZH.contains("Baz") }
        )
        XCTAssertTrue(
            naming.contains { $0.messageZH.contains("Qux") }
        )
    }

    // MARK: - 抑制与配置

    func testSuppressionComments() {
        let report = lint("""
        let a = b!
        // swiftlint:disable:next force_unwrap
        let c = d!
        let e = f! // swiftlint:disable:this force_unwrap
        // swiftlint:disable force_unwrap
        let g = h!
        // swiftlint:enable force_unwrap
        let i = j!

        """)
        XCTAssertEqual(issues(report, .forceUnwrap).count, 2)
        XCTAssertEqual(report.suppressedCount, 3)
    }

    func testSuppressionInStringDoesNotCount() {
        let report = lint("""
        let s = "swiftlint:disable:next force_unwrap"
        let a = b!

        """)
        XCTAssertEqual(issues(report, .forceUnwrap).count, 1)
        XCTAssertEqual(report.suppressedCount, 0)
    }

    func testDisabledRulesConfig() {
        var config = MXLintConfiguration()
        config.disabledRules = [.forceUnwrap, .printStatement]
        let report = lint(
            "let a = b!\nprint(a)\n", config: config
        )
        XCTAssertTrue(report.isClean, "\(report.issues)")
    }

    func testSwiftLintYAMLSubset() {
        let yaml = """
        disabled_rules:
          - force_unwrap
          - unknown_rule_xyz
        line_length:
          warning: 90
          error: 140
        function_body_length: 30
        opt_in_rules:
          - empty_count
        """
        let config = MXLintConfiguration()
            .applyingSwiftLintYAML(yaml)
        XCTAssertTrue(config.disabledRules.contains(.forceUnwrap))
        XCTAssertEqual(config.lineLengthWarning, 90)
        XCTAssertEqual(config.lineLengthError, 140)
        XCTAssertEqual(config.functionBodyLengthWarning, 30)

        let inline = MXLintConfiguration().applyingSwiftLintYAML(
            "disabled_rules: [todo, print_statement]\n"
        )
        XCTAssertTrue(inline.disabledRules.contains(.todo))
        XCTAssertTrue(
            inline.disabledRules.contains(.printStatement)
        )
    }

    func testLintProjectScansSwiftAndUsesYAML() {
        let files = [
            ProjectFileSnapshot(
                path: "A.swift", content: "let a = b!\n"
            ),
            ProjectFileSnapshot(
                path: "B.md", content: "let a = b!\n"
            ),
            ProjectFileSnapshot(
                path: "Sub/C.swift", content: "print(1)\n"
            ),
            ProjectFileSnapshot(
                path: ".swiftlint.yml",
                content: "disabled_rules:\n  - force_unwrap\n"
            ),
        ]
        let report = MXCodeLinter.lintProject(files: files)
        XCTAssertEqual(report.scannedFileCount, 2)
        XCTAssertTrue(report.usedSwiftLintConfig)
        XCTAssertEqual(issues(report, .forceUnwrap).count, 0)
        XCTAssertEqual(issues(report, .printStatement).count, 1)
        XCTAssertEqual(report.groupedByFile.count, 1)
        XCTAssertEqual(
            report.groupedByFile.first?.filePath, "Sub/C.swift"
        )
    }

    // MARK: - 设置与命令登记

    func testLintSettingsPersistAndReset() {
        let suite = "mx.tests.lint.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.lintDisabledRules.isEmpty)
        XCTAssertEqual(settings.lintLineLength, 120)
        XCTAssertEqual(
            settings.lintConfiguration.lineLengthError, 200
        )

        settings.lintDisabledRules = [.todo, .printStatement]
        settings.lintLineLength = 100
        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(
            restored.lintDisabledRules, [.todo, .printStatement]
        )
        XCTAssertEqual(restored.lintLineLength, 100)
        XCTAssertFalse(
            restored.lintConfiguration.isEnabled(.todo)
        )

        restored.resetToDefaults()
        XCTAssertTrue(restored.lintDisabledRules.isEmpty)
        XCTAssertEqual(restored.lintLineLength, 120)
    }

    func testLintCommandsRegistered() {
        let current = MXCommandRegistry.command(
            for: .lintCurrentFile
        )
        let project = MXCommandRegistry.command(for: .lintProject)
        XCTAssertEqual(current?.shortcut?.displayText, "⌥⌘L")
        XCTAssertTrue(MXCommandID.lintCurrentFile.isEditorCommand)
        XCTAssertFalse(MXCommandID.lintProject.isEditorCommand)
        XCTAssertTrue(
            current?.requirements.contains(.swiftFile) == true
        )
        XCTAssertTrue(
            project?.requirements.contains(.workspace) == true
        )
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        context.hasEditableFile = true
        context.isSwiftFile = true
        XCTAssertTrue(
            MXCommandRegistry.search(
                query: "lint", context: context
            ).contains { $0.id == .lintCurrentFile }
        )
        XCTAssertTrue(
            MXCommandRegistry.search(
                query: "jiancha", context: context
            ).contains { $0.id == .lintProject }
        )
        XCTAssertTrue(current?.isAvailable(in: context) == true)
        XCTAssertTrue(project?.isAvailable(in: context) == true)
    }

    func testHelpTopicExists() {
        let topic = MXHelpGuide.topic(id: "code-lint")
        XCTAssertNotNil(topic)
        XCTAssertTrue(
            MXHelpGuide.search("lint").contains {
                $0.id == "code-lint"
            }
        )
        XCTAssertTrue(
            MXHelpGuide.search("静态检查").contains {
                $0.id == "code-lint"
            }
        )
    }

    func testRuleCatalogComplete() {
        XCTAssertEqual(MXLintRule.allCases.count, 26)
        for rule in MXLintRule.allCases {
            XCTAssertFalse(rule.title(chinese: true).isEmpty)
            XCTAssertFalse(rule.title(chinese: false).isEmpty)
            XCTAssertEqual(
                MXLintRule(rawValue: rule.rawValue), rule
            )
        }
    }
}

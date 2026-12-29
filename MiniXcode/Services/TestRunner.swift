import Combine
import Foundation

// MARK: - 模型

/// 测试框架：XCTest（XCTestCase 子类 + test 前缀方法）与
/// Swift Testing（@Test 函数）。发现与日志解析都按框架区分。
public enum TestFrameworkKind: String, Codable, Equatable, Sendable {
    case xctest
    case swiftTesting

    public var displayName: String {
        switch self {
        case .xctest: return "XCTest"
        case .swiftTesting: return "Swift Testing"
        }
    }
}

/// 从项目源码里真扫描发现的一个测试用例（不是登记表）。
public struct DiscoveredTestCase: Identifiable, Codable, Equatable, Sendable {
    /// "套件名/用例名"，与日志解析结果的 id 对齐方式一致。
    public var id: String
    public var suiteName: String
    public var name: String
    /// 项目相对路径，如 "Tests/MyAppTests.swift"。
    public var filePath: String
    /// 1 起的行号，点用例可跳回源码。
    public var line: Int
    public var framework: TestFrameworkKind

    public init(
        suiteName: String,
        name: String,
        filePath: String,
        line: Int,
        framework: TestFrameworkKind
    ) {
        self.id = "\(suiteName)/\(name)"
        self.suiteName = suiteName
        self.name = name
        self.filePath = filePath
        self.line = line
        self.framework = framework
    }

    public var displayName: String { "\(suiteName).\(name)" }
}

public enum TestOutcome: String, Codable, Equatable, Sendable {
    case passed
    case failed
    case skipped
}

/// 一个用例的运行结果。来源是真日志解析（Xcode / GitHub Actions /
/// xcodebuild 控制台输出），本机执行后端未接入前不产生假结果。
public struct TestCaseResult: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var suiteName: String
    public var name: String
    public var outcome: TestOutcome
    public var durationSeconds: Double?
    public var failureMessage: String?
    /// 断言失败位置（日志里解析到的文件路径，可能是绝对路径）。
    public var failureFilePath: String?
    public var failureLine: Int?

    public init(
        suiteName: String,
        name: String,
        outcome: TestOutcome,
        durationSeconds: Double? = nil,
        failureMessage: String? = nil,
        failureFilePath: String? = nil,
        failureLine: Int? = nil
    ) {
        self.id = "\(suiteName)/\(name)"
        self.suiteName = suiteName
        self.name = name
        self.outcome = outcome
        self.durationSeconds = durationSeconds
        self.failureMessage = failureMessage
        self.failureFilePath = failureFilePath
        self.failureLine = failureLine
    }

    public var displayName: String { "\(suiteName).\(name)" }
}

/// 一次测试运行的汇总计数（由结果真算，不信日志里的汇总行）。
public struct TestRunSummary: Equatable, Sendable {
    public var passedCount: Int
    public var failedCount: Int
    public var skippedCount: Int
    public var totalDurationSeconds: Double

    public init(results: [TestCaseResult]) {
        passedCount = results.filter { $0.outcome == .passed }.count
        failedCount = results.filter { $0.outcome == .failed }.count
        skippedCount = results.filter { $0.outcome == .skipped }.count
        totalDurationSeconds = results.compactMap(\.durationSeconds).reduce(0, +)
    }

    public var totalCount: Int { passedCount + failedCount + skippedCount }
    public var allPassed: Bool { totalCount > 0 && failedCount == 0 }
}

/// 最近一次导入的测试运行记录，落盘 JSON，重启可看。
public struct TestRunRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var projectName: String
    public var importedAt: Date
    /// 结果来源说明，如「粘贴导入的测试日志」。
    public var sourceDescription: String
    public var results: [TestCaseResult]
    /// 日志汇总行声称执行的用例数（与真解析数对照，解析不到为 nil）。
    public var reportedExecutedCount: Int?

    public init(
        id: UUID = UUID(),
        projectName: String,
        importedAt: Date = Date(),
        sourceDescription: String,
        results: [TestCaseResult],
        reportedExecutedCount: Int? = nil
    ) {
        self.id = id
        self.projectName = projectName
        self.importedAt = importedAt
        self.sourceDescription = sourceDescription
        self.results = results
        self.reportedExecutedCount = reportedExecutedCount
    }

    public var summary: TestRunSummary { TestRunSummary(results: results) }
}

// MARK: - 源码发现

/// 从项目 Swift 源码里发现测试用例。
///
/// 真做的事情：先把注释与字符串字面量抹掉（保留行号），再找类型声明
/// （class/struct/actor/extension）及其大括号范围，XCTestCase 子类
/// （含项目内间接继承、extension 补的方法）里的 `test` 前缀方法、
/// 以及任何位置的 `@Test` 函数，都算用例。普通类里的 test 方法不算，
/// 避免把业务代码误报成测试。
public enum TestDiscovery {

    public static func discover(in files: [ProjectFile]) -> [DiscoveredTestCase] {
        let swiftFiles = files.filter {
            ($0.relativePath as NSString).pathExtension.lowercased() == "swift"
        }
        // 第一遍：收集全部类型声明，先判定哪些是 XCTestCase 子类
        // （含跨文件、间接继承），第二遍才归属用例。
        var declarations: [TypeDeclaration] = []
        var sanitizedByPath: [String: String] = [:]
        for file in swiftFiles {
            let sanitized = sanitize(file.content)
            sanitizedByPath[file.relativePath] = sanitized
            declarations.append(contentsOf: typeDeclarations(
                in: sanitized, filePath: file.relativePath
            ))
        }
        let xctestSuites = xctestSuiteNames(declarations: declarations)

        var found: [DiscoveredTestCase] = []
        var seen: Set<String> = []
        for file in swiftFiles {
            guard let sanitized = sanitizedByPath[file.relativePath] else { continue }
            let fileDeclarations = declarations.filter { $0.filePath == file.relativePath }
            for candidate in testFunctions(in: sanitized) {
                let enclosing = innermostDeclaration(
                    containing: candidate.offset, among: fileDeclarations
                )
                let suiteName: String
                let framework: TestFrameworkKind
                if candidate.isSwiftTesting {
                    framework = .swiftTesting
                    suiteName = enclosing?.name
                        ?? (file.relativePath as NSString).lastPathComponent
                            .replacingOccurrences(of: ".swift", with: "")
                } else {
                    guard let enclosing, xctestSuites.contains(enclosing.name) else {
                        continue
                    }
                    framework = .xctest
                    suiteName = enclosing.name
                }
                let testCase = DiscoveredTestCase(
                    suiteName: suiteName,
                    name: candidate.name,
                    filePath: file.relativePath,
                    line: lineNumber(of: candidate.offset, in: sanitized),
                    framework: framework
                )
                if seen.insert(testCase.id).inserted {
                    found.append(testCase)
                }
            }
        }
        return found.sorted {
            if $0.filePath != $1.filePath { return $0.filePath < $1.filePath }
            return $0.line < $1.line
        }
    }

    // MARK: 内部结构

    private struct TypeDeclaration {
        var name: String
        var inheritedNames: [String]
        var filePath: String
        /// 类型体左大括号在净化文本中的字符偏移。
        var bodyStart: Int
        /// 与之配对的右大括号偏移；找不到配对时为文本末尾。
        var bodyEnd: Int
        var isExtension: Bool
    }

    private struct TestFunctionCandidate {
        var name: String
        var offset: Int
        var isSwiftTesting: Bool
    }

    /// 抹掉注释与字符串内容（换成空格，保留换行与总长度），
    /// 后续正则与大括号配对不受字符串/注释里的假代码干扰。
    static func sanitize(_ source: String) -> String {
        var result: [Character] = []
        result.reserveCapacity(source.count)
        let chars = Array(source)
        var index = 0
        var blockCommentDepth = 0
        while index < chars.count {
            let char = chars[index]
            let next: Character? = index + 1 < chars.count ? chars[index + 1] : nil
            if blockCommentDepth > 0 {
                if char == "/", next == "*" {
                    blockCommentDepth += 1
                    result.append(contentsOf: "  ")
                    index += 2
                } else if char == "*", next == "/" {
                    blockCommentDepth -= 1
                    result.append(contentsOf: "  ")
                    index += 2
                } else {
                    result.append(char == "\n" ? "\n" : " ")
                    index += 1
                }
                continue
            }
            if char == "/", next == "/" {
                while index < chars.count, chars[index] != "\n" {
                    result.append(" ")
                    index += 1
                }
                continue
            }
            if char == "/", next == "*" {
                blockCommentDepth = 1
                result.append(contentsOf: "  ")
                index += 2
                continue
            }
            if char == "\"" {
                // 多行字符串 """ ... """ 与普通 "..."（含转义）。
                let isMultiline = next == "\""
                    && index + 2 < chars.count && chars[index + 2] == "\""
                if isMultiline {
                    result.append(contentsOf: "   ")
                    index += 3
                    while index < chars.count {
                        if chars[index] == "\"", index + 2 < chars.count,
                           chars[index + 1] == "\"", chars[index + 2] == "\"" {
                            result.append(contentsOf: "   ")
                            index += 3
                            break
                        }
                        result.append(chars[index] == "\n" ? "\n" : " ")
                        index += 1
                    }
                } else {
                    result.append(" ")
                    index += 1
                    while index < chars.count, chars[index] != "\n" {
                        let current = chars[index]
                        result.append(" ")
                        index += 1
                        if current == "\\", index < chars.count {
                            result.append(" ")
                            index += 1
                        } else if current == "\"" {
                            break
                        }
                    }
                }
                continue
            }
            result.append(char)
            index += 1
        }
        return String(result)
    }

    private static func typeDeclarations(
        in sanitized: String, filePath: String
    ) -> [TypeDeclaration] {
        let chars = Array(sanitized)
        var declarations: [TypeDeclaration] = []
        let pattern = #"\b(class|struct|actor|extension)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>{]*>)?\s*(?::([^{]*))?\{"#
        for match in matches(of: pattern, in: sanitized) {
            guard match.groups.count >= 3,
                  let kind = match.groups[0],
                  let name = match.groups[1] else { continue }
            // "class func / class var" 是成员修饰符，不是类型声明。
            if kind == "class", ["func", "var", "let"].contains(name) { continue }
            let braceOffset = match.range.upperBound - 1
            let inherited = (match.groups[2] ?? "")
                .split(separator: ",")
                .map { part in
                    part.trimmingCharacters(in: .whitespaces)
                        .split(separator: "<").first.map(String.init) ?? ""
                }
                .filter { !$0.isEmpty }
            declarations.append(TypeDeclaration(
                name: name,
                inheritedNames: inherited,
                filePath: filePath,
                bodyStart: braceOffset,
                bodyEnd: matchingBrace(in: chars, from: braceOffset) ?? chars.count,
                isExtension: kind == "extension"
            ))
        }
        return declarations
    }

    /// XCTestCase 子类名集合：直接继承 + 项目内间接继承（迭代收敛）。
    private static func xctestSuiteNames(
        declarations: [TypeDeclaration]
    ) -> Set<String> {
        var suites: Set<String> = []
        var changed = true
        while changed {
            changed = false
            for declaration in declarations where !declaration.isExtension {
                guard !suites.contains(declaration.name) else { continue }
                if declaration.inheritedNames.contains("XCTestCase")
                    || declaration.inheritedNames.contains(where: suites.contains) {
                    suites.insert(declaration.name)
                    changed = true
                }
            }
        }
        return suites
    }

    private static func testFunctions(
        in sanitized: String
    ) -> [TestFunctionCandidate] {
        var candidates: [TestFunctionCandidate] = []
        // XCTest：func testXxx( —— setUp/tearDown 不以 test 开头，天然排除；
        // test 方法必须是实例方法，static/class func 不算。
        // 不锚定行首：一行写完的用例（{ func testA() {} }）也要发现。
        for match in matches(
            of: #"\b((?:static|class)\s+)?(?:(?:public|internal|fileprivate|private|open|final|override)\s+)*func\s+(test[A-Za-z0-9_]*)\s*\("#,
            in: sanitized
        ) {
            guard (match.groups.first ?? nil) == nil,
                  let name = match.groups.dropFirst().first ?? nil else { continue }
            candidates.append(TestFunctionCandidate(
                name: name, offset: match.range.lowerBound, isSwiftTesting: false
            ))
        }
        // Swift Testing：@Test（可带参数/名称）后跟 func，允许 async/throws。
        for match in matches(
            of: #"@Test\b(?:\s*\((?:[^()]|\([^()]*\))*\))?\s*(?:(?:public|internal|fileprivate|private|static|final|mutating)\s+)*func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#,
            in: sanitized
        ) {
            guard let name = match.groups.first ?? nil else { continue }
            candidates.append(TestFunctionCandidate(
                name: name, offset: match.range.lowerBound, isSwiftTesting: true
            ))
        }
        return candidates.sorted { $0.offset < $1.offset }
    }

    private static func innermostDeclaration(
        containing offset: Int, among declarations: [TypeDeclaration]
    ) -> TypeDeclaration? {
        declarations
            .filter { offset > $0.bodyStart && offset < $0.bodyEnd }
            .min { ($0.bodyEnd - $0.bodyStart) < ($1.bodyEnd - $1.bodyStart) }
    }

    private static func matchingBrace(in chars: [Character], from start: Int) -> Int? {
        var depth = 0
        var index = start
        while index < chars.count {
            if chars[index] == "{" { depth += 1 }
            if chars[index] == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    private static func lineNumber(of offset: Int, in text: String) -> Int {
        var line = 1
        for (index, char) in text.enumerated() where index < offset {
            if char == "\n" { line += 1 }
        }
        return line
    }

    // MARK: 正则小工具（偏移统一用字符数，与净化文本对齐）

    private struct RegexMatch {
        var range: Range<Int>
        var groups: [String?]
    }

    private static func matches(of pattern: String, in text: String) -> [RegexMatch] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        return regex.matches(in: text, range: fullRange).map { match in
            let groups: [String?] = (1..<match.numberOfRanges).map { groupIndex in
                let range = match.range(at: groupIndex)
                return range.location == NSNotFound ? nil : nsText.substring(with: range)
            }
            // 净化文本与原文等长且 ASCII 占位，UTF-16 偏移与字符偏移
            // 在含非 ASCII 标识符时可能差几位；行号/归属只依赖相对
            // 顺序与大括号范围，统一换算成字符偏移保证自洽。
            let prefix = nsText.substring(to: match.range.location)
            let matched = nsText.substring(with: match.range)
            let start = prefix.count
            return RegexMatch(range: start..<(start + matched.count), groups: groups)
        }
    }
}

// MARK: - 测试日志解析

/// 解析 Xcode / xcodebuild / GitHub Actions 的测试控制台输出。
///
/// 支持 XCTest 的 `Test Case '-[模块.套件 用例]' passed/failed/skipped`
/// 与断言失败行 `路径:行: error: -[套件 用例] : 消息`，以及
/// Swift Testing 的 `✔/✘ Test 用例() passed/failed after X seconds`
/// 与 `recorded an issue at 路径:行:列:`。解析不到任何结果时返回空，
/// 调用方如实报错，不编造通过。
public enum TestLogParser {

    public struct ParsedOutput: Equatable, Sendable {
        public var results: [TestCaseResult]
        /// 汇总行 "Executed N tests" 声称的总数。
        public var reportedExecutedCount: Int?
    }

    public static func parse(_ log: String) -> ParsedOutput {
        var order: [String] = []
        var byID: [String: TestCaseResult] = [:]
        var pendingFailures: [String: (message: String, file: String?, line: Int?)] = [:]
        var reportedExecutedCount: Int?
        var currentSwiftTestingSuite = "Swift Testing"

        func upsert(_ result: TestCaseResult) {
            if byID[result.id] == nil { order.append(result.id) }
            var merged = result
            if merged.failureMessage == nil,
               let pending = pendingFailures[result.id] {
                merged.failureMessage = pending.message
                merged.failureFilePath = pending.file
                merged.failureLine = pending.line
            }
            // 同一用例重复出现（重跑）以最后一次为准，
            // 但保留已解析到的失败详情。
            if let existing = byID[result.id],
               merged.failureMessage == nil {
                merged.failureMessage = existing.failureMessage
                merged.failureFilePath = existing.failureFilePath
                merged.failureLine = existing.failureLine
            }
            byID[result.id] = merged
        }

        for rawLine in log.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            // 汇总行：Executed 12 tests, with 2 failures (1 unexpected) in ...
            if let match = firstMatch(
                of: #"Executed (\d+) tests?"#, in: line
            ), let count = match.first ?? nil {
                reportedExecutedCount = Int(count)
                continue
            }

            // XCTest 断言失败：/path/File.swift:42: error: -[Suite testFoo] : 消息
            // 也兼容 Suite.testFoo 写法。
            if let failure = parseXCTestFailureLine(line) {
                let id = "\(failure.suite)/\(failure.name)"
                if pendingFailures[id] == nil {
                    pendingFailures[id] = (failure.message, failure.file, failure.line)
                }
                continue
            }

            // XCTest 结果行。
            if let result = parseXCTestResultLine(line) {
                upsert(result)
                continue
            }

            // Swift Testing 套件上下文：◇ Suite "名称" started. / Suite 名称
            if let suite = parseSwiftTestingSuiteLine(line) {
                currentSwiftTestingSuite = suite
                continue
            }

            // Swift Testing issue 行先于结果行出现，暂存失败详情。
            if let issue = parseSwiftTestingIssueLine(
                line, suite: currentSwiftTestingSuite
            ) {
                if pendingFailures[issue.id] == nil {
                    pendingFailures[issue.id] = (
                        issue.message, issue.file, issue.line
                    )
                }
                continue
            }

            // Swift Testing 结果行。
            if let result = parseSwiftTestingResultLine(
                line, suite: currentSwiftTestingSuite
            ) {
                upsert(result)
                continue
            }
        }

        // 只有断言失败行、没有结果行（日志被截断）也算真失败，不能丢。
        for (id, pending) in pendingFailures where byID[id] == nil {
            let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            order.append(id)
            byID[id] = TestCaseResult(
                suiteName: parts[0],
                name: parts[1],
                outcome: .failed,
                failureMessage: pending.message,
                failureFilePath: pending.file,
                failureLine: pending.line
            )
        }

        return ParsedOutput(
            results: order.compactMap { byID[$0] },
            reportedExecutedCount: reportedExecutedCount
        )
    }

    // MARK: XCTest 行

    private static func parseXCTestResultLine(_ line: String) -> TestCaseResult? {
        // Test Case '-[Module.Suite testFoo]' passed (0.123 seconds).
        // Test Case 'Suite.testFoo' failed (0.045 seconds).
        let pattern = #"Test Case '(?:-\[(?:[A-Za-z0-9_]+\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]|([A-Za-z0-9_]+)\.([A-Za-z0-9_]+))' (passed|failed|skipped)(?: \(([0-9.]+) seconds?\))?"#
        guard let groups = firstMatch(of: pattern, in: line) else { return nil }
        let suite = groups[0] ?? groups[2]
        let name = groups[1] ?? groups[3]
        guard let suite, let name, let outcomeText = groups[4] else { return nil }
        let outcome: TestOutcome
        switch outcomeText {
        case "passed": outcome = .passed
        case "skipped": outcome = .skipped
        default: outcome = .failed
        }
        return TestCaseResult(
            suiteName: suite,
            name: name,
            outcome: outcome,
            durationSeconds: groups[5].flatMap(Double.init)
        )
    }

    private static func parseXCTestFailureLine(
        _ line: String
    ) -> (suite: String, name: String, message: String, file: String?, line: Int?)? {
        // /path/File.swift:42: error: -[Suite testFoo] : XCTAssertEqual failed: ...
        let bracketPattern = #"^(.+?\.swift):(\d+)(?::\d+)?: error: -\[([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\] : (.+)$"#
        if let groups = firstMatch(of: bracketPattern, in: line),
           let file = groups[0], let lineText = groups[1],
           let suite = groups[2], let name = groups[3], let message = groups[4] {
            return (suite, name, message, file, Int(lineText))
        }
        // File.swift:42: error: Suite.testFoo : 消息
        let dottedPattern = #"^(.+?\.swift):(\d+)(?::\d+)?: error: ([A-Za-z0-9_]+)\.([A-Za-z0-9_]+) : (.+)$"#
        if let groups = firstMatch(of: dottedPattern, in: line),
           let file = groups[0], let lineText = groups[1],
           let suite = groups[2], let name = groups[3], let message = groups[4] {
            return (suite, name, message, file, Int(lineText))
        }
        return nil
    }

    // MARK: Swift Testing 行

    private static func parseSwiftTestingSuiteLine(_ line: String) -> String? {
        // ◇ Suite "计算器" started. / ✔ Suite 计算器 passed after ...
        let quoted = #"[◇✔✘] Suite "([^"]+)""#
        if let groups = firstMatch(of: quoted, in: line) {
            return groups.first ?? nil
        }
        let plain = #"[◇✔✘] Suite ([A-Za-z0-9_]+) (?:started|passed|failed)"#
        if let groups = firstMatch(of: plain, in: line) {
            return groups.first ?? nil
        }
        return nil
    }

    private static func parseSwiftTestingIssueLine(
        _ line: String, suite: String
    ) -> (id: String, message: String, file: String?, line: Int?)? {
        // ✘ Test foo() recorded an issue at File.swift:12:3: Expectation failed: ...
        let pattern = #"Test ([A-Za-z0-9_]+)\(\) recorded an issue at (.+?\.swift):(\d+)(?::\d+)?: (.+)$"#
        guard let groups = firstMatch(of: pattern, in: line),
              let name = groups[0], let message = groups[3] else { return nil }
        return (
            "\(suite)/\(name)", message, groups[1],
            groups[2].flatMap(Int.init)
        )
    }

    private static func parseSwiftTestingResultLine(
        _ line: String, suite: String
    ) -> TestCaseResult? {
        // ✔ Test foo() passed after 0.001 seconds.
        // ✘ Test foo() failed after 0.002 seconds with 1 issue.
        let pattern = #"Test ([A-Za-z0-9_]+)\(\) (passed|failed|skipped)(?: after ([0-9.]+) seconds?)?"#
        guard line.contains("✔") || line.contains("✘") || line.contains("Test "),
              let groups = firstMatch(of: pattern, in: line),
              let name = groups[0], let outcomeText = groups[1] else { return nil }
        let outcome: TestOutcome
        switch outcomeText {
        case "passed": outcome = .passed
        case "skipped": outcome = .skipped
        default: outcome = .failed
        }
        return TestCaseResult(
            suiteName: suite,
            name: name,
            outcome: outcome,
            durationSeconds: groups[2].flatMap(Double.init)
        )
    }

    private static func firstMatch(of pattern: String, in text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(
            in: text, range: NSRange(location: 0, length: nsText.length)
        ) else { return nil }
        return (1..<match.numberOfRanges).map { groupIndex in
            let range = match.range(at: groupIndex)
            return range.location == NSNotFound ? nil : nsText.substring(with: range)
        }
    }
}

// MARK: - 测试文件模板

/// 新建测试文件模板：真 XCTestCase，写完立刻能被发现扫描到。
/// 诚实边界：当前构建把项目里所有 .swift 当 App 源码，
/// 测试目标分离要等编译器内部库接入时一起做，模板注释里写明。
public enum TestTemplateFactory {

    public static func testFilePath(projectName: String) -> String {
        "Tests/\(ProjectTemplateFactory.sanitizedTypeName(from: projectName))Tests.swift"
    }

    public static func testSuiteName(projectName: String) -> String {
        "\(ProjectTemplateFactory.sanitizedTypeName(from: projectName))Tests"
    }

    public static func makeTestFileContent(projectName: String) -> String {
        let suite = testSuiteName(projectName: projectName)
        return """
        import XCTest

        /// \(projectName) 的单元测试。
        ///
        /// 在 MiniXcode「诊断 → 测试」里能看到这里的用例；
        /// 本机编译运行要等编译器内部库接入，在此之前可把
        /// Xcode / GitHub Actions 的测试日志粘贴导入看结果。
        final class \(suite): XCTestCase {

            func testExample() {
                XCTAssertEqual(1 + 1, 2)
            }

            func testStringIsNotEmpty() throws {
                let name = "\(ProjectTemplateFactory.escapedForSwiftString(projectName))"
                XCTAssertFalse(name.isEmpty)
            }
        }
        """
    }
}

// MARK: - 协调器

/// 测试页单一数据源：发现结果、勾选状态、最近一次运行记录。
/// 记录落盘 JSON（与 BuildCoordinator 同风格），重启可看。
/// 类本身不绑 MainActor，状态变更都在主线程调用。
public final class TestRunCoordinator: ObservableObject {
    @Published public private(set) var discovered: [DiscoveredTestCase] = []
    @Published public private(set) var lastRecord: TestRunRecord?
    /// 被取消勾选的用例 id；默认全部选中，新发现的用例自动选中。
    @Published public private(set) var deselectedIDs: Set<String> = []

    public let rootURL: URL

    public init(rootURL: URL = TestRunCoordinator.defaultRootURL()) {
        self.rootURL = rootURL
        restoreLastRecord()
    }

    public static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("Tests", isDirectory: true)
    }

    // MARK: 发现与勾选

    @discardableResult
    public func refreshDiscovery(project: MiniXcodeProject?) -> [DiscoveredTestCase] {
        discovered = project.map { TestDiscovery.discover(in: $0.files) } ?? []
        // 已不存在的用例不留勾选残留。
        deselectedIDs.formIntersection(Set(discovered.map(\.id)))
        return discovered
    }

    public var selectedTests: [DiscoveredTestCase] {
        discovered.filter { !deselectedIDs.contains($0.id) }
    }

    public func isSelected(_ testCase: DiscoveredTestCase) -> Bool {
        !deselectedIDs.contains(testCase.id)
    }

    public func setSelected(_ testCase: DiscoveredTestCase, selected: Bool) {
        if selected {
            deselectedIDs.remove(testCase.id)
        } else {
            deselectedIDs.insert(testCase.id)
        }
    }

    public func selectAll() { deselectedIDs = [] }

    public func deselectAll() {
        deselectedIDs = Set(discovered.map(\.id))
    }

    /// 按套件分组（保持发现顺序），测试页列表用。
    public var groupedBySuite: [(suite: String, tests: [DiscoveredTestCase])] {
        var order: [String] = []
        var groups: [String: [DiscoveredTestCase]] = [:]
        for testCase in discovered {
            if groups[testCase.suiteName] == nil { order.append(testCase.suiteName) }
            groups[testCase.suiteName, default: []].append(testCase)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    // MARK: 结果

    public func result(for testCase: DiscoveredTestCase) -> TestCaseResult? {
        lastRecord?.results.first { $0.id == testCase.id }
    }

    /// 导入一段测试日志并解析。解析不到任何结果返回 nil，
    /// 不覆盖已有记录，调用方如实提示。
    @discardableResult
    public func importLog(
        _ log: String,
        projectName: String,
        sourceDescription: String = "粘贴导入的测试日志"
    ) -> TestRunRecord? {
        let parsed = TestLogParser.parse(log)
        guard !parsed.results.isEmpty else { return nil }
        let record = TestRunRecord(
            projectName: projectName,
            sourceDescription: sourceDescription,
            results: parsed.results,
            reportedExecutedCount: parsed.reportedExecutedCount
        )
        lastRecord = record
        persist(record)
        return record
    }

    public func clearRecord() {
        lastRecord = nil
        try? FileManager.default.removeItem(at: recordURL)
    }

    // MARK: 持久化

    private var recordURL: URL {
        rootURL.appendingPathComponent("last-test-run.json")
    }

    private func persist(_ record: TestRunRecord) {
        do {
            try FileManager.default.createDirectory(
                at: rootURL, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(record).write(to: recordURL)
        } catch {
            // 保存失败不丢内存里的结果；下次导入会重试落盘。
        }
    }

    private func restoreLastRecord() {
        guard let data = try? Data(contentsOf: recordURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        lastRecord = try? decoder.decode(TestRunRecord.self, from: data)
    }
}

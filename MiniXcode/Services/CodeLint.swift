import Foundation

// MARK: - Lint 检查（纯逻辑，UI 在 LintView）
//
// 本地静态检查，不依赖 SwiftLint/SourceKit/编译器：
// - 规则口径借 SwiftLint 的常用规则名（force_unwrap、
//   line_length、trailing_whitespace 等），项目里已有的
//   .swiftlint.yml 可被读取一个子集（disabled_rules 与
//   line_length/file_length/function_body_length/
//   type_body_length/nesting 的 warning/error 阈值），
//   其余键忽略并在 UI 明说，不假装完整兼容。
// - 代码类规则走 SwiftSourceMask 遮罩：注释与字符串里的
//   print/force unwrap/括号不算；TODO 规则反过来只认注释
//   （复用 TodoMarkers）。多行字符串内部行受保护：
//   行尾空白与连续空行在那里是字符串内容，不报不修。
// - 抑制注释与 SwiftLint 同写法：
//   // swiftlint:disable:next force_unwrap
//   // swiftlint:disable force_unwrap … // swiftlint:enable
//   也认 // lint:disable… 与 // minixcode-lint:disable…；
//   不写规则名表示抑制全部。被抑制的问题计数如实报出。
// - 可修复项带原文校验：应用修复时逐处核对原文没变，
//   变了就跳过并计数，不按旧偏移乱改。
//
// 诚实边界：没有类型推断与语义分析，所以不做
// unused_import/unused_parameter 这类需要编译器信息的
// 规则；命名/复杂度/函数长度是括号栈 + 正则的近似，
// 宏展开、条件编译分支里的代码按文本照查。检查结果是
// 建议不是编译错误，严重程度只分 error/warning/info
// 三档供筛选，不阻止构建。

/// Lint 严重程度（筛选与计数用，不阻止构建）。
public enum MXLintSeverity: String, CaseIterable, Equatable, Sendable {
    case error
    case warning
    case info

    public func title(chinese: Bool) -> String {
        switch self {
        case .error: return chinese ? "错误" : "Error"
        case .warning: return chinese ? "警告" : "Warning"
        case .info: return chinese ? "提示" : "Info"
        }
    }

    public var systemImage: String {
        switch self {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    /// 排序权重：错误在前。
    public var sortOrder: Int {
        switch self {
        case .error: return 0
        case .warning: return 1
        case .info: return 2
        }
    }
}

/// 一条 Lint 规则。rawValue 用 SwiftLint 的规则名，抑制注释
/// 与 .swiftlint.yml 的 disabled_rules 都按这个名字匹配。
public enum MXLintRule: String, CaseIterable, Equatable, Hashable, Sendable {
    case trailingWhitespace = "trailing_whitespace"
    case verticalWhitespace = "vertical_whitespace"
    case trailingNewline = "trailing_newline"
    case mixedIndentation = "mixed_indentation"
    case lineLength = "line_length"
    case fileLength = "file_length"
    case functionBodyLength = "function_body_length"
    case typeBodyLength = "type_body_length"
    case nesting = "nesting"
    case cyclomaticComplexity = "cyclomatic_complexity"
    case forceUnwrap = "force_unwrap"
    case forceCast = "force_cast"
    case forceTry = "force_try"
    case emptyCatch = "empty_catch"
    case `fallthrough` = "fallthrough"
    case printStatement = "print_statement"
    case todo = "todo"
    case identifierName = "identifier_name"
    case colonSpacing = "colon_spacing"
    case commaSpacing = "comma_spacing"
    case openingBrace = "opening_brace"
    case semicolon = "semicolon"
    case redundantVoidReturn = "redundant_void_return"
    case redundantStringEnumValue = "redundant_string_enum_value"
    case modifierOrder = "modifier_order"
    case privateOverFileprivate = "private_over_fileprivate"

    public func title(chinese: Bool) -> String {
        switch self {
        case .trailingWhitespace:
            return chinese ? "行尾空白" : "Trailing Whitespace"
        case .verticalWhitespace:
            return chinese ? "连续空行" : "Vertical Whitespace"
        case .trailingNewline:
            return chinese ? "文末缺少换行" : "Trailing Newline"
        case .mixedIndentation:
            return chinese ? "缩进混用 Tab 与空格" : "Mixed Indentation"
        case .lineLength:
            return chinese ? "行太长" : "Line Length"
        case .fileLength:
            return chinese ? "文件太长" : "File Length"
        case .functionBodyLength:
            return chinese ? "函数体太长" : "Function Body Length"
        case .typeBodyLength:
            return chinese ? "类型体太长" : "Type Body Length"
        case .nesting:
            return chinese ? "嵌套太深" : "Nesting"
        case .cyclomaticComplexity:
            return chinese ? "圈复杂度太高" : "Cyclomatic Complexity"
        case .forceUnwrap:
            return chinese ? "强制解包" : "Force Unwrap"
        case .forceCast:
            return chinese ? "强制转换 as!" : "Force Cast"
        case .forceTry:
            return chinese ? "强制 try!" : "Force Try"
        case .emptyCatch:
            return chinese ? "空 catch" : "Empty Catch"
        case .fallthrough:
            return chinese ? "switch fallthrough" : "Fallthrough"
        case .printStatement:
            return chinese ? "调试 print" : "Print Statement"
        case .todo:
            return chinese ? "TODO / FIXME 标记" : "TODO / FIXME"
        case .identifierName:
            return chinese ? "标识符命名大小写" : "Identifier Name"
        case .colonSpacing:
            return chinese ? "冒号间距" : "Colon Spacing"
        case .commaSpacing:
            return chinese ? "逗号后缺空格" : "Comma Spacing"
        case .openingBrace:
            return chinese ? "开括号位置/间距" : "Opening Brace"
        case .semicolon:
            return chinese ? "行尾多余分号" : "Semicolon"
        case .redundantVoidReturn:
            return chinese ? "多余的 -> Void" : "Redundant Void Return"
        case .redundantStringEnumValue:
            return chinese
                ? "枚举字符串值与 case 名重复"
                : "Redundant String Enum Value"
        case .modifierOrder:
            return chinese ? "修饰符顺序" : "Modifier Order"
        case .privateOverFileprivate:
            return chinese ? "fileprivate 可用 private" : "Private over Fileprivate"
        }
    }

    public var defaultSeverity: MXLintSeverity {
        switch self {
        case .todo, .printStatement, .redundantVoidReturn,
             .redundantStringEnumValue, .privateOverFileprivate:
            return .info
        default:
            return .warning
        }
    }

    /// 这条规则的问题是否可能带一键修复（逐条以 issue.fix 为准）。
    public var isFixable: Bool {
        switch self {
        case .trailingWhitespace, .verticalWhitespace,
             .trailingNewline, .mixedIndentation,
             .colonSpacing, .commaSpacing, .openingBrace,
             .semicolon, .redundantVoidReturn,
             .redundantStringEnumValue, .modifierOrder,
             .privateOverFileprivate:
            return true
        default:
            return false
        }
    }
}

/// Lint 配置：禁用规则 + 各项阈值。设置页与
/// .swiftlint.yml 子集都落到这一份上。
public struct MXLintConfiguration: Equatable, Sendable {
    public var disabledRules: Set<MXLintRule> = []
    public var lineLengthWarning: Int = 120
    public var lineLengthError: Int = 200
    public var fileLengthWarning: Int = 1000
    public var fileLengthError: Int = 2000
    public var functionBodyLengthWarning: Int = 50
    public var functionBodyLengthError: Int = 100
    public var typeBodyLengthWarning: Int = 300
    public var typeBodyLengthError: Int = 500
    public var nestingWarning: Int = 6
    public var cyclomaticComplexityWarning: Int = 10
    public var cyclomaticComplexityError: Int = 20

    public init() {}

    public func isEnabled(_ rule: MXLintRule) -> Bool {
        !disabledRules.contains(rule)
    }

    /// 叠加 .swiftlint.yml 的一个子集：disabled_rules 列表与
    /// 五个长度/嵌套键的 warning/error（或单值）。认不出的
    /// 键与规则名忽略——调用方在 UI 明说只读子集。
    public func applyingSwiftLintYAML(
        _ yaml: String
    ) -> MXLintConfiguration {
        var config = self
        var section: String?
        for rawLine in yaml.components(separatedBy: "\n") {
            let line = rawLine
                .replacingOccurrences(of: "\r", with: "")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indented = line.hasPrefix(" ") || line.hasPrefix("\t")
            if !indented {
                // 顶层键：key: value 或 key:
                guard let colon = trimmed.firstIndex(of: ":")
                else { section = nil; continue }
                let key = String(trimmed[..<colon])
                    .trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[trimmed.index(after: colon)...])
                    .trimmingCharacters(in: .whitespaces)
                section = key
                if key == "disabled_rules", value.hasPrefix("[") {
                    // 内联写法：disabled_rules: [force_unwrap, todo]
                    for token in value
                        .trimmingCharacters(
                            in: CharacterSet(charactersIn: "[] ")
                        )
                        .split(separator: ",") {
                        let name = token.trimmingCharacters(
                            in: CharacterSet(charactersIn: "\"' ")
                        )
                        if let rule = MXLintRule(rawValue: name) {
                            config.disabledRules.insert(rule)
                        }
                    }
                }
                if let number = Int(value) {
                    config.setThreshold(key: key, level: "warning",
                                        value: number)
                }
                continue
            }
            guard let section else { continue }
            if section == "disabled_rules" {
                // - rule_name（可带引号/行尾注释）
                var item = trimmed
                if item.hasPrefix("-") {
                    item = String(item.dropFirst())
                        .trimmingCharacters(in: .whitespaces)
                }
                item = item
                    .trimmingCharacters(
                        in: CharacterSet(charactersIn: "\"' ")
                    )
                if let hash = item.firstIndex(of: "#") {
                    item = String(item[..<hash])
                        .trimmingCharacters(in: .whitespaces)
                }
                if let rule = MXLintRule(rawValue: item) {
                    config.disabledRules.insert(rule)
                }
                continue
            }
            // 阈值子键：warning: 120 / error: 200
            guard let colon = trimmed.firstIndex(of: ":")
            else { continue }
            let level = String(trimmed[..<colon])
                .trimmingCharacters(in: .whitespaces)
            let valueText = String(
                trimmed[trimmed.index(after: colon)...]
            ).trimmingCharacters(in: .whitespaces)
            if let number = Int(valueText) {
                config.setThreshold(key: section, level: level,
                                    value: number)
            }
        }
        return config
    }

    private mutating func setThreshold(
        key: String, level: String, value: Int
    ) {
        guard value > 0 else { return }
        switch (key, level) {
        case ("line_length", "warning"): lineLengthWarning = value
        case ("line_length", "error"): lineLengthError = value
        case ("file_length", "warning"): fileLengthWarning = value
        case ("file_length", "error"): fileLengthError = value
        case ("function_body_length", "warning"):
            functionBodyLengthWarning = value
        case ("function_body_length", "error"):
            functionBodyLengthError = value
        case ("type_body_length", "warning"):
            typeBodyLengthWarning = value
        case ("type_body_length", "error"):
            typeBodyLengthError = value
        case ("nesting", "warning"): nestingWarning = value
        case ("cyclomatic_complexity", "warning"):
            cyclomaticComplexityWarning = value
        case ("cyclomatic_complexity", "error"):
            cyclomaticComplexityError = value
        default: break
        }
    }
}

/// 一处修复编辑。original 是应用前要核对的原文，
/// 对不上就跳过（内容在检查后被改过时不乱改）。
public struct MXLintEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public var original: String

    public init(range: NSRange, replacement: String, original: String) {
        self.range = range
        self.replacement = replacement
        self.original = original
    }
}

/// 一个 Lint 问题。range 是文件内 UTF-16 区间（跳转选中用），
/// line/column 均 1 起。
public struct MXLintIssue: Identifiable, Equatable {
    public var rule: MXLintRule
    public var severity: MXLintSeverity
    public var filePath: String
    public var line: Int
    public var column: Int
    public var range: NSRange
    public var messageZH: String
    public var messageEN: String
    /// 所在行原文（去行首缩进，截断），列表里展示。
    public var snippet: String
    /// 一键修复的编辑集；nil 表示只能手动改。
    public var fixEdits: [MXLintEdit]?

    public var id: String {
        "\(filePath):\(range.location):\(rule.rawValue):\(line)"
    }

    public var isFixable: Bool { fixEdits != nil }

    public func message(chinese: Bool) -> String {
        chinese ? messageZH : messageEN
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line):\(column)"
    }
}

/// 一次检查的报告（单文件或全项目同一形状）。
public struct MXLintReport: Equatable {
    public var issues: [MXLintIssue] = []
    /// 实际扫描的 Swift 文件数。
    public var scannedFileCount: Int = 0
    public var scannedLineCount: Int = 0
    /// 被抑制注释挡下的问题数（如实报出，不假装不存在）。
    public var suppressedCount: Int = 0
    /// 是否叠加了项目 .swiftlint.yml 子集。
    public var usedSwiftLintConfig: Bool = false

    public init() {}

    public func count(severity: MXLintSeverity) -> Int {
        issues.filter { $0.severity == severity }.count
    }

    public var errorCount: Int { count(severity: .error) }
    public var warningCount: Int { count(severity: .warning) }
    public var infoCount: Int { count(severity: .info) }
    public var fixableCount: Int {
        issues.filter(\.isFixable).count
    }
    public var isClean: Bool { issues.isEmpty }

    /// 按文件分组（保持首次出现顺序，组内保持行序）。
    public var groupedByFile: [MXLintFileGroup] {
        MXLintFileGroup.group(issues)
    }
}

/// 按文件分组的问题（全项目结果页的分组单位）。
public struct MXLintFileGroup: Identifiable, Equatable {
    public var filePath: String
    public var issues: [MXLintIssue]
    public var id: String { filePath }

    public static func group(
        _ issues: [MXLintIssue]
    ) -> [MXLintFileGroup] {
        var order: [String] = []
        var groups: [String: [MXLintIssue]] = [:]
        for issue in issues {
            if groups[issue.filePath] == nil {
                order.append(issue.filePath)
            }
            groups[issue.filePath, default: []].append(issue)
        }
        return order.map {
            MXLintFileGroup(filePath: $0, issues: groups[$0] ?? [])
        }
    }
}

/// 应用修复的结果。
public struct MXLintFixOutcome: Equatable {
    public var text: String
    public var appliedIssueCount: Int
    /// 原文对不上或与已应用修复重叠而跳过的问题数。
    public var skippedIssueCount: Int
}

public enum MXCodeLinter {

    /// 只查 Swift 源码（无扩展名按 Swift，与编辑器同口径）。
    public static func supports(fileExtension: String) -> Bool {
        let ext = fileExtension.lowercased()
        return ext.isEmpty || ext == "swift"
    }

    /// 检查单个文件。filePath 只用于展示与测试文件判定
    /// （print 规则在测试文件里不报）。
    public static func lint(
        text: String,
        filePath: String,
        configuration: MXLintConfiguration = MXLintConfiguration()
    ) -> MXLintReport {
        var report = MXLintReport()
        report.scannedFileCount = 1
        let result = lintFile(
            text: text, filePath: filePath,
            configuration: configuration
        )
        report.issues = result.issues
        report.scannedLineCount = result.lineCount
        report.suppressedCount = result.suppressedCount
        return report
    }

    /// 检查全项目：只扫 Swift 文件；快照里有 .swiftlint.yml
    /// 时叠加其子集（disabled_rules 与阈值）并在报告里标明。
    public static func lintProject(
        files: [ProjectFileSnapshot],
        configuration: MXLintConfiguration = MXLintConfiguration(),
        shouldCancel: () -> Bool = { false }
    ) -> MXLintReport {
        var config = configuration
        var report = MXLintReport()
        if let yaml = files.first(where: {
            ($0.path as NSString).lastPathComponent
                == ".swiftlint.yml"
        })?.content {
            config = config.applyingSwiftLintYAML(yaml)
            report.usedSwiftLintConfig = true
        }
        let swiftFiles = files
            .filter {
                supports(
                    fileExtension: ($0.path as NSString)
                        .pathExtension
                ) && !$0.content.contains("\0")
            }
            .sorted { $0.path < $1.path }
        for file in swiftFiles {
            if shouldCancel() { break }
            let result = lintFile(
                text: file.content, filePath: file.path,
                configuration: config
            )
            report.issues.append(contentsOf: result.issues)
            report.scannedFileCount += 1
            report.scannedLineCount += result.lineCount
            report.suppressedCount += result.suppressedCount
        }
        return report
    }

    /// 从项目快照里取 .swiftlint.yml 叠加到配置（单文件检查
    /// 也能用项目配置）；没有则原样返回，第二个值标明是否用上。
    public static func configuration(
        base: MXLintConfiguration,
        projectFiles: [ProjectFileSnapshot]
    ) -> (configuration: MXLintConfiguration, usedYAML: Bool) {
        guard let yaml = projectFiles.first(where: {
            ($0.path as NSString).lastPathComponent
                == ".swiftlint.yml"
        })?.content else { return (base, false) }
        return (base.applyingSwiftLintYAML(yaml), true)
    }

    /// 应用一组问题的修复到文本：逐处核对原文、跳过重叠，
    /// 从后往前应用保证偏移不漂移。
    public static func applyFixes(
        issues: [MXLintIssue], to text: String
    ) -> MXLintFixOutcome {
        let ns = text as NSString
        var accepted: [(issue: MXLintIssue, edits: [MXLintEdit])] = []
        var taken: [NSRange] = []
        var skipped = 0
        // 按首个编辑位置排序，靠前的先占位，重叠的跳过。
        let fixable = issues
            .filter { $0.fixEdits != nil }
            .sorted {
                ($0.fixEdits?.first?.range.location ?? 0)
                    < ($1.fixEdits?.first?.range.location ?? 0)
            }
        for issue in fixable {
            guard let edits = issue.fixEdits, !edits.isEmpty
            else { continue }
            let valid = edits.allSatisfy { edit in
                edit.range.location >= 0
                    && edit.range.location + edit.range.length
                        <= ns.length
                    && ns.substring(with: edit.range) == edit.original
                    && !taken.contains {
                        NSIntersectionRange($0, edit.range).length > 0
                            || ($0.location == edit.range.location
                                && edit.range.length == 0
                                && $0.length == 0)
                    }
            }
            if valid {
                accepted.append((issue, edits))
                taken.append(contentsOf: edits.map(\.range))
            } else {
                skipped += 1
            }
        }
        let result = NSMutableString(string: text)
        let allEdits = accepted
            .flatMap(\.edits)
            .sorted { $0.range.location > $1.range.location }
        for edit in allEdits {
            result.replaceCharacters(
                in: edit.range, with: edit.replacement
            )
        }
        return MXLintFixOutcome(
            text: result as String,
            appliedIssueCount: accepted.count,
            skippedIssueCount: skipped
        )
    }

    // MARK: - 单文件扫描

    private struct FileResult {
        var issues: [MXLintIssue]
        var lineCount: Int
        var suppressedCount: Int
    }

    private struct LineInfo {
        var number: Int // 1 起
        var start: Int // UTF-16 偏移
        var text: String // 原文（不含换行，含可能的 \r 已去掉）
        var masked: String
    }

    private static func lintFile(
        text: String,
        filePath: String,
        configuration config: MXLintConfiguration
    ) -> FileResult {
        let maskedText = SwiftSourceMask.mask(text)
        let lines = makeLines(text: text, masked: maskedText)
        let protected = multilineStringLines(in: text)
        var issues: [MXLintIssue] = []

        func add(
            _ rule: MXLintRule,
            line: Int,
            range: NSRange,
            messageZH: String,
            messageEN: String,
            severity: MXLintSeverity? = nil,
            fixEdits: [MXLintEdit]? = nil
        ) {
            guard config.isEnabled(rule) else { return }
            let clampedLine = min(max(1, line), max(1, lines.count))
            let lineStart = lines.indices.contains(clampedLine - 1)
                ? lines[clampedLine - 1].start : 0
            let snippet = lines.indices.contains(clampedLine - 1)
                ? snippetText(lines[clampedLine - 1].text) : ""
            issues.append(MXLintIssue(
                rule: rule,
                severity: severity ?? rule.defaultSeverity,
                filePath: filePath,
                line: clampedLine,
                column: max(1, range.location - lineStart + 1),
                range: range,
                messageZH: messageZH,
                messageEN: messageEN,
                snippet: snippet,
                fixEdits: fixEdits
            ))
        }

        checkWhitespace(
            lines: lines, text: text, protected: protected,
            config: config, add: add
        )
        checkLengths(
            lines: lines, config: config, add: add
        )
        checkMaskedPatterns(
            lines: lines, filePath: filePath, add: add
        )
        checkStructure(
            lines: lines, config: config, add: add
        )
        checkTodo(
            text: text, filePath: filePath, lines: lines, add: add
        )

        // 抑制注释过滤（计数如实报出）。
        let suppressions = parseSuppressions(lines: lines)
        var kept: [MXLintIssue] = []
        var suppressed = 0
        for issue in issues {
            if suppressions.isSuppressed(
                rule: issue.rule, line: issue.line
            ) {
                suppressed += 1
            } else {
                kept.append(issue)
            }
        }
        kept.sort {
            ($0.line, $0.range.location, $0.rule.rawValue)
                < ($1.line, $1.range.location, $1.rule.rawValue)
        }
        return FileResult(
            issues: kept,
            lineCount: lines.count,
            suppressedCount: suppressed
        )
    }

    private typealias AddIssue = (
        MXLintRule, Int, NSRange, String, String,
        MXLintSeverity?, [MXLintEdit]?
    ) -> Void

    private static func makeLines(
        text: String, masked: String
    ) -> [LineInfo] {
        let original = text.components(separatedBy: "\n")
        let maskedLines = masked.components(separatedBy: "\n")
        var lines: [LineInfo] = []
        var offset = 0
        for (index, raw) in original.enumerated() {
            var lineText = raw
            if lineText.hasSuffix("\r") { lineText.removeLast() }
            var maskedLine = index < maskedLines.count
                ? maskedLines[index] : ""
            if maskedLine.hasSuffix("\r") { maskedLine.removeLast() }
            lines.append(LineInfo(
                number: index + 1, start: offset,
                text: lineText, masked: maskedLine
            ))
            offset += (raw as NSString).length + 1
        }
        return lines
    }

    private static func snippetText(_ line: String) -> String {
        let trimmed = String(
            line.drop(while: { $0 == " " || $0 == "\t" })
        )
        if trimmed.count > 100 {
            return String(trimmed.prefix(100)) + "…"
        }
        return trimmed
    }

    // MARK: 空白类规则

    private static func checkWhitespace(
        lines: [LineInfo],
        text: String,
        protected: Set<Int>,
        config: MXLintConfiguration,
        add: AddIssue
    ) {
        var blankRunStart: Int?
        var blankRunCount = 0
        for line in lines {
            let isBlank = line.text
                .trimmingCharacters(in: .whitespaces).isEmpty
            // 行尾空白（多行字符串内部是内容，不报）。
            if !protected.contains(line.number),
               let last = line.text.last,
               last == " " || last == "\t" {
                var trailingStart = (line.text as NSString).length
                let units = Array(line.text.utf16)
                while trailingStart > 0,
                      units[trailingStart - 1] == 0x20
                        || units[trailingStart - 1] == 0x09 {
                    trailingStart -= 1
                }
                let range = NSRange(
                    location: line.start + trailingStart,
                    length: units.count - trailingStart
                )
                add(
                    .trailingWhitespace, line.number, range,
                    "行尾有空白字符",
                    "Trailing whitespace",
                    nil,
                    [MXLintEdit(
                        range: range, replacement: "",
                        original: (text as NSString)
                            .substring(with: range)
                    )]
                )
            }
            // 缩进混用 Tab 与空格。
            let indent = String(line.text.prefix(while: {
                $0 == " " || $0 == "\t"
            }))
            if indent.contains(" ") && indent.contains("\t"),
               !isBlank {
                let range = NSRange(
                    location: line.start,
                    length: (indent as NSString).length
                )
                let fixed = indent.replacingOccurrences(
                    of: "\t", with: "    "
                )
                add(
                    .mixedIndentation, line.number, range,
                    "缩进混用了 Tab 与空格",
                    "Indentation mixes tabs and spaces",
                    nil,
                    [MXLintEdit(
                        range: range, replacement: fixed,
                        original: indent
                    )]
                )
            }
            // 连续空行（多行字符串内部不算）。
            if isBlank, !protected.contains(line.number) {
                if blankRunStart == nil {
                    blankRunStart = line.number
                    blankRunCount = 0
                }
                blankRunCount += 1
                if blankRunCount == 2, let start = blankRunStart {
                    // 修复：删掉多余空行整行（含其换行）。
                    // 多余行数在扫完这一段前未知，先只报，
                    // 修复编辑在段尾统一补——这里改为逐行
                    // 删当前空行，fix-all 逐个应用同样收敛。
                    let range = NSRange(
                        location: line.start,
                        length: (line.text as NSString).length
                    )
                    add(
                        .verticalWhitespace, line.number, range,
                        "连续空行超过一行（从第 \(start) 行起）",
                        "More than one consecutive blank line",
                        nil,
                        [deleteLineEdit(
                            line: line, lines: lines, text: text
                        )].compactMap { $0 }
                    )
                } else if blankRunCount > 2 {
                    let range = NSRange(
                        location: line.start,
                        length: (line.text as NSString).length
                    )
                    add(
                        .verticalWhitespace, line.number, range,
                        "连续空行超过一行",
                        "More than one consecutive blank line",
                        nil,
                        [deleteLineEdit(
                            line: line, lines: lines, text: text
                        )].compactMap { $0 }
                    )
                }
            } else {
                blankRunStart = nil
                blankRunCount = 0
            }
        }
        // 文末换行：非空文件最后一行非空且全文不以 \n 结尾。
        if !text.isEmpty, !text.hasSuffix("\n"),
           let last = lines.last {
            let range = NSRange(
                location: (text as NSString).length, length: 0
            )
            add(
                .trailingNewline, last.number, range,
                "文件末尾缺少换行",
                "File should end with a newline",
                nil,
                [MXLintEdit(
                    range: range, replacement: "\n", original: ""
                )]
            )
        }
    }

    /// 删除一整行（含行尾换行；最后一行则删行首换行）。
    private static func deleteLineEdit(
        line: LineInfo, lines: [LineInfo], text: String
    ) -> MXLintEdit? {
        let ns = text as NSString
        let lineLength = (line.text as NSString).length
        if line.number < lines.count {
            // 不是最后一行：连同后面的 \n 一起删。
            let range = NSRange(
                location: line.start, length: lineLength + 1
            )
            guard range.location + range.length <= ns.length
            else { return nil }
            return MXLintEdit(
                range: range, replacement: "",
                original: ns.substring(with: range)
            )
        }
        guard line.start > 0 else { return nil }
        let range = NSRange(
            location: line.start - 1, length: lineLength + 1
        )
        guard range.location + range.length <= ns.length
        else { return nil }
        return MXLintEdit(
            range: range, replacement: "",
            original: ns.substring(with: range)
        )
    }

    // MARK: 长度类规则

    private static func checkLengths(
        lines: [LineInfo],
        config: MXLintConfiguration,
        add: AddIssue
    ) {
        for line in lines {
            let length = line.text.count
            if length > config.lineLengthWarning {
                let isError = length > config.lineLengthError
                add(
                    .lineLength, line.number,
                    NSRange(
                        location: line.start
                            + config.lineLengthWarning,
                        length: 1
                    ),
                    "行长 \(length) 字符，超过 "
                        + "\(isError ? config.lineLengthError : config.lineLengthWarning)",
                    "Line is \(length) characters long",
                    isError ? .error : .warning,
                    nil
                )
            }
        }
        // 文末换行产生的最后一个空行不算文件行数。
        var fileLines = lines.count
        if let last = lines.last, last.text.isEmpty, fileLines > 1 {
            fileLines -= 1
        }
        if fileLines > config.fileLengthWarning {
            let isError = fileLines > config.fileLengthError
            let reportLine = min(
                config.fileLengthWarning + 1, max(1, lines.count)
            )
            let start = lines.indices.contains(reportLine - 1)
                ? lines[reportLine - 1].start : 0
            add(
                .fileLength, reportLine,
                NSRange(location: start, length: 0),
                "文件 \(fileLines) 行，超过 "
                    + "\(isError ? config.fileLengthError : config.fileLengthWarning) 行，考虑拆分",
                "File is \(fileLines) lines long; consider splitting",
                isError ? .error : .warning,
                nil
            )
        }
    }

    // MARK: 遮罩正则类规则

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // 模式都是写死的常量，编译失败是编程错误。
        try! NSRegularExpression(pattern: pattern)
    }

    private static let forceCastRegex = regex(#"\bas!"#)
    private static let forceTryRegex = regex(#"\btry!"#)
    private static let forceUnwrapRegex =
        regex(#"[A-Za-z0-9_\)\]]!"#)
    private static let printRegex = regex(#"\bprint\s*\("#)
    private static let commaRegex = regex(#",(?=[^\s\)\]])"#)
    private static let colonTightRegex =
        regex(#"([A-Za-z_][A-Za-z0-9_]*):(?=[A-Z\[])"#)
    private static let colonSpaceBeforeRegex =
        regex(#"([A-Za-z_][A-Za-z0-9_]*) +:(?=\s)"#)
    private static let openingBraceTightRegex =
        regex(#"[A-Za-z0-9_\)\]]\{"#)
    private static let closingBraceTightRegex =
        regex(#"\}(?=[A-Za-z])"#)
    private static let arrowSpacingRegex =
        regex(#"->(?=[A-Za-z_\(\[])|->\s{2,}(?=[A-Za-z_\(\[])"#)
    private static let redundantVoidRegex =
        regex(#"(\s*->\s*(?:Void|\(\)))(?=\s*(?:\{|$))"#)
    private static let typeNameRegex = regex(
        #"\b(?:class|struct|enum|protocol|actor|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)"#
    )
    private static let memberNameRegex = regex(
        #"\b(?:func|var|let)\s+([A-Za-z_][A-Za-z0-9_]*)"#
    )
    private static let fileprivateRegex = regex(#"\bfileprivate\b"#)
    private static let emptyCatchSameLineRegex =
        regex(#"\bcatch\b[^{]*\{\s*\}"#)
    private static let redundantStringEnumRegex = regex(
        #"case\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*"([A-Za-z_][A-Za-z0-9_]*)""#
    )
    private static let declarationNameRegex = regex(
        #"\b(?:func|class|struct|enum|protocol|extension|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"#
    )

    private static func checkMaskedPatterns(
        lines: [LineInfo],
        filePath: String,
        add: AddIssue
    ) {
        let isTestFile = filePath.contains("Test")
            || filePath.contains("Tests/")
        for (index, line) in lines.enumerated() {
            let masked = line.masked
            let maskedNS = masked as NSString
            let full = NSRange(location: 0, length: maskedNS.length)
            func global(_ local: NSRange) -> NSRange {
                NSRange(
                    location: line.start + local.location,
                    length: local.length
                )
            }

            for match in forceCastRegex.matches(in: masked, range: full) {
                add(
                    .forceCast, line.number, global(match.range),
                    "强制转换 as!，失败会崩溃；考虑 as? 加兜底",
                    "Force cast with as! can crash; consider as?",
                    nil, nil
                )
            }
            for match in forceTryRegex.matches(in: masked, range: full) {
                add(
                    .forceTry, line.number, global(match.range),
                    "强制 try!，抛错会崩溃；考虑 do/catch 或 try?",
                    "Force try with try! can crash; consider do/catch",
                    nil, nil
                )
            }
            for match in forceUnwrapRegex.matches(in: masked, range: full) {
                let bangLocal = NSRange(
                    location: match.range.location
                        + match.range.length - 1,
                    length: 1
                )
                // try!/as! 已单独报；!= 不是解包；声明里的
                // 隐式解包类型（var x: Int!）不在此规则内。
                let before = maskedNS.substring(
                    to: match.range.location
                        + match.range.length - 1
                )
                if before.hasSuffix("try") || before.hasSuffix("as") {
                    continue
                }
                let afterIndex = match.range.location
                    + match.range.length
                if afterIndex < maskedNS.length,
                   maskedNS.character(at: afterIndex) == 0x3D {
                    continue // !=
                }
                if isImplicitlyUnwrappedDeclaration(
                    maskedLine: masked, bangIndex: bangLocal.location
                ) {
                    continue
                }
                add(
                    .forceUnwrap, line.number, global(bangLocal),
                    "强制解包 !，为 nil 时崩溃；考虑 if let / guard let / ??",
                    "Force unwrap can crash on nil; consider optional binding",
                    nil, nil
                )
            }
            if !isTestFile {
                for match in printRegex.matches(in: masked, range: full) {
                    // func print(...) 是声明不是调用。
                    let before = maskedNS.substring(
                        to: match.range.location
                    )
                    if before.hasSuffix("func ") { continue }
                    add(
                        .printStatement, line.number,
                        global(match.range),
                        "调试 print，发布前考虑删掉或换日志",
                        "Debug print statement; remove or use logging",
                        nil, nil
                    )
                }
            }
            for match in commaRegex.matches(in: masked, range: full) {
                let range = global(match.range)
                add(
                    .commaSpacing, line.number, range,
                    "逗号后缺少空格",
                    "Comma should be followed by a space",
                    nil,
                    [MXLintEdit(
                        range: NSRange(
                            location: range.location + 1, length: 0
                        ),
                        replacement: " ", original: ""
                    )]
                )
            }
            for match in colonTightRegex.matches(in: masked, range: full) {
                let colonLocal = match.range.location
                    + match.range.length - 1
                add(
                    .colonSpacing, line.number,
                    global(NSRange(location: colonLocal, length: 1)),
                    "冒号后缺少空格",
                    "Colon should be followed by a space",
                    nil,
                    [MXLintEdit(
                        range: NSRange(
                            location: line.start + colonLocal + 1,
                            length: 0
                        ),
                        replacement: " ", original: ""
                    )]
                )
            }
            for match in colonSpaceBeforeRegex.matches(
                in: masked, range: full
            ) {
                // 字典/三目等场景不修：只处理声明行
                // （含 var/let/func 参数或属性冒号）。
                let trimmed = masked.trimmingCharacters(
                    in: .whitespaces
                )
                let looksLikeDeclaration = trimmed.contains("var ")
                    || trimmed.contains("let ")
                    || trimmed.contains("func ")
                    || trimmed.hasPrefix("case ")
                guard looksLikeDeclaration else { continue }
                let nameRange = match.range(at: 1)
                let spacesRange = NSRange(
                    location: nameRange.location + nameRange.length,
                    length: match.range.length - nameRange.length - 1
                )
                let range = global(spacesRange)
                add(
                    .colonSpacing, line.number, range,
                    "冒号前不应有空格",
                    "Colon should not have space before it",
                    nil,
                    [MXLintEdit(
                        range: range, replacement: "",
                        original: maskedNS.substring(with: spacesRange)
                    )]
                )
            }
            for match in openingBraceTightRegex.matches(
                in: masked, range: full
            ) {
                let braceLocal = match.range.location
                    + match.range.length - 1
                add(
                    .openingBrace, line.number,
                    global(NSRange(location: braceLocal, length: 1)),
                    "开括号 { 前缺少空格",
                    "Opening brace should be preceded by a space",
                    nil,
                    [MXLintEdit(
                        range: NSRange(
                            location: line.start + braceLocal,
                            length: 0
                        ),
                        replacement: " ", original: ""
                    )]
                )
            }
            for match in closingBraceTightRegex.matches(
                in: masked, range: full
            ) {
                add(
                    .openingBrace, line.number, global(match.range),
                    "闭括号 } 后缺少空格",
                    "Closing brace should be followed by a space",
                    nil,
                    [MXLintEdit(
                        range: NSRange(
                            location: line.start
                                + match.range.location + 1,
                            length: 0
                        ),
                        replacement: " ", original: ""
                    )]
                )
            }
            // 行尾分号（遮罩后行尾是 ;）。
            let maskedTrimmed = masked.trimmingCharacters(
                in: .whitespaces
            )
            if maskedTrimmed.hasSuffix(";"),
               maskedTrimmed != ";" {
                // for 循环头里的分号不在行尾，已由 hasSuffix
                // 与括号平衡粗筛：行内有未闭合 ( 时不报。
                let opens = masked.filter { $0 == "(" }.count
                let closes = masked.filter { $0 == ")" }.count
                if opens <= closes {
                    let semiLocal = (masked as NSString).length
                        - trailingWhitespaceCount(masked) - 1
                    let range = global(
                        NSRange(location: semiLocal, length: 1)
                    )
                    add(
                        .semicolon, line.number, range,
                        "行尾分号多余，Swift 不需要",
                        "Semicolon at end of line is redundant in Swift",
                        nil,
                        [MXLintEdit(
                            range: range, replacement: "",
                            original: ";"
                        )]
                    )
                }
            }
            if maskedTrimmed == "fallthrough" {
                add(
                    .fallthrough, line.number,
                    global(NSRange(
                        location: leadingWhitespaceCount(masked),
                        length: maskedTrimmed.count
                    )),
                    "fallthrough 容易漏改，考虑合并 case 或抽函数",
                    "fallthrough is error-prone; consider merging cases",
                    nil, nil
                )
            }
            for match in fileprivateRegex.matches(
                in: masked, range: full
            ) {
                let range = global(match.range)
                add(
                    .privateOverFileprivate, line.number, range,
                    "fileprivate 多数可用 private 代替（同文件 extension 需要时保留）",
                    "fileprivate can usually be private",
                    nil,
                    [MXLintEdit(
                        range: range, replacement: "private",
                        original: "fileprivate"
                    )]
                )
            }
            // 空 catch：同行 {} 或下一非空行是 }。
            for match in emptyCatchSameLineRegex.matches(
                in: masked, range: full
            ) {
                add(
                    .emptyCatch, line.number, global(match.range),
                    "catch 块为空，错误被吞掉",
                    "Empty catch block swallows errors",
                    nil, nil
                )
            }
            if maskedTrimmed.hasSuffix("catch {")
                || maskedTrimmed == "catch {"
                || (maskedTrimmed.contains("catch")
                    && maskedTrimmed.hasSuffix("{")
                    && !maskedTrimmed.contains("}")) {
                var next = index + 1
                while next < lines.count,
                      lines[next].masked
                        .trimmingCharacters(in: .whitespaces)
                        .isEmpty {
                    next += 1
                }
                if next < lines.count,
                   lines[next].masked
                    .trimmingCharacters(in: .whitespaces) == "}" {
                    add(
                        .emptyCatch, line.number,
                        global(NSRange(
                            location: leadingWhitespaceCount(masked),
                            length: max(1, maskedTrimmed.count)
                        )),
                        "catch 块为空，错误被吞掉",
                        "Empty catch block swallows errors",
                        nil, nil
                    )
                }
            }
            checkNaming(line: line, add: add)
            checkRedundantVoid(line: line, add: add)
            checkRedundantStringEnumValue(line: line, add: add)
            checkModifierOrder(line: line, add: add)
            checkArrowSpacing(line: line, add: add)
        }
        checkAllmanBraces(lines: lines, add: add)
    }

    private static func trailingWhitespaceCount(
        _ line: String
    ) -> Int {
        var count = 0
        for character in line.reversed() {
            if character == " " || character == "\t" {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private static func leadingWhitespaceCount(
        _ line: String
    ) -> Int {
        var count = 0
        for character in line {
            if character == " " || character == "\t" {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    /// var x: Int! / func f() -> Int! 这类隐式解包声明，
    /// ! 前面是类型且本行 ! 之前有声明冒号/箭头、无赋值。
    private static func isImplicitlyUnwrappedDeclaration(
        maskedLine: String, bangIndex: Int
    ) -> Bool {
        let ns = maskedLine as NSString
        guard bangIndex <= ns.length else { return false }
        let before = ns.substring(to: bangIndex)
        if before.contains("=") { return false }
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let declarationHeads = ["var ", "let ", "func ", "@IBOutlet"]
        guard declarationHeads.contains(where: {
            trimmed.contains($0)
        }) else { return false }
        return before.contains(":") || before.contains("->")
    }

    private static func checkNaming(
        line: LineInfo, add: AddIssue
    ) {
        let masked = line.masked
        let full = NSRange(
            location: 0, length: (masked as NSString).length
        )
        for match in typeNameRegex.matches(in: masked, range: full) {
            let nameRange = match.range(at: 1)
            let name = (masked as NSString).substring(with: nameRange)
            // extension 的目标类型不查（不在 typeNameRegex 内）；
            // class func/var 里的 class 不是类型声明。
            if name == "func" || name == "var" { continue }
            guard let first = name.first, first.isLowercase
            else { continue }
            add(
                .identifierName, line.number,
                NSRange(
                    location: line.start + nameRange.location,
                    length: nameRange.length
                ),
                "类型名「\(name)」应以大写字母开头（UpperCamelCase）",
                "Type name '\(name)' should start with an uppercase letter",
                nil, nil
            )
        }
        // override 的名字由父类决定，不查。
        if masked.contains("override") { return }
        for match in memberNameRegex.matches(in: masked, range: full) {
            let nameRange = match.range(at: 1)
            let name = (masked as NSString).substring(with: nameRange)
            guard let first = name.first, first.isUppercase
            else { continue }
            // 全大写常量（MAX_COUNT）放行。
            if name == name.uppercased() { continue }
            add(
                .identifierName, line.number,
                NSRange(
                    location: line.start + nameRange.location,
                    length: nameRange.length
                ),
                "「\(name)」应以小写字母开头（lowerCamelCase）",
                "'\(name)' should start with a lowercase letter",
                nil, nil
            )
        }
    }

    private static func checkRedundantVoid(
        line: LineInfo, add: AddIssue
    ) {
        let masked = line.masked
        // 只查 func/subscript 声明行尾的 -> Void；
        // 闭包类型 () -> Void 是类型本身，不能删。
        guard masked.contains("func ") || masked.contains("subscript")
        else { return }
        let full = NSRange(
            location: 0, length: (masked as NSString).length
        )
        guard let match = redundantVoidRegex.firstMatch(
            in: masked, range: full
        ) else { return }
        // 箭头须在参数括号之外（深度 0）。
        let beforeArrow = (masked as NSString)
            .substring(to: match.range.location)
        var depth = 0
        for character in beforeArrow {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
        }
        guard depth == 0 else { return }
        let range = NSRange(
            location: line.start + match.range.location,
            length: match.range.length
        )
        add(
            .redundantVoidReturn, line.number, range,
            "返回 Void 可省略（删掉 -> Void）",
            "Returning Void can be omitted",
            nil,
            [MXLintEdit(
                range: range, replacement: "",
                original: (masked as NSString)
                    .substring(with: match.range)
            )]
        )
    }

    private static func checkRedundantStringEnumValue(
        line: LineInfo, add: AddIssue
    ) {
        // case name = "name"：字符串在遮罩里是空白，
        // 用原文匹配，但要求遮罩行确实是 case 声明。
        let maskedTrimmed = line.masked
            .trimmingCharacters(in: .whitespaces)
        guard maskedTrimmed.hasPrefix("case ") else { return }
        let full = NSRange(
            location: 0, length: (line.text as NSString).length
        )
        guard let match = redundantStringEnumRegex.firstMatch(
            in: line.text, range: full
        ) else { return }
        let name = (line.text as NSString)
            .substring(with: match.range(at: 1))
        let value = (line.text as NSString)
            .substring(with: match.range(at: 2))
        guard name == value else { return }
        let nameRange = match.range(at: 1)
        let deleteRange = NSRange(
            location: line.start + nameRange.location
                + nameRange.length,
            length: match.range.location + match.range.length
                - (nameRange.location + nameRange.length)
        )
        add(
            .redundantStringEnumValue, line.number, deleteRange,
            "case \(name) 的字符串原始值与名字相同，可省略",
            "String raw value duplicates the case name",
            nil,
            [MXLintEdit(
                range: deleteRange, replacement: "",
                original: (line.text as NSString).substring(
                    with: NSRange(
                        location: deleteRange.location - line.start,
                        length: deleteRange.length
                    )
                )
            )]
        )
    }

    private static let modifierOrder: [String: Int] = [
        "open": 0, "public": 1, "internal": 2,
        "fileprivate": 3, "private": 4,
        "final": 5, "override": 6, "required": 7,
        "convenience": 8, "lazy": 9, "weak": 10,
        "unowned": 11, "static": 12, "class": 13,
        "mutating": 14, "nonmutating": 15,
        "optional": 16, "indirect": 17,
    ]
    private static let declarationKeywords: Set<String> = [
        "func", "var", "let", "struct", "enum", "protocol",
        "extension", "init", "deinit", "subscript",
        "typealias", "actor", "case",
    ]

    private static func checkModifierOrder(
        line: LineInfo, add: AddIssue
    ) {
        let masked = line.masked
        let trimmed = masked.trimmingCharacters(in: .whitespaces)
        // 属性打头（@Published private var）不查，避免误判。
        guard !trimmed.hasPrefix("@") else { return }
        let tokens = trimmed
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        guard tokens.count >= 3 else { return }
        // 找声明关键字：class 既可是修饰符（class func）
        // 也可是声明（final class Foo）。
        var declIndex: Int?
        for (index, token) in tokens.enumerated() {
            if declarationKeywords.contains(token) {
                declIndex = index
                break
            }
            if token == "class",
               index + 1 < tokens.count,
               !["func", "var"].contains(tokens[index + 1]) {
                declIndex = index
                break
            }
            if modifierOrder[token] == nil {
                return // 非修饰符打头，不是声明行
            }
        }
        guard let declIndex, declIndex >= 2 else { return }
        let modifiers = Array(tokens[..<declIndex])
        guard modifiers.allSatisfy({ modifierOrder[$0] != nil })
        else { return }
        let orders = modifiers.compactMap { modifierOrder[$0] }
        guard orders != orders.sorted() else { return }
        let sorted = modifiers.sorted {
            (modifierOrder[$0] ?? 0) < (modifierOrder[$1] ?? 0)
        }
        let indent = leadingWhitespaceCount(masked)
        // 原文修饰符段可能有多个空格，按遮罩定位首尾。
        let ns = masked as NSString
        let startSearch = NSRange(
            location: indent, length: ns.length - indent
        )
        let firstRange = ns.range(
            of: modifiers[0], options: [], range: startSearch
        )
        guard firstRange.location != NSNotFound else { return }
        let lastModifier = modifiers[modifiers.count - 1]
        let lastSearch = NSRange(
            location: firstRange.location,
            length: ns.length - firstRange.location
        )
        let lastRange = ns.range(
            of: lastModifier, options: [], range: lastSearch
        )
        guard lastRange.location != NSNotFound else { return }
        let span = NSRange(
            location: firstRange.location,
            length: lastRange.location + lastRange.length
                - firstRange.location
        )
        let range = NSRange(
            location: line.start + span.location,
            length: span.length
        )
        add(
            .modifierOrder, line.number, range,
            "修饰符顺序建议：\(sorted.joined(separator: " "))",
            "Modifier order should be: \(sorted.joined(separator: " "))",
            nil,
            [MXLintEdit(
                range: range,
                replacement: sorted.joined(separator: " "),
                original: ns.substring(with: span)
            )]
        )
    }

    private static func checkArrowSpacing(
        line: LineInfo, add: AddIssue
    ) {
        let masked = line.masked
        let full = NSRange(
            location: 0, length: (masked as NSString).length
        )
        for match in arrowSpacingRegex.matches(in: masked, range: full) {
            let range = NSRange(
                location: line.start + match.range.location,
                length: match.range.length
            )
            add(
                .colonSpacing, line.number, range,
                "-> 后应恰好一个空格",
                "Return arrow should be followed by one space",
                nil,
                [MXLintEdit(
                    range: range, replacement: "-> ",
                    original: (masked as NSString)
                        .substring(with: match.range)
                )]
            )
        }
    }

    /// Allman 风格：声明/控制行下一行单独一个 {。
    private static func checkAllmanBraces(
        lines: [LineInfo], add: AddIssue
    ) {
        let heads = [
            "func ", "init", "class ", "struct ", "enum ",
            "protocol ", "extension ", "if ", "else", "for ",
            "while ", "guard ", "switch ", "do", "catch",
        ]
        for (index, line) in lines.enumerated() where index > 0 {
            let trimmed = line.masked
                .trimmingCharacters(in: .whitespaces)
            guard trimmed == "{" else { continue }
            let previous = lines[index - 1]
            let previousTrimmed = previous.masked
                .trimmingCharacters(in: .whitespaces)
            guard !previousTrimmed.isEmpty,
                  heads.contains(where: {
                      previousTrimmed.contains($0)
                  }),
                  !previousTrimmed.hasSuffix("{"),
                  !previousTrimmed.hasSuffix("="),
                  !previousTrimmed.hasSuffix("("),
                  !previousTrimmed.hasSuffix(",")
            else { continue }
            // 修复：把「上一行尾 … 本行 {」之间的换行缩进
            // 换成一个空格 + {（删掉单独一行）。
            let previousEnd = previous.start
                + (previous.text as NSString).length
            let braceOffset = line.start
                + leadingWhitespaceCount(line.masked)
            let range = NSRange(
                location: previousEnd,
                length: braceOffset + 1 - previousEnd
            )
            add(
                .openingBrace, line.number, range,
                "开括号 { 应与声明同行（Swift 惯例）",
                "Opening brace should be on the same line",
                nil,
                nil // 跨行合并涉及缩进重排，只报不自动修
            )
        }
    }

    // MARK: 结构类规则（括号栈）

    private enum FrameKind {
        case function
        case type
        case other
    }

    private struct Frame {
        var kind: FrameKind
        var name: String
        var startLine: Int
        var bodyLines: Int = 0
        var branchCount: Int = 0
    }

    private static func checkStructure(
        lines: [LineInfo],
        config: MXLintConfiguration,
        add: AddIssue
    ) {
        var stack: [Frame] = []
        var pendingHeader = ""
        var nestingReported = false
        for line in lines {
            let masked = line.masked
            let trimmed = masked
                .trimmingCharacters(in: .whitespaces)
            // 函数体/类型体行数：非空、非纯括号行计入所有
            // 打开的帧（嵌套也算，与 SwiftLint 口径接近）。
            if !trimmed.isEmpty, trimmed != "{", trimmed != "}" {
                for index in stack.indices {
                    stack[index].bodyLines += 1
                }
            }
            // 圈复杂度分支计入最内层函数帧。
            if let functionIndex = stack.lastIndex(
                where: { $0.kind == .function }
            ) {
                stack[functionIndex].branchCount +=
                    branchCount(in: masked)
            }
            // 同一行多个 {（func f() { foo {）只有第一个
            // 能用本行声明头分类，后面的按闭包/块处理，
            // 否则内层会被误认成又一个函数/类型。
            var lineHeader = trimmed
            for character in masked {
                switch character {
                case "{":
                    let frame = classifyFrame(
                        header: pendingHeader + " " + lineHeader,
                        line: line.number
                    )
                    stack.append(frame)
                    pendingHeader = ""
                    lineHeader = ""
                    if stack.count > config.nestingWarning,
                       !nestingReported {
                        nestingReported = true
                        add(
                            .nesting, line.number,
                            NSRange(location: line.start, length: 1),
                            "嵌套深度 \(stack.count) 层，超过 "
                                + "\(config.nestingWarning) 层，考虑提前返回或拆函数",
                            "Nesting depth \(stack.count) exceeds "
                                + "\(config.nestingWarning)",
                            nil, nil
                        )
                    }
                case "}":
                    if let frame = stack.popLast() {
                        reportFrame(
                            frame, endLine: line.number,
                            lines: lines, config: config, add: add
                        )
                    }
                    pendingHeader = ""
                    if stack.count <= config.nestingWarning {
                        nestingReported = false
                    }
                case ";":
                    pendingHeader = ""
                default:
                    break
                }
            }
            // 声明头可能跨行（func 参数换行、{ 在下一行）：
            // 没有括号的行累积进 pendingHeader，上限防爆。
            if !trimmed.contains("{"), !trimmed.contains("}"),
               !trimmed.isEmpty {
                pendingHeader += " " + trimmed
                if pendingHeader.count > 400 {
                    pendingHeader = String(
                        pendingHeader.suffix(400)
                    )
                }
            } else if trimmed.isEmpty {
                // 空行不断开声明头（参数间空行少见但合法）。
            }
        }
        // 未闭合的帧（写一半的代码）也报长度，不假装没事；
        // 行号落在帧头。
        for frame in stack {
            reportFrame(
                frame, endLine: lines.last?.number ?? frame.startLine,
                lines: lines, config: config, add: add
            )
        }
    }

    private static func classifyFrame(
        header: String, line: Int
    ) -> Frame {
        let text = " " + header + " "
        let functionHeads = [
            " func ", " init(", " init ", " deinit",
            " subscript",
        ]
        if functionHeads.contains(where: { text.contains($0) }) {
            return Frame(
                kind: .function,
                name: declarationName(in: header) ?? "函数",
                startLine: line
            )
        }
        let typeHeads = [
            " class ", " struct ", " enum ", " protocol ",
            " extension ", " actor ",
        ]
        if typeHeads.contains(where: { text.contains($0) }) {
            return Frame(
                kind: .type,
                name: declarationName(in: header) ?? "类型",
                startLine: line
            )
        }
        // 计算属性 var body: some View { 按函数体算长度
        // 会误报 SwiftUI body，归 other 不查长度。
        return Frame(kind: .other, name: "", startLine: line)
    }

    private static func declarationName(in header: String) -> String? {
        let full = NSRange(
            location: 0, length: (header as NSString).length
        )
        guard let match = declarationNameRegex.firstMatch(
            in: header, range: full
        ) else { return nil }
        return (header as NSString).substring(
            with: match.range(at: 1)
        )
    }

    private static func reportFrame(
        _ frame: Frame,
        endLine: Int,
        lines: [LineInfo],
        config: MXLintConfiguration,
        add: AddIssue
    ) {
        let start = lines.indices.contains(frame.startLine - 1)
            ? lines[frame.startLine - 1].start : 0
        let range = NSRange(location: start, length: 0)
        switch frame.kind {
        case .function:
            if frame.bodyLines > config.functionBodyLengthWarning {
                let isError = frame.bodyLines
                    > config.functionBodyLengthError
                add(
                    .functionBodyLength, frame.startLine, range,
                    "函数「\(frame.name)」体 \(frame.bodyLines) 行，超过 "
                        + "\(isError ? config.functionBodyLengthError : config.functionBodyLengthWarning) 行",
                    "Function '\(frame.name)' body is "
                        + "\(frame.bodyLines) lines long",
                    isError ? .error : .warning,
                    nil
                )
            }
            let complexity = frame.branchCount + 1
            if complexity > config.cyclomaticComplexityWarning {
                let isError = complexity
                    > config.cyclomaticComplexityError
                add(
                    .cyclomaticComplexity, frame.startLine, range,
                    "函数「\(frame.name)」圈复杂度约 \(complexity)，超过 "
                        + "\(isError ? config.cyclomaticComplexityError : config.cyclomaticComplexityWarning)，考虑拆分",
                    "Function '\(frame.name)' cyclomatic complexity "
                        + "is about \(complexity)",
                    isError ? .error : .warning,
                    nil
                )
            }
        case .type:
            if frame.bodyLines > config.typeBodyLengthWarning {
                let isError = frame.bodyLines
                    > config.typeBodyLengthError
                add(
                    .typeBodyLength, frame.startLine, range,
                    "类型「\(frame.name)」体 \(frame.bodyLines) 行，超过 "
                        + "\(isError ? config.typeBodyLengthError : config.typeBodyLengthWarning) 行，考虑拆 extension",
                    "Type '\(frame.name)' body is "
                        + "\(frame.bodyLines) lines long",
                    isError ? .error : .warning,
                    nil
                )
            }
        case .other:
            break
        }
        _ = endLine
    }

    private static func branchCount(in maskedLine: String) -> Int {
        var count = 0
        let words = maskedLine.split(
            whereSeparator: {
                !$0.isLetter && !$0.isNumber && $0 != "_"
            }
        )
        for word in words
        where ["if", "for", "while", "case", "catch"]
            .contains(String(word)) {
            count += 1
        }
        count += maskedLine.components(separatedBy: "&&").count - 1
        count += maskedLine.components(separatedBy: "||").count - 1
        // 三目 ?：排除 ?. 可选链、??、try?，且要求后面
        // 有配对的 :（可选类型 Int? 后面没有三目冒号，
        // 不能把每个可选类型都算一个分支）。
        let units = Array(maskedLine.utf16)
        for (index, unit) in units.enumerated() where unit == 0x3F {
            let next: UInt16? = index + 1 < units.count
                ? units[index + 1] : nil
            if next == 0x2E || next == 0x3F { continue }
            let before = (maskedLine as NSString)
                .substring(to: index)
            if before.hasSuffix("try") { continue }
            let after = (maskedLine as NSString)
                .substring(from: index + 1)
            guard after.contains(":"),
                  !after.contains("=")
                    || (after.firstIndex(of: ":")
                        .map { colon in
                            after.firstIndex(of: "=")
                                .map { colon < $0 } ?? true
                        } ?? false)
            else { continue }
            count += 1
        }
        return count
    }

    // MARK: TODO 规则（复用 TodoMarkers，只认注释）

    private static func checkTodo(
        text: String,
        filePath: String,
        lines: [LineInfo],
        add: AddIssue
    ) {
        let path = filePath.hasSuffix(".swift") || filePath.contains(".")
            ? filePath : filePath + ".swift"
        for marker in TodoMarkers.scan(path: path, content: text)
        where marker.kind == .todo || marker.kind == .fixme
            || marker.kind == .xxx || marker.kind == .hack {
            let detail = marker.message.isEmpty
                ? "" : "：\(marker.message)"
            add(
                .todo, marker.line, marker.range,
                "\(marker.kind.label) 标记\(detail)",
                "\(marker.kind.label) marker\(detail)",
                marker.kind == .fixme ? .warning : .info,
                nil
            )
        }
        _ = lines
    }

    // MARK: 抑制注释

    private struct Suppressions {
        /// rule rawValue 或 "*" → 被抑制的行号集合。
        var byRule: [String: Set<Int>] = [:]

        func isSuppressed(rule: MXLintRule, line: Int) -> Bool {
            if byRule["*"]?.contains(line) == true { return true }
            return byRule[rule.rawValue]?.contains(line) == true
        }
    }

    private static func parseSuppressions(
        lines: [LineInfo]
    ) -> Suppressions {
        var suppressions = Suppressions()
        // 区间抑制：disable 行 → enable 行（或文末）。
        var openRanges: [String: Int] = [:]
        let pattern = regex(
            #"(?:swiftlint|minixcode-lint|lint):(disable:next|disable:this|disable|enable)\b([^\n]*)"#
        )
        for line in lines {
            let full = NSRange(
                location: 0,
                length: (line.text as NSString).length
            )
            for match in pattern.matches(in: line.text, range: full) {
                // 必须在注释里（匹配前有 // 或 /*），
                // 字符串里的 "lint:disable" 不算。
                let before = (line.text as NSString)
                    .substring(to: match.range.location)
                guard before.contains("//") || before.contains("/*")
                else { continue }
                let action = (line.text as NSString)
                    .substring(with: match.range(at: 1))
                let rest = (line.text as NSString)
                    .substring(with: match.range(at: 2))
                let tokens = rest
                    .split(whereSeparator: {
                        $0 == " " || $0 == "\t" || $0 == ","
                    })
                    .map(String.init)
                    .filter { MXLintRule(rawValue: $0) != nil }
                let rules = tokens.isEmpty ? ["*"] : tokens
                switch action {
                case "disable:next":
                    for rule in rules {
                        suppressions.byRule[rule, default: []]
                            .insert(line.number + 1)
                    }
                case "disable:this":
                    for rule in rules {
                        suppressions.byRule[rule, default: []]
                            .insert(line.number)
                    }
                case "disable":
                    for rule in rules where openRanges[rule] == nil {
                        openRanges[rule] = line.number
                    }
                case "enable":
                    for rule in rules {
                        if let start = openRanges[rule] {
                            for number in start...line.number {
                                suppressions.byRule[rule, default: []]
                                    .insert(number)
                            }
                            openRanges[rule] = nil
                        }
                    }
                default:
                    break
                }
            }
        }
        let lastLine = lines.last?.number ?? 0
        for (rule, start) in openRanges {
            for number in start...max(start, lastLine) {
                suppressions.byRule[rule, default: []].insert(number)
            }
        }
        return suppressions
    }

    // MARK: 多行字符串受保护行

    /// 多行字符串（""" / #"""）的内部行与收尾行（1 起）。
    /// 这些行的空白是字符串内容，空白类规则不报不修。
    private static func multilineStringLines(
        in text: String
    ) -> Set<Int> {
        let units = Array(text.utf16)
        var protected: Set<Int> = []
        var line = 1
        var i = 0
        func advance(to target: Int) {
            while i < min(target, units.count) {
                if units[i] == 0x0A { line += 1 }
                i += 1
            }
        }
        while i < units.count {
            let unit = units[i]
            if unit == 0x0A { line += 1; i += 1; continue }
            // 行注释
            if unit == 0x2F, i + 1 < units.count, units[i + 1] == 0x2F {
                var j = i
                while j < units.count, units[j] != 0x0A { j += 1 }
                advance(to: j)
                continue
            }
            // 块注释（嵌套）
            if unit == 0x2F, i + 1 < units.count, units[i + 1] == 0x2A {
                var depth = 1
                var j = i + 2
                while j < units.count, depth > 0 {
                    if units[j] == 0x2F, j + 1 < units.count,
                       units[j + 1] == 0x2A {
                        depth += 1; j += 2
                    } else if units[j] == 0x2A, j + 1 < units.count,
                              units[j + 1] == 0x2F {
                        depth -= 1; j += 2
                    } else {
                        j += 1
                    }
                }
                advance(to: j)
                continue
            }
            // 字符串（可选 # 前缀）
            var hashCount = 0
            var quoteIndex = i
            if unit == 0x23 {
                var j = i
                while j < units.count, units[j] == 0x23 { j += 1 }
                if j < units.count, units[j] == 0x22 {
                    hashCount = j - i
                    quoteIndex = j
                }
            }
            if quoteIndex < units.count, units[quoteIndex] == 0x22 {
                let isMultiline = quoteIndex + 2 < units.count
                    && units[quoteIndex + 1] == 0x22
                    && units[quoteIndex + 2] == 0x22
                let startLine = line
                var j = quoteIndex + (isMultiline ? 3 : 1)
                while j < units.count {
                    if units[j] == 0x5C, hashCount == 0 {
                        j += 2
                        continue
                    }
                    if units[j] == 0x0A, !isMultiline { break }
                    if units[j] == 0x22 {
                        if isMultiline {
                            if j + 2 < units.count,
                               units[j + 1] == 0x22,
                               units[j + 2] == 0x22,
                               hashesFollow(
                                   units, after: j + 3,
                                   count: hashCount
                               ) {
                                j += 3 + hashCount
                                break
                            }
                        } else if hashesFollow(
                            units, after: j + 1, count: hashCount
                        ) {
                            j += 1 + hashCount
                            break
                        }
                    }
                    j += 1
                }
                advance(to: min(j, units.count))
                if isMultiline, line > startLine {
                    for number in (startLine + 1)...line {
                        protected.insert(number)
                    }
                }
                continue
            }
            i += 1
        }
        return protected
    }

    private static func hashesFollow(
        _ units: [UInt16], after index: Int, count: Int
    ) -> Bool {
        guard count > 0 else { return true }
        guard index + count <= units.count else { return false }
        for offset in 0..<count where units[index + offset] != 0x23 {
            return false
        }
        return true
    }
}

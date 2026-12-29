import Foundation

// MARK: - Build Settings / .xcconfig 编辑器（纯逻辑层）
//
// 解析、生成、校验 Xcode 的 .xcconfig 构建设置文件，并提供常用
// 构建设置目录（双语说明 + 值校验）与「项目文件保存」的纯逻辑接口。
// 本文件不碰 ProjectStore / WorkspaceView，集成接线留给统一收口时做：
// 调用方把项目文件列表喂进来、把 savePlan 的 (path, content) 写回去即可。
//
// 诚实边界（界面与文档都要明说，不假装）：
// - 当前 MiniXcode 是单 target 后端，CompileRequest 只吃项目记录 /
//   Scheme 里的少数输入（Bundle ID、部署目标、优化等级、版本号、
//   Team ID 等）。本模块编辑的 .xcconfig 目前**只落盘保存**，还没有
//   被构建流水线读入并传给真实编译器；改这里不会改变下一次构建。
//   目录里每项都标了 backendSupport：后端有对应输入（将来接线时
//   映射过去）还是仅保存。接线完成前不要宣称设置已生效。
// - 解析口径贴 Xcode：`//` 起注释（值里的 `http://` 也会被当注释
//   截断，Xcode 里要用 `/$()/` 绕开，这里同口径）；条件赋值
//   `KEY[sdk=iphoneos*][config=Debug] = value`；同名多条赋值取
//   条件最具体的一条，条件数相同取最后一条；`$(inherited)` 指
//   下一层级的值，预览时由调用方以 inherited 字典提供，没有就
//   展开为空（与 Xcode 无下层时的行为一致）。
// - 注释保留策略：解析保留每一行的原文（注释行、空行、认不出的
//   行、赋值行的原始写法与行尾注释）。序列化时未改动的行逐字
//   输出；只有被表单改过值的赋值行才按规范写法
//   `KEY[条件] = 值 // 原行尾注释` 重新生成。CRLF 输入统一成 LF。

// MARK: - 条件赋值

/// 一条赋值条件，如 `[sdk=iphoneos*]`。value 可带 `*` 通配。
public struct XCConfigCondition: Equatable, Hashable, Sendable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key.lowercased()
        self.value = value
    }

    /// Xcode 认的条件名（其余名字多半是笔误，校验时警告但保留）。
    public static let knownKeys: Set<String> = [
        "sdk", "config", "arch", "variant",
    ]

    public var isKnownKey: Bool { Self.knownKeys.contains(key) }

    public var text: String { "[\(key)=\(value)]" }

    /// 在给定上下文里是否成立。sdk/arch/variant 不区分大小写，
    /// config 区分（Debug 与 debug 是两个配置名）。
    public func matches(_ context: XCConfigContext) -> Bool {
        let actual: String
        switch key {
        case "sdk": actual = context.sdk
        case "config": actual = context.config
        case "arch": actual = context.arch
        case "variant": actual = context.variant
        default: return false
        }
        return Self.globMatch(
            pattern: value, text: actual,
            caseInsensitive: key != "config"
        )
    }

    /// 只支持 `*` 通配的匹配（xcconfig 条件值的通配口径）。
    public static func globMatch(
        pattern: String, text: String, caseInsensitive: Bool = true
    ) -> Bool {
        let pattern = caseInsensitive ? pattern.lowercased() : pattern
        let text = caseInsensitive ? text.lowercased() : text
        let parts = pattern.split(
            separator: "*", omittingEmptySubsequences: false
        ).map(String.init)
        guard parts.count > 1 else { return pattern == text }
        var rest = Substring(text)
        for (index, part) in parts.enumerated() {
            if part.isEmpty { continue }
            if index == 0 {
                guard rest.hasPrefix(part) else { return false }
                rest = rest.dropFirst(part.count)
            } else if index == parts.count - 1 {
                guard rest.hasSuffix(part) else { return false }
            } else {
                guard let range = rest.range(of: part) else {
                    return false
                }
                rest = rest[range.upperBound...]
            }
        }
        return true
    }

    /// 解析界面里手写的条件串，如 `sdk=iphoneos*, config=Debug`
    /// 或 `[sdk=iphoneos*][config=Debug]`。解析不出返回 nil。
    public static func parseList(_ text: String) -> [XCConfigCondition]? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty { return [] }
        cleaned = cleaned
            .replacingOccurrences(of: "][", with: ",")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
        var result: [XCConfigCondition] = []
        for chunk in cleaned.split(separator: ",") {
            let piece = chunk.trimmingCharacters(in: .whitespaces)
            if piece.isEmpty { continue }
            let pair = piece.split(
                separator: "=", maxSplits: 1,
                omittingEmptySubsequences: false
            )
            guard pair.count == 2 else { return nil }
            let key = pair[0].trimmingCharacters(in: .whitespaces)
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !value.isEmpty,
                  key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
            else { return nil }
            result.append(XCConfigCondition(key: key, value: value))
        }
        return result
    }
}

/// 展开预览用的构建上下文（对应 Xcode 的 SDK / 配置 / 架构）。
public struct XCConfigContext: Equatable, Sendable {
    public var sdk: String
    public var config: String
    public var arch: String
    public var variant: String

    public init(
        sdk: String = "iphoneos",
        config: String = "Debug",
        arch: String = "arm64",
        variant: String = "normal"
    ) {
        self.sdk = sdk
        self.config = config
        self.arch = arch
        self.variant = variant
    }

    public static let debugDevice = XCConfigContext()
    public static let releaseDevice = XCConfigContext(config: "Release")
    public static let debugSimulator = XCConfigContext(
        sdk: "iphonesimulator", arch: "arm64"
    )
}

// MARK: - 诊断

public enum XCConfigDiagnosticSeverity: String, Equatable, Sendable {
    case error
    case warning
    case info
}

/// 一条解析/校验诊断。message 双语，界面按当前语言取。
public struct XCConfigDiagnostic: Equatable, Sendable {
    /// 1 起的行号；与具体行无关时为 nil。
    public var line: Int?
    public var severity: XCConfigDiagnosticSeverity
    /// 稳定代码（测试与界面图标用），如 "invalid-enum-value"。
    public var code: String
    public var messageZH: String
    public var messageEN: String

    public init(
        line: Int?,
        severity: XCConfigDiagnosticSeverity,
        code: String,
        messageZH: String,
        messageEN: String
    ) {
        self.line = line
        self.severity = severity
        self.code = code
        self.messageZH = messageZH
        self.messageEN = messageEN
    }

    public func message(chinese: Bool) -> String {
        chinese ? messageZH : messageEN
    }
}

// MARK: - 文档模型

/// 一条赋值。raw 是解析时的原文行；表单改过值后 raw 置 nil，
/// 序列化时按规范写法重新生成（行尾注释保留）。
public struct XCConfigAssignment: Equatable, Sendable {
    public var key: String
    public var conditions: [XCConfigCondition]
    public var value: String
    public var trailingComment: String?
    /// 1 起的行号（解析时定；增删行后由文档重排刷新）。
    public var lineNumber: Int
    public var raw: String?

    public init(
        key: String,
        conditions: [XCConfigCondition] = [],
        value: String,
        trailingComment: String? = nil,
        lineNumber: Int = 0,
        raw: String? = nil
    ) {
        self.key = key
        self.conditions = conditions
        self.value = value
        self.trailingComment = trailingComment
        self.lineNumber = lineNumber
        self.raw = raw
    }

    /// 语义相等：原文写法不同（空格多少）不算不同。
    public static func == (
        lhs: XCConfigAssignment, rhs: XCConfigAssignment
    ) -> Bool {
        lhs.key == rhs.key
            && lhs.conditions == rhs.conditions
            && lhs.value == rhs.value
            && lhs.trailingComment == rhs.trailingComment
    }

    public var conditionsText: String {
        conditions.map(\.text).joined()
    }

    public var isConditional: Bool { !conditions.isEmpty }

    public func matches(_ context: XCConfigContext) -> Bool {
        conditions.allSatisfy { $0.matches(context) }
    }

    /// 规范写法的一行。
    public var canonicalLine: String {
        var line = "\(key)\(conditionsText) = \(value)"
        if let trailingComment, !trailingComment.isEmpty {
            line += " // \(trailingComment)"
        }
        return line
    }

    public var serializedLine: String { raw ?? canonicalLine }
}

/// 文档的一行。认不出的行原样保留并带诊断，绝不悄悄丢掉。
public enum XCConfigLine: Equatable, Sendable {
    case blank
    case comment(String)
    case include(path: String, optional: Bool, raw: String)
    case assignment(XCConfigAssignment)
    case unparsed(String)

    public var serialized: String {
        switch self {
        case .blank: return ""
        case .comment(let raw), .unparsed(let raw): return raw
        case .include(_, _, let raw): return raw
        case .assignment(let assignment):
            return assignment.serializedLine
        }
    }
}

/// 一份 .xcconfig 文档：逐行模型 + 解析诊断。
public struct XCConfigDocument: Equatable, Sendable {
    public private(set) var lines: [XCConfigLine]
    public private(set) var parseDiagnostics: [XCConfigDiagnostic]
    public var hadTrailingNewline: Bool

    public init(
        lines: [XCConfigLine] = [],
        parseDiagnostics: [XCConfigDiagnostic] = [],
        hadTrailingNewline: Bool = true
    ) {
        self.lines = lines
        self.parseDiagnostics = parseDiagnostics
        self.hadTrailingNewline = hadTrailingNewline
        renumberAssignments()
    }

    /// 语义相等：逐行语义一致（赋值行忽略原文写法），
    /// 解析诊断不参与比较。
    public static func == (
        lhs: XCConfigDocument, rhs: XCConfigDocument
    ) -> Bool {
        lhs.lines == rhs.lines
            && lhs.hadTrailingNewline == rhs.hadTrailingNewline
    }

    public var assignments: [XCConfigAssignment] {
        lines.compactMap { line in
            if case .assignment(let assignment) = line {
                return assignment
            }
            return nil
        }
    }

    public var includes: [(path: String, optional: Bool, line: Int)] {
        lines.enumerated().compactMap { index, line in
            if case .include(let path, let optional, _) = line {
                return (path, optional, index + 1)
            }
            return nil
        }
    }

    public var isEmpty: Bool {
        assignments.isEmpty && includes.isEmpty
    }

    // MARK: 解析

    /// 解析文本。永不抛错：坏行进 unparsed + error 诊断，
    /// 其余行照常可用，界面据此提示用户去源码修正。
    public static func parse(_ text: String) -> XCConfigDocument {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let hadTrailingNewline = normalized.hasSuffix("\n")
            || normalized.isEmpty
        var rawLines = normalized.components(separatedBy: "\n")
        if hadTrailingNewline, rawLines.last == "" {
            rawLines.removeLast()
        }
        if normalized.isEmpty { rawLines = [] }

        var lines: [XCConfigLine] = []
        var diagnostics: [XCConfigDiagnostic] = []
        for (index, raw) in rawLines.enumerated() {
            let lineNumber = index + 1
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                lines.append(.blank)
            } else if trimmed.hasPrefix("//") {
                lines.append(.comment(raw))
            } else if trimmed.hasPrefix("#include") {
                lines.append(parseInclude(
                    raw: raw, trimmed: trimmed,
                    lineNumber: lineNumber,
                    diagnostics: &diagnostics
                ))
            } else if let assignment = parseAssignment(
                raw: raw, trimmed: trimmed, lineNumber: lineNumber
            ) {
                lines.append(.assignment(assignment))
            } else {
                lines.append(.unparsed(raw))
                diagnostics.append(XCConfigDiagnostic(
                    line: lineNumber, severity: .error,
                    code: "unparsed-line",
                    messageZH: "第 \(lineNumber) 行认不出：应为 "
                        + "KEY = 值、// 注释或 #include \"路径\"，"
                        + "已原样保留。",
                    messageEN: "Line \(lineNumber) is not recognized: "
                        + "expected KEY = value, a // comment, or "
                        + "#include \"path\". Kept as-is."
                ))
            }
        }
        return XCConfigDocument(
            lines: lines, parseDiagnostics: diagnostics,
            hadTrailingNewline: hadTrailingNewline
        )
    }

    private static func parseInclude(
        raw: String, trimmed: String, lineNumber: Int,
        diagnostics: inout [XCConfigDiagnostic]
    ) -> XCConfigLine {
        var rest = Substring(trimmed.dropFirst("#include".count))
        var optional = false
        if rest.hasPrefix("?") {
            optional = true
            rest = rest.dropFirst()
        }
        rest = Substring(
            rest.trimmingCharacters(in: .whitespaces)
        )
        // 行尾注释不属于路径。
        if let commentRange = rest.range(of: "//") {
            rest = rest[..<commentRange.lowerBound]
        }
        let body = rest.trimmingCharacters(in: .whitespaces)
        let path: String
        if body.hasPrefix("\""), body.hasSuffix("\""), body.count >= 2 {
            path = String(body.dropFirst().dropLast())
        } else if body.hasPrefix("<"), body.hasSuffix(">"),
                  body.count >= 2 {
            path = String(body.dropFirst().dropLast())
        } else {
            path = body
        }
        if path.isEmpty {
            diagnostics.append(XCConfigDiagnostic(
                line: lineNumber, severity: .error,
                code: "empty-include-path",
                messageZH: "第 \(lineNumber) 行 #include 没写路径。",
                messageEN: "Line \(lineNumber): #include has no path."
            ))
        }
        return .include(path: path, optional: optional, raw: raw)
    }

    private static func parseAssignment(
        raw: String, trimmed: String, lineNumber: Int
    ) -> XCConfigAssignment? {
        // 找到把「键/条件」和「值」分开的那个 '='：它必须在所有
        // '[...]' 条件括号之外，条件值里也可能含 '='（如 config=Release），
        // 不能用 firstIndex(of: "=") 直接取第一个。
        var bracketDepth = 0
        var equalsIndex: String.Index? = nil
        for index in trimmed.indices {
            let ch = trimmed[index]
            if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" {
                if bracketDepth > 0 { bracketDepth -= 1 }
            } else if ch == "=" && bracketDepth == 0 {
                equalsIndex = index
                break
            }
        }
        guard let equals = equalsIndex else {
            return nil
        }
        let lhs = trimmed[..<equals]
            .trimmingCharacters(in: .whitespaces)
        var rhs = String(trimmed[trimmed.index(after: equals)...])

        // 左侧：KEY[cond=value][cond=value]，条件括号可写多个，
        // 一个括号里也可用空格分隔多个条件。
        var keyPart = lhs
        var conditions: [XCConfigCondition] = []
        if let bracket = lhs.firstIndex(of: "[") {
            keyPart = String(lhs[..<bracket])
                .trimmingCharacters(in: .whitespaces)
            var rest = Substring(lhs[bracket...])
            while rest.hasPrefix("[") {
                guard let close = rest.firstIndex(of: "]") else {
                    return nil
                }
                let inside = rest[rest.index(after: rest.startIndex)..<close]
                for chunk in inside.split(separator: " ") {
                    let pair = chunk.split(
                        separator: "=", maxSplits: 1,
                        omittingEmptySubsequences: false
                    )
                    guard pair.count == 2 else { return nil }
                    let condKey = String(pair[0])
                        .trimmingCharacters(in: .whitespaces)
                    let condValue = String(pair[1])
                        .trimmingCharacters(in: .whitespaces)
                    guard !condKey.isEmpty, !condValue.isEmpty
                    else { return nil }
                    conditions.append(XCConfigCondition(
                        key: condKey, value: condValue
                    ))
                }
                rest = rest[rest.index(after: close)...]
                rest = Substring(
                    rest.trimmingCharacters(in: .whitespaces)
                )
            }
            guard rest.isEmpty else { return nil }
        }
        guard Self.isValidSettingKey(keyPart) else { return nil }

        // 右侧：// 起行尾注释（与 Xcode 同口径，见文件头说明）。
        var trailingComment: String?
        if let commentRange = rhs.range(of: "//") {
            let comment = rhs[commentRange.upperBound...]
                .trimmingCharacters(in: .whitespaces)
            trailingComment = comment.isEmpty ? nil : comment
            rhs = String(rhs[..<commentRange.lowerBound])
        }
        let value = rhs.trimmingCharacters(in: .whitespaces)
        return XCConfigAssignment(
            key: keyPart, conditions: conditions, value: value,
            trailingComment: trailingComment,
            lineNumber: lineNumber, raw: raw
        )
    }

    /// 设置名口径：字母/下划线开头，后接字母数字下划线。
    public static func isValidSettingKey(_ key: String) -> Bool {
        guard let first = key.first,
              first.isLetter || first == "_" else { return false }
        return key.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
    }

    // MARK: 序列化

    public func serialized() -> String {
        var text = lines.map(\.serialized).joined(separator: "\n")
        if hadTrailingNewline, !text.isEmpty { text += "\n" }
        if lines.isEmpty { return "" }
        return text
    }

    // MARK: 取值与编辑

    /// 某键在上下文里生效的原始值（未展开变量）：
    /// 匹配的赋值里条件最具体者胜，条件数相同取最后一条。
    public func rawValue(
        forKey key: String,
        context: XCConfigContext = .debugDevice
    ) -> String? {
        winningAssignment(forKey: key, context: context)?.value
    }

    public func winningAssignment(
        forKey key: String, context: XCConfigContext
    ) -> XCConfigAssignment? {
        var winner: XCConfigAssignment?
        for assignment in assignments
        where assignment.key == key && assignment.matches(context) {
            if let current = winner,
               assignment.conditions.count < current.conditions.count {
                continue
            }
            winner = assignment
        }
        return winner
    }

    /// 无条件赋值的值（表单编辑的就是这一条）。
    public func unconditionalValue(forKey key: String) -> String? {
        assignments.last {
            $0.key == key && $0.conditions.isEmpty
        }?.value
    }

    public func conditionalCount(forKey key: String) -> Int {
        assignments.filter {
            $0.key == key && !$0.conditions.isEmpty
        }.count
    }

    /// 全部出现过的键（首次出现顺序）。
    public var keysInOrder: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for assignment in assignments
        where seen.insert(assignment.key).inserted {
            result.append(assignment.key)
        }
        return result
    }

    /// 改某键（指定条件，默认无条件）的值：已有同键同条件赋值
    /// 就改最后一条（保留其行尾注释），没有就在文末追加一行。
    public mutating func setValue(
        _ value: String, forKey key: String,
        conditions: [XCConfigCondition] = []
    ) {
        if let index = lines.lastIndex(where: { line in
            if case .assignment(let assignment) = line {
                return assignment.key == key
                    && assignment.conditions == conditions
            }
            return false
        }), case .assignment(var assignment) = lines[index] {
            assignment.value = value
            assignment.raw = nil
            lines[index] = .assignment(assignment)
        } else {
            lines.append(.assignment(XCConfigAssignment(
                key: key, conditions: conditions, value: value
            )))
            hadTrailingNewline = true
        }
        renumberAssignments()
    }

    /// 删某键的全部赋值（conditions 给定时只删该条件组）。
    @discardableResult
    public mutating func removeAssignments(
        forKey key: String,
        conditions: [XCConfigCondition]? = nil
    ) -> Int {
        let before = lines.count
        lines.removeAll { line in
            guard case .assignment(let assignment) = line,
                  assignment.key == key else { return false }
            if let conditions {
                return assignment.conditions == conditions
            }
            return true
        }
        renumberAssignments()
        return before - lines.count
    }

    /// 按行号（1 起）删一行，赋值/include/注释都可删。
    @discardableResult
    public mutating func removeLine(atLineNumber lineNumber: Int) -> Bool {
        guard lines.indices.contains(lineNumber - 1) else {
            return false
        }
        lines.remove(at: lineNumber - 1)
        renumberAssignments()
        return true
    }

    /// 按行号改一条赋值的值（赋值列表逐行编辑用）。
    @discardableResult
    public mutating func setValue(
        _ value: String, atLineNumber lineNumber: Int
    ) -> Bool {
        guard lines.indices.contains(lineNumber - 1),
              case .assignment(var assignment) = lines[lineNumber - 1]
        else { return false }
        assignment.value = value
        assignment.raw = nil
        lines[lineNumber - 1] = .assignment(assignment)
        return true
    }

    /// 文末追加一条 #include（optional 时写 #include?）。
    public mutating func addInclude(path: String, optional: Bool) {
        let raw = optional
            ? "#include? \"\(path)\"" : "#include \"\(path)\""
        lines.append(.include(path: path, optional: optional, raw: raw))
        hadTrailingNewline = true
        renumberAssignments()
    }

    private mutating func renumberAssignments() {
        for index in lines.indices {
            if case .assignment(var assignment) = lines[index],
               assignment.lineNumber != index + 1 {
                assignment.lineNumber = index + 1
                lines[index] = .assignment(assignment)
            }
        }
    }
}

// MARK: - 变量展开预览

/// 一次展开的结果：展开后文本 + 没展开掉的变量清单。
/// 未解析变量在文本里保留 `$(VAR)` 原样，不假装展开成功。
public struct XCConfigExpansion: Equatable, Sendable {
    public var text: String
    /// 查不到值的变量名（去重、出现顺序）。
    public var unresolvedVariables: [String]
    /// 循环引用被截断的变量名。
    public var cyclicVariables: [String]

    public init(
        text: String,
        unresolvedVariables: [String] = [],
        cyclicVariables: [String] = []
    ) {
        self.text = text
        self.unresolvedVariables = unresolvedVariables
        self.cyclicVariables = cyclicVariables
    }
}

/// 预览表的一行：键、生效原始值、展开结果。
public struct XCConfigPreviewRow: Equatable, Sendable {
    public var key: String
    public var rawValue: String
    public var expansion: XCConfigExpansion
    /// 生效赋值带条件时为条件串（如 [config=Release]），否则空。
    public var conditionsText: String
}

extension XCConfigDocument {

    /// 展开某个键在上下文里的生效值。
    /// - inherited: 下一层级的值表，`$(inherited)` 与自引用
    ///   （`FOO = $(FOO) x`）取这里；没有则展开为空。
    /// - external: 文档外变量（如 SRCROOT、PROJECT_NAME），
    ///   文档内同名赋值优先于它。
    public func expandedValue(
        forKey key: String,
        context: XCConfigContext = .debugDevice,
        inherited: [String: String] = [:],
        external: [String: String] = [:]
    ) -> XCConfigExpansion? {
        guard let raw = rawValue(forKey: key, context: context)
        else { return nil }
        var state = ExpansionState()
        let text = expand(
            raw, currentKey: key, context: context,
            inherited: inherited, external: external,
            stack: [key], state: &state, depth: 0
        )
        return XCConfigExpansion(
            text: text,
            unresolvedVariables: state.unresolved,
            cyclicVariables: state.cyclic
        )
    }

    /// 全部键的展开预览（首次出现顺序）。只列在当前上下文里
    /// 有生效赋值的键；条件不匹配的键不出现。
    public func expansionPreview(
        context: XCConfigContext = .debugDevice,
        inherited: [String: String] = [:],
        external: [String: String] = [:]
    ) -> [XCConfigPreviewRow] {
        keysInOrder.compactMap { key in
            guard let winner = winningAssignment(
                forKey: key, context: context
            ), let expansion = expandedValue(
                forKey: key, context: context,
                inherited: inherited, external: external
            ) else { return nil }
            return XCConfigPreviewRow(
                key: key, rawValue: winner.value,
                expansion: expansion,
                conditionsText: winner.conditionsText
            )
        }
    }

    private struct ExpansionState {
        var unresolved: [String] = []
        var cyclic: [String] = []

        mutating func noteUnresolved(_ name: String) {
            if !unresolved.contains(name) { unresolved.append(name) }
        }
        mutating func noteCyclic(_ name: String) {
            if !cyclic.contains(name) { cyclic.append(name) }
        }
    }

    private func expand(
        _ value: String, currentKey: String,
        context: XCConfigContext,
        inherited: [String: String], external: [String: String],
        stack: [String], state: inout ExpansionState, depth: Int
    ) -> String {
        guard depth < 32 else { return value }
        var result = ""
        var rest = Substring(value)
        while let dollar = rest.firstIndex(of: "$") {
            result += rest[..<dollar]
            let afterDollar = rest.index(after: dollar)
            guard afterDollar < rest.endIndex else {
                result += "$"
                rest = ""
                break
            }
            let opener = rest[afterDollar]
            guard opener == "(" || opener == "{" else {
                // 单独的 $ 不是变量引用，原样保留。
                result += "$"
                rest = rest[afterDollar...]
                continue
            }
            let closer: Character = opener == "(" ? ")" : "}"
            let nameStart = rest.index(after: afterDollar)
            guard let close = rest[nameStart...].firstIndex(of: closer)
            else {
                result += rest[dollar...]
                rest = ""
                break
            }
            let inner = String(rest[nameStart..<close])
            result += resolveVariable(
                inner, currentKey: currentKey, context: context,
                inherited: inherited, external: external,
                stack: stack, state: &state, depth: depth
            )
            rest = rest[rest.index(after: close)...]
        }
        result += rest
        return result
    }

    private func resolveVariable(
        _ inner: String, currentKey: String,
        context: XCConfigContext,
        inherited: [String: String], external: [String: String],
        stack: [String], state: inout ExpansionState, depth: Int
    ) -> String {
        // $(VAR:modifier) 这类 Xcode 变量修饰符本模块不模拟：
        // 原样保留并记未解析，不编造展开结果。
        if inner.contains(":") || inner.isEmpty {
            state.noteUnresolved(inner)
            return "$(\(inner))"
        }
        if inner == "inherited" {
            guard let inheritedValue = inherited[currentKey] else {
                return ""
            }
            return expand(
                inheritedValue, currentKey: currentKey,
                context: context, inherited: inherited,
                external: external, stack: stack,
                state: &state, depth: depth + 1
            )
        }
        if stack.contains(inner) {
            // 自引用取下层值（Xcode 口径）；互引循环截断并报告。
            if inner == currentKey,
               let inheritedValue = inherited[inner] {
                return expand(
                    inheritedValue, currentKey: currentKey,
                    context: context, inherited: inherited,
                    external: external, stack: stack,
                    state: &state, depth: depth + 1
                )
            }
            state.noteCyclic(inner)
            return ""
        }
        if let documentValue = rawValue(
            forKey: inner, context: context
        ) {
            return expand(
                documentValue, currentKey: inner, context: context,
                inherited: inherited, external: external,
                stack: stack + [inner], state: &state,
                depth: depth + 1
            )
        }
        if let externalValue = external[inner] {
            return expand(
                externalValue, currentKey: inner, context: context,
                inherited: inherited, external: external,
                stack: stack + [inner], state: &state,
                depth: depth + 1
            )
        }
        if let inheritedValue = inherited[inner] {
            return expand(
                inheritedValue, currentKey: inner, context: context,
                inherited: inherited, external: external,
                stack: stack + [inner], state: &state,
                depth: depth + 1
            )
        }
        state.noteUnresolved(inner)
        return "$(\(inner))"
    }
}

// MARK: - 校验

extension XCConfigDocument {

    /// 全部诊断：解析诊断 + 目录值校验 + 重复/条件名检查。
    /// 目录外键名是合法的自定义设置，不报错。
    public func validationDiagnostics() -> [XCConfigDiagnostic] {
        var result = parseDiagnostics
        var seenUnconditional: [String: Int] = [:]
        for assignment in assignments {
            for condition in assignment.conditions
            where !condition.isKnownKey {
                result.append(XCConfigDiagnostic(
                    line: assignment.lineNumber, severity: .warning,
                    code: "unknown-condition-key",
                    messageZH: "第 \(assignment.lineNumber) 行条件名 "
                        + "\(condition.key) 不是 Xcode 认的 "
                        + "sdk/config/arch/variant，这条赋值不会生效。",
                    messageEN: "Line \(assignment.lineNumber): "
                        + "condition \(condition.key) is not one of "
                        + "sdk/config/arch/variant; this assignment "
                        + "never applies."
                ))
            }
            if assignment.conditions.isEmpty {
                if let firstLine = seenUnconditional[assignment.key] {
                    result.append(XCConfigDiagnostic(
                        line: assignment.lineNumber,
                        severity: .warning,
                        code: "duplicate-assignment",
                        messageZH: "\(assignment.key) 在第 "
                            + "\(firstLine) 行已赋值，第 "
                            + "\(assignment.lineNumber) 行会覆盖它。",
                        messageEN: "\(assignment.key) was already set "
                            + "on line \(firstLine); line "
                            + "\(assignment.lineNumber) overrides it."
                    ))
                } else {
                    seenUnconditional[assignment.key] =
                        assignment.lineNumber
                }
            }
            if let definition = BuildSettingsCatalog.definition(
                forKey: assignment.key
            ) {
                result += definition.validate(
                    value: assignment.value,
                    line: assignment.lineNumber
                )
            }
        }
        return result.sorted {
            ($0.line ?? Int.max) < ($1.line ?? Int.max)
        }
    }

    public var hasErrors: Bool {
        validationDiagnostics().contains { $0.severity == .error }
    }
}

// MARK: - 常用构建设置目录

public enum BuildSettingCategory: String, CaseIterable, Sendable {
    case general
    case deployment
    case swift
    case optimization
    case signing
    case infoPlist
    case assets
    case searchPaths

    public func title(chinese: Bool) -> String {
        switch self {
        case .general: return chinese ? "通用" : "General"
        case .deployment: return chinese ? "部署目标" : "Deployment"
        case .swift: return "Swift"
        case .optimization:
            return chinese ? "优化与调试" : "Optimization & Debug"
        case .signing: return chinese ? "签名" : "Signing"
        case .infoPlist: return "Info.plist"
        case .assets: return chinese ? "资产目录" : "Asset Catalog"
        case .searchPaths:
            return chinese ? "搜索路径与链接" : "Search Paths & Linking"
        }
    }
}

public enum BuildSettingValueKind: Equatable, Sendable {
    case boolean
    case enumeration([String])
    case version
    case bundleIdentifier
    case path(expectedExtension: String?)
    case stringList
    case string
}

/// 这项设置与当前单 target 后端的关系。两种状态都意味着
/// 「xcconfig 尚未接线、改了不影响构建」，区别只在将来接线时
/// 后端有没有现成的对应输入可映射。
public enum BuildSettingBackendSupport: Equatable, Sendable {
    /// 后端已有对应输入（如 CompileRequest.deploymentTarget），
    /// 但目前取的是项目记录/Scheme，不是这份 xcconfig。
    case backendInputExists(field: String)
    /// 后端完全不消费这项，只落盘保存（给 Xcode/将来用）。
    case storedOnly

    public func note(chinese: Bool) -> String {
        switch self {
        case .backendInputExists(let field):
            return chinese
                ? "这项设置目前由项目记录/Scheme 的 \(field) 决定，"
                    + "修改这里的值暂不影响构建。"
                : "The build currently reads \(field) from the project "
                    + "or scheme; editing this value here does not "
                    + "affect the build yet."
        case .storedOnly:
            return chinese
                ? "当前版本只保存该值，暂不影响构建（可在 Xcode 中使用）。"
                : "Saved only in this version; it does not affect the "
                    + "build yet (usable in Xcode)."
        }
    }
}

/// 目录里的一项构建设置：双语标题/说明、值类型、校验口径。
public struct BuildSettingDefinition: Identifiable, Equatable, Sendable {
    public var key: String
    public var category: BuildSettingCategory
    public var kind: BuildSettingValueKind
    public var titleZH: String
    public var titleEN: String
    public var detailZH: String
    public var detailEN: String
    public var backendSupport: BuildSettingBackendSupport

    public var id: String { key }

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }
    public func detail(chinese: Bool) -> String {
        chinese ? detailZH : detailEN
    }

    /// 校验一个值。含变量引用 $(...) 的值跳过字面校验
    /// （展开后才知道对不对，预览里看）。空值视为未设置，不报错。
    public func validate(
        value: String, line: Int?
    ) -> [XCConfigDiagnostic] {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.contains("$(")
            || trimmed.contains("${") {
            return []
        }
        func error(
            _ code: String, _ zh: String, _ en: String
        ) -> [XCConfigDiagnostic] {
            [XCConfigDiagnostic(
                line: line, severity: .error, code: code,
                messageZH: zh, messageEN: en
            )]
        }
        func warning(
            _ code: String, _ zh: String, _ en: String
        ) -> [XCConfigDiagnostic] {
            [XCConfigDiagnostic(
                line: line, severity: .warning, code: code,
                messageZH: zh, messageEN: en
            )]
        }
        switch kind {
        case .boolean:
            if ["YES", "NO"].contains(trimmed) { return [] }
            if ["true", "false", "1", "0"].contains(
                trimmed.lowercased()
            ) {
                return warning(
                    "noncanonical-boolean",
                    "\(key) = \(trimmed)：Xcode 惯例写 YES/NO。",
                    "\(key) = \(trimmed): Xcode convention is YES/NO."
                )
            }
            return error(
                "invalid-boolean",
                "\(key) 应为 YES 或 NO，当前是 \(trimmed)。",
                "\(key) should be YES or NO, got \(trimmed)."
            )
        case .enumeration(let options):
            if options.contains(trimmed) { return [] }
            return error(
                "invalid-enum-value",
                "\(key) = \(trimmed) 不在可选值里："
                    + options.joined(separator: " / ") + "。",
                "\(key) = \(trimmed) is not one of: "
                    + options.joined(separator: " / ") + "."
            )
        case .version:
            guard Self.isVersion(trimmed) else {
                return error(
                    "invalid-version",
                    "\(key) = \(trimmed) 不是版本号（应如 16.0）。",
                    "\(key) = \(trimmed) is not a version "
                        + "number (expected e.g. 16.0)."
                )
            }
            if key == "IPHONEOS_DEPLOYMENT_TARGET",
               Self.compareVersions(trimmed, "16.0") < 0 {
                return warning(
                    "deployment-below-minimum",
                    "部署目标 \(trimmed) 低于 MiniXcode 最低支持的 "
                        + "iOS 16.0，构建时会被后端拒绝。",
                    "Deployment target \(trimmed) is below "
                        + "MiniXcode's iOS 16.0 minimum; the backend "
                        + "rejects it at build time."
                )
            }
            return []
        case .bundleIdentifier:
            if CompileRequest.isValidBundleIdentifier(trimmed) {
                return []
            }
            return error(
                "invalid-bundle-identifier",
                "\(key) = \(trimmed) 不是反域名形式的 Bundle ID"
                    + "（应如 com.example.app）。",
                "\(key) = \(trimmed) is not a reverse-DNS bundle "
                    + "identifier (expected e.g. com.example.app)."
            )
        case .path(let expectedExtension):
            var issues: [XCConfigDiagnostic] = []
            if trimmed.hasPrefix("/") {
                issues += warning(
                    "absolute-path",
                    "\(key) 是绝对路径，换台机器/换目录就失效，"
                        + "建议相对项目根或用 $(SRCROOT)。",
                    "\(key) is an absolute path; prefer a "
                        + "project-relative path or $(SRCROOT)."
                )
            }
            if let expectedExtension,
               !trimmed.lowercased().hasSuffix(
                   ".\(expectedExtension)"
               ) {
                issues += error(
                    "path-extension-mismatch",
                    "\(key) 应指向 .\(expectedExtension) 文件，"
                        + "当前是 \(trimmed)。",
                    "\(key) should point to a .\(expectedExtension) "
                        + "file, got \(trimmed)."
                )
            }
            return issues
        case .stringList, .string:
            return specificStringChecks(
                value: trimmed, line: line
            )
        }
    }

    /// 少数键的专属字面检查（目录 kind 表达不了的）。
    private func specificStringChecks(
        value: String, line: Int?
    ) -> [XCConfigDiagnostic] {
        func warning(
            _ code: String, _ zh: String, _ en: String
        ) -> [XCConfigDiagnostic] {
            [XCConfigDiagnostic(
                line: line, severity: .warning, code: code,
                messageZH: zh, messageEN: en
            )]
        }
        switch key {
        case "TARGETED_DEVICE_FAMILY":
            let parts = value.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let known: Set<String> = ["1", "2", "3", "4", "6", "7"]
            if parts.isEmpty || !parts.allSatisfy(known.contains) {
                return warning(
                    "unknown-device-family",
                    "TARGETED_DEVICE_FAMILY = \(value)：应为逗号"
                        + "分隔的设备族编号（1=iPhone，2=iPad，"
                        + "6=Mac，7=Vision）。",
                    "TARGETED_DEVICE_FAMILY = \(value): expected "
                        + "comma-separated family codes (1=iPhone, "
                        + "2=iPad, 6=Mac, 7=Vision)."
                )
            }
            return []
        case "DEVELOPMENT_TEAM":
            let isTeamID = value.count == 10 && value.allSatisfy {
                $0.isLetter || $0.isNumber
            }
            return isTeamID ? [] : warning(
                "suspicious-team-id",
                "DEVELOPMENT_TEAM = \(value)：Team ID 通常是 "
                    + "10 位字母数字。",
                "DEVELOPMENT_TEAM = \(value): a Team ID is "
                    + "usually 10 alphanumeric characters."
            )
        case "SWIFT_VERSION":
            return Self.isVersion(value) ? [] : warning(
                "suspicious-swift-version",
                "SWIFT_VERSION = \(value)：应如 5.0 / 5.9 / 6.0。",
                "SWIFT_VERSION = \(value): expected e.g. "
                    + "5.0 / 5.9 / 6.0."
            )
        case "CURRENT_PROJECT_VERSION":
            let numeric = value.split(separator: ".").allSatisfy {
                !$0.isEmpty && $0.allSatisfy(\.isNumber)
            }
            return numeric ? [] : warning(
                "suspicious-build-version",
                "CURRENT_PROJECT_VERSION = \(value)：构建号通常"
                    + "是数字或点分数字（如 1、1.2）。",
                "CURRENT_PROJECT_VERSION = \(value): a build "
                    + "number is usually numeric (e.g. 1, 1.2)."
            )
        default:
            return []
        }
    }

    public static func isVersion(_ value: String) -> Bool {
        let parts = value.split(
            separator: ".", omittingEmptySubsequences: false
        )
        guard (1...3).contains(parts.count) else { return false }
        return parts.allSatisfy {
            !$0.isEmpty && $0.allSatisfy(\.isNumber)
        }
    }

    /// 点分版本比较：-1 / 0 / 1。
    public static func compareVersions(
        _ lhs: String, _ rhs: String
    ) -> Int {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }
}

public enum BuildSettingsCatalog {

    private static func def(
        _ key: String, _ category: BuildSettingCategory,
        _ kind: BuildSettingValueKind,
        zh: String, en: String,
        detailZH: String, detailEN: String,
        backend: BuildSettingBackendSupport = .storedOnly
    ) -> BuildSettingDefinition {
        BuildSettingDefinition(
            key: key, category: category, kind: kind,
            titleZH: zh, titleEN: en,
            detailZH: detailZH, detailEN: detailEN,
            backendSupport: backend
        )
    }

    public static let all: [BuildSettingDefinition] = [
        // 通用
        def("PRODUCT_NAME", .general, .string,
            zh: "产品名", en: "Product Name",
            detailZH: "生成的 .app 名称（不带扩展名）；常用 $(TARGET_NAME)。",
            detailEN: "Name of the built .app; often $(TARGET_NAME).",
            backend: .backendInputExists(field: "projectName")),
        def("PRODUCT_BUNDLE_IDENTIFIER", .general, .bundleIdentifier,
            zh: "Bundle ID", en: "Bundle Identifier",
            detailZH: "App 的唯一标识，反域名形式；签名描述文件按它匹配。",
            detailEN: "Unique reverse-DNS app identifier; provisioning "
                + "profiles match against it.",
            backend: .backendInputExists(field: "bundleIdentifier")),
        def("MARKETING_VERSION", .general, .version,
            zh: "营销版本", en: "Marketing Version",
            detailZH: "用户看到的版本号（CFBundleShortVersionString），如 1.0。",
            detailEN: "User-facing version (CFBundleShortVersionString), "
                + "e.g. 1.0.",
            backend: .backendInputExists(field: "marketingVersion")),
        def("CURRENT_PROJECT_VERSION", .general, .string,
            zh: "构建号", en: "Build Number",
            detailZH: "构建版本号（CFBundleVersion），同一营销版本内递增。",
            detailEN: "Build version (CFBundleVersion); increases within "
                + "a marketing version.",
            backend: .backendInputExists(field: "buildVersion")),
        def("TARGETED_DEVICE_FAMILY", .general, .string,
            zh: "目标设备族", en: "Targeted Device Family",
            detailZH: "逗号分隔：1=iPhone，2=iPad，1,2=通用。",
            detailEN: "Comma-separated: 1=iPhone, 2=iPad, 1,2=universal."),
        def("SDKROOT", .general,
            .enumeration(["iphoneos", "iphonesimulator", "macosx"]),
            zh: "SDK", en: "SDK",
            detailZH: "构建用的 SDK；真机构建用 iphoneos。",
            detailEN: "SDK to build against; iphoneos for devices."),
        // 部署目标
        def("IPHONEOS_DEPLOYMENT_TARGET", .deployment, .version,
            zh: "iOS 部署目标", en: "iOS Deployment Target",
            detailZH: "能运行的最低 iOS 版本；MiniXcode 后端最低支持 16.0。",
            detailEN: "Minimum iOS version; MiniXcode's backend "
                + "requires 16.0 or later.",
            backend: .backendInputExists(field: "deploymentTarget")),
        def("MACOSX_DEPLOYMENT_TARGET", .deployment, .version,
            zh: "macOS 部署目标", en: "macOS Deployment Target",
            detailZH: "Mac Catalyst / macOS 构建的最低系统版本。",
            detailEN: "Minimum macOS version for Catalyst/macOS builds."),
        // Swift
        def("SWIFT_VERSION", .swift, .string,
            zh: "Swift 语言版本", en: "Swift Language Version",
            detailZH: "如 5.0 / 5.9 / 6.0；6.0 打开严格并发检查。",
            detailEN: "E.g. 5.0 / 5.9 / 6.0; 6.0 enables strict "
                + "concurrency checking."),
        def("SWIFT_OPTIMIZATION_LEVEL", .swift,
            .enumeration(["-Onone", "-O", "-Osize"]),
            zh: "Swift 优化等级", en: "Swift Optimization Level",
            detailZH: "Debug 常用 -Onone，Release 用 -O 或 -Osize。",
            detailEN: "-Onone for Debug, -O or -Osize for Release.",
            backend: .backendInputExists(field: "optimization")),
        def("SWIFT_COMPILATION_MODE", .swift,
            .enumeration(["singlefile", "wholemodule"]),
            zh: "Swift 编译模式", en: "Swift Compilation Mode",
            detailZH: "wholemodule 跨文件优化，增量构建更慢。",
            detailEN: "wholemodule optimizes across files; slower "
                + "incremental builds."),
        def("SWIFT_ACTIVE_COMPILATION_CONDITIONS", .swift, .stringList,
            zh: "Swift 编译条件", en: "Active Compilation Conditions",
            detailZH: "空格分隔，源码里 #if 条件名 判断；Debug 常含 DEBUG。",
            detailEN: "Space-separated flags tested with #if; Debug "
                + "usually includes DEBUG."),
        def("SWIFT_STRICT_CONCURRENCY", .swift,
            .enumeration(["minimal", "targeted", "complete"]),
            zh: "严格并发检查", en: "Strict Concurrency Checking",
            detailZH: "complete 最严；迁移 Swift 6 时逐步打开。",
            detailEN: "complete is strictest; enable gradually when "
                + "migrating to Swift 6."),
        def("OTHER_SWIFT_FLAGS", .swift, .stringList,
            zh: "其他 Swift 标志", en: "Other Swift Flags",
            detailZH: "透传给 swiftc 的额外参数，空格分隔。",
            detailEN: "Extra flags passed through to swiftc."),
        // 优化与调试
        def("GCC_OPTIMIZATION_LEVEL", .optimization,
            .enumeration(["0", "1", "2", "3", "s", "fast"]),
            zh: "C 优化等级", en: "C Optimization Level",
            detailZH: "C/ObjC 代码的优化等级；Debug 常用 0。",
            detailEN: "Optimization for C/ObjC; 0 for Debug."),
        def("DEBUG_INFORMATION_FORMAT", .optimization,
            .enumeration(["dwarf", "dwarf-with-dsym"]),
            zh: "调试信息格式", en: "Debug Information Format",
            detailZH: "Release 分发常用 dwarf-with-dsym 以便符号化崩溃。",
            detailEN: "dwarf-with-dsym for Release so crashes can be "
                + "symbolicated."),
        def("ENABLE_TESTABILITY", .optimization, .boolean,
            zh: "启用可测试性", en: "Enable Testability",
            detailZH: "YES 时 @testable import 可用；Release 应为 NO。",
            detailEN: "YES allows @testable import; NO for Release."),
        def("ONLY_ACTIVE_ARCH", .optimization, .boolean,
            zh: "只构建当前架构", en: "Build Active Architecture Only",
            detailZH: "Debug YES 加快构建；Release/归档应为 NO。",
            detailEN: "YES speeds Debug builds; NO for Release/archive."),
        def("ARCHS", .optimization, .stringList,
            zh: "架构", en: "Architectures",
            detailZH: "空格分隔，如 arm64；模拟器 Intel 机器含 x86_64。",
            detailEN: "Space-separated, e.g. arm64."),
        // 签名
        def("CODE_SIGN_STYLE", .signing,
            .enumeration(["Automatic", "Manual"]),
            zh: "签名方式", en: "Code Signing Style",
            detailZH: "Automatic 由 Xcode 管证书与描述文件。",
            detailEN: "Automatic lets Xcode manage certificates and "
                + "profiles."),
        def("DEVELOPMENT_TEAM", .signing, .string,
            zh: "开发团队 ID", en: "Development Team",
            detailZH: "10 位 Team ID；自动签名时必填。",
            detailEN: "10-character Team ID; required for automatic "
                + "signing.",
            backend: .backendInputExists(
                field: "signingIdentity.teamIdentifier")),
        def("CODE_SIGN_IDENTITY", .signing, .string,
            zh: "签名身份", en: "Code Signing Identity",
            detailZH: "如 Apple Development / Apple Distribution。",
            detailEN: "E.g. Apple Development / Apple Distribution."),
        def("PROVISIONING_PROFILE_SPECIFIER", .signing, .string,
            zh: "描述文件", en: "Provisioning Profile Specifier",
            detailZH: "手动签名时指定描述文件名；自动签名留空。",
            detailEN: "Profile name for manual signing; empty for "
                + "automatic."),
        def("CODE_SIGN_ENTITLEMENTS", .signing,
            .path(expectedExtension: "entitlements"),
            zh: "Entitlements 文件", en: "Entitlements File",
            detailZH: "能力声明文件路径；MiniXcode 当前按项目里的 "
                + ".entitlements 文件取，不读这个路径。",
            detailEN: "Path to the entitlements file; MiniXcode "
                + "currently reads the project's .entitlements file, "
                + "not this path."),
        def("CODE_SIGNING_ALLOWED", .signing, .boolean,
            zh: "允许签名", en: "Code Signing Allowed",
            detailZH: "NO 时产出未签名包，只能靠侧载工具再签名。",
            detailEN: "NO produces an unsigned bundle that needs "
                + "re-signing to install."),
        def("CODE_SIGNING_REQUIRED", .signing, .boolean,
            zh: "必须签名", en: "Code Signing Required",
            detailZH: "YES 时签名失败即构建失败。",
            detailEN: "YES fails the build when signing fails."),
        // Info.plist
        def("INFOPLIST_FILE", .infoPlist,
            .path(expectedExtension: "plist"),
            zh: "Info.plist 路径", en: "Info.plist File",
            detailZH: "Info.plist 相对路径；MiniXcode 当前读项目根的 "
                + "Info.plist，不读这个路径。",
            detailEN: "Relative path to Info.plist; MiniXcode "
                + "currently reads the project-root Info.plist, not "
                + "this path."),
        def("GENERATE_INFOPLIST_FILE", .infoPlist, .boolean,
            zh: "生成 Info.plist", en: "Generate Info.plist",
            detailZH: "YES 时由 INFOPLIST_KEY_* 生成，无需手写文件。",
            detailEN: "YES generates Info.plist from INFOPLIST_KEY_* "
                + "settings."),
        // 资产目录
        def("ASSETCATALOG_COMPILER_APPICON_NAME", .assets, .string,
            zh: "App 图标集", en: "App Icon Set Name",
            detailZH: "资产目录里的图标集名，通常 AppIcon。",
            detailEN: "Icon set name in the asset catalog, usually "
                + "AppIcon."),
        def("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME",
            .assets, .string,
            zh: "强调色名", en: "Global Accent Color Name",
            detailZH: "资产目录里的强调色名，通常 AccentColor。",
            detailEN: "Accent color name in the asset catalog, "
                + "usually AccentColor."),
        def("ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS",
            .assets, .boolean,
            zh: "包含全部图标资产", en: "Include All App Icon Assets",
            detailZH: "YES 时备用图标也打进包（可切换图标用）。",
            detailEN: "YES bundles alternate icons too."),
        // 搜索路径与链接
        def("FRAMEWORK_SEARCH_PATHS", .searchPaths, .stringList,
            zh: "框架搜索路径", en: "Framework Search Paths",
            detailZH: "空格分隔；含空格的路径用引号包住，常以 "
                + "$(inherited) 开头保留上层。",
            detailEN: "Space-separated; quote paths with spaces, "
                + "often starting with $(inherited)."),
        def("LIBRARY_SEARCH_PATHS", .searchPaths, .stringList,
            zh: "库搜索路径", en: "Library Search Paths",
            detailZH: "静态库/动态库的查找目录，空格分隔。",
            detailEN: "Directories searched for libraries."),
        def("HEADER_SEARCH_PATHS", .searchPaths, .stringList,
            zh: "头文件搜索路径", en: "Header Search Paths",
            detailZH: "C/ObjC 头文件查找目录，空格分隔。",
            detailEN: "Directories searched for C/ObjC headers."),
        def("OTHER_LDFLAGS", .searchPaths, .stringList,
            zh: "其他链接标志", en: "Other Linker Flags",
            detailZH: "透传给链接器，如 -ObjC、-framework UIKit。",
            detailEN: "Passed to the linker, e.g. -ObjC, "
                + "-framework UIKit."),
        def("GCC_PREPROCESSOR_DEFINITIONS", .searchPaths, .stringList,
            zh: "预处理宏", en: "Preprocessor Macros",
            detailZH: "空格分隔，如 DEBUG=1；C/ObjC 里 #ifdef 判断。",
            detailEN: "Space-separated, e.g. DEBUG=1."),
        def("LD_RUNPATH_SEARCH_PATHS", .searchPaths, .stringList,
            zh: "运行时库搜索路径", en: "Runpath Search Paths",
            detailZH: "运行时找动态库的路径，常用 "
                + "@executable_path/Frameworks。",
            detailEN: "Runtime library search paths, often "
                + "@executable_path/Frameworks."),
    ]

    public static func definitions(
        in category: BuildSettingCategory
    ) -> [BuildSettingDefinition] {
        all.filter { $0.category == category }
    }

    /// 按键查目录。INFOPLIST_KEY_* 是开放前缀，动态生成一项；
    /// 其余目录外键返回 nil（合法自定义设置，不报错）。
    public static func definition(
        forKey key: String
    ) -> BuildSettingDefinition? {
        if let found = all.first(where: { $0.key == key }) {
            return found
        }
        let prefix = "INFOPLIST_KEY_"
        if key.hasPrefix(prefix), key.count > prefix.count {
            let plistKey = String(key.dropFirst(prefix.count))
            return def(key, .infoPlist, .string,
                zh: "Info.plist 键 \(plistKey)",
                en: "Info.plist Key \(plistKey)",
                detailZH: "GENERATE_INFOPLIST_FILE=YES 时写入 "
                    + "Info.plist 的 \(plistKey)。",
                detailEN: "Written to Info.plist as \(plistKey) when "
                    + "GENERATE_INFOPLIST_FILE=YES.")
        }
        return nil
    }

    /// 目录搜索：键名/双语标题/说明多词 AND，不区分大小写。
    public static func search(
        _ query: String
    ) -> [BuildSettingDefinition] {
        let terms = query.lowercased()
            .split(separator: " ").map(String.init)
        if terms.isEmpty { return all }
        return all.filter { definition in
            let haystack = (
                definition.key + " " + definition.titleZH + " "
                    + definition.titleEN + " " + definition.detailZH
                    + " " + definition.detailEN
            ).lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }
}

// MARK: - 模板与导入导出文本

extension XCConfigDocument {

    /// 新建 .xcconfig 的起始模板（双语注释说明口径与诚实边界）。
    public static func template(
        projectName: String,
        bundleIdentifier: String,
        deploymentTarget: String = "16.0",
        swiftVersion: String = "5.9"
    ) -> XCConfigDocument {
        parse("""
        // \(projectName) 构建设置 / Build settings
        // 条件赋值示例 / Conditional example:
        // SWIFT_OPTIMIZATION_LEVEL[config=Release] = -O
        // $(inherited) 保留上一层级的值 / keeps the lower level's value.
        // 注意：当前版本构建时暂未读取本文件，
        // 修改这里暂不影响下一次构建（部署目标等仍取项目记录）。
        // Note: this version does not read this file during builds yet;
        // editing it does not change the next build.

        PRODUCT_BUNDLE_IDENTIFIER = \(bundleIdentifier)
        IPHONEOS_DEPLOYMENT_TARGET = \(deploymentTarget)
        SWIFT_VERSION = \(swiftVersion)
        SWIFT_OPTIMIZATION_LEVEL[config=Debug] = -Onone
        SWIFT_OPTIMIZATION_LEVEL[config=Release] = -O
        TARGETED_DEVICE_FAMILY = 1,2
        """)
    }
}

/// 导入/导出文本的纯逻辑：文件名口径与内容进出。
public enum XCConfigTextIO {

    public static func isXCConfigPath(_ path: String) -> Bool {
        path.lowercased().hasSuffix(".xcconfig")
    }

    /// 导出文件名：清洗非法字符，保证 .xcconfig 后缀。
    public static func exportFileName(suggested: String) -> String {
        var base = (suggested as NSString).lastPathComponent
        if base.lowercased().hasSuffix(".xcconfig") {
            base = String(base.dropLast(".xcconfig".count))
        }
        let cleaned = base.map { character -> Character in
            if character.isLetter || character.isNumber
                || character == "-" || character == "_"
                || character == "." {
                return character
            }
            return "-"
        }
        let name = String(cleaned)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return "\(name.isEmpty ? "BuildSettings" : name).xcconfig"
    }

    /// 导入文本 → 文档（解析诊断随文档走，不抛错）。
    public static func importDocument(
        text: String
    ) -> XCConfigDocument {
        XCConfigDocument.parse(text)
    }

    /// 文档 → 导出文本。
    public static func exportText(
        document: XCConfigDocument
    ) -> String {
        document.serialized()
    }
}

// MARK: - 与项目文件保存的纯逻辑接口
//
// 集成方（后续统一接线）只需：
// - 展示：xcconfigFiles(in:) 找文件，document(in:path:) 解析；
// - 保存：savePlan(document:path:) 拿到 (path, content) 后走
//   现有 writeProjectFile(path:content:) 落盘；
// - 预览：mergedDocument(rootPath:files:) 把 #include 内联后
//   再 expansionPreview，include 问题以诊断形式返回。
// 本模块不直接读写 ProjectStore，避免并行改共享文件。

public struct BuildSettingsSavePlan: Equatable, Sendable {
    public var path: String
    public var content: String
}

public enum BuildSettingsProjectFiles {

    /// 项目里的全部 .xcconfig 文件（路径字典序）。
    public static func xcconfigFiles(
        in files: [ProjectFile]
    ) -> [ProjectFile] {
        files.filter { XCConfigTextIO.isXCConfigPath($0.relativePath) }
            .sorted { $0.relativePath < $1.relativePath }
    }

    public static func document(
        in files: [ProjectFile], path: String
    ) -> XCConfigDocument? {
        files.first { $0.relativePath == path }
            .map { XCConfigDocument.parse($0.content) }
    }

    /// 新建时的默认路径：项目根下 <项目名>.xcconfig。
    public static func defaultPath(projectName: String) -> String {
        XCConfigTextIO.exportFileName(suggested: projectName)
    }

    /// 保存计划：路径不合法（空、绝对路径、含 ..、非 .xcconfig）
    /// 返回 nil，调用方如实报错，不猜路径。
    public static func savePlan(
        document: XCConfigDocument, path: String
    ) -> BuildSettingsSavePlan? {
        guard isValidProjectPath(path),
              XCConfigTextIO.isXCConfigPath(path) else { return nil }
        return BuildSettingsSavePlan(
            path: path, content: document.serialized()
        )
    }

    public static func isValidProjectPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/") else { return false }
        let components = path.split(
            separator: "/", omittingEmptySubsequences: false
        )
        return components.allSatisfy {
            !$0.isEmpty && $0 != ".."
        }
    }

    /// 把 include 路径相对「包含它的文件所在目录」解析成
    /// 项目内相对路径；逃出项目根或绝对路径返回 nil。
    public static func resolveIncludePath(
        _ includePath: String, relativeToFile filePath: String
    ) -> String? {
        guard !includePath.isEmpty,
              !includePath.hasPrefix("/") else { return nil }
        var components = filePath.split(separator: "/")
            .dropLast().map(String.init)
        for component in includePath.split(separator: "/") {
            switch component {
            case ".":
                continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default:
                components.append(String(component))
            }
        }
        guard !components.isEmpty else { return nil }
        return components.joined(separator: "/")
    }

    /// 一条 #include 的解析结果（界面展示用）。
    public struct IncludeResolution: Equatable, Sendable {
        public var includePath: String
        public var optional: Bool
        public var line: Int
        /// 解析出的项目内路径；nil = 路径不合法/逃出项目根。
        public var resolvedPath: String?
        /// 目标文件在项目里是否存在。
        public var exists: Bool
    }

    public static func includeResolutions(
        document: XCConfigDocument, filePath: String,
        files: [ProjectFile]
    ) -> [IncludeResolution] {
        let knownPaths = Set(files.map(\.relativePath))
        return document.includes.map { include in
            let resolved = resolveIncludePath(
                include.path, relativeToFile: filePath
            )
            return IncludeResolution(
                includePath: include.path,
                optional: include.optional,
                line: include.line,
                resolvedPath: resolved,
                exists: resolved.map(knownPaths.contains) ?? false
            )
        }
    }

    /// #include 内联合并：被包含文件的行插入到 include 处
    /// （后写的赋值覆盖先写的，与 Xcode 顺序口径一致）。
    /// 循环 include 截断并报错；缺失的必需 include 报错、
    /// 可选 include 只提示；深度上限防失控嵌套。
    public static func mergedDocument(
        rootPath: String, files: [ProjectFile], maxDepth: Int = 16
    ) -> (document: XCConfigDocument?,
          diagnostics: [XCConfigDiagnostic]) {
        guard let root = document(in: files, path: rootPath) else {
            return (nil, [XCConfigDiagnostic(
                line: nil, severity: .error, code: "root-not-found",
                messageZH: "项目里没有 \(rootPath)。",
                messageEN: "\(rootPath) is not in the project."
            )])
        }
        var diagnostics: [XCConfigDiagnostic] = []
        let mergedLines = inlineIncludes(
            document: root, filePath: rootPath, files: files,
            stack: [rootPath], depth: 0, maxDepth: maxDepth,
            diagnostics: &diagnostics
        )
        return (
            // 合并文档不带 parseDiagnostics：各源文件的行号
            // 对合并后文本没有意义，诊断统一走返回值。
            XCConfigDocument(lines: mergedLines),
            diagnostics
        )
    }

    private static func inlineIncludes(
        document: XCConfigDocument, filePath: String,
        files: [ProjectFile], stack: [String],
        depth: Int, maxDepth: Int,
        diagnostics: inout [XCConfigDiagnostic]
    ) -> [XCConfigLine] {
        diagnostics += document.parseDiagnostics
        var result: [XCConfigLine] = []
        for line in document.lines {
            guard case .include(let path, let optional, _) = line
            else {
                result.append(line)
                continue
            }
            let resolved = resolveIncludePath(
                path, relativeToFile: filePath
            )
            guard let resolved else {
                diagnostics.append(XCConfigDiagnostic(
                    line: nil, severity: .error,
                    code: "include-path-invalid",
                    messageZH: "\(filePath) 的 #include \"\(path)\" "
                        + "路径不合法或逃出项目根，已跳过。",
                    messageEN: "#include \"\(path)\" in \(filePath) "
                        + "is invalid or escapes the project; skipped."
                ))
                continue
            }
            if stack.contains(resolved) {
                diagnostics.append(XCConfigDiagnostic(
                    line: nil, severity: .error,
                    code: "include-cycle",
                    messageZH: "#include 循环："
                        + (stack + [resolved]).joined(separator: " → ")
                        + "，已截断。",
                    messageEN: "Include cycle: "
                        + (stack + [resolved]).joined(separator: " → ")
                        + "; truncated."
                ))
                continue
            }
            guard depth < maxDepth else {
                diagnostics.append(XCConfigDiagnostic(
                    line: nil, severity: .error,
                    code: "include-too-deep",
                    messageZH: "#include 嵌套超过 \(maxDepth) 层，"
                        + "已截断。",
                    messageEN: "Includes nested deeper than "
                        + "\(maxDepth); truncated."
                ))
                continue
            }
            guard let included = Self.document(
                in: files, path: resolved
            ) else {
                diagnostics.append(XCConfigDiagnostic(
                    line: nil,
                    severity: optional ? .info : .error,
                    code: optional
                        ? "optional-include-missing"
                        : "include-not-found",
                    messageZH: optional
                        ? "可选 include \"\(path)\"（\(resolved)）"
                            + "不在项目里，已跳过。"
                        : "#include \"\(path)\"（\(resolved)）"
                            + "不在项目里，构建设置不完整。",
                    messageEN: optional
                        ? "Optional include \"\(path)\" (\(resolved)) "
                            + "is not in the project; skipped."
                        : "#include \"\(path)\" (\(resolved)) is not "
                            + "in the project; settings are incomplete."
                ))
                continue
            }
            result += inlineIncludes(
                document: included, filePath: resolved, files: files,
                stack: stack + [resolved], depth: depth + 1,
                maxDepth: maxDepth, diagnostics: &diagnostics
            )
        }
        return result
    }
}

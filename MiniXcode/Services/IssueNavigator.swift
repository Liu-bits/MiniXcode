import Foundation

// MARK: - Issue Navigator 问题聚合（纯逻辑，UI 在 IssueNavigatorView）
//
// 诚实边界，先说清：
// - 这是「聚合展示层」，不是扫描器。它不自己跑构建、不跑
//   Lint、不扫 TODO、不跑静态分析、更不跑测试；各检查器
//   实际运行后，把结果经下面的通用输入结构（MXIssueInput
//   及各来源适配工厂）喂进来，这里只负责统一表示、去重、
//   分组、筛选、搜索、计数徽章与导出 Markdown。
// - 因此「某来源 0 条」有两种完全不同的含义：跑过且没问题，
//   与根本还没跑过。聚合器用 MXIssueSourceRun 记录每个
//   来源/检查器最近一次喂入，missingSources 明说哪些来源
//   还没喂过，界面与导出都不得把「没喂」说成「没问题」。
// - 不依赖任何具体检查器的内部类型（CompilerDiagnostic /
//   MXLintIssue / TodoMarkers / TestRunner 等都不 import）：
//   接线时在调用方把各自结果映射成 MXIssueInput 即可，
//   映射错了是接线层的问题，这里不假装能自动全量扫描。
// - 去重只按规范化后的指纹合并完全同义条目（同文件/行列/
//   消息/规则），不做语义相近合并；跨来源去重是显式选项，
//   默认保留来源维度，免得把 Lint 与构建报的同一问题
//   误吞成一条而丢掉来源信息。

// MARK: - 来源与严重度

/// 问题来源（聚合的五个固定来源 + 其它）。
public enum MXIssueSource: String, CaseIterable, Codable,
    Equatable, Hashable, Sendable {
    /// 构建/编译诊断（swiftc、链接器、资源编译等）。
    case buildDiagnostic
    /// 代码 Lint（自研 Lint 或外部 linter 的结果）。
    case lint
    /// 源码 TODO / FIXME 等标记。
    case todoMarker
    /// 静态检查器提示（分析器、隐私/权限/清单类检查等）。
    case staticAnalyzer
    /// 测试失败（单元/UI 测试运行结果）。
    case testFailure
    /// 上面五类之外的来源（originName 写明是谁）。
    case other

    public func title(chinese: Bool) -> String {
        switch self {
        case .buildDiagnostic:
            return chinese ? "构建诊断" : "Build Diagnostics"
        case .lint:
            return "Lint"
        case .todoMarker:
            return chinese ? "TODO 标记" : "TODO Markers"
        case .staticAnalyzer:
            return chinese ? "静态检查" : "Static Analysis"
        case .testFailure:
            return chinese ? "测试失败" : "Test Failures"
        case .other:
            return chinese ? "其它" : "Other"
        }
    }

    public var systemImage: String {
        switch self {
        case .buildDiagnostic: return "hammer"
        case .lint: return "paintbrush"
        case .todoMarker: return "bookmark"
        case .staticAnalyzer: return "magnifyingglass"
        case .testFailure: return "checkmark.circle"
        case .other: return "tray"
        }
    }
}

/// 统一严重度。四档足够覆盖五类来源：构建 error/warning/note、
/// Lint error/warning/style、TODO/FIXME、分析器提示、测试失败。
public enum MXIssueSeverity: String, CaseIterable, Codable,
    Equatable, Hashable, Sendable, Comparable {
    case error
    case warning
    case info
    case hint

    /// 排序权重：越小越严重（error 在最前）。
    public var rank: Int {
        switch self {
        case .error: return 0
        case .warning: return 1
        case .info: return 2
        case .hint: return 3
        }
    }

    public static func < (
        lhs: MXIssueSeverity, rhs: MXIssueSeverity
    ) -> Bool {
        lhs.rank < rhs.rank
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .error: return chinese ? "错误" : "Error"
        case .warning: return chinese ? "警告" : "Warning"
        case .info: return chinese ? "信息" : "Info"
        case .hint: return chinese ? "提示" : "Hint"
        }
    }

    /// 图标之外始终配文字，不只靠颜色/形状传达严重度。
    public var systemImage: String {
        switch self {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        case .hint: return "lightbulb.fill"
        }
    }

    /// 徽章短标（E/W/I/H，与 Xcode 计数习惯接近）。
    public var badgeLetter: String {
        switch self {
        case .error: return "E"
        case .warning: return "W"
        case .info: return "I"
        case .hint: return "H"
        }
    }

    /// 把各检查器的原始严重度字符串映射到统一四档。
    /// 认不出的返回 nil，由调用方决定默认档（适配工厂默认
    /// info），不静默把未知严重度说成 error 或 warning。
    public static func parse(_ raw: String) -> MXIssueSeverity? {
        let key = raw.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).lowercased()
        switch key {
        case "error", "fatal", "fatal error", "failure",
             "failed", "fail", "critical", "blocker":
            return .error
        case "warning", "warn", "caution":
            return .warning
        case "info", "information", "note", "notice",
             "remark", "message":
            return .info
        case "hint", "suggestion", "style", "minor",
             "trivial", "advice":
            return .hint
        default:
            return nil
        }
    }
}

// MARK: - 通用输入与来源适配器

/// 通用问题输入：各检查器结果映射到这里再喂给聚合器。
/// 字段全是值类型与可选值，行列号以 1 为起点（与编辑器
/// 一致）；给 0 或负数视为无位置，规范化时丢弃。
public struct MXIssueInput: Equatable, Sendable {
    public var source: MXIssueSource
    public var severity: MXIssueSeverity
    public var message: String
    /// 详情（多行说明、修复建议、失败断言全文等），可选。
    public var detail: String?
    /// 文件路径（相对或绝对均可，规范化只做分隔符统一）。
    public var filePath: String?
    public var line: Int?
    public var column: Int?
    public var endLine: Int?
    public var endColumn: Int?
    /// 规则/诊断代码（如 Lint 规则名、诊断代码），可选。
    public var ruleID: String?
    /// 分类（如测试套件名、分析器类别、TODO 标记种类）。
    public var category: String?
    /// 具体检查器名（如 "SwiftLint"、"swiftc"），可选；
    /// 同来源多个检查器靠它区分喂入批次。
    public var originName: String?
    /// 问题产生时间（检查器运行时刻），可选。
    public var timestamp: Date?

    public init(
        source: MXIssueSource,
        severity: MXIssueSeverity,
        message: String,
        detail: String? = nil,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        endLine: Int? = nil,
        endColumn: Int? = nil,
        ruleID: String? = nil,
        category: String? = nil,
        originName: String? = nil,
        timestamp: Date? = nil
    ) {
        self.source = source
        self.severity = severity
        self.message = message
        self.detail = detail
        self.filePath = filePath
        self.line = line
        self.column = column
        self.endLine = endLine
        self.endColumn = endColumn
        self.ruleID = ruleID
        self.category = category
        self.originName = originName
        self.timestamp = timestamp
    }
}

extension MXIssueInput {

    /// 构建诊断适配：severityRaw 是编译器原文
    /// （error/warning/note…），认不出默认 warning——构建
    /// 输出里认不出的诊断宁可显眼也不能被当信息埋掉；
    /// 调用方能确定时直接传 severity 更准。
    public static func buildDiagnostic(
        message: String,
        severityRaw: String,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        ruleID: String? = nil,
        detail: String? = nil,
        originName: String? = nil,
        timestamp: Date? = nil
    ) -> MXIssueInput {
        MXIssueInput(
            source: .buildDiagnostic,
            severity: MXIssueSeverity.parse(severityRaw)
                ?? .warning,
            message: message,
            detail: detail,
            filePath: filePath,
            line: line,
            column: column,
            ruleID: ruleID,
            originName: originName,
            timestamp: timestamp
        )
    }

    /// Lint 适配：severityRaw 认不出默认 warning（同构建）。
    public static func lint(
        message: String,
        severityRaw: String,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        ruleID: String? = nil,
        detail: String? = nil,
        originName: String? = nil,
        timestamp: Date? = nil
    ) -> MXIssueInput {
        MXIssueInput(
            source: .lint,
            severity: MXIssueSeverity.parse(severityRaw)
                ?? .warning,
            message: message,
            detail: detail,
            filePath: filePath,
            line: line,
            column: column,
            ruleID: ruleID,
            originName: originName,
            timestamp: timestamp
        )
    }

    /// TODO 标记适配：标记种类决定严重度——FIXME/XXX/HACK
    /// 是已知毛病记 warning，TODO/NOTE/MARK 是待办记 info；
    /// 未知标记记 info。message 缺省用标记后文本，调用方
    /// 传空时退回标记名本身，不造假内容。
    public static func todoMarker(
        markerKind: String,
        text: String,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        originName: String? = nil,
        timestamp: Date? = nil
    ) -> MXIssueInput {
        let kind = markerKind.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).uppercased()
        let severity: MXIssueSeverity
        switch kind {
        case "FIXME", "XXX", "HACK", "BUG":
            severity = .warning
        default:
            severity = .info
        }
        let trimmedText = text.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return MXIssueInput(
            source: .todoMarker,
            severity: severity,
            message: trimmedText.isEmpty ? kind : trimmedText,
            filePath: filePath,
            line: line,
            column: column,
            category: kind.isEmpty ? nil : kind,
            originName: originName,
            timestamp: timestamp
        )
    }

    /// 静态检查器适配：severityRaw 认不出默认 info——
    /// 分析器提示本来多为建议，不夸大成警告。
    public static func staticAnalyzer(
        message: String,
        severityRaw: String,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        ruleID: String? = nil,
        category: String? = nil,
        detail: String? = nil,
        originName: String? = nil,
        timestamp: Date? = nil
    ) -> MXIssueInput {
        MXIssueInput(
            source: .staticAnalyzer,
            severity: MXIssueSeverity.parse(severityRaw) ?? .info,
            message: message,
            detail: detail,
            filePath: filePath,
            line: line,
            column: column,
            ruleID: ruleID,
            category: category,
            originName: originName,
            timestamp: timestamp
        )
    }

    /// 测试失败适配：失败恒为 error；message 缺省拼
    /// 「测试名：失败说明」，套件名进 category 供分组，
    /// 断言全文进 detail。只表示已跑出的失败结果，
    /// 不代表没跑的测试通过了。
    public static func testFailure(
        testName: String,
        suiteName: String? = nil,
        failureMessage: String? = nil,
        filePath: String? = nil,
        line: Int? = nil,
        detail: String? = nil,
        originName: String? = nil,
        timestamp: Date? = nil
    ) -> MXIssueInput {
        let name = testName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let failure = (failureMessage ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let message: String
        if name.isEmpty {
            message = failure
        } else if failure.isEmpty {
            message = name
        } else {
            message = "\(name): \(failure)"
        }
        return MXIssueInput(
            source: .testFailure,
            severity: .error,
            message: message,
            detail: detail,
            filePath: filePath,
            line: line,
            category: suiteName,
            originName: originName,
            timestamp: timestamp
        )
    }
}

// MARK: - 统一问题模型

/// 去重合并后的统一问题。occurrences 是被合并的原始条数
/// （≥1），origins 是合并进来的检查器名集合（排序去重），
/// sources 在跨来源去重时记录全部来源（默认单来源）。
public struct MXIssue: Identifiable, Codable, Equatable,
    Hashable, Sendable {
    /// 确定性指纹（FNV-1a 十六进制），同内容同 id，
    /// 跨运行稳定，可作列表 identity 与外部引用。
    public let id: String
    public let source: MXIssueSource
    public let sources: [MXIssueSource]
    public let severity: MXIssueSeverity
    public let message: String
    public let detail: String?
    public let filePath: String?
    public let line: Int?
    public let column: Int?
    public let endLine: Int?
    public let endColumn: Int?
    public let ruleID: String?
    public let category: String?
    public let origins: [String]
    public let occurrences: Int
    public let timestamp: Date?

    /// 文件名（路径最后一段）；无路径返回 nil。
    public var fileName: String? {
        guard let filePath, !filePath.isEmpty else { return nil }
        let name = (filePath as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }

    /// 是否带可跳转位置（有文件即可，行号可选）。
    public var hasLocation: Bool { filePath != nil }

    /// 位置文本：`Foo.swift:12:5` / `Foo.swift:12` /
    /// `Foo.swift`；无文件返回 nil。fullPath 用全路径。
    public func locationText(fullPath: Bool = false) -> String? {
        guard let filePath else { return nil }
        var text = fullPath ? filePath : (fileName ?? filePath)
        if let line {
            text += ":\(line)"
            if let column {
                text += ":\(column)"
            }
        }
        return text
    }

    /// 搜索用拼串（消息/文件/规则/分类/检查器/来源名），
    /// 小写化后供分词包含匹配。
    var searchHaystack: String {
        var parts = [message]
        if let detail { parts.append(detail) }
        if let filePath { parts.append(filePath) }
        if let ruleID { parts.append(ruleID) }
        if let category { parts.append(category) }
        parts.append(contentsOf: origins)
        parts.append(source.rawValue)
        return parts.joined(separator: "\n").lowercased()
    }
}

// MARK: - 规范化与指纹

public enum MXIssueNormalizer {

    /// 路径规范化：反斜杠转正斜杠、折叠重复斜杠、去掉
    /// 开头的 `./`、去首尾空白；空串变 nil。不解析 `..`、
    /// 不改大小写——文件系统大小写敏感与否未知，不臆测。
    public static func normalizePath(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var path = raw.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).replacingOccurrences(of: "\\", with: "/")
        while path.contains("//") {
            path = path.replacingOccurrences(of: "//", with: "/")
        }
        while path.hasPrefix("./") {
            path.removeFirst(2)
        }
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path.isEmpty ? nil : path
    }

    /// 消息规范化：去首尾空白、内部连续空白折叠为单个
    /// 空格（换行也折叠，详情保留原文不走这里）。
    public static func normalizeMessage(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    static func optionalText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return trimmed.isEmpty ? nil : trimmed
    }

    static func positive(_ value: Int?) -> Int? {
        guard let value, value >= 1 else { return nil }
        return value
    }

    /// FNV-1a 64 位指纹：确定性、无随机种子，
    /// 同输入跨运行同输出（不用 Hasher，它每进程随机）。
    static func fingerprint(_ parts: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let prime: UInt64 = 0x0000_0100_0000_01b3
        for byte in parts.joined(separator: "\u{1f}").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return String(format: "%016llx", hash)
    }
}

/// 去重口径。
public enum MXIssueDedupMode: String, Equatable, Sendable {
    /// 指纹含来源：同位置同消息但来源不同算两条。
    case perSource
    /// 指纹忽略来源与检查器：跨来源同义条目合并为一条，
    /// sources/origins 记录全部出处，严重度取最高。
    case crossSource
}

// MARK: - 计数与徽章

/// 一组问题的计数（徽章与汇总共用）。
public struct MXIssueCounts: Equatable, Sendable {
    public var error = 0
    public var warning = 0
    public var info = 0
    public var hint = 0

    public init() {}

    public init(issues: [MXIssue]) {
        for issue in issues {
            self[issue.severity] += 1
        }
    }

    public var total: Int { error + warning + info + hint }
    public var hasErrors: Bool { error > 0 }
    public var isEmpty: Bool { total == 0 }

    public subscript(severity: MXIssueSeverity) -> Int {
        get {
            switch severity {
            case .error: return error
            case .warning: return warning
            case .info: return info
            case .hint: return hint
            }
        }
        set {
            switch severity {
            case .error: error = newValue
            case .warning: warning = newValue
            case .info: info = newValue
            case .hint: hint = newValue
            }
        }
    }

    /// 徽章短文本：只列非零档，如 `2E 5W`；全零返回 nil
    /// （无问题不挂徽章）。includeInfoAndHint 为真时
    /// info/hint 也进徽章，默认只挂 error/warning。
    public func badgeText(
        includeInfoAndHint: Bool = false
    ) -> String? {
        var parts: [String] = []
        for severity in MXIssueSeverity.allCases {
            if !includeInfoAndHint,
               severity == .info || severity == .hint {
                continue
            }
            let count = self[severity]
            if count > 0 {
                parts.append("\(count)\(severity.badgeLetter)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// 徽章无障碍/完整文本，如「2 个错误，5 个警告」；
    /// 全零返回「无问题」类文案（调用方需注意：这只表示
    /// 已喂入数据里无问题，不表示全部来源都跑过）。
    public func summaryText(chinese: Bool) -> String {
        if isEmpty {
            return chinese ? "无问题" : "No issues"
        }
        var parts: [String] = []
        for severity in MXIssueSeverity.allCases
        where self[severity] > 0 {
            if chinese {
                parts.append(
                    "\(self[severity]) 个"
                        + severity.title(chinese: true)
                )
            } else {
                let noun = severity.title(chinese: false)
                    .lowercased()
                parts.append(
                    "\(self[severity]) \(noun)"
                        + (self[severity] == 1 ? "" : "s")
                )
            }
        }
        return parts.joined(separator: chinese ? "，" : ", ")
    }
}

// MARK: - 来源喂入记录

/// 某来源/检查器最近一次喂入记录。区分「跑过且 0 条」
/// 与「还没跑过」全靠它。
public struct MXIssueSourceRun: Equatable, Sendable {
    public let source: MXIssueSource
    public let originName: String?
    /// 本次喂入的原始条数（去重前）。
    public let fedCount: Int
    public let finishedAt: Date?

    public init(
        source: MXIssueSource,
        originName: String?,
        fedCount: Int,
        finishedAt: Date?
    ) {
        self.source = source
        self.originName = originName
        self.fedCount = fedCount
        self.finishedAt = finishedAt
    }

    var key: String {
        source.rawValue + "|" + (originName ?? "")
    }
}

// MARK: - 查询：筛选 / 搜索 / 排序 / 分组

public enum MXIssueSort: String, CaseIterable, Equatable,
    Sendable {
    /// 严重度 → 文件 → 行列 → 消息（默认，错误先看）。
    case severityFirst
    /// 文件 → 行列 → 严重度（按文件逐个修）。
    case fileFirst
    /// 来源 → 严重度 → 文件（按检查器逐个清）。
    case sourceFirst
    /// 时间新→旧（无时间的排最后），同刻按严重度。
    case newestFirst

    public func title(chinese: Bool) -> String {
        switch self {
        case .severityFirst:
            return chinese ? "按严重度" : "By Severity"
        case .fileFirst:
            return chinese ? "按文件" : "By File"
        case .sourceFirst:
            return chinese ? "按来源" : "By Source"
        case .newestFirst:
            return chinese ? "最新优先" : "Newest First"
        }
    }
}

public enum MXIssueGroupBy: String, CaseIterable, Equatable,
    Sendable {
    case none
    case severity
    case source
    case file
    case category

    public func title(chinese: Bool) -> String {
        switch self {
        case .none: return chinese ? "不分组" : "No Grouping"
        case .severity:
            return chinese ? "按严重度分组" : "Group by Severity"
        case .source:
            return chinese ? "按来源分组" : "Group by Source"
        case .file:
            return chinese ? "按文件分组" : "Group by File"
        case .category:
            return chinese ? "按分类分组" : "Group by Category"
        }
    }
}

/// 筛选条件：空集合 = 该维度不限；searchText 分词后
/// 全部词都要命中（AND），大小写不敏感。
public struct MXIssueQuery: Equatable, Sendable {
    public var searchText = ""
    public var severities: Set<MXIssueSeverity> = []
    public var sources: Set<MXIssueSource> = []
    /// 文件路径子串过滤（大小写不敏感），nil/空 = 不限。
    public var fileSubstring: String?
    /// 只看带文件位置的（可跳转的）。
    public var onlyWithLocation = false
    /// 最低严重度（含）：如 .warning 表示只看 error+warning。
    public var minimumSeverity: MXIssueSeverity?
    public var sort: MXIssueSort = .severityFirst
    public var groupBy: MXIssueGroupBy = .severity

    public init() {}

    public var isFiltering: Bool {
        !searchText.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty
            || !severities.isEmpty
            || !sources.isEmpty
            || !(fileSubstring ?? "").isEmpty
            || onlyWithLocation
            || minimumSeverity != nil
    }

    func matches(_ issue: MXIssue) -> Bool {
        if !severities.isEmpty,
           !severities.contains(issue.severity) {
            return false
        }
        if !sources.isEmpty,
           sources.isDisjoint(with: issue.sources) {
            return false
        }
        if let minimumSeverity,
           issue.severity.rank > minimumSeverity.rank {
            return false
        }
        if onlyWithLocation, !issue.hasLocation {
            return false
        }
        if let fileSubstring,
           !fileSubstring.isEmpty {
            guard let path = issue.filePath,
                  path.lowercased().contains(
                      fileSubstring.lowercased()
                  ) else {
                return false
            }
        }
        let tokens = searchText.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
        if !tokens.isEmpty {
            let haystack = issue.searchHaystack
            for token in tokens
            where !haystack.contains(token) {
                return false
            }
        }
        return true
    }
}

/// 一组问题（分组结果）：key 稳定、title 双语、counts
/// 供组头徽章。
public struct MXIssueGroup: Identifiable, Equatable, Sendable {
    public let key: String
    public let titleChinese: String
    public let titleEnglish: String
    public let issues: [MXIssue]

    public var id: String { key }
    public var counts: MXIssueCounts {
        MXIssueCounts(issues: issues)
    }

    public func title(chinese: Bool) -> String {
        chinese ? titleChinese : titleEnglish
    }
}

// MARK: - 聚合器

/// 问题聚合器（值类型）：喂入各来源结果 → 去重合并 →
/// 查询/分组/计数/导出。重跑某检查器用 replace 换掉它
/// 上次的条目，不会越积越多；add 是追加（同来源分批喂）。
public struct MXIssueAggregator: Equatable, Sendable {
    public let dedupMode: MXIssueDedupMode
    /// 去重后的全部问题（默认严重度序）。
    public private(set) var issues: [MXIssue] = []
    /// 各来源/检查器最近一次喂入记录（按 key 排序输出）。
    public private(set) var runs: [MXIssueSourceRun] = []

    /// 原始输入留存：replace/remove 后需从剩余原始条目
    /// 重新去重（跨来源合并时删一个来源不能误删整条）。
    private var rawInputs: [MXIssueInput] = []
    /// 每条原始输入的批次 key（与 runs.key 对应）。
    private var rawBatchKeys: [String] = []

    public init(dedupMode: MXIssueDedupMode = .perSource) {
        self.dedupMode = dedupMode
    }

    public init(
        inputs: [MXIssueInput],
        dedupMode: MXIssueDedupMode = .perSource,
        finishedAt: Date? = nil
    ) {
        self.dedupMode = dedupMode
        // 按来源+检查器分批喂，runs 才有意义。
        var batches: [String: [MXIssueInput]] = [:]
        var order: [String] = []
        for input in inputs {
            let key = Self.batchKey(
                source: input.source,
                originName: input.originName
            )
            if batches[key] == nil { order.append(key) }
            batches[key, default: []].append(input)
        }
        for key in order {
            let batch = batches[key] ?? []
            guard let first = batch.first else { continue }
            add(
                batch,
                source: first.source,
                originName: first.originName,
                finishedAt: finishedAt
            )
        }
    }

    static func batchKey(
        source: MXIssueSource, originName: String?
    ) -> String {
        source.rawValue + "|"
            + (MXIssueNormalizer.optionalText(originName) ?? "")
    }

    // MARK: 喂入 / 替换 / 移除

    /// 追加一批同来源结果（分批喂同一检查器时用）。
    /// inputs 里的 source/originName 以参数为准统一，
    /// 免得批次归属与条目自报不一致导致 replace 漏删。
    public mutating func add(
        _ inputs: [MXIssueInput],
        source: MXIssueSource,
        originName: String? = nil,
        finishedAt: Date? = nil
    ) {
        let key = Self.batchKey(
            source: source, originName: originName
        )
        appendRaw(inputs, source: source,
                  originName: originName, key: key)
        recordRun(
            source: source, originName: originName,
            fedCount: (runs.first { $0.key == key }?.fedCount ?? 0)
                + inputs.count,
            finishedAt: finishedAt
        )
        rebuild()
    }

    /// 用新结果替换某来源/检查器的全部旧条目（重跑后用）。
    /// 传空数组表示「跑过了、0 条」，runs 会记录，
    /// 与「没跑过」严格区分。
    public mutating func replace(
        source: MXIssueSource,
        originName: String? = nil,
        with inputs: [MXIssueInput],
        finishedAt: Date? = nil
    ) {
        let key = Self.batchKey(
            source: source, originName: originName
        )
        removeRaw(batchKey: key)
        appendRaw(inputs, source: source,
                  originName: originName, key: key)
        recordRun(
            source: source, originName: originName,
            fedCount: inputs.count,
            finishedAt: finishedAt
        )
        rebuild()
    }

    /// 移除某来源/检查器的条目与喂入记录（回到「没跑过」）。
    public mutating func remove(
        source: MXIssueSource, originName: String? = nil
    ) {
        let key = Self.batchKey(
            source: source, originName: originName
        )
        removeRaw(batchKey: key)
        runs.removeAll { $0.key == key }
        rebuild()
    }

    /// 清空全部条目与喂入记录。
    public mutating func clear() {
        rawInputs = []
        rawBatchKeys = []
        runs = []
        issues = []
    }

    private mutating func appendRaw(
        _ inputs: [MXIssueInput],
        source: MXIssueSource,
        originName: String?,
        key: String
    ) {
        for var input in inputs {
            input.source = source
            input.originName =
                MXIssueNormalizer.optionalText(originName)
                ?? MXIssueNormalizer.optionalText(input.originName)
            rawInputs.append(input)
            rawBatchKeys.append(key)
        }
    }

    private mutating func removeRaw(batchKey key: String) {
        var keptInputs: [MXIssueInput] = []
        var keptKeys: [String] = []
        for (index, batchKey) in rawBatchKeys.enumerated()
        where batchKey != key {
            keptInputs.append(rawInputs[index])
            keptKeys.append(batchKey)
        }
        rawInputs = keptInputs
        rawBatchKeys = keptKeys
    }

    private mutating func recordRun(
        source: MXIssueSource,
        originName: String?,
        fedCount: Int,
        finishedAt: Date?
    ) {
        let run = MXIssueSourceRun(
            source: source,
            originName: MXIssueNormalizer.optionalText(originName),
            fedCount: fedCount,
            finishedAt: finishedAt
        )
        runs.removeAll { $0.key == run.key }
        runs.append(run)
        runs.sort { $0.key < $1.key }
    }

    // MARK: 来源覆盖情况（诚实口径）

    /// 已喂过数据的来源集合（跑过且 0 条也算喂过）。
    public var fedSources: Set<MXIssueSource> {
        Set(runs.map(\.source))
    }

    /// 还没喂过任何数据的固定来源（other 不算待办）。
    /// 界面/导出应明说这些来源尚未运行，而不是报 0。
    public var missingSources: [MXIssueSource] {
        MXIssueSource.allCases.filter {
            $0 != .other && !fedSources.contains($0)
        }
    }

    public var hasAnyData: Bool { !runs.isEmpty }

    // MARK: 计数 / 徽章 / 排行

    public var counts: MXIssueCounts {
        MXIssueCounts(issues: issues)
    }

    public func counts(for source: MXIssueSource) -> MXIssueCounts {
        MXIssueCounts(
            issues: issues.filter { $0.sources.contains(source) }
        )
    }

    public var countsBySource: [MXIssueSource: MXIssueCounts] {
        var result: [MXIssueSource: MXIssueCounts] = [:]
        for source in MXIssueSource.allCases {
            result[source] = counts(for: source)
        }
        return result
    }

    /// 导航徽章文本（默认只挂 error/warning）。
    public func badgeText(
        includeInfoAndHint: Bool = false
    ) -> String? {
        counts.badgeText(
            includeInfoAndHint: includeInfoAndHint
        )
    }

    /// 受影响文件数（有路径的问题去重计数）。
    public var affectedFileCount: Int {
        Set(issues.compactMap(\.filePath)).count
    }

    /// 问题最多的文件（并列按路径字典序，稳定输出）。
    public func topFiles(
        limit: Int = 5
    ) -> [(path: String, counts: MXIssueCounts)] {
        var byFile: [String: [MXIssue]] = [:]
        for issue in issues {
            guard let path = issue.filePath else { continue }
            byFile[path, default: []].append(issue)
        }
        let ranked = byFile.map {
            (path: $0.key, counts: MXIssueCounts(issues: $0.value))
        }.sorted {
            if $0.counts.total != $1.counts.total {
                return $0.counts.total > $1.counts.total
            }
            if $0.counts.error != $1.counts.error {
                return $0.counts.error > $1.counts.error
            }
            return $0.path < $1.path
        }
        return Array(ranked.prefix(max(0, limit)))
    }

    /// 出现最多的规则（无规则的问题不计）。
    public func topRules(
        limit: Int = 5
    ) -> [(ruleID: String, count: Int)] {
        var byRule: [String: Int] = [:]
        for issue in issues {
            guard let rule = issue.ruleID else { continue }
            byRule[rule, default: 0] += 1
        }
        let ranked = byRule.map {
            (ruleID: $0.key, count: $0.value)
        }.sorted {
            if $0.count != $1.count {
                return $0.count > $1.count
            }
            return $0.ruleID < $1.ruleID
        }
        return Array(ranked.prefix(max(0, limit)))
    }

    // MARK: 查询 / 分组

    public func query(_ query: MXIssueQuery) -> [MXIssue] {
        Self.sorted(
            issues.filter { query.matches($0) },
            by: query.sort
        )
    }

    public func groups(_ query: MXIssueQuery) -> [MXIssueGroup] {
        let filtered = self.query(query)
        switch query.groupBy {
        case .none:
            if filtered.isEmpty { return [] }
            return [MXIssueGroup(
                key: "all",
                titleChinese: "全部问题",
                titleEnglish: "All Issues",
                issues: filtered
            )]
        case .severity:
            return MXIssueSeverity.allCases.compactMap { severity in
                let bucket = filtered.filter {
                    $0.severity == severity
                }
                guard !bucket.isEmpty else { return nil }
                return MXIssueGroup(
                    key: "severity-\(severity.rawValue)",
                    titleChinese: severity.title(chinese: true),
                    titleEnglish: severity.title(chinese: false),
                    issues: bucket
                )
            }
        case .source:
            return MXIssueSource.allCases.compactMap { source in
                let bucket = filtered.filter {
                    $0.source == source
                }
                guard !bucket.isEmpty else { return nil }
                return MXIssueGroup(
                    key: "source-\(source.rawValue)",
                    titleChinese: source.title(chinese: true),
                    titleEnglish: source.title(chinese: false),
                    issues: bucket
                )
            }
        case .file:
            return fileGroups(filtered)
        case .category:
            return categoryGroups(filtered)
        }
    }

    private func fileGroups(
        _ filtered: [MXIssue]
    ) -> [MXIssueGroup] {
        var byFile: [String: [MXIssue]] = [:]
        var noFile: [MXIssue] = []
        for issue in filtered {
            if let path = issue.filePath {
                byFile[path, default: []].append(issue)
            } else {
                noFile.append(issue)
            }
        }
        // 组序：错误多→总数多→路径字典序；无文件组殿后。
        var groups = byFile.map { path, bucket in
            MXIssueGroup(
                key: "file-\(path)",
                titleChinese: path,
                titleEnglish: path,
                issues: bucket
            )
        }.sorted {
            if $0.counts.error != $1.counts.error {
                return $0.counts.error > $1.counts.error
            }
            if $0.issues.count != $1.issues.count {
                return $0.issues.count > $1.issues.count
            }
            return $0.key < $1.key
        }
        if !noFile.isEmpty {
            groups.append(MXIssueGroup(
                key: "file-none",
                titleChinese: "（无文件）",
                titleEnglish: "(No file)",
                issues: noFile
            ))
        }
        return groups
    }

    private func categoryGroups(
        _ filtered: [MXIssue]
    ) -> [MXIssueGroup] {
        var byCategory: [String: [MXIssue]] = [:]
        var uncategorized: [MXIssue] = []
        for issue in filtered {
            if let category = issue.category {
                byCategory[category, default: []].append(issue)
            } else {
                uncategorized.append(issue)
            }
        }
        var groups = byCategory.map { category, bucket in
            MXIssueGroup(
                key: "category-\(category)",
                titleChinese: category,
                titleEnglish: category,
                issues: bucket
            )
        }.sorted {
            if $0.issues.count != $1.issues.count {
                return $0.issues.count > $1.issues.count
            }
            return $0.key < $1.key
        }
        if !uncategorized.isEmpty {
            groups.append(MXIssueGroup(
                key: "category-none",
                titleChinese: "（未分类）",
                titleEnglish: "(Uncategorized)",
                issues: uncategorized
            ))
        }
        return groups
    }

    static func sorted(
        _ issues: [MXIssue], by sort: MXIssueSort
    ) -> [MXIssue] {
        issues.sorted { lhs, rhs in
            switch sort {
            case .severityFirst:
                return severityOrder(lhs, rhs)
            case .fileFirst:
                return fileOrder(lhs, rhs)
            case .sourceFirst:
                let leftSource = MXIssueSource.allCases
                    .firstIndex(of: lhs.source) ?? 99
                let rightSource = MXIssueSource.allCases
                    .firstIndex(of: rhs.source) ?? 99
                if leftSource != rightSource {
                    return leftSource < rightSource
                }
                return severityOrder(lhs, rhs)
            case .newestFirst:
                switch (lhs.timestamp, rhs.timestamp) {
                case let (left?, right?) where left != right:
                    return left > right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return severityOrder(lhs, rhs)
                }
            }
        }
    }

    private static func severityOrder(
        _ lhs: MXIssue, _ rhs: MXIssue
    ) -> Bool {
        if lhs.severity != rhs.severity {
            return lhs.severity < rhs.severity
        }
        return fileOrder(lhs, rhs)
    }

    private static func fileOrder(
        _ lhs: MXIssue, _ rhs: MXIssue
    ) -> Bool {
        let leftPath = lhs.filePath ?? "\u{10FFFF}"
        let rightPath = rhs.filePath ?? "\u{10FFFF}"
        if leftPath != rightPath { return leftPath < rightPath }
        let leftLine = lhs.line ?? Int.max
        let rightLine = rhs.line ?? Int.max
        if leftLine != rightLine { return leftLine < rightLine }
        let leftColumn = lhs.column ?? Int.max
        let rightColumn = rhs.column ?? Int.max
        if leftColumn != rightColumn {
            return leftColumn < rightColumn
        }
        if lhs.message != rhs.message {
            return lhs.message < rhs.message
        }
        return lhs.id < rhs.id
    }

    // MARK: 去重合并（内部）

    private mutating func rebuild() {
        issues = Self.deduplicate(rawInputs, mode: dedupMode)
    }

    static func deduplicate(
        _ inputs: [MXIssueInput], mode: MXIssueDedupMode
    ) -> [MXIssue] {
        var buckets: [String: [MXIssueInput]] = [:]
        var order: [String] = []
        for input in inputs {
            // 消息为空的条目无可展示，跳过（不造占位问题）。
            let message = MXIssueNormalizer.normalizeMessage(
                input.message
            )
            guard !message.isEmpty else { continue }
            let key = dedupKey(input, message: message, mode: mode)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(input)
        }
        let merged = order.compactMap { key in
            buckets[key].map { merge($0, key: key) }
        }
        return sorted(merged, by: .severityFirst)
    }

    private static func dedupKey(
        _ input: MXIssueInput,
        message: String,
        mode: MXIssueDedupMode
    ) -> String {
        var parts: [String] = []
        if mode == .perSource {
            parts.append(input.source.rawValue)
        }
        parts.append(
            MXIssueNormalizer.normalizePath(input.filePath) ?? ""
        )
        parts.append(
            MXIssueNormalizer.positive(input.line)
                .map(String.init) ?? ""
        )
        parts.append(
            MXIssueNormalizer.positive(input.column)
                .map(String.init) ?? ""
        )
        parts.append(message)
        parts.append(
            MXIssueNormalizer.optionalText(input.ruleID) ?? ""
        )
        return MXIssueNormalizer.fingerprint(parts)
    }

    private static func merge(
        _ inputs: [MXIssueInput], key: String
    ) -> MXIssue {
        let first = inputs[0]
        let severity = inputs.map(\.severity).min()
            ?? first.severity
        // 来源按固定枚举序去重；主来源取第一条的来源。
        let sources = MXIssueSource.allCases.filter { source in
            inputs.contains { $0.source == source }
        }
        let origins = Array(Set(inputs.compactMap {
            MXIssueNormalizer.optionalText($0.originName)
        })).sorted()
        // 详情取最长的一份（信息最全），分类取第一份非空。
        let detail = inputs.compactMap {
            MXIssueNormalizer.optionalText($0.detail)
        }.max { $0.count < $1.count }
        let category = inputs.compactMap {
            MXIssueNormalizer.optionalText($0.category)
        }.first
        let timestamp = inputs.compactMap(\.timestamp).max()
        return MXIssue(
            id: key,
            source: first.source,
            sources: sources.isEmpty ? [first.source] : sources,
            severity: severity,
            message: MXIssueNormalizer.normalizeMessage(
                first.message
            ),
            detail: detail,
            filePath: MXIssueNormalizer.normalizePath(
                first.filePath
            ),
            line: MXIssueNormalizer.positive(first.line),
            column: MXIssueNormalizer.positive(first.column),
            endLine: MXIssueNormalizer.positive(first.endLine),
            endColumn: MXIssueNormalizer.positive(first.endColumn),
            ruleID: MXIssueNormalizer.optionalText(first.ruleID),
            category: category,
            origins: origins,
            occurrences: inputs.count,
            timestamp: timestamp
        )
    }
}

// MARK: - Markdown 导出

public enum MXIssueMarkdownExporter {

    /// 导出 Markdown 报告：汇总计数、来源覆盖（明说哪些
    /// 来源还没喂数据）、按当前查询分组的问题表。
    /// query 为 nil 时导出全部（严重度分组）。
    public static func export(
        aggregator: MXIssueAggregator,
        query: MXIssueQuery? = nil,
        chinese: Bool,
        generatedAt: Date? = nil
    ) -> String {
        let effectiveQuery = query ?? MXIssueQuery()
        let groups = aggregator.groups(effectiveQuery)
        let visible = groups.flatMap(\.issues)
        var lines: [String] = []

        lines.append(chinese ? "# 问题报告" : "# Issue Report")
        lines.append("")
        if let generatedAt {
            lines.append(
                (chinese ? "生成时间：" : "Generated: ")
                    + isoText(generatedAt)
            )
            lines.append("")
        }
        // 诚实口径写进报告本身，转发出去也不误导。
        lines.append(chinese
            ? "> 本报告聚合各检查器已喂入的结果，不是全量扫描；"
                + "未运行的来源不会出现问题条目，也不代表没有问题。"
            : "> This report aggregates results fed in by each "
                + "checker; it is not a full scan. Sources that "
                + "have not run contribute no entries, which does "
                + "not mean they have no issues.")
        lines.append("")

        lines.append(chinese ? "## 汇总" : "## Summary")
        lines.append("")
        lines.append(
            "- " + (chinese ? "问题总数（去重后）：" : "Total (deduplicated): ")
                + "\(aggregator.issues.count)"
        )
        if effectiveQuery.isFiltering {
            lines.append(
                "- " + (chinese ? "当前筛选显示：" : "Shown by filter: ")
                    + "\(visible.count)"
            )
        }
        lines.append(
            "- " + (chinese ? "严重度：" : "Severity: ")
                + aggregator.counts.summaryText(chinese: chinese)
        )
        lines.append(
            "- " + (chinese ? "受影响文件：" : "Affected files: ")
                + "\(aggregator.affectedFileCount)"
        )
        lines.append("")

        lines.append(chinese ? "## 来源覆盖" : "## Source Coverage")
        lines.append("")
        lines.append(chinese
            ? "| 来源 | 状态 | 喂入条数 | 问题数 |"
            : "| Source | Status | Fed | Issues |")
        lines.append("| --- | --- | ---: | ---: |")
        for source in MXIssueSource.allCases
        where source != .other || aggregator.fedSources.contains(.other) {
            let sourceRuns = aggregator.runs.filter {
                $0.source == source
            }
            let status: String
            if sourceRuns.isEmpty {
                status = chinese ? "未运行" : "Not run"
            } else {
                status = chinese ? "已喂入" : "Fed"
            }
            let fed = sourceRuns.reduce(0) { $0 + $1.fedCount }
            let count = aggregator.counts(for: source).total
            lines.append(
                "| \(escape(source.title(chinese: chinese))) "
                    + "| \(status) | \(fed) | \(count) |"
            )
        }
        lines.append("")

        if visible.isEmpty {
            lines.append(chinese ? "## 问题" : "## Issues")
            lines.append("")
            if !aggregator.hasAnyData {
                lines.append(chinese
                    ? "尚无任何来源喂入数据（各检查器尚未运行）。"
                    : "No source has fed data yet "
                        + "(checkers have not run).")
            } else if effectiveQuery.isFiltering {
                lines.append(chinese
                    ? "当前筛选下无问题。"
                    : "No issues match the current filter.")
            } else {
                lines.append(chinese
                    ? "已喂入的来源中无问题。"
                    : "No issues in the sources fed so far.")
            }
            lines.append("")
            return lines.joined(separator: "\n")
        }

        for group in groups {
            lines.append(
                "## \(escape(group.title(chinese: chinese)))"
                    + " (\(group.issues.count))"
            )
            lines.append("")
            lines.append(chinese
                ? "| 严重度 | 位置 | 来源 | 消息 | 次数 |"
                : "| Severity | Location | Source | Message | Count |")
            lines.append("| --- | --- | --- | --- | ---: |")
            for issue in group.issues {
                let location = issue.locationText(fullPath: true)
                    ?? (chinese ? "（无文件）" : "(no file)")
                let sourceText = issue.sources
                    .map { $0.title(chinese: chinese) }
                    .joined(separator: " + ")
                var message = issue.message
                if let rule = issue.ruleID {
                    message += " [\(rule)]"
                }
                lines.append(
                    "| \(issue.severity.title(chinese: chinese)) "
                        + "| \(escape(location)) "
                        + "| \(escape(sourceText)) "
                        + "| \(escape(message)) "
                        + "| \(issue.occurrences) |"
                )
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// 表格单元格转义：竖线与换行不能破坏表格结构。
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static func isoText(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

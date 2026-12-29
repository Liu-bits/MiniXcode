import Foundation

// MARK: - 代码覆盖率报告导入与查看（纯逻辑，UI 在 CoverageReportView）
//
// 诚实边界，先说清：
// - MiniXcode 在 iOS 沙盒里，读不到 Mac 上 Xcode 的 DerivedData /
//   .xcresult，也没有本地测试后端能跑测试生成覆盖率。这里只做
//   「导入别人已经导出的覆盖率 JSON → 汇总 / 排序 / 筛选 /
//   函数级明细 / 导出 Markdown·CSV」。
// - 覆盖率文件须用户在 Mac / CI 上先导出，再经「文件」App、
//   AirDrop、iCloud Drive 等导入本页：
//     xccov:  xcrun xccov view --report --json <Result>.xcresult \
//               > coverage.json
//     LLVM:   xcrun llvm-cov export \
//               -instr-profile=<Coverage>.profdata <binary> \
//               > coverage.json
// - 解析是容错的：字段缺失时用能推导的推导（covered/executable
//   与 lineCoverage 互推），推不出的保留为未知并在 warnings
//   里说明；畸形条目跳过计数，不整份报错、不静默吞掉。
// - LLVM 函数级行覆盖由 regions 的代码区域行集合推导
//   （区域跨度并集），是近似值，与 llvm-cov show 的逐行
//   标注可能差几行；文件级数字优先用 summary 原值。

/// 覆盖率报告来源格式（解析时自动识别）。
public enum MXCoverageSourceKind: String, Equatable, Sendable {
    /// `xcrun xccov view --report --json` 输出：targets/files/functions。
    case xccov
    /// `llvm-cov export` JSON：data[].files/functions/totals。
    case llvm
    /// 只有 files 数组的简化结构（部分 CI 工具的汇总 JSON）。
    case genericFiles

    public func title(chinese: Bool) -> String {
        switch self {
        case .xccov: return "xccov (Xcode)"
        case .llvm: return "LLVM (llvm-cov)"
        case .genericFiles:
            return chinese ? "通用 files JSON" : "Generic files JSON"
        }
    }

    /// 在 Mac / CI 上生成这种文件的命令（界面与导出报告共用，
    /// 让用户知道文件从哪来，而不是假装本机能生成）。
    public var exportCommand: String {
        switch self {
        case .xccov:
            return "xcrun xccov view --report --json "
                + "<Result>.xcresult > coverage.json"
        case .llvm:
            return "xcrun llvm-cov export "
                + "-instr-profile=<Coverage>.profdata <binary> "
                + "> coverage.json"
        case .genericFiles:
            return "coverage.json"
        }
    }
}

/// 覆盖率分档（界面配色与汇总分桶共用；颜色之外始终带文字，
/// 不只靠颜色传达）。
public enum MXCoverageBand: String, CaseIterable, Equatable, Sendable {
    case noExecutableLines
    case zero
    case low
    case fair
    case good
    case excellent

    public func title(chinese: Bool) -> String {
        switch self {
        case .noExecutableLines:
            return chinese ? "无可执行行" : "No executable lines"
        case .zero:
            return chinese ? "零覆盖" : "Zero coverage"
        case .low:
            return chinese ? "低（<50%）" : "Low (<50%)"
        case .fair:
            return chinese ? "中（50–80%）" : "Fair (50–80%)"
        case .good:
            return chinese ? "良（80–90%）" : "Good (80–90%)"
        case .excellent:
            return chinese ? "优（≥90%）" : "Excellent (≥90%)"
        }
    }

    public var systemImage: String {
        switch self {
        case .noExecutableLines: return "minus.circle"
        case .zero: return "xmark.circle.fill"
        case .low: return "exclamationmark.circle.fill"
        case .fair: return "circle.lefthalf.filled"
        case .good: return "checkmark.circle"
        case .excellent: return "checkmark.circle.fill"
        }
    }
}

/// 一组 count/covered/percent 汇总（LLVM summary 的
/// lines/functions/regions/branches 共用此形）。
public struct MXCoverageMetric: Equatable, Sendable {
    public var count: Int
    public var covered: Int
    /// 0...1。count 为 0 时为 1（无可覆盖项）。
    public var coverage: Double

    public init(count: Int, covered: Int, coverage: Double? = nil) {
        self.count = max(0, count)
        self.covered = min(max(0, covered), max(0, count))
        if let coverage {
            self.coverage = MXCoverageFormat.clampCoverage(coverage)
        } else if self.count > 0 {
            self.coverage = Double(self.covered) / Double(self.count)
        } else {
            self.coverage = 1
        }
    }
}

/// 百分比格式化与钳制（单一数据源，界面/导出/测试共用）。
public enum MXCoverageFormat {
    /// 把 0...1 分数或 0...100 百分数统一成 0...1 并钳制。
    /// 大于 1 且不超过 100 视为百分数（如 LLVM percent 字段）；
    /// 超过 100 钳到 1，负数钳到 0，非有限数按 0。
    public static func clampCoverage(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let fraction = value > 1 && value <= 100 ? value / 100 : value
        return min(max(fraction, 0), 1)
    }

    /// "42.9%"（一位小数，语言无关）。
    public static func percentText(_ coverage: Double) -> String {
        String(format: "%.1f%%", clampCoverage(coverage) * 100)
    }

    /// CSV 用的纯数字百分数 "42.9"（不带 % 号，便于表格再计算）。
    public static func percentNumber(_ coverage: Double) -> String {
        String(format: "%.1f", clampCoverage(coverage) * 100)
    }

    public static func band(
        coverage: Double, executableLines: Int, hasLineCounts: Bool
    ) -> MXCoverageBand {
        if hasLineCounts && executableLines == 0 {
            return .noExecutableLines
        }
        let value = clampCoverage(coverage)
        switch value {
        case 0: return .zero
        case ..<0.5: return .low
        case ..<0.8: return .fair
        case ..<0.9: return .good
        default: return .excellent
        }
    }
}

/// 函数级覆盖明细。
public struct MXCoverageFunction: Identifiable, Equatable, Sendable {
    /// 解析器分配的唯一标识（同名函数/同路径重复时不撞 id）；
    /// 手工构造时留空，id 退回内容拼接。
    public var identifier: String = ""
    public var name: String
    public var filePath: String
    public var targetName: String
    /// 起始行（xccov lineNumber / LLVM regions 最小行）；未知为 nil。
    public var lineNumber: Int?
    /// 执行次数（xccov executionCount / LLVM count）；未知为 nil。
    public var executionCount: Int?
    public var coveredLines: Int
    public var executableLines: Int
    /// 报告是否真给了行数；只有覆盖率、没有行数时为 false，
    /// 此时 covered/executable 为 0 不代表「无可执行行」。
    public var hasLineCounts: Bool
    /// 0...1。
    public var lineCoverage: Double

    public init(
        name: String, filePath: String = "", targetName: String = "",
        lineNumber: Int? = nil, executionCount: Int? = nil,
        coveredLines: Int = 0, executableLines: Int = 0,
        hasLineCounts: Bool = true, lineCoverage: Double? = nil
    ) {
        self.name = name
        self.filePath = filePath
        self.targetName = targetName
        self.lineNumber = lineNumber
        self.executionCount = executionCount
        self.executableLines = max(0, executableLines)
        self.coveredLines = min(max(0, coveredLines), self.executableLines)
        self.hasLineCounts = hasLineCounts
        if let lineCoverage {
            self.lineCoverage = MXCoverageFormat.clampCoverage(lineCoverage)
        } else if self.executableLines > 0 {
            self.lineCoverage = Double(self.coveredLines)
                / Double(self.executableLines)
        } else if let executionCount {
            self.lineCoverage = executionCount > 0 ? 1 : 0
        } else {
            self.lineCoverage = 1
        }
    }

    public var id: String {
        identifier.isEmpty
            ? "\(targetName)|\(filePath)|\(lineNumber ?? 0)|\(name)"
            : identifier
    }

    public var uncoveredLines: Int {
        max(0, executableLines - coveredLines)
    }

    public var band: MXCoverageBand {
        MXCoverageFormat.band(
            coverage: lineCoverage,
            executableLines: executableLines,
            hasLineCounts: hasLineCounts
        )
    }

    /// 从未执行：执行次数为 0，或有可执行行却一行未覆盖。
    public var isUncovered: Bool {
        if let executionCount, executionCount == 0 { return true }
        return executableLines > 0 && coveredLines == 0
    }

    public var percentText: String {
        MXCoverageFormat.percentText(lineCoverage)
    }
}

/// 文件级覆盖。
public struct MXCoverageFile: Identifiable, Equatable, Sendable {
    public var identifier: String = ""
    public var name: String
    public var path: String
    public var targetName: String
    public var coveredLines: Int
    public var executableLines: Int
    public var hasLineCounts: Bool
    /// 0...1。
    public var lineCoverage: Double
    public var functions: [MXCoverageFunction] = []
    /// LLVM summary 的 functions/regions/branches 汇总
    /// （xccov 无此字段，为 nil；不拿函数明细冒充）。
    public var functionsSummary: MXCoverageMetric?
    public var regionsSummary: MXCoverageMetric?
    public var branchesSummary: MXCoverageMetric?

    public init(
        name: String, path: String = "", targetName: String = "",
        coveredLines: Int = 0, executableLines: Int = 0,
        hasLineCounts: Bool = true, lineCoverage: Double? = nil,
        functions: [MXCoverageFunction] = []
    ) {
        self.name = name
        self.path = path.isEmpty ? name : path
        self.targetName = targetName
        self.executableLines = max(0, executableLines)
        self.coveredLines = min(max(0, coveredLines), self.executableLines)
        self.hasLineCounts = hasLineCounts
        self.functions = functions
        if let lineCoverage {
            self.lineCoverage = MXCoverageFormat.clampCoverage(lineCoverage)
        } else if self.executableLines > 0 {
            self.lineCoverage = Double(self.coveredLines)
                / Double(self.executableLines)
        } else {
            self.lineCoverage = 1
        }
    }

    public var id: String {
        identifier.isEmpty ? "\(targetName)|\(path)" : identifier
    }

    public var uncoveredLines: Int {
        max(0, executableLines - coveredLines)
    }

    public var band: MXCoverageBand {
        MXCoverageFormat.band(
            coverage: lineCoverage,
            executableLines: executableLines,
            hasLineCounts: hasLineCounts
        )
    }

    public var percentText: String {
        MXCoverageFormat.percentText(lineCoverage)
    }

    /// 函数覆盖率：优先 summary 原值；没有 summary 时由函数
    /// 明细推导（执行过或有覆盖行的算已覆盖）；两者皆无为 nil，
    /// 界面明说「报告未包含」，不显示假 0%。
    public var functionCoverage: Double? {
        if let functionsSummary { return functionsSummary.coverage }
        guard !functions.isEmpty else { return nil }
        let covered = functions.filter { !$0.isUncovered }.count
        return Double(covered) / Double(functions.count)
    }

    public var coveredFunctionCount: Int? {
        if let functionsSummary { return functionsSummary.covered }
        guard !functions.isEmpty else { return nil }
        return functions.filter { !$0.isUncovered }.count
    }

    public var totalFunctionCount: Int? {
        if let functionsSummary { return functionsSummary.count }
        return functions.isEmpty ? nil : functions.count
    }

    /// 函数明细按覆盖率升序（最差在前），同率未覆盖行多者在前。
    public var functionsByCoverageAscending: [MXCoverageFunction] {
        functions.sorted(by: MXCoverageFunction.lowCoverageFirst)
    }
}

extension MXCoverageFunction {
    /// 低覆盖优先的稳定排序（函数列表/导出共用）。
    public static func lowCoverageFirst(
        _ lhs: MXCoverageFunction, _ rhs: MXCoverageFunction
    ) -> Bool {
        if lhs.lineCoverage != rhs.lineCoverage {
            return lhs.lineCoverage < rhs.lineCoverage
        }
        if lhs.uncoveredLines != rhs.uncoveredLines {
            return lhs.uncoveredLines > rhs.uncoveredLines
        }
        if lhs.filePath != rhs.filePath {
            return lhs.filePath < rhs.filePath
        }
        if (lhs.lineNumber ?? 0) != (rhs.lineNumber ?? 0) {
            return (lhs.lineNumber ?? 0) < (rhs.lineNumber ?? 0)
        }
        return lhs.name < rhs.name
    }
}

/// target 级覆盖（LLVM 无 target 概念时，每个 data 条目合成
/// 一个 target，name 留空由界面按语言显示「全部文件」）。
public struct MXCoverageTarget: Identifiable, Equatable, Sendable {
    public var identifier: String = ""
    public var name: String
    public var coveredLines: Int
    public var executableLines: Int
    public var hasLineCounts: Bool
    /// 0...1。
    public var lineCoverage: Double
    public var files: [MXCoverageFile] = []

    public init(
        name: String, coveredLines: Int = 0, executableLines: Int = 0,
        hasLineCounts: Bool = true, lineCoverage: Double? = nil,
        files: [MXCoverageFile] = []
    ) {
        self.name = name
        self.executableLines = max(0, executableLines)
        self.coveredLines = min(max(0, coveredLines), self.executableLines)
        self.hasLineCounts = hasLineCounts
        self.files = files
        if let lineCoverage {
            self.lineCoverage = MXCoverageFormat.clampCoverage(lineCoverage)
        } else if self.executableLines > 0 {
            self.lineCoverage = Double(self.coveredLines)
                / Double(self.executableLines)
        } else {
            self.lineCoverage = 1
        }
    }

    public var id: String {
        identifier.isEmpty ? "target|\(name)" : identifier
    }

    public var uncoveredLines: Int {
        max(0, executableLines - coveredLines)
    }

    public var percentText: String {
        MXCoverageFormat.percentText(lineCoverage)
    }

    public func displayName(chinese: Bool) -> String {
        name.isEmpty
            ? (chinese ? "全部文件" : "All Files")
            : name
    }
}

/// 解析时的非致命问题（跳过/钳制/推导），界面与导出都要露出，
/// 不能让用户以为数字是原样读入的。
public enum MXCoverageWarningKind: String, Equatable, Sendable {
    case skippedMalformedEntry
    case clampedCounts
    case derivedCounts
    case duplicateFile
    case unassignedFunction
    case truncatedRegionSpan

    public func message(chinese: Bool, count: Int) -> String {
        switch self {
        case .skippedMalformedEntry:
            return chinese
                ? "跳过 \(count) 条畸形条目（缺名称/路径或类型不对）。"
                : "Skipped \(count) malformed entries "
                    + "(missing name/path or wrong type)."
        case .clampedCounts:
            return chinese
                ? "\(count) 处行数不一致已钳制"
                    + "（负数按 0、已覆盖超过可执行按可执行计）。"
                : "\(count) inconsistent line counts were clamped "
                    + "(negatives to 0, covered capped at executable)."
        case .derivedCounts:
            return chinese
                ? "\(count) 处行数由覆盖率反推，可能与原报告差一行。"
                : "\(count) line counts were derived from coverage "
                    + "and may differ from the source by a line."
        case .duplicateFile:
            return chinese
                ? "\(count) 个文件在同一 target 里重复出现，"
                    + "已全部保留（汇总可能重复计数）。"
                : "\(count) files appear more than once in one "
                    + "target; all kept (totals may double-count)."
        case .unassignedFunction:
            return chinese
                ? "\(count) 个函数对不上任何文件，单列在"
                    + "「未归属函数」里。"
                : "\(count) functions matched no file and are "
                    + "listed as unassigned."
        case .truncatedRegionSpan:
            return chinese
                ? "\(count) 个 LLVM 区域跨度异常大，"
                    + "函数行数推导已截断。"
                : "\(count) LLVM regions had implausible spans; "
                    + "function line derivation was truncated."
        }
    }
}

public struct MXCoverageWarning: Equatable, Sendable {
    public var kind: MXCoverageWarningKind
    public var count: Int

    public init(kind: MXCoverageWarningKind, count: Int) {
        self.kind = kind
        self.count = count
    }

    public func message(chinese: Bool) -> String {
        kind.message(chinese: chinese, count: count)
    }
}

/// 文件排序方式。
public enum MXCoverageFileSort: String, CaseIterable, Equatable, Sendable {
    case coverageAscending
    case coverageDescending
    case uncoveredDescending
    case executableDescending
    case nameAscending

    public func title(chinese: Bool) -> String {
        switch self {
        case .coverageAscending:
            return chinese ? "覆盖率低→高" : "Coverage ↑"
        case .coverageDescending:
            return chinese ? "覆盖率高→低" : "Coverage ↓"
        case .uncoveredDescending:
            return chinese ? "未覆盖行多→少" : "Uncovered lines ↓"
        case .executableDescending:
            return chinese ? "可执行行多→少" : "Executable lines ↓"
        case .nameAscending:
            return chinese ? "文件名 A→Z" : "Name A→Z"
        }
    }

    public var systemImage: String {
        switch self {
        case .coverageAscending: return "arrow.up.circle"
        case .coverageDescending: return "arrow.down.circle"
        case .uncoveredDescending: return "exclamationmark.circle"
        case .executableDescending: return "list.number"
        case .nameAscending: return "textformat.abc"
        }
    }
}

/// 文件筛选条件（搜索 / target / 低覆盖阈值 / 最小规模 / 排序）。
public struct MXCoverageFileQuery: Equatable, Sendable {
    public var searchText: String = ""
    /// nil 表示全部 target；空串表示无名 target（LLVM 合成）。
    public var targetName: String?
    /// 只看覆盖率严格低于此值的文件；nil 表示不限。
    public var maximumCoverage: Double?
    /// 只看可执行行不少于此数的文件（滤掉小文件噪声）。
    public var minimumExecutableLines: Int = 0
    public var sort: MXCoverageFileSort = .coverageAscending

    public init() {}
}

/// 一份解析完成的覆盖率报告。
public struct MXCoverageReport: Equatable, Sendable {
    public var sourceKind: MXCoverageSourceKind
    /// 导入时的文件名（粘贴导入时为 nil）。
    public var sourceFileName: String?
    public var targets: [MXCoverageTarget] = []
    /// 对不上任何文件的函数（LLVM filenames 与 files 对不齐时）。
    public var unassignedFunctions: [MXCoverageFunction] = []
    /// 报告头条总数：优先报告自带 total，缺失时为各 target 之和。
    public var coveredLines: Int = 0
    public var executableLines: Int = 0
    public var hasLineCounts: Bool = true
    /// 0...1。
    public var lineCoverage: Double = 1
    public var warnings: [MXCoverageWarning] = []

    public init(
        sourceKind: MXCoverageSourceKind, sourceFileName: String? = nil
    ) {
        self.sourceKind = sourceKind
        self.sourceFileName = sourceFileName
    }

    public var uncoveredLines: Int {
        max(0, executableLines - coveredLines)
    }

    public var percentText: String {
        MXCoverageFormat.percentText(lineCoverage)
    }

    public var band: MXCoverageBand {
        MXCoverageFormat.band(
            coverage: lineCoverage,
            executableLines: executableLines,
            hasLineCounts: hasLineCounts
        )
    }

    /// 全部文件（跨 target 摊平，保持报告内顺序）。
    public var allFiles: [MXCoverageFile] {
        targets.flatMap(\.files)
    }

    public var fileCount: Int { allFiles.count }

    /// 全部函数明细（含未归属）。
    public var allFunctions: [MXCoverageFunction] {
        allFiles.flatMap(\.functions) + unassignedFunctions
    }

    public var functionCount: Int { allFunctions.count }

    public var uncoveredFunctionCount: Int {
        allFunctions.filter(\.isUncovered).count
    }

    /// 文件行数之和（与头条总数对照：报告自带 total 可能含
    /// 未列出的文件，两者不一致时界面/导出会明说）。
    public var summedFileCoveredLines: Int {
        allFiles.reduce(0) { $0 + $1.coveredLines }
    }

    public var summedFileExecutableLines: Int {
        allFiles.reduce(0) { $0 + $1.executableLines }
    }

    public var totalsDifferFromFileSum: Bool {
        hasLineCounts
            && (summedFileCoveredLines != coveredLines
                || summedFileExecutableLines != executableLines)
    }

    /// 文件覆盖率的简单平均（与按行加权的头条覆盖率对照，
    /// 小文件多时两者差距能说明问题）。
    public var averageFileCoverage: Double? {
        let counted = allFiles.filter {
            $0.hasLineCounts && $0.executableLines > 0
        }
        guard !counted.isEmpty else { return nil }
        return counted.reduce(0) { $0 + $1.lineCoverage }
            / Double(counted.count)
    }

    /// 各分档文件数（无可执行行单独一档，不混进零覆盖）。
    public func fileCount(in band: MXCoverageBand) -> Int {
        allFiles.filter { $0.band == band }.count
    }

    // MARK: 筛选 / 排序

    public func files(
        matching query: MXCoverageFileQuery
    ) -> [MXCoverageFile] {
        let needle = query.searchText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let filtered = allFiles.filter { file in
            if let targetName = query.targetName,
               file.targetName != targetName {
                return false
            }
            if let maximum = query.maximumCoverage,
               !(file.lineCoverage < MXCoverageFormat.clampCoverage(maximum)
                    && file.band != .noExecutableLines) {
                return false
            }
            if file.executableLines < query.minimumExecutableLines {
                return false
            }
            guard !needle.isEmpty else { return true }
            return file.name.lowercased().contains(needle)
                || file.path.lowercased().contains(needle)
                || file.targetName.lowercased().contains(needle)
                || file.functions.contains {
                    $0.name.lowercased().contains(needle)
                }
        }
        return Self.sorted(filtered, by: query.sort)
    }

    /// 低覆盖文件（覆盖率严格低于阈值，无可执行行不算低覆盖），
    /// 最差在前。
    public func lowCoverageFiles(
        threshold: Double = 0.8
    ) -> [MXCoverageFile] {
        var query = MXCoverageFileQuery()
        query.maximumCoverage = threshold
        query.sort = .coverageAscending
        return files(matching: query)
    }

    /// 低覆盖函数（最差在前），limit 为 nil 时全给。
    public func lowCoverageFunctions(
        threshold: Double = 0.8, limit: Int? = nil
    ) -> [MXCoverageFunction] {
        let cap = MXCoverageFormat.clampCoverage(threshold)
        let sorted = allFunctions
            .filter {
                $0.lineCoverage < cap && $0.band != .noExecutableLines
            }
            .sorted(by: MXCoverageFunction.lowCoverageFirst)
        guard let limit, limit >= 0 else { return sorted }
        return Array(sorted.prefix(limit))
    }

    public static func sorted(
        _ files: [MXCoverageFile], by sort: MXCoverageFileSort
    ) -> [MXCoverageFile] {
        files.sorted { lhs, rhs in
            switch sort {
            case .coverageAscending:
                if lhs.lineCoverage != rhs.lineCoverage {
                    return lhs.lineCoverage < rhs.lineCoverage
                }
                if lhs.uncoveredLines != rhs.uncoveredLines {
                    return lhs.uncoveredLines > rhs.uncoveredLines
                }
            case .coverageDescending:
                if lhs.lineCoverage != rhs.lineCoverage {
                    return lhs.lineCoverage > rhs.lineCoverage
                }
                if lhs.executableLines != rhs.executableLines {
                    return lhs.executableLines > rhs.executableLines
                }
            case .uncoveredDescending:
                if lhs.uncoveredLines != rhs.uncoveredLines {
                    return lhs.uncoveredLines > rhs.uncoveredLines
                }
                if lhs.lineCoverage != rhs.lineCoverage {
                    return lhs.lineCoverage < rhs.lineCoverage
                }
            case .executableDescending:
                if lhs.executableLines != rhs.executableLines {
                    return lhs.executableLines > rhs.executableLines
                }
                if lhs.lineCoverage != rhs.lineCoverage {
                    return lhs.lineCoverage < rhs.lineCoverage
                }
            case .nameAscending:
                break
            }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            return lhs.targetName < rhs.targetName
        }
    }
}

// MARK: - 错误

public enum MXCoverageError: Error, Equatable, Sendable {
    case emptyData
    case fileTooLarge(bytes: Int, limit: Int)
    case invalidJSON(detail: String)
    case unrecognizedFormat
    case noCoverageData
    case unreadableFile(name: String, detail: String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .emptyData:
            return chinese
                ? "文件是空的，没有可解析的覆盖率数据。"
                : "The file is empty; there is no coverage data."
        case .fileTooLarge(let bytes, let limit):
            let size = ByteCountFormatter.string(
                fromByteCount: Int64(bytes), countStyle: .file
            )
            let cap = ByteCountFormatter.string(
                fromByteCount: Int64(limit), countStyle: .file
            )
            return chinese
                ? "文件 \(size) 超过 \(cap) 上限：请在 Mac 上用"
                    + " --summary-only 重新导出，或只导出关心的 target。"
                : "File is \(size), over the \(cap) limit: re-export "
                    + "with --summary-only or a single target."
        case .invalidJSON(let detail):
            return chinese
                ? "不是有效的 JSON：\(detail)"
                : "Not valid JSON: \(detail)"
        case .unrecognizedFormat:
            return chinese
                ? "认不出这是哪种覆盖率报告：需要 xccov 的 "
                    + "targets 结构、llvm-cov 的 data 结构，"
                    + "或带 files 数组的 JSON。"
                : "Unrecognized coverage format: expected xccov "
                    + "\"targets\", llvm-cov \"data\", or a \"files\" "
                    + "array in JSON."
        case .noCoverageData:
            return chinese
                ? "结构对了，但里面没有文件级覆盖率数据"
                    + "（targets/files 为空或全部畸形）。"
                : "The structure matched but contains no file-level "
                    + "coverage data (empty or all entries malformed)."
        case .unreadableFile(let name, let detail):
            return chinese
                ? "读不了「\(name)」：\(detail)"
                : "Cannot read \"\(name)\": \(detail)"
        }
    }
}

// MARK: - 解析器

public enum MXCoverageParser {
    /// 导入上限 64 MB：llvm-cov 全量导出（带 segments/regions）
    /// 大项目能到几十 MB，再大在手机上解析也无意义，
    /// 明说上限并给出 --summary-only 的出路。
    public static let maximumBytes = 64 * 1024 * 1024

    public static func parse(
        data: Data, sourceFileName: String? = nil
    ) throws -> MXCoverageReport {
        guard !data.isEmpty else { throw MXCoverageError.emptyData }
        guard data.count <= maximumBytes else {
            throw MXCoverageError.fileTooLarge(
                bytes: data.count, limit: maximumBytes
            )
        }
        var payload = data
        // UTF-8 BOM 会让 JSONSerialization 直接失败，先剥掉。
        if payload.starts(with: [UInt8]([0xEF, 0xBB, 0xBF])) {
            payload = payload.dropFirst(3)
        }
        let trimmed = String(decoding: payload, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MXCoverageError.emptyData }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: payload)
        } catch {
            throw MXCoverageError.invalidJSON(
                detail: String(error.localizedDescription.prefix(160))
            )
        }
        var worker = CoverageParseWorker(sourceFileName: sourceFileName)
        return try worker.parse(object)
    }

    public static func parse(
        text: String, sourceFileName: String? = nil
    ) throws -> MXCoverageReport {
        try parse(
            data: Data(text.utf8), sourceFileName: sourceFileName
        )
    }

    /// 从 fileImporter 的安全作用域 URL 导入。
    public static func parse(url: URL) throws -> MXCoverageReport {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw MXCoverageError.unreadableFile(
                name: url.lastPathComponent,
                detail: String(error.localizedDescription.prefix(160))
            )
        }
        return try parse(data: data, sourceFileName: url.lastPathComponent)
    }
}

// MARK: 解析内部

private struct CoverageParseWorker {
    var sourceFileName: String?
    var warningCounts: [MXCoverageWarningKind: Int] = [:]
    var identifierCounter = 0

    mutating func warn(_ kind: MXCoverageWarningKind, _ count: Int = 1) {
        warningCounts[kind, default: 0] += count
    }

    mutating func nextIdentifier(_ prefix: String) -> String {
        identifierCounter += 1
        return "\(prefix)#\(identifierCounter)"
    }

    var warnings: [MXCoverageWarning] {
        MXCoverageWarningKind.allCasesForWarnings.compactMap { kind in
            guard let count = warningCounts[kind], count > 0 else {
                return nil
            }
            return MXCoverageWarning(kind: kind, count: count)
        }
    }

    mutating func parse(_ object: Any) throws -> MXCoverageReport {
        if let dict = object as? [String: Any] {
            if let targets = dict["targets"] as? [Any] {
                return try parseXccov(dict, targetEntries: targets)
            }
            if let data = dict["data"] as? [Any] {
                return try parseLLVM(dataEntries: data)
            }
            if let files = dict["files"] as? [Any] {
                return try parseGenericFiles(
                    fileEntries: files,
                    totals: dict["totals"] as? [String: Any]
                        ?? dict["summary"] as? [String: Any]
                )
            }
            throw MXCoverageError.unrecognizedFormat
        }
        if let array = object as? [Any], !array.isEmpty {
            // 裸数组：元素带 files 的按 target 列表，
            // 否则按文件列表。
            let looksLikeTargets = array.contains {
                ($0 as? [String: Any])?["files"] is [Any]
            }
            if looksLikeTargets {
                return try parseXccov([:], targetEntries: array)
            }
            return try parseGenericFiles(
                fileEntries: array, totals: nil
            )
        }
        throw MXCoverageError.unrecognizedFormat
    }

    // MARK: xccov

    mutating func parseXccov(
        _ root: [String: Any], targetEntries: [Any]
    ) throws -> MXCoverageReport {
        var report = MXCoverageReport(
            sourceKind: .xccov, sourceFileName: sourceFileName
        )
        for entry in targetEntries {
            guard let dict = entry as? [String: Any] else {
                warn(.skippedMalformedEntry)
                continue
            }
            let name = stringValue(dict["name"]) ?? ""
            var files: [MXCoverageFile] = []
            var seenPaths: Set<String> = []
            for fileEntry in dict["files"] as? [Any] ?? [] {
                guard let file = parseXccovFile(
                    fileEntry, targetName: name
                ) else { continue }
                if !seenPaths.insert(file.path).inserted {
                    warn(.duplicateFile)
                }
                files.append(file)
            }
            let counts = resolveCounts(
                covered: intValue(dict["coveredLines"]),
                executable: intValue(dict["executableLines"]),
                coverage: doubleValue(dict["lineCoverage"])
                    ?? doubleValue(dict["coverage"]),
                fallbackCovered: files.reduce(0) { $0 + $1.coveredLines },
                fallbackExecutable: files.reduce(0) {
                    $0 + $1.executableLines
                }
            )
            var target = MXCoverageTarget(
                name: name, coveredLines: counts.covered,
                executableLines: counts.executable,
                hasLineCounts: counts.hasLineCounts,
                lineCoverage: counts.coverage, files: files
            )
            target.identifier = nextIdentifier("target")
            report.targets.append(target)
        }
        try finish(&report, rootCounts: root)
        return report
    }

    mutating func parseXccovFile(
        _ entry: Any, targetName: String
    ) -> MXCoverageFile? {
        guard let dict = entry as? [String: Any] else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let path = stringValue(dict["path"])
            ?? stringValue(dict["filename"])
            ?? stringValue(dict["name"])
        guard let path, !path.isEmpty else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let name = stringValue(dict["name"])
            ?? (path as NSString).lastPathComponent
        var functions: [MXCoverageFunction] = []
        for functionEntry in dict["functions"] as? [Any] ?? [] {
            if let function = parseXccovFunction(
                functionEntry, filePath: path, targetName: targetName
            ) {
                functions.append(function)
            }
        }
        let counts = resolveCounts(
            covered: intValue(dict["coveredLines"]),
            executable: intValue(dict["executableLines"]),
            coverage: doubleValue(dict["lineCoverage"])
                ?? doubleValue(dict["coverage"]),
            fallbackCovered: nil, fallbackExecutable: nil
        )
        var file = MXCoverageFile(
            name: name, path: path, targetName: targetName,
            coveredLines: counts.covered,
            executableLines: counts.executable,
            hasLineCounts: counts.hasLineCounts,
            lineCoverage: counts.coverage, functions: functions
        )
        file.identifier = nextIdentifier("file")
        return file
    }

    mutating func parseXccovFunction(
        _ entry: Any, filePath: String, targetName: String
    ) -> MXCoverageFunction? {
        guard let dict = entry as? [String: Any],
              let name = stringValue(dict["name"]), !name.isEmpty
        else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let counts = resolveCounts(
            covered: intValue(dict["coveredLines"]),
            executable: intValue(dict["executableLines"]),
            coverage: doubleValue(dict["lineCoverage"])
                ?? doubleValue(dict["coverage"]),
            fallbackCovered: nil, fallbackExecutable: nil
        )
        var function = MXCoverageFunction(
            name: name, filePath: filePath, targetName: targetName,
            lineNumber: intValue(dict["lineNumber"]),
            executionCount: intValue(dict["executionCount"]),
            coveredLines: counts.covered,
            executableLines: counts.executable,
            hasLineCounts: counts.hasLineCounts,
            lineCoverage: counts.coverage
        )
        function.identifier = nextIdentifier("function")
        return function
    }

    // MARK: LLVM

    mutating func parseLLVM(
        dataEntries: [Any]
    ) throws -> MXCoverageReport {
        var report = MXCoverageReport(
            sourceKind: .llvm, sourceFileName: sourceFileName
        )
        for entry in dataEntries {
            guard let dict = entry as? [String: Any] else {
                warn(.skippedMalformedEntry)
                continue
            }
            var files: [MXCoverageFile] = []
            var indexByPath: [String: Int] = [:]
            var seenPaths: Set<String> = []
            for fileEntry in dict["files"] as? [Any] ?? [] {
                guard let file = parseLLVMFile(fileEntry) else {
                    continue
                }
                if !seenPaths.insert(file.path).inserted {
                    warn(.duplicateFile)
                } else {
                    indexByPath[file.path] = files.count
                }
                files.append(file)
            }
            // 函数按 filenames[0] 归属文件；对不上单列，不丢。
            for functionEntry in dict["functions"] as? [Any] ?? [] {
                guard let function = parseLLVMFunction(functionEntry)
                else { continue }
                if let index = indexByPath[function.filePath] {
                    files[index].functions.append(function)
                } else {
                    warn(.unassignedFunction)
                    report.unassignedFunctions.append(function)
                }
            }
            let totals = (dict["totals"] as? [String: Any])
                .flatMap { $0["lines"] as? [String: Any] }
            let counts = resolveCounts(
                covered: totals.flatMap { intValue($0["covered"]) },
                executable: totals.flatMap { intValue($0["count"]) },
                coverage: totals.flatMap { doubleValue($0["percent"]) },
                fallbackCovered: files.reduce(0) { $0 + $1.coveredLines },
                fallbackExecutable: files.reduce(0) {
                    $0 + $1.executableLines
                }
            )
            var target = MXCoverageTarget(
                name: "", coveredLines: counts.covered,
                executableLines: counts.executable,
                hasLineCounts: counts.hasLineCounts,
                lineCoverage: counts.coverage, files: files
            )
            target.identifier = nextIdentifier("target")
            report.targets.append(target)
        }
        try finish(&report, rootCounts: [:])
        return report
    }

    mutating func parseLLVMFile(_ entry: Any) -> MXCoverageFile? {
        guard let dict = entry as? [String: Any] else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let path = stringValue(dict["filename"])
            ?? stringValue(dict["path"])
            ?? stringValue(dict["name"])
        guard let path, !path.isEmpty else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let summary = dict["summary"] as? [String: Any]
        let lines = summary?["lines"] as? [String: Any]
        var covered = lines.flatMap { intValue($0["covered"]) }
            ?? intValue(dict["coveredLines"])
        var executable = lines.flatMap { intValue($0["count"]) }
            ?? intValue(dict["executableLines"])
        var coverage = lines.flatMap { doubleValue($0["percent"]) }
            ?? doubleValue(dict["lineCoverage"])
        if covered == nil || executable == nil {
            // summary-only 之外，全量导出带 segments：
            // [line, col, count, hasCount, ...] 推导行覆盖。
            if let derived = deriveFromSegments(dict["segments"]) {
                covered = covered ?? derived.covered
                executable = executable ?? derived.executable
                if coverage == nil, derived.executable > 0 {
                    coverage = Double(derived.covered)
                        / Double(derived.executable)
                }
            }
        }
        let counts = resolveCounts(
            covered: covered, executable: executable,
            coverage: coverage,
            fallbackCovered: nil, fallbackExecutable: nil
        )
        var file = MXCoverageFile(
            name: (path as NSString).lastPathComponent,
            path: path, targetName: "",
            coveredLines: counts.covered,
            executableLines: counts.executable,
            hasLineCounts: counts.hasLineCounts,
            lineCoverage: counts.coverage
        )
        file.functionsSummary = metric(summary?["functions"])
        file.regionsSummary = metric(summary?["regions"])
        file.branchesSummary = metric(summary?["branches"])
        // 通用 files 结构可能把函数明细嵌在文件里
        // （LLVM 全量导出的函数在 data 层，不走这里）。
        for functionEntry in dict["functions"] as? [Any] ?? [] {
            if let function = parseXccovFunction(
                functionEntry, filePath: path, targetName: ""
            ) {
                file.functions.append(function)
            }
        }
        file.identifier = nextIdentifier("file")
        return file
    }

    mutating func parseLLVMFunction(
        _ entry: Any
    ) -> MXCoverageFunction? {
        guard let dict = entry as? [String: Any] else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let name = stringValue(dict["demangledName"])
            ?? stringValue(dict["name"])
        guard let name, !name.isEmpty else {
            warn(.skippedMalformedEntry)
            return nil
        }
        let filenames = (dict["filenames"] as? [Any] ?? [])
            .compactMap { stringValue($0) }
        let executionCount = intValue(dict["count"])
        let derived = deriveFromRegions(dict["regions"])
        var function = MXCoverageFunction(
            name: name, filePath: filenames.first ?? "",
            targetName: "",
            lineNumber: derived?.firstLine,
            executionCount: executionCount,
            coveredLines: derived?.covered ?? 0,
            executableLines: derived?.executable ?? 0,
            hasLineCounts: derived != nil,
            lineCoverage: derived.map {
                $0.executable > 0
                    ? Double($0.covered) / Double($0.executable)
                    : 1
            } ?? (executionCount.map { $0 > 0 ? 1.0 : 0.0 })
        )
        function.identifier = nextIdentifier("function")
        return function
    }

    /// segments 推导：hasCount 的行算可执行，
    /// 任一 segment count>0 的行算已覆盖。
    func deriveFromSegments(
        _ value: Any?
    ) -> (covered: Int, executable: Int)? {
        guard let segments = value as? [Any], !segments.isEmpty else {
            return nil
        }
        var executableLines: Set<Int> = []
        var coveredLines: Set<Int> = []
        for segment in segments {
            guard let fields = segment as? [Any], fields.count >= 4,
                  let line = intValue(fields[0]), line > 0
            else { continue }
            let count = intValue(fields[2]) ?? 0
            let hasCount = boolValue(fields[3]) ?? false
            guard hasCount else { continue }
            executableLines.insert(line)
            if count > 0 { coveredLines.insert(line) }
        }
        guard !executableLines.isEmpty else { return nil }
        return (coveredLines.count, executableLines.count)
    }

    /// regions 推导函数行覆盖：只看代码区域（kind 0 或缺失），
    /// 可执行行 = 区域行跨度并集，已覆盖 = count>0 区域并集。
    /// 跨度异常（>100000 行）截断并记 warning，防畸形 JSON
    /// 把内存撑爆。
    mutating func deriveFromRegions(
        _ value: Any?
    ) -> (covered: Int, executable: Int, firstLine: Int?)? {
        guard let regions = value as? [Any], !regions.isEmpty else {
            return nil
        }
        var executableLines: Set<Int> = []
        var coveredLines: Set<Int> = []
        var firstLine: Int?
        for region in regions {
            guard let fields = region as? [Any], fields.count >= 5,
                  let lineStart = intValue(fields[0]),
                  let lineEnd = intValue(fields[2]),
                  lineStart > 0, lineEnd >= lineStart
            else { continue }
            if fields.count >= 8, let kind = intValue(fields[7]),
               kind != 0 {
                continue
            }
            var end = lineEnd
            if end - lineStart > 100_000 {
                end = lineStart + 100_000
                warn(.truncatedRegionSpan)
            }
            firstLine = min(firstLine ?? lineStart, lineStart)
            let count = intValue(fields[4]) ?? 0
            for line in lineStart...end {
                executableLines.insert(line)
                if count > 0 { coveredLines.insert(line) }
            }
        }
        guard !executableLines.isEmpty else { return nil }
        return (coveredLines.count, executableLines.count, firstLine)
    }

    // MARK: 通用 files

    mutating func parseGenericFiles(
        fileEntries: [Any], totals: [String: Any]?
    ) throws -> MXCoverageReport {
        var report = MXCoverageReport(
            sourceKind: .genericFiles, sourceFileName: sourceFileName
        )
        var files: [MXCoverageFile] = []
        var seenPaths: Set<String> = []
        for entry in fileEntries {
            // 通用结构与 LLVM 文件形接近，复用同一解析
            // （summary / coveredLines / segments 都认）。
            guard let file = parseLLVMFile(entry) else { continue }
            if !seenPaths.insert(file.path).inserted {
                warn(.duplicateFile)
            }
            files.append(file)
        }
        let totalLines = (totals?["lines"] as? [String: Any]) ?? totals
        let counts = resolveCounts(
            covered: totalLines.flatMap {
                intValue($0["covered"]) ?? intValue($0["coveredLines"])
            },
            executable: totalLines.flatMap {
                intValue($0["count"]) ?? intValue($0["executableLines"])
            },
            coverage: totalLines.flatMap {
                doubleValue($0["percent"])
                    ?? doubleValue($0["lineCoverage"])
            },
            fallbackCovered: files.reduce(0) { $0 + $1.coveredLines },
            fallbackExecutable: files.reduce(0) {
                $0 + $1.executableLines
            }
        )
        var target = MXCoverageTarget(
            name: "", coveredLines: counts.covered,
            executableLines: counts.executable,
            hasLineCounts: counts.hasLineCounts,
            lineCoverage: counts.coverage, files: files
        )
        target.identifier = nextIdentifier("target")
        report.targets = [target]
        try finish(&report, rootCounts: [:])
        return report
    }

    // MARK: 收尾 / 计数推导

    /// 头条总数：根级自带优先，其次各 target 之和；
    /// 没有任何文件数据则报错（结构对但空）。
    mutating func finish(
        _ report: inout MXCoverageReport, rootCounts: [String: Any]
    ) throws {
        guard report.fileCount > 0 else {
            throw MXCoverageError.noCoverageData
        }
        let counts = resolveCounts(
            covered: intValue(rootCounts["coveredLines"]),
            executable: intValue(rootCounts["executableLines"]),
            coverage: doubleValue(rootCounts["lineCoverage"]),
            fallbackCovered: report.targets.reduce(0) {
                $0 + $1.coveredLines
            },
            fallbackExecutable: report.targets.reduce(0) {
                $0 + $1.executableLines
            }
        )
        report.coveredLines = counts.covered
        report.executableLines = counts.executable
        report.hasLineCounts = counts.hasLineCounts
        report.lineCoverage = counts.coverage
        report.warnings = warnings
    }

    /// covered/executable/coverage 三者互推：
    /// - 行数齐全：覆盖率按行数算（与自带 percent 不一致时
    ///   以行数为准，保证汇总自洽）；负数/covered>executable 钳制。
    /// - 缺一侧行数但有覆盖率：反推缺侧，记 derivedCounts。
    /// - 只有覆盖率：hasLineCounts=false，行数留 0 不冒充。
    /// - 都没有：用 fallback（子项之和）；fallback 也没有时
    ///   覆盖率按 1（无可执行行），hasLineCounts=true。
    mutating func resolveCounts(
        covered: Int?, executable: Int?, coverage: Double?,
        fallbackCovered: Int?, fallbackExecutable: Int?
    ) -> (covered: Int, executable: Int, hasLineCounts: Bool,
          coverage: Double) {
        var coveredValue = covered
        var executableValue = executable
        if let value = coveredValue, value < 0 {
            coveredValue = 0
            warn(.clampedCounts)
        }
        if let value = executableValue, value < 0 {
            executableValue = 0
            warn(.clampedCounts)
        }
        let fraction = coverage.map(MXCoverageFormat.clampCoverage)
        if coveredValue == nil, let executableValue,
           let fraction, executableValue > 0 {
            coveredValue = Int(
                (fraction * Double(executableValue)).rounded()
            )
            warn(.derivedCounts)
        }
        if executableValue == nil, let coveredValue,
           let fraction, fraction > 0, coveredValue > 0 {
            executableValue = Int(
                (Double(coveredValue) / fraction).rounded()
            )
            warn(.derivedCounts)
        }
        if coveredValue == nil, executableValue == nil,
           fallbackCovered == nil, fallbackExecutable == nil,
           let fraction {
            return (0, 0, false, fraction)
        }
        let resolvedExecutable = executableValue
            ?? fallbackExecutable ?? 0
        var resolvedCovered = coveredValue ?? fallbackCovered ?? 0
        if resolvedCovered > resolvedExecutable {
            resolvedCovered = resolvedExecutable
            warn(.clampedCounts)
        }
        let resolvedCoverage: Double
        if resolvedExecutable > 0 {
            resolvedCoverage = Double(resolvedCovered)
                / Double(resolvedExecutable)
        } else if coveredValue == nil, executableValue == nil,
                  let fraction {
            resolvedCoverage = fraction
        } else {
            // 行数明确为 0/0：无可执行行，覆盖率按 100% 展示
            // 并由 band 标「无可执行行」，不混进低覆盖。
            resolvedCoverage = 1
        }
        return (
            resolvedCovered, resolvedExecutable, true, resolvedCoverage
        )
    }

    func metric(_ value: Any?) -> MXCoverageMetric? {
        guard let dict = value as? [String: Any],
              let count = intValue(dict["count"]),
              let covered = intValue(dict["covered"])
        else { return nil }
        return MXCoverageMetric(
            count: count, covered: covered,
            coverage: doubleValue(dict["percent"])
        )
    }
}

extension MXCoverageWarningKind {
    /// warnings 输出顺序（稳定，不随字典序漂移）。
    static var allCasesForWarnings: [MXCoverageWarningKind] {
        [
            .skippedMalformedEntry, .clampedCounts, .derivedCounts,
            .duplicateFile, .unassignedFunction, .truncatedRegionSpan,
        ]
    }
}

// MARK: JSON 值提取（容错：数字可能是 Int/Double/字符串）

private func isBooleanValue(_ value: Any) -> Bool {
    // JSONSerialization 的布尔是 __NSCFBoolean，与 NSNumber(0/1)
    // 用 `is Bool` 分不开，必须比 CF 类型。
    CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
}

private func stringValue(_ value: Any?) -> String? {
    guard let value else { return nil }
    if let string = value as? String {
        let trimmed = string.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return trimmed.isEmpty ? nil : string
    }
    return nil
}

private func doubleValue(_ value: Any?) -> Double? {
    guard let value, !isBooleanValue(value) else { return nil }
    if let number = value as? NSNumber {
        return number.doubleValue
    }
    if let string = value as? String {
        return Double(
            string.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "%", with: "")
        )
    }
    return nil
}

private func intValue(_ value: Any?) -> Int? {
    guard let double = doubleValue(value), double.isFinite else {
        // 布尔单独认：true→1 / false→0（segments hasCount 等）。
        if let value, isBooleanValue(value),
           let bool = value as? Bool {
            return bool ? 1 : 0
        }
        return nil
    }
    // 防畸形大数溢出 Int。
    let clamped = min(max(double, -9.0e15), 9.0e15)
    return Int(clamped.rounded())
}

private func boolValue(_ value: Any?) -> Bool? {
    guard let value else { return nil }
    if isBooleanValue(value), let bool = value as? Bool {
        return bool
    }
    if let number = value as? NSNumber {
        return number.doubleValue != 0
    }
    return nil
}

// MARK: - 导出（Markdown / CSV / 纯文本）

extension MXCoverageReport {

    /// 可复制的纯文本摘要（与界面同一份数据）。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode 代码覆盖率报告（导入文件解析，非本机生成）"
            : "MiniXcode Code Coverage Report "
                + "(parsed from an imported file, not generated here)")
        lines.append(
            (chinese ? "来源：" : "Source: ")
                + sourceKind.title(chinese: chinese)
                + (sourceFileName.map { " · \($0)" } ?? "")
        )
        lines.append(chinese
            ? "行覆盖 \(percentText)（\(coveredLines)/"
                + "\(executableLines)，未覆盖 \(uncoveredLines)）· "
                + "\(targets.count) 个 target · \(fileCount) 个文件 · "
                + "\(functionCount) 个函数"
                + "（未执行 \(uncoveredFunctionCount)）"
            : "Line coverage \(percentText) (\(coveredLines)/"
                + "\(executableLines), \(uncoveredLines) uncovered) · "
                + "\(targets.count) targets · \(fileCount) files · "
                + "\(functionCount) functions "
                + "(\(uncoveredFunctionCount) never executed)")
        if totalsDifferFromFileSum {
            lines.append(chinese
                ? "注意：报告头条总数与文件行数之和不一致"
                    + "（文件合计 \(summedFileCoveredLines)/"
                    + "\(summedFileExecutableLines)），"
                    + "头条可能含未列出的文件。"
                : "Note: headline totals differ from the file sum "
                    + "(\(summedFileCoveredLines)/"
                    + "\(summedFileExecutableLines)); the headline "
                    + "may include unlisted files.")
        }
        for warning in warnings {
            lines.append(
                (chinese ? "解析提示：" : "Parse note: ")
                    + warning.message(chinese: chinese)
            )
        }
        lines.append("")
        lines.append(chinese ? "低覆盖文件（<80%）"
                              : "Low-coverage files (<80%)")
        let low = lowCoverageFiles()
        if low.isEmpty {
            lines.append(chinese
                ? "无（所有有可执行行的文件都不低于 80%）。"
                : "None (every file with executable lines is ≥80%).")
        }
        for file in low {
            lines.append(
                "- \(file.percentText) \(file.path)"
                    + "（\(file.coveredLines)/\(file.executableLines)）"
            )
        }
        return lines.joined(separator: "\n")
    }

    /// Markdown 报告：汇总、target、低覆盖文件、全部文件、
    /// 低覆盖函数。函数表最多 50 行并明说截断，不静默丢。
    public func markdownReport(
        chinese: Bool, lowThreshold: Double = 0.8
    ) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "# 代码覆盖率报告" : "# Code Coverage Report")
        lines.append("")
        lines.append(
            "- " + (chinese ? "来源" : "Source") + "："
                + sourceKind.title(chinese: chinese)
                + (sourceFileName.map { " · `\($0)`" } ?? "")
        )
        lines.append(chinese
            ? "- 说明：由 MiniXcode 解析导入的覆盖率 JSON；"
                + "iOS 沙盒读不到 Xcode DerivedData，"
                + "本机也不能生成覆盖率，文件须在 Mac/CI 导出后导入。"
            : "- Note: parsed by MiniXcode from imported coverage "
                + "JSON. The iOS sandbox cannot read Xcode "
                + "DerivedData and cannot generate coverage; "
                + "export on a Mac/CI first, then import.")
        lines.append(
            "- " + (chinese ? "行覆盖" : "Line coverage")
                + "：**\(percentText)**"
                + "（\(coveredLines)/\(executableLines)，"
                + (chinese ? "未覆盖" : "uncovered")
                + " \(uncoveredLines)）"
        )
        if let average = averageFileCoverage {
            lines.append(
                "- " + (chinese ? "文件平均覆盖率" : "Mean file coverage")
                    + "：" + MXCoverageFormat.percentText(average)
            )
        }
        lines.append(
            "- " + (chinese ? "规模" : "Scope")
                + "：\(targets.count) "
                + (chinese ? "个 target" : "targets")
                + " · \(fileCount) "
                + (chinese ? "个文件" : "files")
                + " · \(functionCount) "
                + (chinese ? "个函数" : "functions")
                + "（" + (chinese ? "未执行" : "never executed")
                + " \(uncoveredFunctionCount)）"
        )
        if totalsDifferFromFileSum {
            lines.append(chinese
                ? "- 注意：头条总数与文件行数之和不一致"
                    + "（文件合计 \(summedFileCoveredLines)/"
                    + "\(summedFileExecutableLines)）。"
                : "- Note: headline totals differ from the file sum "
                    + "(\(summedFileCoveredLines)/"
                    + "\(summedFileExecutableLines)).")
        }
        for warning in warnings {
            lines.append(
                "- " + (chinese ? "解析提示" : "Parse note")
                    + "：" + warning.message(chinese: chinese)
            )
        }

        lines.append("")
        lines.append(chinese ? "## Target" : "## Targets")
        lines.append("")
        lines.append(chinese
            ? "| Target | 覆盖率 | 已覆盖 | 可执行 | 未覆盖 | 文件 |"
            : "| Target | Coverage | Covered | Executable | "
                + "Uncovered | Files |")
        lines.append("| --- | ---: | ---: | ---: | ---: | ---: |")
        for target in targets {
            lines.append(
                "| \(markdownEscaped(target.displayName(chinese: chinese)))"
                    + " | \(target.percentText)"
                    + " | \(target.coveredLines)"
                    + " | \(target.executableLines)"
                    + " | \(target.uncoveredLines)"
                    + " | \(target.files.count) |"
            )
        }

        let thresholdText = MXCoverageFormat.percentText(lowThreshold)
        lines.append("")
        lines.append(chinese
            ? "## 低覆盖文件（<\(thresholdText)）"
            : "## Low-coverage files (<\(thresholdText))")
        lines.append("")
        let low = lowCoverageFiles(threshold: lowThreshold)
        if low.isEmpty {
            lines.append(chinese
                ? "无。" : "None.")
        } else {
            lines.append(contentsOf: fileTableLines(
                low, chinese: chinese
            ))
        }

        lines.append("")
        lines.append(chinese ? "## 全部文件" : "## All files")
        lines.append("")
        var query = MXCoverageFileQuery()
        query.sort = .coverageAscending
        lines.append(contentsOf: fileTableLines(
            files(matching: query), chinese: chinese
        ))

        lines.append("")
        lines.append(chinese
            ? "## 低覆盖函数（<\(thresholdText)）"
            : "## Low-coverage functions (<\(thresholdText))")
        lines.append("")
        let lowFunctions = lowCoverageFunctions(threshold: lowThreshold)
        if lowFunctions.isEmpty {
            lines.append(functionCount == 0
                ? (chinese
                    ? "报告未包含函数级明细。"
                    : "The report contains no function-level detail.")
                : (chinese ? "无。" : "None."))
        } else {
            lines.append(chinese
                ? "| 函数 | 文件 | 行 | 执行次数 | 覆盖率 |"
                    + " 已覆盖 | 可执行 |"
                : "| Function | File | Line | Executions | "
                    + "Coverage | Covered | Executable |")
            lines.append(
                "| --- | --- | ---: | ---: | ---: | ---: | ---: |"
            )
            for function in lowFunctions.prefix(50) {
                lines.append(
                    "| \(markdownEscaped(function.name))"
                        + " | \(markdownEscaped((function.filePath as NSString).lastPathComponent))"
                        + " | \(function.lineNumber.map(String.init) ?? "—")"
                        + " | \(function.executionCount.map(String.init) ?? "—")"
                        + " | \(function.percentText)"
                        + " | \(function.coveredLines)"
                        + " | \(function.executableLines) |"
                )
            }
            if lowFunctions.count > 50 {
                lines.append("")
                lines.append(chinese
                    ? "（仅列最差 50 个，共 \(lowFunctions.count) 个；"
                        + "完整明细见函数 CSV 导出。）"
                    : "(Worst 50 of \(lowFunctions.count); "
                        + "see the function CSV export for all.)")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private func fileTableLines(
        _ files: [MXCoverageFile], chinese: Bool
    ) -> [String] {
        var lines: [String] = []
        lines.append(chinese
            ? "| 文件 | Target | 覆盖率 | 已覆盖 | 可执行 |"
                + " 未覆盖 | 函数覆盖 |"
            : "| File | Target | Coverage | Covered | Executable | "
                + "Uncovered | Function coverage |")
        lines.append(
            "| --- | --- | ---: | ---: | ---: | ---: | ---: |"
        )
        for file in files {
            let functionText = file.functionCoverage.map {
                MXCoverageFormat.percentText($0)
            } ?? "—"
            lines.append(
                "| \(markdownEscaped(file.path))"
                    + " | \(markdownEscaped(file.targetName.isEmpty ? (chinese ? "全部文件" : "All Files") : file.targetName))"
                    + " | \(file.percentText)"
                    + " | \(file.coveredLines)"
                    + " | \(file.executableLines)"
                    + " | \(file.uncoveredLines)"
                    + " | \(functionText) |"
            )
        }
        return lines
    }

    /// 文件级 CSV（覆盖率升序；百分数为纯数字便于再计算）。
    public func csvReport(chinese: Bool) -> String {
        var lines: [String] = []
        let header: [String] = [
            chinese ? "target" : "target",
            chinese ? "文件" : "file",
            chinese ? "路径" : "path",
            chinese ? "已覆盖行" : "covered_lines",
            chinese ? "可执行行" : "executable_lines",
            chinese ? "未覆盖行" : "uncovered_lines",
            chinese ? "行覆盖率%" : "line_coverage_percent",
            chinese ? "函数数" : "functions",
            chinese ? "已覆盖函数" : "covered_functions",
            chinese ? "函数覆盖率%" : "function_coverage_percent",
        ]
        lines.append(header.map(csvEscaped).joined(separator: ","))
        var query = MXCoverageFileQuery()
        query.sort = .coverageAscending
        for file in files(matching: query) {
            let row: [String] = [
                file.targetName,
                file.name,
                file.path,
                String(file.coveredLines),
                String(file.executableLines),
                String(file.uncoveredLines),
                MXCoverageFormat.percentNumber(file.lineCoverage),
                file.totalFunctionCount.map(String.init) ?? "",
                file.coveredFunctionCount.map(String.init) ?? "",
                file.functionCoverage.map {
                    MXCoverageFormat.percentNumber($0)
                } ?? "",
            ]
            lines.append(row.map(csvEscaped).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 函数级 CSV（低覆盖优先，全部函数不截断）。
    public func functionCSVReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append([
            "target",
            chinese ? "文件路径" : "file_path",
            chinese ? "函数" : "function",
            chinese ? "起始行" : "line",
            chinese ? "执行次数" : "executions",
            chinese ? "已覆盖行" : "covered_lines",
            chinese ? "可执行行" : "executable_lines",
            chinese ? "行覆盖率%" : "line_coverage_percent",
        ].map(csvEscaped).joined(separator: ","))
        let sorted = allFunctions.sorted(
            by: MXCoverageFunction.lowCoverageFirst
        )
        for function in sorted {
            lines.append([
                function.targetName,
                function.filePath,
                function.name,
                function.lineNumber.map(String.init) ?? "",
                function.executionCount.map(String.init) ?? "",
                String(function.coveredLines),
                String(function.executableLines),
                MXCoverageFormat.percentNumber(function.lineCoverage),
            ].map(csvEscaped).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Markdown 表格转义：竖线与换行不能把表格撑破。
private func markdownEscaped(_ text: String) -> String {
    text.replacingOccurrences(of: "|", with: "\\|")
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
}

/// CSV 转义（RFC 4180）：含逗号/引号/换行的字段加引号，
/// 内部引号双写。
private func csvEscaped(_ text: String) -> String {
    guard text.contains(",") || text.contains("\"")
        || text.contains("\n") || text.contains("\r")
    else { return text }
    return "\""
        + text.replacingOccurrences(of: "\"", with: "\"\"")
        + "\""
}

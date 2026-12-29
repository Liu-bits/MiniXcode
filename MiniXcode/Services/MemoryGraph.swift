import Foundation

// MARK: - 内存图 / 引用循环提示（纯逻辑，UI 在 MemoryGraphView）
//
// 这是**静态**引用图，不是 Xcode 的运行时 Memory Graph：
// MiniXcode 没有 LLDB 真机调试后端，拿不到运行中进程的堆对象、
// 实际引用计数与泄漏实例。这里从项目源码（编辑缓冲，未保存
// 也算）扫描类型与存储属性，画出类型层面的引用图，并对
// 经典引用循环形态给出提示：
//
// - 强引用环：类型间强存储属性构成的环（Tarjan 强连通分量），
//   weak / unowned / @ObservedObject 等非拥有边会断环，不计入；
//   值类型（struct/enum）作为中间节点参与——class → struct →
//   class 一样能成环。static 边是类型级根持有，不算实例环。
// - 强 delegate / dataSource：本应 weak 的委托被强持有。
// - 存储闭包捕获 self：闭包存进自己或自己强持有的子对象，
//   闭包里又强捕获 self（[weak self] 安全，[unowned self]
//   单独提示悬垂风险）。
// - 重复 Timer / CADisplayLink 以 self 为 target 或闭包强
//   捕获 self；NotificationCenter 闭包观察者强捕获 self
//   （中心单例持有闭包）；Combine sink 强捕获 self 且存进
//   cancellables、assign(to:on: self) 强持有。
//
// 诚实边界：本地正则 + 括号栈扫描，无类型推断与语义分析。
// 只认项目内声明的类型（系统类型如 UIViewController 不在
// 图里，指向它的边不画）；属性类型靠标注、闭包类型别名与
// 初始化器构造调用推断，工厂方法/变量拷贝推不出的不画边；
// 一行多绑定只认第一个；同名类型多处声明且无法按文件/嵌套
// 消歧时跳过该边并计数。提示是「可能成环」的静态线索，
// 运行时是否真泄漏取决于实际赋值与释放路径，须在真机上用
// Xcode Memory Graph / Instruments 复核。注释与字符串先
// 等长遮罩（SwiftSourceMask），里面的假代码不误报。

/// 图中节点的类型种类。
public enum MXMemoryTypeKind: String, Equatable, Sendable {
    case `class`
    case `struct`
    case `enum`
    case `protocol`
    case actor

    public func title(chinese: Bool) -> String {
        switch self {
        case .class: return "class"
        case .struct: return "struct"
        case .enum: return "enum"
        case .protocol: return chinese ? "协议" : "protocol"
        case .actor: return "actor"
        }
    }

    /// 引用语义（能被 weak 指向、能真正成环的种类）。
    public var isReference: Bool {
        switch self {
        case .class, .protocol, .actor: return true
        case .struct, .enum: return false
        }
    }

    public var systemImage: String {
        switch self {
        case .class, .actor: return "cube.fill"
        case .struct: return "cube"
        case .enum: return "list.bullet.rectangle"
        case .protocol: return "doc.text"
        }
    }
}

/// 一条引用边的强度。weak/unowned/observed 不拥有对象、断环；
/// staticStrong 是类型级根持有（单例式），不算实例环。
public enum MXMemoryEdgeStrength: String, Equatable, Sendable {
    case strong
    case weak
    case unowned
    case observed
    case staticStrong

    public func title(chinese: Bool) -> String {
        switch self {
        case .strong: return chinese ? "强引用" : "Strong"
        case .weak: return "weak"
        case .unowned: return "unowned"
        case .observed:
            return chinese ? "非拥有（Observed/Environment/Binding）"
                : "Non-owning (Observed/Environment/Binding)"
        case .staticStrong:
            return chinese ? "静态强持有" : "Static (root)"
        }
    }

    /// 是否参与实例引用环（只有普通强边参与）。
    public var formsCycle: Bool { self == .strong }
}

/// 引用图节点：项目内声明的一个类型。
public struct MXMemoryNode: Identifiable, Equatable, Sendable {
    /// 限定名（嵌套类型 Outer.Inner）；同名多声明时带文件消歧。
    public var id: String
    public var name: String
    public var kind: MXMemoryTypeKind
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange
    /// 协议是否 class 约束（AnyObject，含经继承传递）——
    /// 决定 delegate 能不能 weak。
    public var isClassConstrained: Bool = false
    public var outgoingStrongCount: Int = 0
    public var outgoingNonOwningCount: Int = 0
    public var incomingStrongCount: Int = 0
    /// 是否落在某个强引用环上。
    public var inCycle: Bool = false
    /// 是否有 static 属性强持有自己的实例（单例形态）。
    public var hasStaticInstance: Bool = false

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }
}

/// 一条类型层面的引用边（存储属性 / enum 关联值）。
public struct MXMemoryEdge: Identifiable, Equatable, Sendable {
    public var fromID: String
    public var toID: String
    public var fromName: String
    public var toName: String
    /// 属性名（enum 关联值时为 case 名）。
    public var propertyName: String
    public var strength: MXMemoryEdgeStrength
    /// 经集合持有（[Child] / Dictionary 等），元素仍被强持有。
    public var isCollection: Bool
    /// 属性类型原文（推断时为初始化器摘要），展示用。
    public var typeText: String
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(filePath):\(nameRange.location):\(fromID)>\(toID):\(propertyName)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }
}

/// 提示种类。
public enum MXMemoryFindingKind: String, Equatable, Sendable {
    case strongCycle
    case selfReference
    case strongDelegate
    case closureCapturesSelf
    case closureCapturesSelfViaChild
    case unownedCapture
    case repeatingTimer
    case notificationObserver
    case combineSink
    case combineAssignOn

    public var systemImage: String {
        switch self {
        case .strongCycle, .selfReference:
            return "arrow.triangle.2.circlepath"
        case .strongDelegate:
            return "person.crop.circle.badge.exclamationmark"
        case .closureCapturesSelf, .closureCapturesSelfViaChild,
             .unownedCapture:
            return "curlybraces"
        case .repeatingTimer:
            return "timer"
        case .notificationObserver:
            return "bell.badge"
        case .combineSink, .combineAssignOn:
            return "arrow.triangle.branch"
        }
    }
}

public enum MXMemorySeverity: String, Equatable, Sendable {
    case warning
    case info

    public var sortOrder: Int { self == .warning ? 0 : 1 }

    public func title(chinese: Bool) -> String {
        switch self {
        case .warning: return chinese ? "警告" : "Warning"
        case .info: return chinese ? "提示" : "Info"
        }
    }
}

/// 静态判断的把握程度：likely 是形态完整命中，possible 是
/// 有一环靠推断（如扩展的是项目外类型、属性声明不在本类型）。
public enum MXMemoryConfidence: String, Equatable, Sendable {
    case likely
    case possible

    public func title(chinese: Bool) -> String {
        switch self {
        case .likely: return chinese ? "很可能" : "Likely"
        case .possible: return chinese ? "有可能" : "Possible"
        }
    }
}

/// 一条引用循环 / 滞留提示。subject 是环路或持有链文本，
/// propertyName 是涉事属性（没有时为 nil）。
public struct MXMemoryFinding: Identifiable, Equatable, Sendable {
    public var kind: MXMemoryFindingKind
    public var severity: MXMemorySeverity
    public var confidence: MXMemoryConfidence
    public var subject: String
    public var propertyName: String?
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(kind.rawValue):\(filePath):\(nameRange.location):\(subject)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }

    public func title(chinese: Bool) -> String {
        switch kind {
        case .strongCycle:
            return chinese ? "强引用环" : "Strong Reference Cycle"
        case .selfReference:
            return chinese ? "自引用属性" : "Self-Referencing Property"
        case .strongDelegate:
            return chinese ? "delegate 被强持有" : "Strong Delegate"
        case .closureCapturesSelf:
            return chinese ? "存储闭包强捕获 self"
                : "Stored Closure Captures Self"
        case .closureCapturesSelfViaChild:
            return chinese ? "子对象闭包强捕获 self"
                : "Child Closure Captures Self"
        case .unownedCapture:
            return chinese ? "[unowned self] 捕获" : "[unowned self] Capture"
        case .repeatingTimer:
            return chinese ? "重复 Timer 持有 self"
                : "Repeating Timer Retains Self"
        case .notificationObserver:
            return chinese ? "通知闭包观察者捕获 self"
                : "Notification Closure Captures Self"
        case .combineSink:
            return chinese ? "Combine sink 强捕获 self"
                : "Combine Sink Captures Self"
        case .combineAssignOn:
            return chinese ? "assign(to:on: self) 强持有"
                : "assign(to:on: self) Retains"
        }
    }

    public func detail(chinese: Bool) -> String {
        let prop = propertyName ?? ""
        switch kind {
        case .strongCycle:
            return chinese
                ? "\(subject) 之间全是强存储属性：只要运行时真的互相赋值，"
                    + "谁都不会释放（ARC 引用计数永远不归零）。"
                : "\(subject) are linked only by strong stored properties; "
                    + "if they actually reference each other at runtime, "
                    + "none of them can ever deallocate."
        case .selfReference:
            return chinese
                ? "\(subject) 的属性 \(prop) 强指向同类型。链表/树的 "
                    + "next、child 本来就是这样，未必泄漏；但若形成回指"
                    + "（子指父、环形链表）且没有 weak 断环就会滞留。"
                : "\(subject).\(prop) strongly references its own type. "
                    + "That is normal for linked lists/trees, but a "
                    + "back-pointer without weak will leak."
        case .strongDelegate:
            return chinese
                ? "\(subject) 的 \(prop) 是强引用。delegate/dataSource "
                    + "通常由持有者反过来被委托方强持有，强 delegate "
                    + "正是经典引用环的一半。"
                : "\(subject).\(prop) is strong. Delegates are usually "
                    + "owned by the object they point back to, so a strong "
                    + "delegate is half of a classic retain cycle."
        case .closureCapturesSelf:
            return chinese
                ? "闭包存进 \(subject) 的 \(prop)，闭包里又强捕获 self："
                    + "self → 闭包 → self 成环，外部引用放掉也不会释放。"
                : "The closure stored in \(subject).\(prop) captures self "
                    + "strongly: self → closure → self is a cycle."
        case .closureCapturesSelfViaChild:
            return chinese
                ? "\(subject)：闭包存进被强持有的子对象，闭包里又强"
                    + "捕获 self，整条链成环。"
                : "\(subject): the closure lives on a strongly held child "
                    + "and captures self strongly, closing a cycle."
        case .unownedCapture:
            return chinese
                ? "\(subject) 的闭包用 [unowned self]：不断环，但若闭包"
                    + "比 self 活得久，调用时会崩溃（悬垂引用）。"
                : "The closure in \(subject) uses [unowned self]: no cycle, "
                    + "but it crashes if the closure outlives self."
        case .repeatingTimer:
            return chinese
                ? "\(subject)：重复 Timer 被 RunLoop 持有、又持有 "
                    + "target/闭包捕获的 self，不 invalidate 就永远"
                    + "不释放（deinit 里 invalidate 也等不到）。"
                : "\(subject): a repeating timer is retained by the run "
                    + "loop and retains self; without invalidate() self "
                    + "never deallocates."
        case .notificationObserver:
            return chinese
                ? "\(subject)：NotificationCenter 持有闭包、闭包强捕获 "
                    + "self，不移除观察者 self 就不会释放。"
                : "\(subject): NotificationCenter retains the closure, "
                    + "which captures self strongly; self leaks until the "
                    + "observer is removed."
        case .combineSink:
            return chinese
                ? "\(subject)：sink 闭包强捕获 self 且订阅存进了 "
                    + "cancellables，self → cancellables → 闭包 → self 成环。"
                : "\(subject): the sink closure captures self strongly and "
                    + "the subscription is stored in cancellables, forming "
                    + "a cycle."
        case .combineAssignOn:
            return chinese
                ? "\(subject)：assign(to:on:) 会强持有目标对象，官方文档"
                    + "明确警告这会造成引用环。"
                : "\(subject): assign(to:on:) retains its target; Apple's "
                    + "docs explicitly warn this creates a retain cycle."
        }
    }

    public func suggestion(chinese: Bool) -> String {
        switch kind {
        case .strongCycle:
            return chinese
                ? "把环上「回指」的那条边改 weak（父→子强、子→父 weak），"
                    + "或在释放路径上主动置 nil。"
                : "Make the back-reference weak (parent→child strong, "
                    + "child→parent weak), or nil it out on teardown."
        case .selfReference:
            return chinese
                ? "确认方向：向下（next/child）强引用没问题，向上回指"
                    + "（parent/previous）改 weak。"
                : "Downward links (next/child) can stay strong; upward "
                    + "links (parent/previous) should be weak."
        case .strongDelegate:
            return chinese
                ? "改成 weak var（协议需 AnyObject 约束；没有就先给"
                    + "协议加 : AnyObject）。"
                : "Make it weak (the protocol needs an AnyObject "
                    + "constraint; add one if missing)."
        case .closureCapturesSelf, .closureCapturesSelfViaChild,
             .notificationObserver, .combineSink:
            return chinese
                ? "捕获列表加 [weak self]，闭包里用 guard let self "
                    + "或 self?. 处理已释放的情况。"
                : "Add [weak self] to the capture list and use "
                    + "guard let self / self?. inside."
        case .unownedCapture:
            return chinese
                ? "除非能证明闭包一定先于 self 释放，否则改 [weak self]。"
                : "Prefer [weak self] unless the closure provably dies "
                    + "before self."
        case .repeatingTimer:
            return chinese
                ? "在明确的停止点 invalidate() 并置 nil，或改用 "
                    + "[weak self] 闭包版 Timer；不要只靠 deinit。"
                : "invalidate() at a definite stop point (not only in "
                    + "deinit), or use the [weak self] closure form."
        case .combineAssignOn:
            return chinese
                ? "改用 assign(to: &$published属性)（不持有对象），"
                    + "或 sink { [weak self] in … }。"
                : "Use assign(to: &$published) instead, or "
                    + "sink { [weak self] in … }."
        }
    }
}

/// 一次扫描的完整结果：节点、边、环、提示与计数。
public struct MXMemoryGraphReport: Equatable, Sendable {
    public var nodes: [MXMemoryNode] = []
    public var edges: [MXMemoryEdge] = []
    public var findings: [MXMemoryFinding] = []
    /// 强引用环的路径（类型名链，首尾同名，如 [A, B, A]）。
    public var cycles: [[String]] = []
    /// 参与扫描的 Swift 文件数。
    public var scannedFileCount: Int = 0
    /// 存储闭包属性个数（图里没有目标节点，单独计数）。
    public var closurePropertyCount: Int = 0
    /// 同名多声明无法消歧而跳过的引用数（如实计数，不猜）。
    public var ambiguousReferenceCount: Int = 0

    public init() {}

    public var strongEdgeCount: Int {
        edges.filter { $0.strength == .strong }.count
    }

    public var nonOwningEdgeCount: Int {
        edges.filter {
            $0.strength == .weak || $0.strength == .unowned
                || $0.strength == .observed
        }.count
    }

    public var staticEdgeCount: Int {
        edges.filter { $0.strength == .staticStrong }.count
    }

    public var warningCount: Int {
        findings.filter { $0.severity == .warning }.count
    }

    public func node(id: String) -> MXMemoryNode? {
        nodes.first { $0.id == id }
    }

    public func outgoing(from id: String) -> [MXMemoryEdge] {
        edges.filter { $0.fromID == id }
    }

    public func incoming(to id: String) -> [MXMemoryEdge] {
        edges.filter { $0.toID == id }
    }

    /// 可复制的文本报告（与界面同一份数据）。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode 内存图 / 引用循环提示（静态分析，非运行时堆快照）"
            : "MiniXcode Memory Graph / Retain-Cycle Hints "
                + "(static analysis, not a runtime heap snapshot)")
        lines.append(chinese
            ? "扫描 \(scannedFileCount) 个 Swift 文件 · \(nodes.count) 个类型 · "
                + "强边 \(strongEdgeCount) · 非拥有边 \(nonOwningEdgeCount) · "
                + "静态持有 \(staticEdgeCount) · 存储闭包 \(closurePropertyCount)"
            : "Scanned \(scannedFileCount) Swift files · \(nodes.count) types · "
                + "\(strongEdgeCount) strong edges · "
                + "\(nonOwningEdgeCount) non-owning · "
                + "\(staticEdgeCount) static · "
                + "\(closurePropertyCount) stored closures")
        if ambiguousReferenceCount > 0 {
            lines.append(chinese
                ? "同名类型无法消歧跳过 \(ambiguousReferenceCount) 处引用。"
                : "\(ambiguousReferenceCount) references skipped "
                    + "(ambiguous duplicate type names).")
        }
        lines.append("")
        lines.append(chinese ? "提示（\(findings.count)）"
                              : "Findings (\(findings.count))")
        if findings.isEmpty {
            lines.append(chinese
                ? "未发现引用循环形态（静态扫描不保证运行时无泄漏）。"
                : "No retain-cycle shapes found (static scan cannot "
                    + "prove the runtime is leak-free).")
        }
        for finding in findings {
            lines.append("- [\(finding.severity.title(chinese: chinese))·"
                + "\(finding.confidence.title(chinese: chinese))] "
                + "\(finding.title(chinese: chinese))：\(finding.subject)"
                + "（\(finding.locationText)）")
            lines.append("  \(finding.detail(chinese: chinese))")
            lines.append("  \(chinese ? "建议" : "Fix")："
                + finding.suggestion(chinese: chinese))
        }
        lines.append("")
        lines.append(chinese ? "引用图" : "Reference Graph")
        for node in nodes {
            let out = outgoing(from: node.id)
            if out.isEmpty {
                lines.append("- \(node.name)（\(node.kind.title(chinese: chinese))）"
                    + (chinese ? "：无出边" : ": no outgoing edges"))
                continue
            }
            for edge in out {
                let arrow: String
                if edge.strength.formsCycle {
                    arrow = chinese ? "—强→" : "-strong->"
                } else if edge.strength == .staticStrong {
                    arrow = chinese ? "—静态→" : "-static->"
                } else {
                    arrow = chinese ? "┄弱┄>" : "-weak->"
                }
                lines.append("- \(node.name) \(arrow) \(edge.toName)"
                    + "（\(edge.propertyName)"
                    + (edge.isCollection ? (chinese ? "，集合" : ", collection") : "")
                    + "，\(edge.locationText)）")
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 分析器

public enum MXMemoryGraphAnalyzer {

    /// 扫描项目文件快照（未保存编辑也算），返回引用图与提示。
    /// 只看 .swift（无扩展名也尝试，与符号索引同一口径）。
    public static func analyze(
        files: [ProjectFileSnapshot]
    ) -> MXMemoryGraphReport {
        var worker = Worker(files: files)
        return worker.run()
    }
}

// MARK: 内部工作结构

private struct FileScan {
    var path: String
    var masked: String
    var ns: NSString
    var units: [UInt16]
    var lineStarts: [Int]

    init(path: String, content: String) {
        let maskedText = SwiftSourceMask.mask(content)
        let units = Array(maskedText.utf16)
        var starts = [0]
        for (index, unit) in units.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        self.path = path
        self.masked = maskedText
        self.ns = maskedText as NSString
        self.units = units
        self.lineStarts = starts
    }

    func line(forOffset offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low + 1
    }

    func text(_ range: NSRange) -> String {
        guard range.location >= 0,
              range.location + range.length <= ns.length else { return "" }
        return ns.substring(with: range)
    }

    func text(from start: Int, to end: Int) -> String {
        let lo = max(0, min(start, ns.length))
        let hi = max(lo, min(end, ns.length))
        return text(NSRange(location: lo, length: hi - lo))
    }
}

/// 解析出的一条存储属性（边与闭包判断的共同输入）。
private struct PropDecl {
    var ownerID: String
    var ownerName: String
    var name: String
    var strength: MXMemoryEdgeStrength
    var isClosure: Bool
    var isLazy: Bool
    var isCollection: Bool
    var typeText: String
    /// 初始化器原文（遮罩后），lazy 闭包捕获判断用。
    var initializerText: String = ""
    /// 类型标注 / 初始化器推断出的被引用类型名（可含限定名）。
    var referencedNames: [String]
    var filePath: String
    var line: Int
    var nameRange: NSRange
}

/// 类型体 / extension 体的区间（判断闭包写在哪个类型里）。
private struct BodyRange {
    var ownerID: String
    var ownerName: String
    var kind: MXMemoryTypeKind?
    var filePath: String
    var range: NSRange
}

private struct Worker {
    var files: [ProjectFileSnapshot]
    var scans: [String: FileScan] = [:]
    var nodes: [MXMemoryNode] = []
    var props: [PropDecl] = []
    var bodyRanges: [BodyRange] = []
    var closureAliases: Set<String> = []
    var aliasTargets: [String: [String]] = [:]
    var ambiguousCount = 0

    init(files: [ProjectFileSnapshot]) {
        self.files = files.filter { SymbolIndex.isSwiftPath($0.path) }
        for file in self.files {
            scans[file.path] = FileScan(path: file.path, content: file.content)
        }
    }

    mutating func run() -> MXMemoryGraphReport {
        let index = SymbolIndex.build(files: files)
        collectNodes(index: index)
        collectAliases(index: index)
        collectBodyRanges(index: index)
        collectProperties(index: index)

        var report = MXMemoryGraphReport()
        report.scannedFileCount = files.count
        report.closurePropertyCount = props.filter { $0.isClosure }.count
        report.edges = buildEdges()

        var findings: [MXMemoryFinding] = []
        let cycleResult = detectCycles(edges: report.edges)
        report.cycles = cycleResult.paths
        findings.append(contentsOf: cycleResult.findings)
        findings.append(contentsOf: delegateFindings(edges: report.edges))
        findings.append(contentsOf: closureFindings())
        findings.append(contentsOf: timerFindings())
        findings.append(contentsOf: notificationFindings())
        findings.append(contentsOf: combineFindings())
        findings = dedupFindings(findings)
        findings.sort {
            if $0.severity.sortOrder != $1.severity.sortOrder {
                return $0.severity.sortOrder < $1.severity.sortOrder
            }
            if $0.filePath != $1.filePath { return $0.filePath < $1.filePath }
            if $0.line != $1.line { return $0.line < $1.line }
            return $0.subject < $1.subject
        }
        report.findings = findings
        report.ambiguousReferenceCount = ambiguousCount

        // 节点计数与环标记回填。
        let cycleNodeIDs = cycleResult.nodeIDs
        for i in nodes.indices {
            let id = nodes[i].id
            let out = report.edges.filter { $0.fromID == id }
            nodes[i].outgoingStrongCount =
                out.filter { $0.strength == .strong }.count
            nodes[i].outgoingNonOwningCount = out.filter {
                $0.strength == .weak || $0.strength == .unowned
                    || $0.strength == .observed
            }.count
            nodes[i].incomingStrongCount = report.edges.filter {
                $0.toID == id && $0.strength == .strong
            }.count
            nodes[i].inCycle = cycleNodeIDs.contains(id)
            nodes[i].hasStaticInstance = report.edges.contains {
                $0.fromID == id && $0.toID == id
                    && $0.strength == .staticStrong
            }
        }
        nodes.sort {
            if $0.inCycle != $1.inCycle { return $0.inCycle }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id < $1.id
        }
        report.nodes = nodes
        report.edges.sort {
            if $0.fromName != $1.fromName { return $0.fromName < $1.fromName }
            if $0.propertyName != $1.propertyName {
                return $0.propertyName < $1.propertyName
            }
            return $0.toName < $1.toName
        }
        return report
    }

    // MARK: 节点收集

    mutating func collectNodes(index: SymbolIndex) {
        let typeKinds: [SymbolKind: MXMemoryTypeKind] = [
            .class: .class, .struct: .struct, .enum: .enum,
            .protocol: .protocol, .actor: .actor,
        ]
        var raw: [MXMemoryNode] = []
        var inheritance: [String: String] = [:]
        for symbol in index.symbols {
            guard let kind = typeKinds[symbol.kind],
                  symbol.isOutlineWorthy else { continue }
            let qualified = (symbol.containerPath + [symbol.name])
                .joined(separator: ".")
            var node = MXMemoryNode(
                id: qualified, name: symbol.name, kind: kind,
                filePath: symbol.filePath, line: symbol.line,
                nameRange: symbol.nameRange
            )
            if kind == .protocol, let scan = scans[symbol.filePath] {
                let text = inheritanceText(
                    scan: scan, after: symbol.nameRange
                )
                inheritance[symbol.filePath + ":" + String(symbol.nameRange.location)] = text
                node.isClassConstrained =
                    text.contains("AnyObject")
                    || text.contains(": class")
                    || text.contains(", class")
            }
            raw.append(node)
        }
        // 同名限定名多声明：id 带文件消歧，引用解析时按文件优先。
        var counts: [String: Int] = [:]
        for node in raw { counts[node.id, default: 0] += 1 }
        for var node in raw {
            if (counts[node.id] ?? 0) > 1 {
                node.id = node.id + "@" + node.filePath
            }
            nodes.append(node)
        }
        // 协议 AnyObject 经继承传递：protocol A: B，B: AnyObject。
        var changed = true
        var guardRounds = 0
        while changed, guardRounds < 10 {
            changed = false
            guardRounds += 1
            for i in nodes.indices
            where nodes[i].kind == .protocol
                && !nodes[i].isClassConstrained {
                let key = nodes[i].filePath + ":" + String(nodes[i].nameRange.location)
                let text = inheritance[key] ?? ""
                let names = Self.typeNames(in: text)
                for name in names {
                    if let target = resolve(
                        name: name, fromFile: nodes[i].filePath,
                        ownerID: nil, countAmbiguous: false
                    ), target.isClassConstrained {
                        nodes[i].isClassConstrained = true
                        changed = true
                        break
                    }
                }
            }
        }
    }

    /// 类型名后到体 `{` 之间的继承/约束文本。
    func inheritanceText(scan: FileScan, after nameRange: NSRange) -> String {
        let start = nameRange.location + nameRange.length
        var i = start
        let limit = min(scan.units.count, start + 2000)
        while i < limit {
            if scan.units[i] == 0x7B { break } // {
            i += 1
        }
        return scan.text(from: start, to: i)
    }

    /// 按名字解析节点：限定名后缀 / 同文件 / 嵌套在属主内优先；
    /// 仍多义时返回 nil 并（可选）计数，不猜。
    mutating func resolve(
        name: String, fromFile: String, ownerID: String?,
        countAmbiguous: Bool = true
    ) -> MXMemoryNode? {
        let simple = name.split(separator: ".").last.map(String.init) ?? name
        var candidates = nodes.filter { $0.name == simple }
        if name.contains(".") {
            let qualified = candidates.filter {
                $0.id == name || $0.id.hasPrefix(name + "@")
                    || $0.id.hasSuffix("." + name)
            }
            if !qualified.isEmpty { candidates = qualified }
        }
        if candidates.count <= 1 { return candidates.first }
        let sameFile = candidates.filter { $0.filePath == fromFile }
        if sameFile.count == 1 { return sameFile.first }
        if let ownerID {
            let nested = candidates.filter {
                $0.id.hasPrefix(ownerID + ".")
            }
            if nested.count == 1 { return nested.first }
            // 与属主同父级（同容器）优先。
            if let dot = ownerID.lastIndex(of: ".") {
                let parent = String(ownerID[..<dot])
                let siblings = candidates.filter {
                    $0.id.hasPrefix(parent + ".")
                }
                if siblings.count == 1 { return siblings.first }
            }
        }
        if sameFile.count > 1 {
            if countAmbiguous { ambiguousCount += 1 }
            return nil
        }
        if countAmbiguous { ambiguousCount += 1 }
        return nil
    }
}

extension Worker {

    // MARK: 类型别名

    mutating func collectAliases(index: SymbolIndex) {
        for symbol in index.symbols where symbol.kind == .typealias {
            guard let scan = scans[symbol.filePath] else { continue }
            let start = symbol.nameRange.location + symbol.nameRange.length
            // 别名定义到行尾（泛型约束跨行极少见，按行截断）。
            var end = start
            while end < scan.units.count, scan.units[end] != 0x0A {
                end += 1
            }
            let text = scan.text(from: start, to: end)
            guard let eq = text.firstIndex(of: "=") else { continue }
            let rhs = String(text[text.index(after: eq)...])
            if rhs.contains("->") {
                closureAliases.insert(symbol.name)
            } else {
                aliasTargets[symbol.name] = Self.typeNames(in: rhs)
            }
        }
    }

    /// 文本里大写开头的类型名（含限定名 Outer.Inner 取整体）。
    /// 集合/包装名（Array/Dictionary/Optional…）本身也返回，
    /// 调用方解析不到项目节点时自然跳过，泛型参数照常命中。
    static func typeNames(in text: String) -> [String] {
        var names: [String] = []
        let pattern = "[A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*"
        for match in regexMatches(pattern, in: text) {
            let word = (text as NSString).substring(with: match.range)
            let parts = word.split(separator: ".").map(String.init)
            guard let first = parts.first,
                  let head = first.first, head.isUppercase else { continue }
            if parts.count > 1 {
                // Foo.shared / Foo.make 不是类型；Outer.Inner 是。
                guard let last = parts.last,
                      let lastHead = last.first, lastHead.isUppercase
                else { continue }
                names.append(word)
            } else {
                names.append(word)
            }
        }
        return names
    }

    /// 展开类型别名（防自引用别名死循环，深度上限 4）。
    func expandAliases(_ names: [String], depth: Int = 0) -> [String] {
        guard depth < 4 else { return names }
        var out: [String] = []
        for name in names {
            let simple = name.split(separator: ".").last.map(String.init)
                ?? name
            if let targets = aliasTargets[simple], name == simple {
                out.append(contentsOf: expandAliases(targets, depth: depth + 1))
            } else {
                out.append(name)
            }
        }
        return out
    }

    // MARK: 类型体区间

    mutating func collectBodyRanges(index: SymbolIndex) {
        let pattern = "\\b(class|struct|enum|protocol|actor|extension)"
            + "\\s+([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*)"
        let reserved: Set<String> = [
            "func", "var", "let", "init", "subscript", "typealias",
        ]
        for file in files {
            guard let scan = scans[file.path] else { continue }
            for match in regexMatches(pattern, in: scan.masked) {
                let keyword = scan.text(match.range(at: 1))
                let written = scan.text(match.range(at: 2))
                let simple = written.split(separator: ".").last
                    .map(String.init) ?? written
                guard !reserved.contains(simple) else { continue }
                // self.class 之类成员访问不是声明。
                let start = match.range.location
                if start > 0, scan.units[start - 1] == 0x2E { continue }
                guard let body = braceRange(
                    scan: scan, after: match.range.location + match.range.length
                ) else { continue }
                if keyword == "extension" {
                    let node = resolve(
                        name: written, fromFile: file.path, ownerID: nil,
                        countAmbiguous: false
                    )
                    bodyRanges.append(BodyRange(
                        ownerID: node?.id ?? written,
                        ownerName: node?.name ?? simple,
                        kind: node?.kind,
                        filePath: file.path, range: body
                    ))
                } else {
                    // 与节点按名字区间对齐（嵌套类型拿到限定名）；
                    // 函数内局部类型不在节点里，仍登记区间，
                    // 免得里面的闭包误归外层类型。
                    let nameStart = match.range(at: 2).location
                    let node = nodes.first {
                        $0.filePath == file.path
                            && $0.nameRange.location == nameStart
                    }
                    let kind: MXMemoryTypeKind
                    switch keyword {
                    case "class": kind = .class
                    case "struct": kind = .struct
                    case "enum": kind = .enum
                    case "protocol": kind = .protocol
                    default: kind = .actor
                    }
                    bodyRanges.append(BodyRange(
                        ownerID: node?.id ?? written,
                        ownerName: node?.name ?? simple,
                        kind: kind,
                        filePath: file.path, range: body
                    ))
                }
            }
        }
    }

    /// offset 处最内层类型体（没有则 nil，如顶层代码）。
    func enclosingBody(filePath: String, offset: Int) -> BodyRange? {
        bodyRanges
            .filter {
                $0.filePath == filePath
                    && offset >= $0.range.location
                    && offset < $0.range.location + $0.range.length
            }
            .min { $0.range.length < $1.range.length }
    }

    /// 从 from 起找第一个 `{` 并匹配到对应 `}`（遮罩后括号
    /// 只剩代码里的）。找不到或不配平返回 nil。
    func braceRange(scan: FileScan, after from: Int) -> NSRange? {
        var i = from
        let limit = min(scan.units.count, from + 4000)
        while i < limit, scan.units[i] != 0x7B {
            // 声明后先出现分号说明无体（如协议前向声明形态），放弃。
            if scan.units[i] == 0x3B { return nil }
            i += 1
        }
        guard i < limit else { return nil }
        return matchedRange(scan: scan, openAt: i, open: 0x7B, close: 0x7D)
    }

    func matchedRange(
        scan: FileScan, openAt: Int, open: UInt16, close: UInt16
    ) -> NSRange? {
        var depth = 0
        var i = openAt
        while i < scan.units.count {
            if scan.units[i] == open {
                depth += 1
            } else if scan.units[i] == close {
                depth -= 1
                if depth == 0 {
                    return NSRange(
                        location: openAt, length: i - openAt + 1
                    )
                }
            }
            i += 1
        }
        return nil
    }

    // MARK: 存储属性收集

    mutating func collectProperties(index: SymbolIndex) {
        for symbol in index.symbols {
            guard symbol.isOutlineWorthy,
                  let container = symbol.containerName else { continue }
            // 属主节点：容器链限定名优先，其次同文件同名。
            let qualified = symbol.containerPath.joined(separator: ".")
            var owner = nodes.first { $0.id == qualified }
            if owner == nil {
                owner = resolve(
                    name: container, fromFile: symbol.filePath,
                    ownerID: nil, countAmbiguous: false
                )
            }
            guard let owner else { continue }
            // 协议成员是要求不是存储；enum 存储属性不合法，
            // 只认它的 case 关联值。
            if symbol.kind == .enumCase {
                if owner.kind == .enum,
                   let prop = parseEnumCase(symbol: symbol, owner: owner) {
                    props.append(prop)
                }
                continue
            }
            guard symbol.kind == .variable || symbol.kind == .constant,
                  owner.kind != .protocol, owner.kind != .enum,
                  let prop = parseProperty(symbol: symbol, owner: owner)
            else { continue }
            props.append(prop)
        }
    }

    /// 属性声明前缀（修饰符/属性包装器）：名字所在行行首到
    /// 名字，上一行若整行是 @Wrapper 也并进来。
    func declarationPrefix(scan: FileScan, nameRange: NSRange) -> String {
        var start = nameRange.location
        while start > 0, scan.units[start - 1] != 0x0A {
            start -= 1
        }
        // 上一行整行属性包装器（如单独一行的 @Published）。
        var probe = start
        for _ in 0..<3 {
            guard probe > 0 else { break }
            var lineStart = probe - 1
            while lineStart > 0, scan.units[lineStart - 1] != 0x0A {
                lineStart -= 1
            }
            let line = scan.text(from: lineStart, to: probe)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("@"), !line.contains("=") {
                start = lineStart
                probe = lineStart
            } else {
                break
            }
        }
        return scan.text(from: start, to: nameRange.location)
    }

    mutating func parseProperty(
        symbol: ProjectSymbol, owner: MXMemoryNode
    ) -> PropDecl? {
        guard let scan = scans[symbol.filePath] else { return nil }
        let prefix = declarationPrefix(scan: scan, nameRange: symbol.nameRange)
        let prefixWords = Set(
            prefix.split { !$0.isLetter && $0 != "_" }.map(String.init)
        )
        let nameEnd = symbol.nameRange.location + symbol.nameRange.length

        // 后缀扫描：找顶层冒号（类型标注）与终止符 = / { / 换行 / ;
        var colonAt: Int?
        var terminator: (offset: Int, char: UInt16)?
        var paren = 0
        var bracket = 0
        var i = nameEnd
        let limit = min(scan.units.count, nameEnd + 4000)
        while i < limit {
            let c = scan.units[i]
            switch c {
            case 0x28: paren += 1 // (
            case 0x29: paren = max(0, paren - 1)
            case 0x5B: bracket += 1 // [
            case 0x5D: bracket = max(0, bracket - 1)
            case 0x3A where paren == 0 && bracket == 0 && colonAt == nil
                && terminator == nil:
                colonAt = i
            case 0x3D where paren == 0 && bracket == 0: // =
                // == / >= / <= / != 不是赋值终止符。
                let next: UInt16 = i + 1 < scan.units.count
                    ? scan.units[i + 1] : 0
                if next != 0x3D {
                    terminator = (i, c)
                }
            case 0x7B where paren == 0 && bracket == 0: // {
                terminator = (i, c)
            case 0x3B where paren == 0 && bracket == 0: // ;
                terminator = (i, c)
            case 0x0A where paren == 0 && bracket == 0:
                // 类型/初始化器跨行续写时继续扫。
                let soFar = scan.text(from: nameEnd, to: i)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let nextLine = nextNonEmptyLine(scan: scan, after: i)
                let continues = soFar.hasSuffix(",") || soFar.hasSuffix("<")
                    || soFar.hasSuffix("(") || soFar.hasSuffix("->")
                    || soFar.hasSuffix(":") || soFar.hasSuffix("=")
                    || nextLine.hasPrefix(".") || nextLine.hasPrefix("->")
                    || nextLine.hasPrefix("]") || nextLine.hasPrefix(")")
                if !continues {
                    terminator = (i, c)
                }
            default:
                break
            }
            if terminator != nil { break }
            i += 1
        }
        let end = terminator?.offset ?? limit

        var typeText = ""
        if let colonAt {
            typeText = scan.text(from: colonAt + 1, to: end)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // 一行多绑定 var a: Child, b: Other 只认第一个：
            // 顶层逗号后跟 ident: 处截断。
            typeText = truncateMultiBinding(typeText)
        }

        // 计算属性排除：类型后直接 { 且不是 willSet/didSet。
        if let terminator, terminator.char == 0x7B {
            let after = scan.text(
                from: terminator.offset + 1,
                to: min(scan.units.count, terminator.offset + 80)
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !after.hasPrefix("willSet"), !after.hasPrefix("didSet") {
                return nil
            }
        }

        var initializer = ""
        if let terminator, terminator.char == 0x3D {
            initializer = initializerText(scan: scan, after: terminator.offset)
        }

        let isClosureType = typeText.contains("->")
            || Self.typeNames(in: typeText).contains {
                closureAliases.contains(
                    $0.split(separator: ".").last.map(String.init) ?? $0
                )
            }
        let trimmedInit = initializer
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isClosure = isClosureType || trimmedInit.hasPrefix("{")

        var referenced: [String] = []
        if !isClosure {
            if !typeText.isEmpty {
                referenced = expandAliases(Self.typeNames(in: typeText))
            } else if !trimmedInit.isEmpty {
                referenced = expandAliases(
                    Self.initializerTypeNames(in: trimmedInit)
                )
            }
        }

        let strength: MXMemoryEdgeStrength
        if prefixWords.contains("weak") {
            strength = .weak
        } else if prefixWords.contains("unowned") {
            strength = .unowned
        } else if prefix.contains("@ObservedObject")
            || prefix.contains("@EnvironmentObject")
            || prefix.contains("@Binding") {
            strength = .observed
        } else if prefixWords.contains("static")
            || prefixWords.contains("class") {
            strength = .staticStrong
        } else {
            strength = .strong
        }

        let isCollection = typeText.contains("[")
            || typeText.contains("Array<") || typeText.contains("Dictionary<")
            || typeText.contains("Set<") || trimmedInit.hasPrefix("[")

        return PropDecl(
            ownerID: owner.id, ownerName: owner.name,
            name: symbol.name, strength: strength,
            isClosure: isClosure, isLazy: prefixWords.contains("lazy"),
            isCollection: isCollection,
            typeText: typeText.isEmpty
                ? String(trimmedInit.prefix(60)) : typeText,
            initializerText: initializer,
            referencedNames: referenced,
            filePath: symbol.filePath, line: symbol.line,
            nameRange: symbol.nameRange
        )
    }

    func nextNonEmptyLine(scan: FileScan, after offset: Int) -> String {
        var i = offset + 1
        while i < scan.units.count {
            var j = i
            while j < scan.units.count, scan.units[j] != 0x0A { j += 1 }
            let line = scan.text(from: i, to: j)
                .trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return line }
            i = j + 1
        }
        return ""
    }

    /// var a: Child, b: Other 的类型文本在顶层逗号处截断
    /// （泛型/元组里的逗号深度 >0 不截）。
    func truncateMultiBinding(_ typeText: String) -> String {
        let units = Array(typeText.utf16)
        var depth = 0
        for (index, c) in units.enumerated() {
            switch c {
            case 0x28, 0x5B, 0x3C: depth += 1 // ( [ <
            case 0x29, 0x5D, 0x3E: depth = max(0, depth - 1)
            case 0x2C where depth == 0: // ,
                let rest = String(decoding: units[(index + 1)...],
                                  as: UTF16.self)
                let pattern = "^\\s*[A-Za-z_][A-Za-z0-9_]*\\s*:"
                if !regexMatches(pattern, in: rest).isEmpty {
                    return String(decoding: units[..<index], as: UTF16.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            default:
                break
            }
        }
        return typeText
    }

    /// 初始化器文本：= 后到顶层换行/分号（括号/花括号内跨行保留）。
    func initializerText(scan: FileScan, after equals: Int) -> String {
        var paren = 0
        var bracket = 0
        var brace = 0
        var i = equals + 1
        let limit = min(scan.units.count, equals + 4000)
        while i < limit {
            let c = scan.units[i]
            switch c {
            case 0x28: paren += 1
            case 0x29: paren = max(0, paren - 1)
            case 0x5B: bracket += 1
            case 0x5D: bracket = max(0, bracket - 1)
            case 0x7B: brace += 1
            case 0x7D:
                if brace == 0 {
                    return scan.text(from: equals + 1, to: i)
                }
                brace -= 1
            case 0x3B where paren == 0 && bracket == 0 && brace == 0:
                return scan.text(from: equals + 1, to: i)
            case 0x0A where paren == 0 && bracket == 0 && brace == 0:
                let nextLine = nextNonEmptyLine(scan: scan, after: i)
                if !nextLine.hasPrefix(".") {
                    return scan.text(from: equals + 1, to: i)
                }
            default:
                break
            }
            i += 1
        }
        return scan.text(from: equals + 1, to: limit)
    }

    /// 无类型标注时从初始化器推断：Child() / Child.shared /
    /// [Child(), Other()]。工厂方法 makeChild() 推不出，不猜。
    static func initializerTypeNames(in initializer: String) -> [String] {
        let trimmed = initializer
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            // 数组字面量：收集全部构造调用的类型名。
            var names: [String] = []
            let pattern = "\\b([A-Z][A-Za-z0-9_]*)\\s*(?:<[^>]*>)?\\s*\\("
            for match in regexMatches(pattern, in: trimmed) {
                names.append(
                    (trimmed as NSString).substring(with: match.range(at: 1))
                )
            }
            return names
        }
        // Child(...) / Outer.Child(...) / Child.shared
        let pattern = "^([A-Z][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*)"
        guard let match = regexMatches(pattern, in: trimmed).first
        else { return [] }
        let word = (trimmed as NSString).substring(with: match.range(at: 1))
        let parts = word.split(separator: ".").map(String.init)
        if parts.count > 1, let last = parts.last,
           let head = last.first, head.isLowercase {
            // Child.shared → Child；Outer.Child.make → Outer.Child
            return [parts.dropLast().joined(separator: ".")]
        }
        return [word]
    }

    /// enum case 关联值：case wrap(Child) 是一条强边。
    mutating func parseEnumCase(
        symbol: ProjectSymbol, owner: MXMemoryNode
    ) -> PropDecl? {
        guard let scan = scans[symbol.filePath] else { return nil }
        var i = symbol.nameRange.location + symbol.nameRange.length
        while i < scan.units.count,
              scan.units[i] == 0x20 || scan.units[i] == 0x09 {
            i += 1
        }
        guard i < scan.units.count, scan.units[i] == 0x28,
              let range = matchedRange(
                scan: scan, openAt: i, open: 0x28, close: 0x29
              ) else { return nil }
        let inside = scan.text(range)
        let referenced = expandAliases(Self.typeNames(in: inside))
        guard !referenced.isEmpty else { return nil }
        return PropDecl(
            ownerID: owner.id, ownerName: owner.name,
            name: symbol.name, strength: .strong,
            isClosure: inside.contains("->"), isLazy: false,
            isCollection: inside.contains("["),
            typeText: inside, referencedNames: referenced,
            filePath: symbol.filePath, line: symbol.line,
            nameRange: symbol.nameRange
        )
    }

    // MARK: 建边

    mutating func buildEdges() -> [MXMemoryEdge] {
        var edges: [MXMemoryEdge] = []
        var seen: Set<String> = []
        for prop in props where !prop.isClosure {
            for name in prop.referencedNames {
                guard let target = resolve(
                    name: name, fromFile: prop.filePath,
                    ownerID: prop.ownerID
                ) else { continue }
                let key = "\(prop.ownerID)>\(target.id):\(prop.name)"
                    + ":\(prop.filePath):\(prop.nameRange.location)"
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                edges.append(MXMemoryEdge(
                    fromID: prop.ownerID, toID: target.id,
                    fromName: prop.ownerName, toName: target.name,
                    propertyName: prop.name, strength: prop.strength,
                    isCollection: prop.isCollection,
                    typeText: prop.typeText,
                    filePath: prop.filePath, line: prop.line,
                    nameRange: prop.nameRange
                ))
            }
        }
        return edges
    }

    // MARK: 强引用环（Tarjan 强连通分量）

    mutating func detectCycles(
        edges: [MXMemoryEdge]
    ) -> (paths: [[String]], findings: [MXMemoryFinding],
          nodeIDs: Set<String>) {
        let strong = edges.filter { $0.strength.formsCycle }
        var adjacency: [String: [MXMemoryEdge]] = [:]
        for edge in strong {
            adjacency[edge.fromID, default: []].append(edge)
        }
        for key in Array(adjacency.keys) {
            adjacency[key]?.sort { $0.toName < $1.toName }
        }

        // Tarjan（递归，类型数在项目规模内安全）。
        var indexCounter = 0
        var indices: [String: Int] = [:]
        var lowlink: [String: Int] = [:]
        var stack: [String] = []
        var onStack: Set<String> = []
        var components: [[String]] = []

        func strongConnect(_ v: String) {
            indices[v] = indexCounter
            lowlink[v] = indexCounter
            indexCounter += 1
            stack.append(v)
            onStack.insert(v)
            for edge in adjacency[v] ?? [] {
                let w = edge.toID
                if indices[w] == nil {
                    strongConnect(w)
                    lowlink[v] = min(lowlink[v] ?? 0, lowlink[w] ?? 0)
                } else if onStack.contains(w) {
                    lowlink[v] = min(lowlink[v] ?? 0, indices[w] ?? 0)
                }
            }
            if lowlink[v] == indices[v] {
                var component: [String] = []
                while let w = stack.popLast() {
                    onStack.remove(w)
                    component.append(w)
                    if w == v { break }
                }
                components.append(component)
            }
        }
        for node in nodes where indices[node.id] == nil {
            strongConnect(node.id)
        }

        var paths: [[String]] = []
        var findings: [MXMemoryFinding] = []
        var cycleNodeIDs: Set<String> = []

        for component in components where component.count > 1 {
            let memberSet = Set(component)
            cycleNodeIDs.formUnion(memberSet)
            // 在分量内找一条具体环路展示（DFS 回到起点）。
            let start = component.sorted {
                (nodeName($0)) < (nodeName($1))
            }.first ?? component[0]
            var path: [String] = [start]
            var visited: Set<String> = [start]
            func dfs(_ current: String) -> Bool {
                for edge in adjacency[current] ?? []
                where memberSet.contains(edge.toID) {
                    if edge.toID == start, path.count > 1 {
                        path.append(start)
                        return true
                    }
                    if !visited.contains(edge.toID) {
                        visited.insert(edge.toID)
                        path.append(edge.toID)
                        if dfs(edge.toID) { return true }
                        path.removeLast()
                    }
                }
                return false
            }
            _ = dfs(start)
            let names = path.map { nodeName($0) }
            paths.append(names)
            // 定位到环上第一条边的属性声明。
            let firstEdge = strong.first {
                $0.fromID == start && memberSet.contains($0.toID)
            }
            if let firstEdge {
                findings.append(MXMemoryFinding(
                    kind: .strongCycle, severity: .warning,
                    confidence: .possible,
                    subject: names.joined(separator: " → "),
                    propertyName: firstEdge.propertyName,
                    filePath: firstEdge.filePath, line: firstEdge.line,
                    nameRange: firstEdge.nameRange
                ))
            }
        }

        // 自引用（单节点自环）：链表/树常见，info 级单独提示。
        for edge in strong where edge.fromID == edge.toID {
            cycleNodeIDs.insert(edge.fromID)
            findings.append(MXMemoryFinding(
                kind: .selfReference, severity: .info,
                confidence: .possible,
                subject: edge.fromName,
                propertyName: edge.propertyName,
                filePath: edge.filePath, line: edge.line,
                nameRange: edge.nameRange
            ))
        }
        paths.sort { $0.joined() < $1.joined() }
        return (paths, findings, cycleNodeIDs)
    }

    func nodeName(_ id: String) -> String {
        nodes.first { $0.id == id }?.name
            ?? id.split(separator: "@").first.map(String.init) ?? id
    }

    // MARK: 强 delegate

    func delegateFindings(edges: [MXMemoryEdge]) -> [MXMemoryFinding] {
        let delegateNames: Set<String> = ["delegate", "datasource"]
        var findings: [MXMemoryFinding] = []
        for edge in edges where edge.strength == .strong
            && edge.fromID != edge.toID {
            guard let target = nodes.first(where: { $0.id == edge.toID }),
                  target.kind.isReference else { continue }
            let propLower = edge.propertyName.lowercased()
            let typeLooksDelegate = target.name.hasSuffix("Delegate")
                || target.name.hasSuffix("DataSource")
            guard delegateNames.contains(propLower) || typeLooksDelegate
            else { continue }
            findings.append(MXMemoryFinding(
                kind: .strongDelegate, severity: .warning,
                confidence: .likely,
                subject: edge.fromName,
                propertyName: edge.propertyName,
                filePath: edge.filePath, line: edge.line,
                nameRange: edge.nameRange
            ))
        }
        return findings
    }

    func dedupFindings(
        _ findings: [MXMemoryFinding]
    ) -> [MXMemoryFinding] {
        var seen: Set<String> = []
        return findings.filter { seen.insert($0.id).inserted }
    }
}

/// 正则匹配小助手（模式写死在代码里，编译失败返回空）。
func regexMatches(
    _ pattern: String, in text: String
) -> [NSTextCheckingResult] {
    guard let regex = try? NSRegularExpression(pattern: pattern)
    else { return [] }
    return regex.matches(
        in: text, range: NSRange(location: 0, length: (text as NSString).length)
    )
}

// MARK: - 闭包 / Timer / 通知 / Combine 滞留形态

extension Worker {

    /// 属主的存储属性表（闭包存哪、子对象是否强持有靠它判断）。
    var propsByOwner: [String: [PropDecl]] {
        Dictionary(grouping: props, by: { $0.ownerID })
    }

    /// 值类型闭包捕获 self 是拷贝不是环；协议体里没有存储。
    /// kind 为 nil 是扩展项目外类型（如 UIViewController），
    /// 按引用类型处理但把握降为 possible。
    func isReferenceOwner(_ body: BodyRange) -> Bool {
        switch body.kind {
        case .class, .actor, nil: return true
        case .struct, .enum, .protocol: return false
        }
    }

    struct CaptureInfo {
        var weakSelf = false
        var unownedSelf = false
        var usesSelf = false
    }

    /// 闭包体的捕获情况：捕获列表里的 weak/unowned self，
    /// 以及正文（捕获列表之后）是否用到 self。
    func captureInfo(scan: FileScan, closureRange: NSRange) -> CaptureInfo {
        captureInfo(text: scan.text(closureRange))
    }

    func captureInfo(text: String) -> CaptureInfo {
        var info = CaptureInfo()
        var body = text
        if let match = regexMatches(
            "^\\s*\\{\\s*\\[([^\\]]*)\\]", in: text
        ).first {
            let list = (text as NSString).substring(with: match.range(at: 1))
            info.weakSelf = !regexMatches(
                "\\bweak\\s+self\\b", in: list
            ).isEmpty
            info.unownedSelf = !regexMatches(
                "\\bunowned\\s+self\\b", in: list
            ).isEmpty
            let restStart = match.range.location + match.range.length
            body = (text as NSString).substring(from: restStart)
        }
        info.usesSelf = !regexMatches("\\bself\\b", in: body).isEmpty
        return info
    }

    /// 匹配点所在行、匹配点之前的文本（赋值目标判断用）。
    func linePrefix(scan: FileScan, before offset: Int) -> String {
        var start = offset
        while start > 0, scan.units[start - 1] != 0x0A {
            start -= 1
        }
        return scan.text(from: start, to: offset)
    }

    /// 行前缀里最后一个赋值目标名（self.timer = / let c =）。
    func assignmentTarget(in prefix: String) -> String? {
        let pattern = "([A-Za-z_][A-Za-z0-9_]*)\\s*=(?!=)"
        guard let match = regexMatches(pattern, in: prefix).last
        else { return nil }
        return (prefix as NSString).substring(with: match.range(at: 1))
    }

    /// 调用段：括号配平范围 + 紧随的尾随闭包范围（若有）。
    func callSegment(
        scan: FileScan, openParenAt: Int
    ) -> (paren: NSRange, trailingClosure: NSRange?)? {
        guard let paren = matchedRange(
            scan: scan, openAt: openParenAt, open: 0x28, close: 0x29
        ) else { return nil }
        var i = paren.location + paren.length
        while i < scan.units.count,
              scan.units[i] == 0x20 || scan.units[i] == 0x09
                || scan.units[i] == 0x0A {
            i += 1
        }
        var trailing: NSRange?
        if i < scan.units.count, scan.units[i] == 0x7B {
            trailing = matchedRange(
                scan: scan, openAt: i, open: 0x7B, close: 0x7D
            )
        }
        return (paren, trailing)
    }

    /// 段内 `label: { … }` 形式的闭包范围（block: / receiveValue:）。
    func labeledClosure(
        scan: FileScan, in range: NSRange, label: String
    ) -> NSRange? {
        let text = scan.text(range)
        let pattern = "\\b" + label + "\\s*:\\s*\\{"
        guard let match = regexMatches(pattern, in: text).first
        else { return nil }
        let braceAt = range.location + match.range.location
            + match.range.length - 1
        return matchedRange(scan: scan, openAt: braceAt, open: 0x7B, close: 0x7D)
    }

    // MARK: 存储闭包捕获 self

    mutating func closureFindings() -> [MXMemoryFinding] {
        var findings: [MXMemoryFinding] = []
        let byOwner = propsByOwner

        // lazy var handler = { self… }：初始化器闭包存进自己。
        for prop in props where prop.isClosure && prop.isLazy
            && prop.strength != .staticStrong {
            guard let owner = nodes.first(where: { $0.id == prop.ownerID }),
                  owner.kind == .class || owner.kind == .actor
            else { continue }
            let info = captureInfo(text: prop.initializerText)
            guard info.usesSelf || info.unownedSelf, !info.weakSelf
            else { continue }
            findings.append(MXMemoryFinding(
                kind: info.unownedSelf ? .unownedCapture
                    : .closureCapturesSelf,
                severity: info.unownedSelf ? .info : .warning,
                confidence: .likely,
                subject: prop.ownerName, propertyName: prop.name,
                filePath: prop.filePath, line: prop.line,
                nameRange: prop.nameRange
            ))
        }

        // 赋值形态：self.handler = {…} / handler = {…} /
        // child.onTap = {…}（child 被强持有时成环）。
        let pattern = "(?:\\b(self)\\s*\\.\\s*)?"
            + "([A-Za-z_][A-Za-z0-9_]*)"
            + "(?:\\s*\\.\\s*([A-Za-z_][A-Za-z0-9_]*))?"
            + "\\s*=(?!=)\\s*\\{"
        for file in files {
            guard let scan = scans[file.path] else { continue }
            for match in regexMatches(pattern, in: scan.masked) {
                let prefix = linePrefix(scan: scan, before: match.range.location)
                let trimmedPrefix = prefix
                    .trimmingCharacters(in: .whitespaces)
                // 类型标注后的 = {（var h: () -> Void = {）与
                // 声明初始化（let f = {）不在这里处理。
                if trimmedPrefix.hasSuffix(":")
                    || trimmedPrefix.hasSuffix(">")
                    || trimmedPrefix.hasSuffix("let")
                    || trimmedPrefix.hasSuffix("var") {
                    continue
                }
                guard let body = enclosingBody(
                    filePath: file.path, offset: match.range.location
                ), isReferenceOwner(body) else { continue }
                let braceAt = match.range.location + match.range.length - 1
                guard let closureRange = matchedRange(
                    scan: scan, openAt: braceAt, open: 0x7B, close: 0x7D
                ) else { continue }
                let info = captureInfo(scan: scan, closureRange: closureRange)
                guard info.usesSelf || info.unownedSelf, !info.weakSelf
                else { continue }

                let hasSelfPrefix = match.range(at: 1).location != NSNotFound
                let first = scan.text(match.range(at: 2))
                let secondRange = match.range(at: 3)
                let ownerProps = byOwner[body.ownerID] ?? []
                let confidence: MXMemoryConfidence =
                    body.kind == nil ? .possible : .likely

                if info.unownedSelf {
                    // 与强捕获同一存储口径：存哪了不知道的不报。
                    let stored: Bool
                    if secondRange.location != NSNotFound {
                        if let rootProp = ownerProps.first(where: {
                            $0.name == first
                        }) {
                            stored = rootProp.strength == .strong
                                || rootProp.strength == .staticStrong
                        } else {
                            stored = first.first?.isUppercase ?? false
                        }
                    } else if hasSelfPrefix {
                        stored = true
                    } else {
                        stored = ownerProps.contains {
                            $0.name == first && $0.isClosure
                        }
                    }
                    guard stored else { continue }
                    let propName = secondRange.location != NSNotFound
                        ? scan.text(secondRange) : first
                    findings.append(MXMemoryFinding(
                        kind: .unownedCapture, severity: .info,
                        confidence: confidence,
                        subject: body.ownerName, propertyName: propName,
                        filePath: file.path,
                        line: scan.line(forOffset: match.range.location),
                        nameRange: secondRange.location != NSNotFound
                            ? secondRange : match.range(at: 2)
                    ))
                    continue
                }

                if secondRange.location != NSNotFound {
                    // root.prop = { self… }
                    let root = first
                    let propName = scan.text(secondRange)
                    if let rootProp = ownerProps.first(where: {
                        $0.name == root
                    }) {
                        // 子对象被 weak/非拥有持有时环已断。
                        guard rootProp.strength == .strong
                            || rootProp.strength == .staticStrong
                        else { continue }
                        findings.append(MXMemoryFinding(
                            kind: .closureCapturesSelfViaChild,
                            severity: .warning, confidence: confidence,
                            subject: "\(body.ownerName) → \(root) → "
                                + "\(propName) → \(body.ownerName)",
                            propertyName: propName,
                            filePath: file.path,
                            line: scan.line(forOffset: match.range.location),
                            nameRange: secondRange
                        ))
                    } else if let head = root.first, head.isUppercase {
                        // Type.handler = { self… }：存进静态/全局。
                        findings.append(MXMemoryFinding(
                            kind: .closureCapturesSelfViaChild,
                            severity: .warning, confidence: .possible,
                            subject: "\(root).\(propName) → \(body.ownerName)",
                            propertyName: propName,
                            filePath: file.path,
                            line: scan.line(forOffset: match.range.location),
                            nameRange: secondRange
                        ))
                    }
                    // root 是局部变量/参数：存哪了不知道，不猜。
                } else if hasSelfPrefix {
                    findings.append(MXMemoryFinding(
                        kind: .closureCapturesSelf,
                        severity: .warning, confidence: confidence,
                        subject: body.ownerName, propertyName: first,
                        filePath: file.path,
                        line: scan.line(forOffset: match.range.location),
                        nameRange: match.range(at: 2)
                    ))
                } else {
                    // 裸属性名：须是本类型声明的存储闭包属性，
                    // 否则是局部变量赋值，不猜。
                    guard ownerProps.contains(where: {
                        $0.name == first && $0.isClosure
                    }) else { continue }
                    findings.append(MXMemoryFinding(
                        kind: .closureCapturesSelf,
                        severity: .warning, confidence: confidence,
                        subject: body.ownerName, propertyName: first,
                        filePath: file.path,
                        line: scan.line(forOffset: match.range.location),
                        nameRange: match.range(at: 2)
                    ))
                }
            }
        }
        return findings
    }

    // MARK: 重复 Timer / CADisplayLink

    func timerFindings() -> [MXMemoryFinding] {
        var findings: [MXMemoryFinding] = []
        let byOwner = propsByOwner
        let patterns: [(pattern: String, alwaysRepeats: Bool)] = [
            ("\\bTimer\\s*\\.\\s*scheduledTimer\\b", false),
            ("\\bTimer\\s*\\(", false),
            ("\\bCADisplayLink\\s*\\(", true),
        ]
        for file in files {
            guard let scan = scans[file.path] else { continue }
            for (pattern, alwaysRepeats) in patterns {
                for match in regexMatches(pattern, in: scan.masked) {
                    // 找调用的开括号。
                    var parenAt = match.range.location + match.range.length
                    while parenAt < scan.units.count,
                          scan.units[parenAt] != 0x28 {
                        if scan.units[parenAt] == 0x0A
                            || parenAt - match.range.location > 80 {
                            break
                        }
                        parenAt += 1
                    }
                    guard parenAt < scan.units.count,
                          scan.units[parenAt] == 0x28,
                          let segment = callSegment(
                            scan: scan, openParenAt: parenAt
                          ) else { continue }
                    let segmentText = scan.text(segment.paren)
                    let repeats = alwaysRepeats || !regexMatches(
                        "\\brepeats\\s*:\\s*true\\b", in: segmentText
                    ).isEmpty
                    guard repeats else { continue }
                    let targetSelf = !regexMatches(
                        "\\btarget\\s*:\\s*self\\b", in: segmentText
                    ).isEmpty
                    var closureCaptures = false
                    let closureRange = segment.trailingClosure
                        ?? labeledClosure(
                            scan: scan, in: segment.paren, label: "block"
                        )
                    if let closureRange {
                        let info = captureInfo(
                            scan: scan, closureRange: closureRange
                        )
                        closureCaptures = info.usesSelf && !info.weakSelf
                            && !info.unownedSelf
                    }
                    guard targetSelf || closureCaptures else { continue }
                    guard let body = enclosingBody(
                        filePath: file.path, offset: match.range.location
                    ), isReferenceOwner(body) else { continue }
                    let prefix = linePrefix(
                        scan: scan, before: match.range.location
                    )
                    let target = assignmentTarget(in: prefix)
                    let stored = target.map { name in
                        (byOwner[body.ownerID] ?? []).contains {
                            $0.name == name
                        }
                    } ?? false
                    findings.append(MXMemoryFinding(
                        kind: .repeatingTimer, severity: .warning,
                        confidence: stored && body.kind != nil
                            ? .likely : .possible,
                        subject: body.ownerName,
                        propertyName: stored ? target : nil,
                        filePath: file.path,
                        line: scan.line(forOffset: match.range.location),
                        nameRange: match.range
                    ))
                }
            }
        }
        return findings
    }

    // MARK: NotificationCenter 闭包观察者

    func notificationFindings() -> [MXMemoryFinding] {
        var findings: [MXMemoryFinding] = []
        for file in files {
            guard let scan = scans[file.path] else { continue }
            for match in regexMatches(
                "\\baddObserver\\s*\\(", in: scan.masked
            ) {
                let parenAt = match.range.location + match.range.length - 1
                guard let segment = callSegment(
                    scan: scan, openParenAt: parenAt
                ) else { continue }
                // 闭包版才有 forName:；selector 版中心不持有观察者。
                guard scan.text(segment.paren).contains("forName")
                else { continue }
                let closureRange = segment.trailingClosure
                    ?? labeledClosure(
                        scan: scan, in: segment.paren, label: "block"
                    )
                guard let closureRange else { continue }
                let info = captureInfo(scan: scan, closureRange: closureRange)
                guard info.usesSelf || info.unownedSelf, !info.weakSelf
                else { continue }
                guard let body = enclosingBody(
                    filePath: file.path, offset: match.range.location
                ), isReferenceOwner(body) else { continue }
                findings.append(MXMemoryFinding(
                    kind: info.unownedSelf ? .unownedCapture
                        : .notificationObserver,
                    severity: info.unownedSelf ? .info : .warning,
                    confidence: body.kind == nil ? .possible : .likely,
                    subject: body.ownerName, propertyName: nil,
                    filePath: file.path,
                    line: scan.line(forOffset: match.range.location),
                    nameRange: match.range
                ))
            }
        }
        return findings
    }

    // MARK: Combine sink / assign(to:on:)

    func combineFindings() -> [MXMemoryFinding] {
        var findings: [MXMemoryFinding] = []
        let byOwner = propsByOwner
        for file in files {
            guard let scan = scans[file.path] else { continue }

            // assign(to:on: self) 强持有目标。
            for match in regexMatches(
                "\\.\\s*assign\\s*\\(", in: scan.masked
            ) {
                let parenAt = match.range.location + match.range.length - 1
                guard let segment = callSegment(
                    scan: scan, openParenAt: parenAt
                ) else { continue }
                guard !regexMatches(
                    "\\bon\\s*:\\s*self\\b", in: scan.text(segment.paren)
                ).isEmpty else { continue }
                guard let body = enclosingBody(
                    filePath: file.path, offset: match.range.location
                ), isReferenceOwner(body) else { continue }
                findings.append(MXMemoryFinding(
                    kind: .combineAssignOn, severity: .warning,
                    confidence: body.kind == nil ? .possible : .likely,
                    subject: body.ownerName, propertyName: nil,
                    filePath: file.path,
                    line: scan.line(forOffset: match.range.location),
                    nameRange: match.range
                ))
            }

            // sink { self… } 且订阅被存起来才成环；不存的
            // AnyCancellable 立即释放、订阅取消，不报。
            for match in regexMatches(
                "\\.\\s*sink\\s*(\\(|\\{)", in: scan.masked
            ) {
                let opener = scan.text(match.range(at: 1))
                let openerAt = match.range.location + match.range.length - 1
                var closureRange: NSRange?
                var segmentEnd = match.range.location + match.range.length
                if opener == "{" {
                    closureRange = matchedRange(
                        scan: scan, openAt: openerAt, open: 0x7B, close: 0x7D
                    )
                    if let closureRange {
                        segmentEnd = closureRange.location
                            + closureRange.length
                    }
                } else if let segment = callSegment(
                    scan: scan, openParenAt: openerAt
                ) {
                    segmentEnd = segment.paren.location
                        + segment.paren.length
                    closureRange = labeledClosure(
                        scan: scan, in: segment.paren, label: "receiveValue"
                    ) ?? labeledClosure(
                        scan: scan, in: segment.paren,
                        label: "receiveCompletion"
                    )
                    if closureRange == nil {
                        let braceRange = (scan.text(segment.paren)
                            as NSString).range(of: "{")
                        if braceRange.location != NSNotFound {
                            closureRange = matchedRange(
                                scan: scan,
                                openAt: segment.paren.location
                                    + braceRange.location,
                                open: 0x7B, close: 0x7D
                            )
                        }
                    }
                }
                guard let closureRange else { continue }
                let info = captureInfo(scan: scan, closureRange: closureRange)
                guard info.usesSelf || info.unownedSelf, !info.weakSelf
                else { continue }
                guard let body = enclosingBody(
                    filePath: file.path, offset: match.range.location
                ), isReferenceOwner(body) else { continue }

                let after = scan.text(
                    from: segmentEnd,
                    to: min(scan.units.count, segmentEnd + 200)
                )
                let prefix = linePrefix(
                    scan: scan, before: match.range.location
                )
                let target = assignmentTarget(in: prefix)
                let storedInProperty = target.map { name in
                    (byOwner[body.ownerID] ?? []).contains { $0.name == name }
                } ?? false
                // .store 须紧跟订阅（链式调用），后面语句里的
                // store 不算这一条的存储。
                let stored = !regexMatches(
                    "^\\s*\\.store\\(in\\s*:", in: after
                ).isEmpty
                    || prefix.contains(".insert(")
                    || storedInProperty
                guard stored else { continue }
                findings.append(MXMemoryFinding(
                    kind: info.unownedSelf ? .unownedCapture : .combineSink,
                    severity: info.unownedSelf ? .info : .warning,
                    confidence: body.kind == nil ? .possible : .likely,
                    subject: body.ownerName,
                    propertyName: storedInProperty ? target : nil,
                    filePath: file.path,
                    line: scan.line(forOffset: match.range.location),
                    nameRange: match.range
                ))
            }
        }
        return findings
    }
}

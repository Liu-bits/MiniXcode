import Foundation

// MARK: - 线程检查器提示（纯逻辑，UI 在 ThreadInspectorView）
//
// 这是**静态**线程检查，不是 Xcode 的运行时 Thread Inspector：
// MiniXcode 没有 LLDB 真机调试后端，拿不到运行中进程的线程
// 列表、调用栈与队列状态。这里从项目源码（编辑缓冲，未保存
// 也算）扫描并发形态——@MainActor / actor / Task / 队列 / 锁 /
// @Published·@State——先给一份「并发形态清单」，再对经典线程
// 问题给出提示：
//
// - 主线程上 DispatchQueue.main.sync（死锁）、后台/actor 里
//   改 UI 或 @Published/@State、MainActor.assumeIsolated 用在
//   非主线程上下文；
// - 主线程阻塞：Thread.sleep / 信号量 wait / 同步读文件 /
//   RunLoop.run；async 上下文里 sleep / 信号量 wait 占住
//   协作线程池；持锁跨 await；
// - 全局/静态可变状态（数据竞争温床）、@unchecked Sendable
//   类型里有可变存储又没有锁、Task.detached 丢隔离与取消、
//   裸 Thread。
//
// 上下文判定：花括号作用域栈 + 头部形态分类。@MainActor 类型/
// 函数、DispatchQueue.main.async、MainActor.run、SwiftUI View /
// UIViewController 类型体判主线程；Task.detached、
// DispatchQueue.global/自定义队列 .async、URLSession 完成回调
// 判后台；actor 体判 actor 隔离；nonisolated 单独一档；
// Task { } 继承外层隔离；认不出的闭包判「未知」且不报 UI 类
// 提示（宁可漏报，不拿猜测吓人）。
//
// 诚实边界：本地正则 + 作用域栈，无类型推断与语义分析。
// 同名局部变量可能冒充 @Published 属性、模型对象的 .text=
// 可能被当成 UI 赋值，所以这类提示把握程度标「有可能」；
// 跨函数/跨文件调用链推不出的上下文一律未知。提示是静态
// 线索，运行时是否真出问题须在 Mac 上用 Xcode Thread
// Inspector / Thread Sanitizer 复核。注释与字符串先等长遮罩
// （SwiftSourceMask），里面的假代码不误报。

/// 静态推断出的执行上下文。
public enum MXThreadContext: String, Equatable, Sendable {
    case main
    case background
    case actor
    case nonisolated
    case unknown

    public func title(chinese: Bool) -> String {
        switch self {
        case .main: return chinese ? "主线程" : "Main thread"
        case .background: return chinese ? "后台" : "Background"
        case .actor: return chinese ? "actor 隔离" : "Actor-isolated"
        case .nonisolated: return "nonisolated"
        case .unknown: return chinese ? "未知上下文" : "Unknown context"
        }
    }

    public var systemImage: String {
        switch self {
        case .main: return "house.fill"
        case .background: return "arrow.triangle.branch"
        case .actor: return "shield.fill"
        case .nonisolated: return "arrow.up.left.and.arrow.down.right"
        case .unknown: return "questionmark.circle"
        }
    }

    /// 明确不在主线程（UI/@Published 提示的触发档）。
    public var isOffMain: Bool {
        self == .background || self == .actor
    }
}

/// 并发形态清单里的一类形态。
public enum MXThreadSiteKind: String, Equatable, Sendable {
    case mainActor
    case actor
    case task
    case detachedTask
    case mainQueue
    case globalQueue
    case customQueue
    case lock
    case semaphore
    case published
    case state

    public func title(chinese: Bool) -> String {
        switch self {
        case .mainActor: return "@MainActor"
        case .actor: return "actor"
        case .task: return "Task"
        case .detachedTask: return "Task.detached"
        case .mainQueue:
            return chinese ? "主队列" : "Main queue"
        case .globalQueue:
            return chinese ? "全局队列" : "Global queue"
        case .customQueue:
            return chinese ? "自定义队列" : "Custom queue"
        case .lock: return chinese ? "锁" : "Lock"
        case .semaphore:
            return chinese ? "信号量" : "Semaphore"
        case .published: return "@Published"
        case .state: return "@State/@Binding"
        }
    }

    public var systemImage: String {
        switch self {
        case .mainActor: return "house"
        case .actor: return "shield"
        case .task, .detachedTask: return "arrow.triangle.branch"
        case .mainQueue, .globalQueue, .customQueue:
            return "list.bullet.rectangle"
        case .lock: return "lock"
        case .semaphore: return "hand.raised"
        case .published, .state: return "megaphone"
        }
    }
}

/// 清单里的一处并发形态（点按跳源码）。
public struct MXThreadSite: Identifiable, Equatable, Sendable {
    public var kind: MXThreadSiteKind
    public var subject: String
    public var context: MXThreadContext
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(kind.rawValue):\(filePath):\(nameRange.location):\(subject)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }
}

public enum MXThreadSeverity: String, Equatable, Sendable {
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

/// 静态判断把握：likely 形态完整命中，possible 有一环靠推断
/// （上下文未知、同名变量、接收者类型不明）。
public enum MXThreadConfidence: String, Equatable, Sendable {
    case likely
    case possible

    public func title(chinese: Bool) -> String {
        switch self {
        case .likely: return chinese ? "很可能" : "Likely"
        case .possible: return chinese ? "有可能" : "Possible"
        }
    }
}

/// 线程提示种类。
public enum MXThreadFindingKind: String, Equatable, Sendable {
    case mainQueueSync
    case uiOffMain
    case publishedOffMain
    case blockingMain
    case blockingAsync
    case lockAcrossAwait
    case detachedTask
    case globalMutableState
    case uncheckedSendable
    case assumeIsolatedOffMain
    case rawThread
    case globalQueueSync

    public var systemImage: String {
        switch self {
        case .mainQueueSync, .globalQueueSync:
            return "arrow.triangle.2.circlepath"
        case .uiOffMain, .publishedOffMain:
            return "exclamationmark.triangle"
        case .blockingMain, .blockingAsync:
            return "hourglass"
        case .lockAcrossAwait:
            return "lock.open"
        case .detachedTask, .rawThread:
            return "arrow.triangle.branch"
        case .globalMutableState, .uncheckedSendable:
            return "exclamationmark.shield"
        case .assumeIsolatedOffMain:
            return "exclamationmark.triangle.fill"
        }
    }
}

/// 一条线程提示。subject 是涉事代码摘要，context 是静态推断的
/// 执行上下文。
public struct MXThreadFinding: Identifiable, Equatable, Sendable {
    public var kind: MXThreadFindingKind
    public var severity: MXThreadSeverity
    public var confidence: MXThreadConfidence
    public var subject: String
    public var context: MXThreadContext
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
        case .mainQueueSync:
            return chinese ? "主队列 sync（死锁风险）"
                : "Main-Queue sync (Deadlock Risk)"
        case .uiOffMain:
            return chinese ? "非主线程改 UI" : "UI Updated Off Main"
        case .publishedOffMain:
            return chinese ? "非主线程改 @Published/@State"
                : "@Published/@State Mutated Off Main"
        case .blockingMain:
            return chinese ? "阻塞主线程" : "Blocking the Main Thread"
        case .blockingAsync:
            return chinese ? "阻塞协作线程池"
                : "Blocking the Cooperative Pool"
        case .lockAcrossAwait:
            return chinese ? "持锁跨 await" : "Lock Held Across await"
        case .detachedTask:
            return "Task.detached"
        case .globalMutableState:
            return chinese ? "全局/静态可变状态"
                : "Global/Static Mutable State"
        case .uncheckedSendable:
            return "@unchecked Sendable"
        case .assumeIsolatedOffMain:
            return chinese ? "assumeIsolated 不在主线程"
                : "assumeIsolated Off Main"
        case .rawThread:
            return chinese ? "裸 Thread" : "Raw Thread"
        case .globalQueueSync:
            return chinese ? "全局队列 sync"
                : "Global-Queue sync"
        }
    }

    public func detail(chinese: Bool) -> String {
        let ctx = context.title(chinese: chinese)
        switch kind {
        case .mainQueueSync:
            return chinese
                ? "\(subject) 写在\(ctx)上下文：若当前已经在主线程，"
                    + "主队列等自己执行完这块、这块等主队列空出来，"
                    + "直接死锁；不在主线程时也会把调用方堵到主线程"
                    + "忙完为止。"
                : "\(subject) in a \(ctx) context: if this already "
                    + "runs on the main thread it deadlocks outright; "
                    + "otherwise it blocks the caller until the main "
                    + "thread gets to it."
        case .uiOffMain:
            return chinese
                ? "\(subject) 出现在\(ctx)上下文。UIKit/SwiftUI "
                    + "界面只能在主线程改，后台改会触发运行时警告、"
                    + "界面错乱甚至崩溃（若这其实是模型对象属性，"
                    + "可忽略本条）。"
                : "\(subject) appears in a \(ctx) context. UIKit/"
                    + "SwiftUI must be mutated on the main thread; "
                    + "off-main updates warn, glitch or crash (ignore "
                    + "if this is really a model property)."
        case .publishedOffMain:
            return chinese
                ? "\(subject) 在\(ctx)上下文被改。@Published/@State "
                    + "的变更会驱动 SwiftUI 刷新，必须回到主线程；"
                    + "后台发布是经典的「Publishing changes from "
                    + "background threads」警告来源。"
                : "\(subject) is mutated in a \(ctx) context. "
                    + "@Published/@State changes drive SwiftUI and "
                    + "must happen on the main thread — the classic "
                    + "\"publishing from background threads\" warning."
        case .blockingMain:
            return chinese
                ? "\(subject) 写在\(ctx)上下文：若当前在主线程，"
                    + "会把主线程堵住——界面冻结、触摸无响应，"
                    + "堵久了被看门狗杀掉。"
                : "\(subject) in a \(ctx) context: on the main "
                    + "thread this blocks it — frozen UI, dead "
                    + "touches, and the watchdog if it lasts."
        case .blockingAsync:
            return chinese
                ? "\(subject) 写在 async 上下文。协作线程池线程数"
                    + "有限，同步堵住一根会饿死其他任务，严重时"
                    + "整个并发运行时停摆。"
                : "\(subject) in an async context. The cooperative "
                    + "pool has few threads; blocking one starves "
                    + "other tasks and can stall the whole runtime."
        case .lockAcrossAwait:
            return chinese
                ? "\(subject) 上锁后跨过 await 才解锁。挂起期间锁"
                    + "一直被占着，恢复后还可能在另一根线程上解锁；"
                    + "NSLock 在 async 上下文本就不可用（Swift 6 "
                    + "直接报错）。"
                : "\(subject) stays locked across an await. The lock "
                    + "is held while suspended and may be unlocked on "
                    + "a different thread; NSLock is unavailable in "
                    + "async contexts in Swift 6."
        case .detachedTask:
            return chinese
                ? "\(subject) 不继承外层的 actor 隔离、优先级与"
                    + "取消：外层取消了它还跑，里面碰 @MainActor "
                    + "状态要自己切回去。多数情况普通 Task { } 就够。"
                : "\(subject) inherits no isolation, priority or "
                    + "cancellation: it keeps running after the parent "
                    + "cancels, and must hop back for @MainActor state "
                    + "itself. Plain Task { } usually suffices."
        case .globalMutableState:
            return chinese
                ? "\(subject) 没有隔离保护，任何线程都能读写："
                    + "并发读写就是数据竞争（Thread Sanitizer 会报）。"
                    + "Swift 6 严格并发下全局可变状态必须隔离或标 "
                    + "nonisolated(unsafe) 并自证安全。"
                : "\(subject) has no isolation; any thread can read "
                    + "or write it concurrently — a data race (Thread "
                    + "Sanitizer flags it). Under Swift 6 strict "
                    + "concurrency it must be isolated, or marked "
                    + "nonisolated(unsafe) with proof."
        case .uncheckedSendable:
            return chinese
                ? "\(subject) 标了 @unchecked Sendable，等于向"
                    + "编译器保证「我自己保证线程安全」，但类型里有"
                    + "可变存储且没看到锁/队列保护。保证不成立时"
                    + "就是数据竞争，且编译器不会再提醒。"
                : "\(subject) is @unchecked Sendable — a promise of "
                    + "manual thread safety — yet it has mutable "
                    + "storage and no visible lock/queue. If the "
                    + "promise is wrong, it's a data race the compiler "
                    + "will never flag."
        case .assumeIsolatedOffMain:
            return chinese
                ? "\(subject) 出现在\(ctx)上下文。assumeIsolated "
                    + "是「我保证已在主线程」的断言，保证不成立时"
                    + "运行时直接崩溃，不是警告。"
                : "\(subject) in a \(ctx) context. assumeIsolated "
                    + "asserts \"already on the main actor\"; when that "
                    + "is false it crashes at runtime, not just warns."
        case .rawThread:
            return chinese
                ? "\(subject) 绕过了结构化并发与 GCD：没有取消、"
                    + "没有优先级传播、栈大小要自己管。优先 Task / "
                    + "actor / 队列，确需专用线程（如 RunLoop）再用。"
                : "\(subject) bypasses structured concurrency and "
                    + "GCD: no cancellation, no priority propagation, "
                    + "manual stack sizing. Prefer Task/actor/queues "
                    + "unless a dedicated thread is truly needed."
        case .globalQueueSync:
            return chinese
                ? "\(subject) 同步等全局队列执行：调用方线程被堵，"
                    + "还有优先级反转风险。能 async 就 async，"
                    + "需要结果就 await。"
                : "\(subject) blocks the caller waiting on the "
                    + "global queue, with priority-inversion risk. "
                    + "Prefer async, or await the result."
        }
    }

    public func suggestion(chinese: Bool) -> String {
        switch kind {
        case .mainQueueSync:
            return chinese
                ? "改 DispatchQueue.main.async，或把这段标 "
                    + "@MainActor 并 await；确需同步结果先确认调用方"
                    + "不在主线程。"
                : "Use DispatchQueue.main.async, or mark it "
                    + "@MainActor and await; only sync when the caller "
                    + "is provably off main."
        case .uiOffMain, .publishedOffMain:
            return chinese
                ? "切回主线程再改：await MainActor.run { … }、"
                    + "把函数标 @MainActor，或 Combine 里 "
                    + "receive(on: DispatchQueue.main)。"
                : "Hop back first: await MainActor.run { … }, mark "
                    + "the function @MainActor, or receive(on: "
                    + "DispatchQueue.main) in Combine."
        case .blockingMain:
            return chinese
                ? "挪到后台/actor 里做，结果切回主线程；等待改 "
                    + "Task.sleep / async 等待，别睡主线程。"
                : "Move it to background/an actor and hop back with "
                    + "the result; wait with Task.sleep, not by "
                    + "sleeping the main thread."
        case .blockingAsync:
            return chinese
                ? "改 Task.sleep / withCheckedContinuation / "
                    + "async 信号量，不要同步堵协作线程。"
                : "Use Task.sleep, withCheckedContinuation, or an "
                    + "async semaphore instead of blocking a "
                    + "cooperative thread."
        case .lockAcrossAwait:
            return chinese
                ? "await 前先解锁、恢复后再上锁复查状态；或把"
                    + "共享状态搬进 actor，让隔离代替锁。"
                : "Unlock before the await and re-check state after; "
                    + "or move the shared state into an actor."
        case .detachedTask:
            return chinese
                ? "确认真的需要脱离隔离与取消；不需要就改普通 "
                    + "Task { }，需要后台算力用 actor 或 "
                    + "Task(priority:)。"
                : "Confirm you really need to escape isolation and "
                    + "cancellation; otherwise plain Task { }, an actor, "
                    + "or Task(priority:)."
        case .globalMutableState:
            return chinese
                ? "搬进 actor 或标 @MainActor；只读就改 let；"
                    + "确已用锁保护再标 nonisolated(unsafe) 并写清"
                    + "理由。"
                : "Move it into an actor or mark @MainActor; make it "
                    + "let if read-only; nonisolated(unsafe) only with "
                    + "real locking and a written reason."
        case .uncheckedSendable:
            return chinese
                ? "加锁/串行队列保护全部可变状态，或改成 actor / "
                    + "不可变值类型后去掉 @unchecked。"
                : "Guard all mutable state with a lock/serial queue, "
                    + "or become an actor/immutable value and drop "
                    + "@unchecked."
        case .assumeIsolatedOffMain:
            return chinese
                ? "改 await MainActor.run { … } 真切换；"
                    + "assumeIsolated 只留给能证明已在主线程的"
                    + "同步回调。"
                : "Use await MainActor.run { … } to actually hop; "
                    + "keep assumeIsolated for provably-on-main "
                    + "synchronous callbacks."
        case .rawThread:
            return chinese
                ? "改 Task / actor / DispatchQueue；必须专用线程时"
                    + "写清原因并处理好退出与取消。"
                : "Use Task/actor/DispatchQueue; if a dedicated "
                    + "thread is required, document why and handle "
                    + "exit/cancellation."
        case .globalQueueSync:
            return chinese
                ? "改 async 派发或 async/await 取结果，避免同步"
                    + "等待。"
                : "Dispatch async or await the result instead of "
                    + "waiting synchronously."
        }
    }
}

/// 一次扫描的完整结果：形态清单、提示与计数。
public struct MXThreadInspectorReport: Equatable, Sendable {
    public var sites: [MXThreadSite] = []
    public var findings: [MXThreadFinding] = []
    /// 参与扫描的 Swift 文件数。
    public var scannedFileCount: Int = 0

    public init() {}

    public var warningCount: Int {
        findings.filter { $0.severity == .warning }.count
    }

    public func siteCount(_ kind: MXThreadSiteKind) -> Int {
        sites.filter { $0.kind == kind }.count
    }

    public var queueCount: Int {
        siteCount(.mainQueue) + siteCount(.globalQueue)
            + siteCount(.customQueue)
    }

    public var taskCount: Int {
        siteCount(.task) + siteCount(.detachedTask)
    }

    /// 可复制的文本报告（与界面同一份数据）。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode 线程检查器提示（静态分析，非运行时线程检查器）"
            : "MiniXcode Thread Inspector Hints "
                + "(static analysis, not a runtime thread inspector)")
        lines.append(chinese
            ? "扫描 \(scannedFileCount) 个 Swift 文件 · "
                + "@MainActor \(siteCount(.mainActor)) · "
                + "actor \(siteCount(.actor)) · Task \(taskCount)"
                + "（detached \(siteCount(.detachedTask))）· "
                + "队列 \(queueCount) · 锁 \(siteCount(.lock)) · "
                + "信号量 \(siteCount(.semaphore)) · "
                + "@Published \(siteCount(.published)) · "
                + "@State/@Binding \(siteCount(.state))"
            : "Scanned \(scannedFileCount) Swift files · "
                + "@MainActor \(siteCount(.mainActor)) · "
                + "actors \(siteCount(.actor)) · Tasks \(taskCount) "
                + "(detached \(siteCount(.detachedTask))) · "
                + "queues \(queueCount) · locks \(siteCount(.lock)) · "
                + "semaphores \(siteCount(.semaphore)) · "
                + "@Published \(siteCount(.published)) · "
                + "@State/@Binding \(siteCount(.state))")
        lines.append("")
        lines.append(chinese ? "提示（\(findings.count)）"
                              : "Findings (\(findings.count))")
        if findings.isEmpty {
            lines.append(chinese
                ? "未发现已知线程问题形态（静态扫描不保证运行时"
                    + "无数据竞争，须 Thread Sanitizer 复核）。"
                : "No known threading shapes found (static scan "
                    + "cannot prove the runtime race-free; verify "
                    + "with Thread Sanitizer).")
        }
        for finding in findings {
            lines.append("- [\(finding.severity.title(chinese: chinese))·"
                + "\(finding.confidence.title(chinese: chinese))] "
                + "\(finding.title(chinese: chinese))："
                + "\(finding.subject)"
                + "（\(finding.context.title(chinese: chinese))，"
                + "\(finding.locationText)）")
            lines.append("  \(finding.detail(chinese: chinese))")
            lines.append("  \(chinese ? "建议" : "Fix")："
                + finding.suggestion(chinese: chinese))
        }
        lines.append("")
        lines.append(chinese ? "并发形态清单" : "Concurrency Sites")
        if sites.isEmpty {
            lines.append(chinese
                ? "未发现 @MainActor/actor/Task/队列/锁等并发形态。"
                : "No @MainActor/actor/Task/queue/lock sites found.")
        }
        for site in sites {
            lines.append("- [\(site.kind.title(chinese: chinese))] "
                + "\(site.subject)"
                + "（\(site.context.title(chinese: chinese))，"
                + "\(site.locationText)）")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 分析器

public enum MXThreadInspector {

    /// 扫描项目文件快照（未保存编辑也算），返回形态清单与提示。
    /// 只看 .swift（无扩展名也尝试，与符号索引同一口径）。
    public static func analyze(
        files: [ProjectFileSnapshot]
    ) -> MXThreadInspectorReport {
        var worker = Worker(files: files)
        return worker.run()
    }
}

// MARK: 内部工作结构

private struct ThreadFileScan {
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

    func lineStart(forOffset offset: Int) -> Int {
        lineStarts[line(forOffset: offset) - 1]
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

private struct RegexHit {
    var range: NSRange
    var groups: [String?]
    var groupRanges: [NSRange]
    var text: String
}

private func regexHits(
    _ pattern: String, in scan: ThreadFileScan,
    caseInsensitive: Bool = false
) -> [RegexHit] {
    let options: NSRegularExpression.Options =
        caseInsensitive ? [.caseInsensitive] : []
    guard let regex = try? NSRegularExpression(
        pattern: pattern, options: options
    ) else { return [] }
    let full = NSRange(location: 0, length: scan.ns.length)
    return regex.matches(in: scan.masked, range: full).map { match in
        var groups: [String?] = []
        var ranges: [NSRange] = []
        for index in 0..<match.numberOfRanges {
            let range = match.range(at: index)
            ranges.append(range)
            groups.append(
                range.location == NSNotFound ? nil : scan.text(range)
            )
        }
        return RegexHit(
            range: match.range, groups: groups,
            groupRanges: ranges, text: scan.text(match.range)
        )
    }
}

private func firstRegexHit(
    _ pattern: String, in text: String
) -> (groups: [String?], range: NSRange)? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else {
        return nil
    }
    let ns = text as NSString
    guard let match = regex.firstMatch(
        in: text, range: NSRange(location: 0, length: ns.length)
    ) else { return nil }
    var groups: [String?] = []
    for index in 0..<match.numberOfRanges {
        let range = match.range(at: index)
        groups.append(
            range.location == NSNotFound ? nil : ns.substring(with: range)
        )
    }
    return (groups, match.range)
}

private func collapsed(_ text: String, limit: Int = 80) -> String {
    let joined = text
        .split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
    if joined.count <= limit { return joined }
    return String(joined.prefix(limit)) + "…"
}

/// 花括号作用域。context 是本层有效执行上下文；typeName/
/// typeContext 是最近外层类型（成员函数靠它继承隔离）；
/// isAsync 表示协作线程池 async 上下文（async 函数 / Task）；
/// functionID 区分函数/闭包（持锁跨 await 按它分组）。
private struct ThreadScope {
    var context: MXThreadContext
    var typeName: String?
    var typeKind: String?
    var typeContext: MXThreadContext?
    var isType: Bool = false
    var isAsync: Bool = false
    var isDefer: Bool = false
    var functionID: Int?
}

private enum ThreadEventKind {
    case site(MXThreadSiteKind, contextOverride: MXThreadContext?)
    case finding(MXThreadFindingKind)
    case blocking(subjectIsWait: Bool)
    case staticVar(name: String)
    case topLevelVarCandidate(name: String)
    case lockCall
    case unlockCall
    case awaitKeyword
}

private struct ThreadEvent {
    var kind: ThreadEventKind
    var subject: String
    var range: NSRange
}

private struct Worker {
    var files: [ProjectFileSnapshot]
    var scans: [ThreadFileScan] = []
    /// 类型名 → 隔离（@MainActor / actor / View·UIViewController），
    /// extension 靠它对回原类型。
    var typeIsolation: [String: MXThreadContext] = [:]
    /// @Published 属性名集合（跨文件，赋值提示用）。
    var publishedNames: Set<String> = []
    /// @State/@Binding 等 SwiftUI 状态名集合。
    var stateNames: Set<String> = []
    /// DispatchSemaphore / DispatchGroup 变量名（wait 判定用）。
    var waitableNames: Set<String> = []

    init(files: [ProjectFileSnapshot]) {
        self.files = files.filter { SymbolIndex.isSwiftPath($0.path) }
        self.scans = self.files.map {
            ThreadFileScan(path: $0.path, content: $0.content)
        }
    }

    mutating func run() -> MXThreadInspectorReport {
        collectDeclarations()
        var report = MXThreadInspectorReport()
        report.scannedFileCount = files.count
        for scan in scans {
            let result = scanFile(scan)
            report.sites.append(contentsOf: result.sites)
            report.findings.append(contentsOf: result.findings)
        }
        report.sites = dedupeSites(report.sites).sorted {
            ($0.filePath, $0.line, $0.kind.rawValue, $0.subject)
                < ($1.filePath, $1.line, $1.kind.rawValue, $1.subject)
        }
        report.findings.sort {
            ($0.severity.sortOrder, $0.filePath, $0.line,
             $0.kind.rawValue, $0.subject)
                < ($1.severity.sortOrder, $1.filePath, $1.line,
                   $1.kind.rawValue, $1.subject)
        }
        return report
    }

    private func dedupeSites(_ sites: [MXThreadSite]) -> [MXThreadSite] {
        var seen: Set<String> = []
        return sites.filter { seen.insert($0.id).inserted }
    }

    // MARK: 预扫描：类型隔离 / 状态属性 / 可 wait 变量

    private mutating func collectDeclarations() {
        for scan in scans {
            for hit in regexHits(
                "@MainActor\\b\\s*(?:(?:private|public|internal|"
                    + "fileprivate|final|open)\\s+|"
                    + "@\\w+(?:\\([^)]*\\))?\\s+)*"
                    + "(class|struct|enum|extension)\\s+"
                    + "([A-Za-z_][A-Za-z0-9_]*)",
                in: scan
            ) {
                if let name = hit.groups[2] {
                    typeIsolation[name] = .main
                }
            }
            for hit in regexHits(
                "\\bactor\\s+([A-Za-z_][A-Za-z0-9_]*)", in: scan
            ) {
                if let name = hit.groups[1] {
                    typeIsolation[name] = .actor
                }
            }
            for hit in regexHits(
                "\\b(?:struct|class|enum)\\s+"
                    + "([A-Za-z_][A-Za-z0-9_]*)\\s*:[^\\{]{0,120}?"
                    + "\\b(View|App|UIViewController|UIView|"
                    + "UIResponder)\\b",
                in: scan
            ) {
                if let name = hit.groups[1],
                   typeIsolation[name] == nil {
                    typeIsolation[name] = .main
                }
            }
            for hit in regexHits(
                "@Published\\b(?:\\([^)]*\\))?\\s+"
                    + "(?:(?:private|public|internal|fileprivate|"
                    + "final)\\s+)*(?:var|let)\\s+"
                    + "([A-Za-z_][A-Za-z0-9_]*)",
                in: scan
            ) {
                if let name = hit.groups[1] { publishedNames.insert(name) }
            }
            for hit in regexHits(
                "@(?:State|Binding|StateObject|ObservedObject|"
                    + "EnvironmentObject|AppStorage|SceneStorage)\\b"
                    + "(?:\\([^)]*\\))?\\s+"
                    + "(?:(?:private|public|internal|fileprivate)\\s+)*"
                    + "(?:var|let)\\s+([A-Za-z_][A-Za-z0-9_]*)",
                in: scan
            ) {
                if let name = hit.groups[1] { stateNames.insert(name) }
            }
            for hit in regexHits(
                "\\b(?:let|var)\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*"
                    + "(?::[^=\\n]+)?=\\s*Dispatch(?:Semaphore|Group)\\b",
                in: scan
            ) {
                if let name = hit.groups[1] { waitableNames.insert(name) }
            }
        }
    }

    // MARK: 单文件扫描

    private func scanFile(
        _ scan: ThreadFileScan
    ) -> (sites: [MXThreadSite], findings: [MXThreadFinding]) {
        var eventsByOffset: [Int: [ThreadEvent]] = [:]
        func add(
            _ kind: ThreadEventKind, subject: String, range: NSRange
        ) {
            eventsByOffset[range.location, default: []].append(
                ThreadEvent(kind: kind, subject: subject, range: range)
            )
        }

        collectSiteEvents(scan, add: add)
        collectFindingEvents(scan, add: add)

        var sites: [MXThreadSite] = []
        var findings: [MXThreadFinding] = []
        findings.append(contentsOf: uncheckedSendableFindings(scan))

        var stack: [ThreadScope] = []
        var segmentStart = 0
        var nextFunctionID = 1
        // 持锁状态按函数/闭包分组：functionID → (层数, 锁摘要, 锁区间)
        var lockState: [Int: (depth: Int, subject: String,
                              range: NSRange, reported: Bool)] = [:]

        func currentContext() -> MXThreadContext {
            stack.last?.context ?? .unknown
        }

        func appendFinding(
            _ kind: MXThreadFindingKind,
            _ severity: MXThreadSeverity,
            _ confidence: MXThreadConfidence,
            subject: String, range: NSRange,
            context: MXThreadContext? = nil
        ) {
            findings.append(MXThreadFinding(
                kind: kind, severity: severity, confidence: confidence,
                subject: subject, context: context ?? currentContext(),
                filePath: scan.path,
                line: scan.line(forOffset: range.location),
                nameRange: range
            ))
        }

        var index = 0
        while index < scan.units.count {
            let unit = scan.units[index]
            if unit == 0x7B { // {
                let header = scan.text(from: segmentStart, to: index)
                stack.append(makeScope(
                    header: header, parent: stack.last,
                    nextFunctionID: &nextFunctionID
                ))
                segmentStart = index + 1
                index += 1
                continue
            }
            if unit == 0x7D { // }
                if !stack.isEmpty { stack.removeLast() }
                segmentStart = index + 1
                index += 1
                continue
            }
            if unit == 0x3B { // ;
                segmentStart = index + 1
            }
            if let events = eventsByOffset[index] {
                for event in events {
                    handle(
                        event, scan: scan, stack: stack,
                        lockState: &lockState,
                        appendSite: { sites.append($0) },
                        appendFinding: appendFinding
                    )
                }
            }
            index += 1
        }
        return (sites, findings)
    }

    // MARK: 事件收集

    private func collectSiteEvents(
        _ scan: ThreadFileScan,
        add: (ThreadEventKind, String, NSRange) -> Void
    ) {
        for hit in regexHits("@MainActor\\b", in: scan) {
            let lookahead = scan.text(
                from: hit.range.location,
                to: min(scan.ns.length, hit.range.location + 120)
            )
            var subject = "@MainActor"
            if let decl = firstRegexHit(
                "\\b(class|struct|enum|actor|protocol|extension|"
                    + "func|var|let|init)\\s*([A-Za-z_][A-Za-z0-9_]*)?",
                in: lookahead
            ), let keyword = decl.groups[1] {
                if let name = decl.groups[2] {
                    subject = "@MainActor \(keyword) \(name)"
                } else {
                    subject = "@MainActor \(keyword)"
                }
            }
            add(.site(.mainActor, contextOverride: .main),
                subject, hit.range)
        }
        for hit in regexHits(
            "\\bactor\\s+([A-Za-z_][A-Za-z0-9_]*)", in: scan
        ) {
            add(.site(.actor, contextOverride: .actor),
                "actor \(hit.groups[1] ?? "")", hit.range)
        }
        for hit in regexHits("\\bTask\\.detached\\b", in: scan) {
            add(.site(.detachedTask, contextOverride: .background),
                "Task.detached", hit.range)
        }
        for hit in regexHits(
            "\\bTask\\s*(?:\\([^)]*\\))?\\s*\\{", in: scan
        ) {
            add(.site(.task, contextOverride: nil),
                collapsed(hit.text), hit.range)
        }
        for hit in regexHits("DispatchQueue\\.main\\b", in: scan) {
            add(.site(.mainQueue, contextOverride: nil),
                "DispatchQueue.main", hit.range)
        }
        for hit in regexHits("DispatchQueue\\.global\\b", in: scan) {
            add(.site(.globalQueue, contextOverride: nil),
                "DispatchQueue.global", hit.range)
        }
        for hit in regexHits(
            "DispatchQueue\\s*\\(\\s*label\\s*:", in: scan
        ) {
            add(.site(.customQueue, contextOverride: nil),
                "DispatchQueue(label:…)", hit.range)
        }
        for hit in regexHits(
            "\\b(NSLock|NSRecursiveLock|OSAllocatedUnfairLock|"
                + "os_unfair_lock)\\b",
            in: scan
        ) {
            add(.site(.lock, contextOverride: nil),
                hit.groups[1] ?? hit.text, hit.range)
        }
        for hit in regexHits("\\bDispatchSemaphore\\b", in: scan) {
            add(.site(.semaphore, contextOverride: nil),
                "DispatchSemaphore", hit.range)
        }
        for hit in regexHits(
            "@Published\\b(?:\\([^)]*\\))?\\s+"
                + "(?:(?:private|public|internal|fileprivate|"
                + "final)\\s+)*(?:var|let)\\s+"
                + "([A-Za-z_][A-Za-z0-9_]*)",
            in: scan
        ) {
            add(.site(.published, contextOverride: nil),
                "@Published \(hit.groups[1] ?? "")", hit.range)
        }
        for hit in regexHits(
            "@(State|Binding|StateObject|ObservedObject|"
                + "EnvironmentObject|AppStorage|SceneStorage)\\b"
                + "(?:\\([^)]*\\))?\\s+"
                + "(?:(?:private|public|internal|fileprivate)\\s+)*"
                + "(?:var|let)\\s+([A-Za-z_][A-Za-z0-9_]*)",
            in: scan
        ) {
            add(.site(.state, contextOverride: nil),
                "@\(hit.groups[1] ?? "State") \(hit.groups[2] ?? "")",
                hit.range)
        }
    }

    private func collectFindingEvents(
        _ scan: ThreadFileScan,
        add: (ThreadEventKind, String, NSRange) -> Void
    ) {
        for hit in regexHits(
            "DispatchQueue\\.main\\.sync\\b", in: scan
        ) {
            add(.finding(.mainQueueSync),
                "DispatchQueue.main.sync", hit.range)
        }
        for hit in regexHits(
            "DispatchQueue\\.global\\s*\\([^)]*\\)\\.sync\\b", in: scan
        ) {
            add(.finding(.globalQueueSync),
                collapsed(hit.text), hit.range)
        }
        for hit in regexHits(
            "MainActor\\.assumeIsolated\\b", in: scan
        ) {
            add(.finding(.assumeIsolatedOffMain),
                "MainActor.assumeIsolated", hit.range)
        }
        for hit in regexHits("\\bTask\\.detached\\b", in: scan) {
            add(.finding(.detachedTask), "Task.detached", hit.range)
        }
        for hit in regexHits(
            "\\bThread\\.detachNewThread\\b|\\bThread\\s*\\{|"
                + "\\bThread\\s*\\(\\s*target\\s*:",
            in: scan
        ) {
            add(.finding(.rawThread), collapsed(hit.text), hit.range)
        }

        // 阻塞调用
        let blockingPatterns: [(String, Bool)] = [
            ("\\bThread\\.sleep\\b", false),
            ("(?<![A-Za-z0-9_.])usleep\\s*\\(", false),
            ("(?<![A-Za-z0-9_.])sleep\\s*\\(", false),
            ("\\.waitUntilAllOperationsAreFinished\\s*\\(", true),
            ("\\bRunLoop\\.current\\.run\\b", false),
            ("\\b(?:Data|String)\\s*\\(\\s*contentsOf\\s*:", false),
        ]
        for (pattern, isWait) in blockingPatterns {
            for hit in regexHits(pattern, in: scan) {
                add(.blocking(subjectIsWait: isWait),
                    collapsed(hit.text), hit.range)
            }
        }
        for name in waitableNames.sorted() {
            for hit in regexHits(
                "\\b\(name)\\.wait\\s*\\(", in: scan
            ) {
                add(.blocking(subjectIsWait: true),
                    "\(name).wait", hit.range)
            }
        }
        for hit in regexHits(
            "\\b(semaphore|group|dispatchGroup)\\.wait\\s*\\(",
            in: scan, caseInsensitive: true
        ) {
            // 已按变量名收过的不要重复
            if let name = hit.groups[1], waitableNames.contains(name) {
                continue
            }
            add(.blocking(subjectIsWait: true),
                collapsed(hit.text), hit.range)
        }

        // UI 赋值 / 调用
        let uiProperties = "text|isHidden|isEnabled|alpha|"
            + "backgroundColor|tintColor|isUserInteractionEnabled|"
            + "transform|frame|bounds|center|image|title|"
            + "placeholder|selectedSegmentIndex|contentOffset|"
            + "isOn|progress|isHighlighted|isSelected"
        for hit in regexHits(
            "([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*"
                + "\\.(?:\(uiProperties)))\\s*(?:\\+=|-=|=(?!=))",
            in: scan
        ) {
            add(.finding(.uiOffMain),
                "\(hit.groups[1] ?? hit.text) =", hit.range)
        }
        let uiMethods = "addSubview|insertSubview|"
            + "removeFromSuperview|present|pushViewController|"
            + "popViewController|setNeedsLayout|layoutIfNeeded|"
            + "setNeedsDisplay|reloadData|reloadSections|"
            + "beginUpdates|endUpdates|scrollToRow|selectRow|"
            + "setTitle|setImage|becomeFirstResponder|"
            + "resignFirstResponder"
        for hit in regexHits(
            "([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*"
                + "\\.(?:\(uiMethods)))\\s*\\(",
            in: scan
        ) {
            add(.finding(.uiOffMain),
                "\(hit.groups[1] ?? hit.text)()", hit.range)
        }
        for hit in regexHits(
            "\\bUIApplication\\.shared\\.[A-Za-z_][A-Za-z0-9_]*",
            in: scan
        ) {
            add(.finding(.uiOffMain), hit.text, hit.range)
        }

        // @Published/@State 赋值与集合变更
        for name in publishedNames.union(stateNames).sorted() {
            for hit in regexHits(
                "(?<![A-Za-z0-9_.])(?:self\\.)?\(name)\\s*"
                    + "(?:\\+=|-=|=(?!=))",
                in: scan
            ) {
                add(.finding(.publishedOffMain),
                    "\(name) =", hit.range)
            }
            for hit in regexHits(
                "(?<![A-Za-z0-9_.])(?:self\\.)?\(name)\\."
                    + "(append|insert|removeAll|remove)\\s*\\(",
                in: scan
            ) {
                add(.finding(.publishedOffMain),
                    "\(name).\(hit.groups[1] ?? "append")()",
                    hit.range)
            }
        }
        for hit in regexHits(
            "\\bobjectWillChange\\.send\\s*\\(", in: scan
        ) {
            add(.finding(.publishedOffMain),
                "objectWillChange.send()", hit.range)
        }

        // 全局 / 静态可变状态
        for hit in regexHits(
            "\\b(?:static|class)\\s+var\\s+"
                + "([A-Za-z_][A-Za-z0-9_]*)",
            in: scan
        ) {
            add(.staticVar(name: hit.groups[1] ?? ""),
                collapsed(hit.text), hit.range)
        }
        for hit in regexHits(
            "\\bvar\\s+([A-Za-z_][A-Za-z0-9_]*)", in: scan
        ) {
            add(.topLevelVarCandidate(name: hit.groups[1] ?? ""),
                collapsed(hit.text), hit.range)
        }

        // 锁 / await（持锁跨 await 分组判定）
        for hit in regexHits(
            "([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*)"
                + "\\.lock\\s*\\(\\s*\\)",
            in: scan
        ) {
            add(.lockCall, "\(hit.groups[1] ?? hit.text).lock()",
                hit.range)
        }
        for hit in regexHits(
            "([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*)"
                + "\\.unlock\\s*\\(\\s*\\)",
            in: scan
        ) {
            add(.unlockCall, "\(hit.groups[1] ?? hit.text).unlock()",
                hit.range)
        }
        for hit in regexHits("\\bos_unfair_lock_lock\\b", in: scan) {
            add(.lockCall, "os_unfair_lock_lock", hit.range)
        }
        for hit in regexHits("\\bos_unfair_lock_unlock\\b", in: scan) {
            add(.unlockCall, "os_unfair_lock_unlock", hit.range)
        }
        for hit in regexHits("\\bawait\\b", in: scan) {
            add(.awaitKeyword, "await", hit.range)
        }
    }

    // MARK: @unchecked Sendable（整类型判定，不走作用域栈）

    private func uncheckedSendableFindings(
        _ scan: ThreadFileScan
    ) -> [MXThreadFinding] {
        var findings: [MXThreadFinding] = []
        for hit in regexHits(
            "\\b(class|struct|enum)\\s+([A-Za-z_][A-Za-z0-9_]*)"
                + "[^\\{]{0,160}?@unchecked\\s+Sendable\\b",
            in: scan
        ) {
            guard let name = hit.groups[2] else { continue }
            let afterDecl = hit.range.location + hit.range.length
            guard let brace = scan.units[afterDecl...]
                .firstIndex(of: 0x7B) else { continue }
            var depth = 0
            var end = scan.units.count
            var cursor = brace
            while cursor < scan.units.count {
                if scan.units[cursor] == 0x7B { depth += 1 }
                if scan.units[cursor] == 0x7D {
                    depth -= 1
                    if depth == 0 { end = cursor; break }
                }
                cursor += 1
            }
            let body = scan.text(from: brace, to: end)
            let hasStoredVar = firstRegexHit(
                "\\bvar\\s+[A-Za-z_][A-Za-z0-9_]*\\s*"
                    + "(?::[^=\\{\\n]+)?(?:=|\\n)",
                in: body
            ) != nil
            let hasGuard = body.contains("NSLock")
                || body.contains("NSRecursiveLock")
                || body.contains("os_unfair_lock")
                || body.contains("OSAllocatedUnfairLock")
                || body.contains("DispatchQueue")
            guard hasStoredVar, !hasGuard else { continue }
            findings.append(MXThreadFinding(
                kind: .uncheckedSendable, severity: .warning,
                confidence: .possible,
                subject: "\(name): @unchecked Sendable",
                context: .unknown, filePath: scan.path,
                line: scan.line(forOffset: hit.range.location),
                nameRange: hit.range
            ))
        }
        return findings
    }

    // MARK: 作用域分类

    private func makeScope(
        header: String, parent: ThreadScope?,
        nextFunctionID: inout Int
    ) -> ThreadScope {
        let trimmed = header.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        var scope = ThreadScope(
            context: parent?.context ?? .unknown,
            typeName: parent?.typeName,
            typeKind: parent?.typeKind,
            typeContext: parent?.typeContext,
            isAsync: parent?.isAsync ?? false,
            isDefer: parent?.isDefer ?? false,
            functionID: parent?.functionID
        )

        // 类型声明
        if let decl = firstRegexHit(
            "\\b(class|struct|enum|actor|protocol|extension)\\s+"
                + "([A-Za-z_][A-Za-z0-9_]*)",
            in: header
        ), let kind = decl.groups[1], let name = decl.groups[2],
           !header.contains("func ") {
            scope.isType = true
            scope.isDefer = false
            scope.typeName = name
            scope.typeKind = kind
            scope.functionID = nil
            scope.isAsync = false
            if attributeApplies(
                "@MainActor", header: header, declRange: decl.range
            ) {
                scope.context = .main
            } else if kind == "actor" {
                scope.context = .actor
            } else if let known = typeIsolation[name] {
                scope.context = known
            } else if firstRegexHit(
                ":\\s*[^\\{]*\\b(View|App|UIViewController|"
                    + "UIView|UIResponder)\\b",
                in: header
            ) != nil {
                scope.context = .main
            } else {
                scope.context = .unknown
            }
            scope.typeContext = scope.context
            return scope
        }

        // 函数 / init / 计算属性
        let functionDecl = firstRegexHit(
            "\\b(func|init|deinit|subscript)\\b", in: header
        )
        let computedDecl = functionDecl == nil
            ? firstRegexHit(
                "\\b(?:var|let)\\s+[A-Za-z_][A-Za-z0-9_]*\\s*:",
                in: header
            ) : nil
        let isFunction = functionDecl != nil
        let isComputedProperty = computedDecl != nil
            && !header.contains("=")
        if isFunction || isComputedProperty {
            scope.isDefer = false
            scope.functionID = nextFunctionID
            nextFunctionID += 1
            scope.isAsync = firstRegexHit("\\basync\\b", in: header)
                != nil
            let declRange = functionDecl?.range
                ?? computedDecl?.range
                ?? NSRange(location: 0, length: 0)
            if attributeApplies(
                "@MainActor", header: header, declRange: declRange
            ) {
                scope.context = .main
            } else if attributeApplies(
                "nonisolated", header: header, declRange: declRange
            ) {
                scope.context = .nonisolated
            } else if parent?.functionID != nil {
                // 局部函数/闭包内声明：继承外层上下文
                scope.context = parent?.context ?? .unknown
            } else if let typeContext = parent?.typeContext {
                scope.context = typeContext
            } else {
                scope.context = .unknown
            }
            return scope
        }

        // 控制流 / defer：继承
        let controlPrefixes = [
            "if ", "if(", "else", "for ", "while ", "switch ",
            "do", "catch", "guard ", "repeat", "defer",
        ]
        let isAccessor = trimmed == "get" || trimmed == "set"
            || trimmed.hasPrefix("get ") || trimmed.hasPrefix("set ")
            || trimmed.hasPrefix("set(")
            || trimmed.hasPrefix("willSet")
            || trimmed.hasPrefix("didSet")
        if isAccessor
            || controlPrefixes.contains(where: {
                trimmed.hasPrefix($0)
            }) {
            scope.isDefer = scope.isDefer
                || trimmed.hasPrefix("defer")
            return scope
        }

        // 闭包：按头部形态分类
        scope.isDefer = false
        scope.functionID = nextFunctionID
        nextFunctionID += 1
        // 协作池 async 只认 Task / async 闭包签名；队列 .async
        // 闭包是同步的（sleep 在后台队列不堵协作池），dataTask
        // 里的 Task 子串也不算。
        scope.isAsync = firstRegexHit("\\bTask\\b", in: header) != nil
            || header.contains("MainActor.run")
            || firstRegexHit(
                "\\basync\\s+(?:throws\\s+)?(?:->|in\\b)",
                in: header
            ) != nil

        if header.contains("DispatchQueue.main.async")
            || header.contains("OperationQueue.main.addOperation")
            || header.contains("MainActor.run")
            || header.contains("@MainActor")
            || header.contains("UIView.animate")
            || header.contains("withAnimation")
            || (header.contains("addObserver")
                && header.contains("queue: .main"))
            || (header.contains("receive(on:")
                && header.contains("DispatchQueue.main")) {
            scope.context = .main
            return scope
        }
        if header.contains("Task.detached")
            || (header.contains("DispatchQueue.global")
                && header.contains(".async"))
            || header.contains(".asyncAfter(")
            || header.contains("addOperation")
            || header.contains("dataTask")
            || header.contains("downloadTask")
            || header.contains("uploadTask") {
            scope.context = .background
            return scope
        }
        // 自定义队列 .async / .asyncAfter（头部以它收尾）
        if firstRegexHit(
            "\\.async(?:After)?\\s*(?:\\([^)]*\\))?\\s*$",
            in: trimmed
        ) != nil {
            scope.context = .background
            return scope
        }
        // 同步执行的闭包 / Task 继承隔离：继承外层
        let inheriting = [
            ".forEach", ".map", ".filter", ".compactMap",
            ".flatMap", ".sorted", ".reduce", "withLock",
            "autoreleasepool", "withCheckedContinuation",
            "withUnsafeContinuation", "withCheckedThrowingContinuation",
        ]
        if inheriting.contains(where: { header.contains($0) })
            || firstRegexHit("\\bTask\\s*(?:\\([^)]*\\))?\\s*$",
                             in: trimmed) != nil
            || parent?.isType == true {
            scope.context = parent?.context ?? .unknown
            scope.isAsync = scope.isAsync
                || (parent?.isAsync ?? false)
            return scope
        }
        // 认不出的闭包：上下文未知，不猜
        scope.context = .unknown
        scope.isAsync = firstRegexHit(
            "\\basync\\s+(?:throws\\s+)?(?:->|in\\b)", in: header
        ) != nil
        return scope
    }

    // MARK: 事件处理

    private func handle(
        _ event: ThreadEvent, scan: ThreadFileScan,
        stack: [ThreadScope],
        lockState: inout [Int: (depth: Int, subject: String,
                                range: NSRange, reported: Bool)],
        appendSite: (MXThreadSite) -> Void,
        appendFinding: (MXThreadFindingKind, MXThreadSeverity,
                        MXThreadConfidence, String, NSRange,
                        MXThreadContext?) -> Void
    ) {
        let context = stack.last?.context ?? .unknown
        let isAsync = stack.last?.isAsync ?? false

        switch event.kind {
        case .site(let kind, let override):
            appendSite(MXThreadSite(
                kind: kind, subject: event.subject,
                context: override ?? context,
                filePath: scan.path,
                line: scan.line(forOffset: event.range.location),
                nameRange: event.range
            ))

        case .finding(let kind):
            handleFinding(
                kind, event: event, scan: scan, context: context,
                isAsync: isAsync, appendFinding: appendFinding
            )

        case .blocking(_):
            if context == .main {
                appendFinding(.blockingMain, .warning, .likely,
                              event.subject, event.range, nil)
            } else if isAsync {
                appendFinding(.blockingAsync, .warning, .possible,
                              event.subject, event.range, nil)
            } else if context == .unknown || context == .nonisolated {
                appendFinding(.blockingMain, .info, .possible,
                              event.subject, event.range, nil)
            }
            // 后台同步上下文里 sleep/wait 不报（队列线程可堵）

        case .staticVar(let name):
            handleStaticVar(
                name: name, event: event, scan: scan, stack: stack,
                appendFinding: appendFinding
            )

        case .topLevelVarCandidate(let name):
            handleTopLevelVar(
                name: name, event: event, scan: scan, stack: stack,
                appendFinding: appendFinding
            )

        case .lockCall:
            guard let functionID = stack.last?.functionID else { return }
            var state = lockState[functionID]
                ?? (depth: 0, subject: event.subject,
                    range: event.range, reported: false)
            state.depth += 1
            state.subject = event.subject
            state.range = event.range
            lockState[functionID] = state

        case .unlockCall:
            guard let functionID = stack.last?.functionID,
                  stack.last?.isDefer != true,
                  var state = lockState[functionID] else { return }
            state.depth = max(0, state.depth - 1)
            if state.depth == 0 { state.reported = false }
            lockState[functionID] = state

        case .awaitKeyword:
            guard let functionID = stack.last?.functionID,
                  var state = lockState[functionID],
                  state.depth > 0, !state.reported else { return }
            state.reported = true
            lockState[functionID] = state
            appendFinding(.lockAcrossAwait, .warning, .possible,
                          state.subject, state.range, nil)
        }
    }

    private func handleFinding(
        _ kind: MXThreadFindingKind, event: ThreadEvent,
        scan: ThreadFileScan, context: MXThreadContext,
        isAsync: Bool,
        appendFinding: (MXThreadFindingKind, MXThreadSeverity,
                        MXThreadConfidence, String, NSRange,
                        MXThreadContext?) -> Void
    ) {
        switch kind {
        case .mainQueueSync:
            switch context {
            case .main:
                appendFinding(kind, .warning, .likely,
                              event.subject, event.range, nil)
            case .unknown, .nonisolated, .actor:
                appendFinding(kind, .info, .possible,
                              event.subject, event.range, nil)
            case .background:
                break // 后台 sync 到主队列是合法用法，不报
            }

        case .globalQueueSync:
            if context == .main || isAsync {
                appendFinding(kind, .warning, .possible,
                              event.subject, event.range, nil)
            } else {
                appendFinding(kind, .info, .possible,
                              event.subject, event.range, nil)
            }

        case .assumeIsolatedOffMain:
            switch context {
            case .background, .actor:
                appendFinding(kind, .warning, .possible,
                              event.subject, event.range, nil)
            case .unknown, .nonisolated:
                appendFinding(kind, .info, .possible,
                              event.subject, event.range, nil)
            case .main:
                break
            }

        case .uiOffMain, .publishedOffMain:
            // 声明行本身不算赋值（@Published var count = 0）
            if kind == .publishedOffMain,
               isDeclarationLine(event: event, scan: scan) {
                return
            }
            if context.isOffMain {
                appendFinding(kind, .warning, .possible,
                              event.subject, event.range, nil)
            } else if context == .nonisolated {
                appendFinding(kind, .info, .possible,
                              event.subject, event.range, nil)
            }

        case .detachedTask, .rawThread:
            appendFinding(kind, .info, .possible,
                          event.subject, event.range, nil)

        default:
            break
        }
    }

    private func isDeclarationLine(
        event: ThreadEvent, scan: ThreadFileScan
    ) -> Bool {
        let lineStart = scan.lineStart(forOffset: event.range.location)
        let prefix = scan.text(from: lineStart, to: event.range.location)
        return prefix.contains("@Published")
            || prefix.contains("@State")
            || prefix.contains("@Binding")
            || firstRegexHit("\\b(?:var|let)\\s*$", in: prefix) != nil
            || firstRegexHit(
                "\\b(?:var|let)\\s+[A-Za-z_][A-Za-z0-9_]*\\s*"
                    + "(?::[^=]*)?$",
                in: prefix
            ) != nil
    }

    private func handleStaticVar(
        name: String, event: ThreadEvent, scan: ThreadFileScan,
        stack: [ThreadScope],
        appendFinding: (MXThreadFindingKind, MXThreadSeverity,
                        MXThreadConfidence, String, NSRange,
                        MXThreadContext?) -> Void
    ) {
        let scope = stack.last
        // protocol 要求 / extension 计算属性不是存储状态
        if scope?.typeKind == "protocol"
            || scope?.typeKind == "extension" {
            return
        }
        if scope?.typeContext == .main || scope?.typeContext == .actor {
            return
        }
        if hasAttribute("@MainActor", before: event.range.location,
                        scan: scan) {
            return
        }
        if isComputedDeclaration(after: event.range, scan: scan) {
            return
        }
        let unsafe = hasAttribute(
            "nonisolated(unsafe)", before: event.range.location,
            scan: scan
        )
        let owner = scope?.typeName.map { "\($0)." } ?? ""
        appendFinding(
            .globalMutableState, .info, .possible,
            (unsafe ? "nonisolated(unsafe) " : "")
                + "static var \(owner)\(name)",
            event.range, nil
        )
    }

    private func handleTopLevelVar(
        name: String, event: ThreadEvent, scan: ThreadFileScan,
        stack: [ThreadScope],
        appendFinding: (MXThreadFindingKind, MXThreadSeverity,
                        MXThreadConfidence, String, NSRange,
                        MXThreadContext?) -> Void
    ) {
        guard stack.isEmpty else { return }
        let lineStart = scan.lineStart(forOffset: event.range.location)
        let prefix = scan.text(from: lineStart, to: event.range.location)
        // static/class var 已由 staticVar 事件处理
        if prefix.contains("static") || prefix.contains("class") {
            return
        }
        if hasAttribute("@MainActor", before: event.range.location,
                        scan: scan) {
            return
        }
        if isComputedDeclaration(after: event.range, scan: scan) {
            return
        }
        let unsafe = hasAttribute(
            "nonisolated(unsafe)", before: event.range.location,
            scan: scan
        )
        appendFinding(
            .globalMutableState, .info, .possible,
            (unsafe ? "nonisolated(unsafe) " : "") + "var \(name)",
            event.range, .unknown
        )
    }

    /// 属性是否真的修饰这个声明：属性与声明关键字之间只能
    /// 有空白/修饰符/其他属性，隔着别的声明（如上一行
    /// @MainActor var）不算。
    private func attributeApplies(
        _ attribute: String, header: String, declRange: NSRange
    ) -> Bool {
        let ns = header as NSString
        guard declRange.location >= 0,
              declRange.location <= ns.length else { return false }
        let prefix = ns.substring(to: declRange.location)
        guard let range = prefix.range(
            of: attribute, options: .backwards
        ) else { return false }
        let between = String(prefix[range.upperBound...])
        return firstRegexHit(
            "\\A(?:\\s+|private|public|internal|fileprivate|"
                + "final|open|static|class|"
                + "@\\w+(?:\\([^)]*\\))?)*\\z",
            in: between
        ) != nil
    }

    /// 声明前紧挨着（同行或上一行）有没有指定属性。
    private func hasAttribute(
        _ attribute: String, before offset: Int, scan: ThreadFileScan
    ) -> Bool {
        let lookback = scan.text(from: max(0, offset - 120), to: offset)
        guard let range = lookback.range(
            of: attribute, options: .backwards
        ) else { return false }
        let between = String(lookback[range.upperBound...])
        return firstRegexHit(
            "\\A(?:\\s+|private|public|internal|fileprivate|"
                + "final|open|static|class|"
                + "@\\w+(?:\\([^)]*\\))?)*\\z",
            in: between
        ) != nil
    }

    /// 声明后先出现 {（计算属性）还是 = / 换行（存储属性）。
    private func isComputedDeclaration(
        after range: NSRange, scan: ThreadFileScan
    ) -> Bool {
        var cursor = range.location + range.length
        let limit = min(scan.units.count, cursor + 240)
        while cursor < limit {
            let unit = scan.units[cursor]
            if unit == 0x7B { return true } // {
            if unit == 0x3D || unit == 0x0A { return false } // = / 换行
            cursor += 1
        }
        return false
    }
}

import Foundation

// MARK: - 启动性能提示（纯逻辑，UI 在 LaunchInspectorView）
//
// 这是**静态**启动路径检查，不是 Xcode 的 App Launch 报告 /
// Instruments App Launch 模板 / MetricKit 实测：MiniXcode 没有
// 真机调试后端，测不到冷启动耗时、pre-main 时间与首帧时间。
// 这里先定位启动路径，再只在启动路径里找经典拖慢首帧的形态：
//
// 启动路径的认定（作用域）：
// - @main App 的 init、body 与存储属性初始化器；
// - UIApplicationDelegate 的 will/didFinishLaunching、
//   UIWindowSceneDelegate 的 scene(willConnectTo:)；
// - 根视图（App body / rootViewController 里构造的项目内
//   View / UIViewController）的 init、body、onAppear、.task、
//   viewDidLoad；认不出根视图时所有 UIViewController 的
//   viewDidLoad 按「有可能」算，任意 View 的 init 也按
//   「有可能」算（View init 会被反复调用，本就不该做重活）；
// - 启动作用域里直接调用的一层辅助函数、直接构造的项目内
//   类型的 init 与存储属性初始化器（标「有可能」：调用是否
//   真执行、走哪条分支静态看不出）。只展开一层，辅助函数
//   再调的函数不算——宁可漏报，不把全项目都算成启动路径。
//
// 在启动路径里提示：同步文件 IO、阻塞等待（sleep / 信号量 /
// 主队列 sync 死锁）、启动期发网络请求、同步开数据库 /
// 加载持久化存储、同步解码图片与大 JSON、一次初始化多个
// 第三方 SDK、首帧前弹授权框、UserDefaults.synchronize、
// 过长的启动函数、App/根视图急切构造一堆状态对象、启动期
// 摸一堆单例、TabView 一次构造很多页签、Info.plist 缺
// 启动屏声明，以及形态不少却没有任何启动度量
// （os_signpost / MetricKit）。
//
// 延后执行不算拖慢首帧：Task / Task.detached /
// DispatchQueue.global().async / asyncAfter 闭包里的形态
// 只登记为「已延后」清单、不出提示；DispatchQueue.main.async
// 只是挪到下一轮 runloop、仍占主线程，里面的重活降为
// 「提示 · 有可能」。根视图 .task 里的异步加载同理不报。
//
// 诚实边界：本地正则 + 花括号作用域，无类型推断与语义
// 分析。条件分支里可能根本不执行的代码也会被扫到；变量
// 指向的 URL 是本地还是远程看不出（Data(contentsOf:) 一律
// 按同步 IO 报）；SDK 名单是写死的常见库，冷门库认不出；
// dyld / pre-main、静态初始化器、资源包大小这类二进制层
// 面的启动成本静态源码扫描看不到。真实启动耗时须在真机上
// 用 Xcode App Launch / Instruments / MetricKit 复核。
// 注释与字符串先遮罩（SwiftSourceMask），里面的假代码
// 不误报。

/// 启动形态清单里的一类形态。
public enum MXLaunchSiteKind: String, Equatable, Sendable {
    case entry
    case eagerState
    case synchronousIO
    case database
    case network
    case heavyWork
    case sdk
    case authorization
    case deferred
    case metrics

    public func title(chinese: Bool) -> String {
        switch self {
        case .entry: return chinese ? "启动入口" : "Entry"
        case .eagerState: return chinese ? "急切构造" : "Eager State"
        case .synchronousIO: return chinese ? "同步 IO" : "Sync IO"
        case .database: return chinese ? "数据库" : "Database"
        case .network: return chinese ? "网络" : "Network"
        case .heavyWork: return chinese ? "同步重活" : "Heavy Work"
        case .sdk: return chinese ? "SDK 初始化" : "SDK Init"
        case .authorization: return chinese ? "授权请求" : "Authorization"
        case .deferred: return chinese ? "已延后" : "Deferred"
        case .metrics: return chinese ? "启动度量" : "Metrics"
        }
    }

    public var systemImage: String {
        switch self {
        case .entry: return "play.circle"
        case .eagerState: return "square.stack.3d.up"
        case .synchronousIO: return "tray.and.arrow.down"
        case .database: return "internaldrive"
        case .network: return "network"
        case .heavyWork: return "cpu"
        case .sdk: return "puzzlepiece"
        case .authorization: return "hand.raised"
        case .deferred: return "clock.arrow.circlepath"
        case .metrics: return "gauge"
        }
    }
}

/// 清单里的一处启动形态（点按跳源码）。scope 是它所在的
/// 启动作用域标签（如 "App.init"、"ContentView.onAppear"）。
public struct MXLaunchSite: Identifiable, Equatable, Sendable {
    public var kind: MXLaunchSiteKind
    public var subject: String
    public var scope: String
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(kind.rawValue):\(filePath):\(nameRange.location)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }
}

public enum MXLaunchSeverity: String, Equatable, Sendable {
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

/// 静态判断把握：likely 在确定的启动作用域里命中，
/// possible 有一环靠推断（辅助函数是否真执行、根视图
/// 是否认对、主队列 async 只是挪了一轮 runloop）。
public enum MXLaunchConfidence: String, Equatable, Sendable {
    case likely
    case possible

    public func title(chinese: Bool) -> String {
        switch self {
        case .likely: return chinese ? "很可能" : "Likely"
        case .possible: return chinese ? "有可能" : "Possible"
        }
    }
}

/// 启动性能提示种类。
public enum MXLaunchFindingKind: String, Equatable, Sendable {
    case synchronousIOInLaunch
    case blockingWaitInLaunch
    case mainQueueSyncInLaunch
    case networkInLaunch
    case databaseLoadInLaunch
    case heavyWorkInLaunch
    case manySDKsInLaunch
    case authorizationPromptInLaunch
    case defaultsSynchronizeInLaunch
    case largeLaunchFunction
    case eagerStateObjects
    case manySingletonsInLaunch
    case eagerTabViews
    case missingLaunchScreen
    case missingLaunchMetrics

    public var systemImage: String {
        switch self {
        case .synchronousIOInLaunch, .defaultsSynchronizeInLaunch:
            return "tray.and.arrow.down"
        case .blockingWaitInLaunch:
            return "hourglass"
        case .mainQueueSyncInLaunch:
            return "exclamationmark.octagon"
        case .networkInLaunch:
            return "network"
        case .databaseLoadInLaunch:
            return "internaldrive"
        case .heavyWorkInLaunch:
            return "cpu"
        case .manySDKsInLaunch:
            return "puzzlepiece"
        case .authorizationPromptInLaunch:
            return "hand.raised"
        case .largeLaunchFunction:
            return "text.alignleft"
        case .eagerStateObjects, .manySingletonsInLaunch,
             .eagerTabViews:
            return "square.stack.3d.up"
        case .missingLaunchScreen:
            return "rectangle.dashed"
        case .missingLaunchMetrics:
            return "gauge"
        }
    }
}

/// 一条启动性能提示。subject 是涉事形态摘要，
/// scope 是它所在的启动作用域标签。
public struct MXLaunchFinding: Identifiable, Equatable, Sendable {
    public var kind: MXLaunchFindingKind
    public var severity: MXLaunchSeverity
    public var confidence: MXLaunchConfidence
    public var subject: String
    public var scope: String
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(kind.rawValue):\(filePath):\(nameRange.location)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }

    public func title(chinese: Bool) -> String {
        switch kind {
        case .synchronousIOInLaunch:
            return chinese ? "启动期同步文件 IO"
                : "Synchronous File IO at Launch"
        case .blockingWaitInLaunch:
            return chinese ? "启动期阻塞等待"
                : "Blocking Wait at Launch"
        case .mainQueueSyncInLaunch:
            return chinese ? "启动期主队列 sync"
                : "Main-Queue Sync at Launch"
        case .networkInLaunch:
            return chinese ? "启动期发网络请求"
                : "Network Request at Launch"
        case .databaseLoadInLaunch:
            return chinese ? "启动期同步开数据库"
                : "Database Opened Synchronously at Launch"
        case .heavyWorkInLaunch:
            return chinese ? "启动期同步重活（解码/编译）"
                : "Synchronous Heavy Work at Launch"
        case .manySDKsInLaunch:
            return chinese ? "启动期初始化多个 SDK"
                : "Many SDKs Initialized at Launch"
        case .authorizationPromptInLaunch:
            return chinese ? "首帧前弹授权框"
                : "Authorization Prompt Before First Frame"
        case .defaultsSynchronizeInLaunch:
            return chinese ? "启动期 UserDefaults.synchronize"
                : "UserDefaults.synchronize at Launch"
        case .largeLaunchFunction:
            return chinese ? "启动函数过长"
                : "Oversized Launch Function"
        case .eagerStateObjects:
            return chinese ? "急切构造多个状态对象"
                : "Many Eagerly Created State Objects"
        case .manySingletonsInLaunch:
            return chinese ? "启动期摸多个单例"
                : "Many Singletons Touched at Launch"
        case .eagerTabViews:
            return chinese ? "TabView 一次构造很多页签"
                : "TabView Builds Many Tabs at Launch"
        case .missingLaunchScreen:
            return chinese ? "Info.plist 缺启动屏声明"
                : "No Launch Screen in Info.plist"
        case .missingLaunchMetrics:
            return chinese ? "无启动度量（signpost/MetricKit）"
                : "No Launch Metrics (Signpost/MetricKit)"
        }
    }

    public func detail(chinese: Bool) -> String {
        switch kind {
        case .synchronousIOInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里同步读文件：磁盘"
                    + "速度直接决定首帧快慢，大文件或慢闪存时"
                    + "启动屏会停很久，还可能触发看门狗。"
                : "\(subject) reads synchronously in \(scope): "
                    + "disk speed directly gates the first "
                    + "frame, and a big file on slow storage "
                    + "can hang the launch screen or trip "
                    + "the watchdog."
        case .blockingWaitInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里把启动线程挂起等："
                    + "这段时间首帧出不来，系统还可能按无响应"
                    + "杀掉 App。"
                : "\(subject) parks the launch thread in "
                    + "\(scope): no first frame meanwhile, "
                    + "and the system may kill the app as "
                    + "unresponsive."
        case .mainQueueSyncInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里对主队列 sync："
                    + "启动回调本就在主线程，这是自等自的"
                    + "死锁，App 会卡在启动屏直到被杀。"
                : "\(subject) syncs onto the main queue in "
                    + "\(scope): launch callbacks already run "
                    + "on the main thread, so this deadlocks "
                    + "on the launch screen until killed."
        case .networkInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里启动期就发请求："
                    + "和首帧渲染抢 CPU 与带宽，弱网时若界面"
                    + "等它回来才有内容，用户看到的就是白屏。"
                : "\(subject) fires a request during launch "
                    + "in \(scope): it competes with first-frame "
                    + "rendering, and on a slow network the "
                    + "user stares at a blank screen if the UI "
                    + "waits for it."
        case .databaseLoadInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里同步打开/加载"
                    + "数据库：迁移、校验、首次建库都可能很慢，"
                    + "且全压在首帧之前。"
                : "\(subject) opens/loads a database "
                    + "synchronously in \(scope): migration, "
                    + "validation and first-time creation can "
                    + "be slow, all before the first frame."
        case .heavyWorkInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里同步解码/编译："
                    + "图片解码、大 JSON 解析、正则编译都是"
                    + "纯 CPU 活，压在主线程上直接推迟首帧。"
                : "\(subject) decodes/compiles synchronously "
                    + "in \(scope): image decode, large JSON "
                    + "parsing and regex compilation are pure "
                    + "CPU work delaying the first frame."
        case .manySDKsInLaunch:
            return chinese
                ? "\(subject) 都在启动期初始化：每个 SDK 的"
                    + "注册、读配置、起线程都压在首帧之前，"
                    + "叠起来常是冷启动的大头。"
                : "\(subject) all initialize at launch: each "
                    + "SDK's registration, config reads and "
                    + "thread starts land before the first "
                    + "frame and often dominate cold launch."
        case .authorizationPromptInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里请求授权：用户还没"
                    + "看到界面价值就先被弹框拦住，拒绝率最高，"
                    + "还挡住首帧后的第一印象。"
                : "\(subject) requests authorization in "
                    + "\(scope): the user is blocked by a "
                    + "prompt before seeing any value, which "
                    + "maximizes refusals."
        case .defaultsSynchronizeInLaunch:
            return chinese
                ? "\(subject) 在 \(scope) 里强制落盘："
                    + "synchronize 早已不需要手动调用，同步"
                    + "写盘只会拖慢启动。"
                : "\(subject) forces a disk write in "
                    + "\(scope): synchronize has been "
                    + "unnecessary for years and only slows "
                    + "launch."
        case .largeLaunchFunction:
            return chinese
                ? "\(subject)：启动函数堆了这么多行，通常"
                    + "意味着一堆本可延后的初始化全挤在首帧"
                    + "之前串行执行。"
                : "\(subject): a launch function this long "
                    + "usually means deferrable setup is all "
                    + "serialized before the first frame."
        case .eagerStateObjects:
            return chinese
                ? "\(subject)：这些状态对象在 App/根视图构造"
                    + "时就全部创建，它们的 init 与属性初始化器"
                    + "全在启动路径上，哪怕用户根本不用对应功能。"
                : "\(subject): these state objects are all "
                    + "created when the app/root view is built; "
                    + "their inits run on the launch path even "
                    + "if the feature is never used."
        case .manySingletonsInLaunch:
            return chinese
                ? "\(subject)：启动期摸到的每个单例都会在"
                    + "首次访问时跑它的初始化，摸得越多，首帧"
                    + "前串行执行的隐藏初始化越多。"
                : "\(subject): every singleton touched at "
                    + "launch runs its initializer on first "
                    + "access; more touches mean more hidden "
                    + "serialized setup before the first frame."
        case .eagerTabViews:
            return chinese
                ? "\(subject)：SwiftUI 的 TabView 会在启动时"
                    + "构造每个页签的视图（init 与 body 都跑），"
                    + "页签越多、每页越重，首帧越慢。"
                : "\(subject): SwiftUI's TabView builds every "
                    + "tab's view at launch (init and body), "
                    + "so more/heavier tabs mean a slower "
                    + "first frame."
        case .missingLaunchScreen:
            return chinese
                ? "\(subject)：没有 UILaunchScreen / "
                    + "UILaunchStoryboardName，系统只能用黑屏"
                    + "或缩放兼容模式等首帧，感知启动更慢、"
                    + "分辨率还可能不对。"
                : "\(subject): without UILaunchScreen / "
                    + "UILaunchStoryboardName the system shows "
                    + "black or a scaled compatibility mode "
                    + "until the first frame, feeling slower "
                    + "and possibly at the wrong resolution."
        case .missingLaunchMetrics:
            return chinese
                ? "启动路径上形态不少，但全项目没看到 "
                    + "os_signpost 或 MetricKit 度量：启动变慢"
                    + "了也说不清慢在哪一段，只能靠感觉。"
                : "Plenty of launch-path shapes but no "
                    + "os_signpost or MetricKit anywhere: when "
                    + "launch regresses you cannot tell which "
                    + "phase slowed down."
        }
    }

    public func suggestion(chinese: Bool) -> String {
        switch kind {
        case .synchronousIOInLaunch:
            return chinese
                ? "挪到首帧之后异步读（.task / 后台队列），"
                    + "界面先出骨架屏；必须启动读的只读最小"
                    + "必需集，大文件分片或懒加载。"
                : "Read asynchronously after the first frame "
                    + "(.task / background queue) behind a "
                    + "skeleton UI; if launch truly needs it, "
                    + "read only the minimal set."
        case .blockingWaitInLaunch:
            return chinese
                ? "改事件驱动等待（回调/continuation/async "
                    + "await），别在启动线程上 sleep 或 wait。"
                : "Wait on events (callbacks/continuations/"
                    + "async-await); never sleep or wait on "
                    + "the launch thread."
        case .mainQueueSyncInLaunch:
            return chinese
                ? "已经在主线程就直接执行；要等后台结果改 "
                    + "async/await 或回调，别 sync 主队列。"
                : "You are already on the main thread — run "
                    + "it directly; await background results "
                    + "instead of syncing the main queue."
        case .networkInLaunch:
            return chinese
                ? "首帧先用缓存/骨架渲染，请求放 .task 里"
                    + "异步发、回来再刷新；非首屏必需的请求"
                    + "延后到对应页面出现时。"
                : "Render cache/skeleton first, fetch in "
                    + ".task and refresh on return; defer "
                    + "non-essential requests to their screen."
        case .databaseLoadInLaunch:
            return chinese
                ? "异步加载（loadPersistentStores 本就回调、"
                    + "别等它），或首帧后后台打开；迁移放后台"
                    + "并给进度界面，别堵启动。"
                : "Load asynchronously without waiting on it, "
                    + "or open in the background after the "
                    + "first frame; migrate off the launch path."
        case .heavyWorkInLaunch:
            return chinese
                ? "解码/解析挪后台队列或首帧后，图片用"
                    + "缩略图尺寸解码（ImageIO 降采样），大 "
                    + "JSON 改流式/分片或预编译为二进制格式。"
                : "Move decode/parse off the main thread or "
                    + "after the first frame; downsample images "
                    + "via ImageIO and stream/chunk large JSON."
        case .manySDKsInLaunch:
            return chinese
                ? "只留崩溃上报等必须最早的，其余延后到首帧"
                    + "后或首次用到对应功能时再初始化；能砍的 "
                    + "SDK 直接砍。"
                : "Keep only must-be-early SDKs (crash "
                    + "reporting); defer the rest past the "
                    + "first frame or to first use, and cut "
                    + "what you can."
        case .authorizationPromptInLaunch:
            return chinese
                ? "等用户点到对应功能、理解用途时再请求，"
                    + "先用预提示页说明好处，拒绝率会低很多。"
                : "Ask when the user reaches the feature and "
                    + "understands why, ideally after a priming "
                    + "screen."
        case .defaultsSynchronizeInLaunch:
            return chinese
                ? "直接删掉 synchronize 调用，系统会自动"
                    + "落盘。"
                : "Delete the synchronize call; the system "
                    + "persists defaults on its own."
        case .largeLaunchFunction:
            return chinese
                ? "拆开逐项问「首帧前必须吗」：必须的留，"
                    + "其余挪到首帧后异步或首次用到时懒初始化。"
                : "Split it and ask of each step \"needed "
                    + "before the first frame?\"; defer or "
                    + "lazily initialize the rest."
        case .eagerStateObjects:
            return chinese
                ? "非首屏必需的状态对象改懒创建（首次用到"
                    + "时建）或下沉到对应页面自己的 "
                    + "@StateObject，别全挂在 App 上。"
                : "Create non-essential state lazily or move "
                    + "it into the owning screen's @StateObject "
                    + "instead of hanging it all on the app."
        case .manySingletonsInLaunch:
            return chinese
                ? "启动期只摸首屏必需的单例，其余首次用到"
                    + "时再访问；重初始化的单例改显式异步预热。"
                : "Touch only first-screen singletons at "
                    + "launch; access the rest on first use and "
                    + "prewarm heavy ones asynchronously."
        case .eagerTabViews:
            return chinese
                ? "每页根视图保持轻量（重活放 .task 异步），"
                    + "或用懒加载容器让未选中页签延后构造。"
                : "Keep each tab's root view light (heavy "
                    + "work in .task), or lazy-build unselected "
                    + "tabs."
        case .missingLaunchScreen:
            return chinese
                ? "在 Info.plist 加 UILaunchScreen（背景色 "
                    + "+ 居中标记即可），与首帧底色接近不闪屏。"
                : "Add UILaunchScreen to Info.plist "
                    + "(background color + centered mark), "
                    + "matching the first frame to avoid a flash."
        case .missingLaunchMetrics:
            return chinese
                ? "给启动关键阶段打 os_signpost 并接 "
                    + "MetricKit 收真实冷启动分布，优化前后"
                    + "有数可比。"
                : "Signpost the key launch phases and adopt "
                    + "MetricKit for real cold-launch "
                    + "distributions before/after optimizing."
        }
    }
}

/// 一次扫描的完整结果：形态清单、提示与计数。
public struct MXLaunchInspectorReport: Equatable, Sendable {
    public var sites: [MXLaunchSite] = []
    public var findings: [MXLaunchFinding] = []
    /// 参与扫描的 Swift 文件数。
    public var scannedFileCount: Int = 0
    /// 参与启动屏检查的 plist 文件数。
    public var scannedPlistCount: Int = 0
    /// 认出的启动入口作用域数（0 = 没找到 @main / delegate，
    /// 启动路径无从认定，界面明说）。
    public var entryCount: Int = 0

    public init() {}

    public var warningCount: Int {
        findings.filter { $0.severity == .warning }.count
    }

    public func siteCount(_ kind: MXLaunchSiteKind) -> Int {
        sites.filter { $0.kind == kind }.count
    }

    /// 可复制的文本报告（与界面同一份数据）。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode 启动性能提示（静态分析，非启动耗时实测）"
            : "MiniXcode Launch Performance Hints "
                + "(static analysis, not measured launch time)")
        lines.append(chinese
            ? "扫描 \(scannedFileCount) 个 Swift 文件 · "
                + "\(scannedPlistCount) 个 plist · "
                + "启动入口 \(entryCount) · "
                + "急切构造 \(siteCount(.eagerState)) · "
                + "同步 IO \(siteCount(.synchronousIO)) · "
                + "数据库 \(siteCount(.database)) · "
                + "网络 \(siteCount(.network)) · "
                + "同步重活 \(siteCount(.heavyWork)) · "
                + "SDK \(siteCount(.sdk)) · "
                + "授权 \(siteCount(.authorization)) · "
                + "已延后 \(siteCount(.deferred)) · "
                + "度量 \(siteCount(.metrics))"
            : "Scanned \(scannedFileCount) Swift files · "
                + "\(scannedPlistCount) plists · "
                + "entries \(entryCount) · "
                + "eager \(siteCount(.eagerState)) · "
                + "sync IO \(siteCount(.synchronousIO)) · "
                + "database \(siteCount(.database)) · "
                + "network \(siteCount(.network)) · "
                + "heavy \(siteCount(.heavyWork)) · "
                + "SDK \(siteCount(.sdk)) · "
                + "authorization \(siteCount(.authorization)) · "
                + "deferred \(siteCount(.deferred)) · "
                + "metrics \(siteCount(.metrics))")
        if entryCount == 0 {
            lines.append(chinese
                ? "未找到 @main App / AppDelegate / "
                    + "SceneDelegate 启动入口，启动路径无从"
                    + "认定（普通函数里的重活不算启动问题）。"
                : "No @main app / app-delegate / scene-"
                    + "delegate entry found, so the launch "
                    + "path cannot be identified.")
        }
        lines.append("")
        lines.append(chinese ? "提示（\(findings.count)）"
                              : "Findings (\(findings.count))")
        if findings.isEmpty {
            lines.append(chinese
                ? "未发现已知启动拖慢形态（静态扫描测不到"
                    + "真实冷启动耗时，须真机 App Launch / "
                    + "Instruments / MetricKit 复核）。"
                : "No known launch-slowing shapes found "
                    + "(static scan cannot measure cold-launch "
                    + "time; verify with App Launch / "
                    + "Instruments / MetricKit on device).")
        }
        for finding in findings {
            lines.append("- [\(finding.severity.title(chinese: chinese))·"
                + "\(finding.confidence.title(chinese: chinese))] "
                + "\(finding.title(chinese: chinese))："
                + "\(finding.subject)"
                + "（\(finding.scope) · \(finding.locationText)）")
            lines.append("  \(finding.detail(chinese: chinese))")
            lines.append("  \(chinese ? "建议" : "Fix")："
                + finding.suggestion(chinese: chinese))
        }
        lines.append("")
        lines.append(chinese ? "启动形态清单" : "Launch Sites")
        if sites.isEmpty {
            lines.append(chinese
                ? "未发现启动入口与启动路径形态。"
                : "No launch entries or launch-path sites found.")
        }
        for site in sites {
            lines.append("- [\(site.kind.title(chinese: chinese))] "
                + "\(site.subject)（\(site.scope) · "
                + "\(site.locationText)）")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 分析器

public enum MXLaunchInspector {

    /// 扫描项目文件快照（未保存编辑也算），返回启动形态
    /// 清单与提示。Swift 文件认定启动路径并扫描；plist
    /// 只查启动屏声明。
    public static func analyze(
        files: [ProjectFileSnapshot]
    ) -> MXLaunchInspectorReport {
        var worker = LaunchWorker(files: files)
        return worker.run()
    }
}

// MARK: 内部工作结构

private struct LaunchFileScan {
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

    func text(from start: Int, to end: Int) -> String {
        let lo = max(0, min(start, ns.length))
        let hi = max(lo, min(end, ns.length))
        return ns.substring(
            with: NSRange(location: lo, length: hi - lo)
        )
    }

    /// offset 处花括号的配对闭括号偏移（不含），找不到返回文末。
    func matchingBrace(from open: Int) -> Int {
        var depth = 0
        var index = open
        while index < units.count {
            if units[index] == 0x7B { depth += 1 }       // {
            if units[index] == 0x7D {                    // }
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return units.count
    }

    /// bodyRange 内 offset 处的嵌套深度（body 本层 = 1）。
    func depth(of offset: Int, in body: NSRange) -> Int {
        var depth = 1
        var index = body.location
        let end = min(offset, body.location + body.length)
        while index < end {
            if units[index] == 0x7B { depth += 1 }
            if units[index] == 0x7D { depth -= 1 }
            index += 1
        }
        return depth
    }
}

private struct LaunchRegexHit {
    var range: NSRange
    var groups: [String?]
    var groupRanges: [NSRange]
}

private func launchRegexHits(
    _ pattern: String, in scan: LaunchFileScan
) -> [LaunchRegexHit] {
    guard let regex = try? NSRegularExpression(pattern: pattern)
    else { return [] }
    let full = NSRange(location: 0, length: scan.ns.length)
    return regex.matches(in: scan.masked, range: full).map { match in
        var groups: [String?] = []
        var ranges: [NSRange] = []
        for index in 0..<match.numberOfRanges {
            let range = match.range(at: index)
            ranges.append(range)
            groups.append(
                range.location == NSNotFound
                    ? nil : scan.ns.substring(with: range)
            )
        }
        return LaunchRegexHit(
            range: match.range, groups: groups, groupRanges: ranges
        )
    }
}

private func launchCollapsed(_ text: String, limit: Int = 64) -> String {
    let joined = text
        .split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
    if joined.count <= limit { return joined }
    return String(joined.prefix(limit)) + "…"
}

/// 项目内类型声明（struct/class/actor/enum/extension）。
private struct LaunchTypeDecl {
    var name: String
    var kind: String
    var conformances: [String]
    var fileIndex: Int
    /// 花括号内部范围。
    var body: NSRange
    var declRange: NSRange
    var isMain: Bool
}

/// 项目内函数 / init 声明。
private struct LaunchFuncDecl {
    var name: String
    var params: String
    var fileIndex: Int
    var body: NSRange
    var declRange: NSRange
    /// 所属类型名（自由函数为 nil）。
    var typeName: String?
}

/// 一个启动作用域：标签 + 文件 + 若干文本范围
/// （存储属性初始化器是类型体本层的多个片段）。
private struct LaunchScope {
    var label: String
    var fileIndex: Int
    var ranges: [NSRange]
    var confidence: MXLaunchConfidence
    /// 是否计入「启动入口」与过长函数检查（函数体类作用域）。
    var isFunctionBody: Bool
    var typeName: String?

    var key: String {
        "\(fileIndex):"
            + ranges.map { "\($0.location)-\($0.length)" }
                .joined(separator: ",")
    }

    func contains(_ offset: Int) -> Bool {
        ranges.contains {
            offset >= $0.location
                && offset < $0.location + $0.length
        }
    }
}

private struct LaunchPattern {
    var regex: String
    var siteKind: MXLaunchSiteKind
    var findingKind: MXLaunchFindingKind?
    var severity: MXLaunchSeverity
    /// 固定 subject（如 SDK 名），nil 时用匹配文本。
    var fixedSubject: String?
}

private struct LaunchPatternHit {
    var pattern: LaunchPattern
    var hit: LaunchRegexHit
}

private struct LaunchWorker {
    var swiftFiles: [ProjectFileSnapshot]
    var plistFiles: [ProjectFileSnapshot]
    var scans: [LaunchFileScan] = []
    var types: [LaunchTypeDecl] = []
    var funcs: [LaunchFuncDecl] = []
    /// 每文件延后闭包体范围（Task / global async / .task 等）。
    var deferredRanges: [[NSRange]] = []
    /// 每文件 DispatchQueue.main.async 闭包体范围。
    var mainAsyncRanges: [[NSRange]] = []
    /// 每文件预计算的形态命中。
    var patternHits: [[LaunchPatternHit]] = []

    init(files: [ProjectFileSnapshot]) {
        self.swiftFiles = files.filter {
            SymbolIndex.isSwiftPath($0.path)
        }
        self.plistFiles = files.filter {
            ($0.path as NSString).pathExtension.lowercased() == "plist"
        }
        self.scans = swiftFiles.map {
            LaunchFileScan(path: $0.path, content: $0.content)
        }
    }

    // MARK: 形态表

    private static var patterns: [LaunchPattern] {
        func p(
            _ regex: String, _ site: MXLaunchSiteKind,
            _ finding: MXLaunchFindingKind?,
            _ severity: MXLaunchSeverity = .info,
            subject: String? = nil
        ) -> LaunchPattern {
            LaunchPattern(
                regex: regex, siteKind: site,
                findingKind: finding, severity: severity,
                fixedSubject: subject
            )
        }
        var list: [LaunchPattern] = [
            // 同步 IO
            p(#"\b(?:Data|String|NSString|NSData)\s*\(\s*contentsOf\s*:"#,
              .synchronousIO, .synchronousIOInLaunch, .warning),
            p(#"\bFileManager\.default\s*\.\s*(?:enumerator|contents)\b"#,
              .synchronousIO, .synchronousIOInLaunch, .warning),
            p(#"\.contentsOfDirectory\s*\("#,
              .synchronousIO, .synchronousIOInLaunch, .warning),
            p(#"\bFileHandle\s*\(\s*forReadingFrom\s*:"#,
              .synchronousIO, .synchronousIOInLaunch, .warning),
            p(#"(?:\bUserDefaults[^\n;]*|\b\w*[Dd]efaults)\s*\.\s*synchronize\s*\(\s*\)"#,
              .synchronousIO, .defaultsSynchronizeInLaunch),
            p(#"\bNSUbiquitousKeyValueStore[^\n;]*\.synchronize\s*\(\s*\)"#,
              .synchronousIO, .defaultsSynchronizeInLaunch),
            // 阻塞等待 / 主队列 sync
            p(#"\bThread\.sleep\b"#,
              .heavyWork, .blockingWaitInLaunch, .warning),
            p(#"\busleep\s*\("#,
              .heavyWork, .blockingWaitInLaunch, .warning),
            p(#"(?<![\w.])sleep\s*\(\s*\d"#,
              .heavyWork, .blockingWaitInLaunch, .warning),
            p(#"\b\w+\.wait\s*\(\s*\)"#,
              .heavyWork, .blockingWaitInLaunch, .warning),
            p(#"DispatchQueue\.(?:global\s*\([^)]*\)|(?!main\b)\w+)\.sync\s*\{"#,
              .heavyWork, .blockingWaitInLaunch),
            p(#"\bRunLoop\.(?:main|current)\.run\b"#,
              .heavyWork, .blockingWaitInLaunch, .warning),
            p(#"DispatchQueue\.main\.sync\b"#,
              .heavyWork, .mainQueueSyncInLaunch, .warning),
            // 网络
            p(#"\.dataTask\s*\("#, .network, .networkInLaunch),
            p(#"\.downloadTask\s*\("#, .network, .networkInLaunch),
            p(#"\.uploadTask\s*\("#, .network, .networkInLaunch),
            p(#"\.webSocketTask\s*\("#, .network, .networkInLaunch),
            p(#"\.data\s*\(\s*from\s*:"#,
              .network, .networkInLaunch),
            p(#"\.download\s*\(\s*from\s*:"#,
              .network, .networkInLaunch),
            p(#"\bAF\.request\b"#, .network, .networkInLaunch),
            p(#"\bAlamofire\.request\b"#,
              .network, .networkInLaunch),
            // 数据库
            p(#"\.loadPersistentStores\b"#,
              .database, .databaseLoadInLaunch),
            p(#"\bNSPersistentContainer\s*\("#,
              .database, .databaseLoadInLaunch),
            p(#"\bModelContainer\s*\("#,
              .database, .databaseLoadInLaunch),
            p(#"\.modelContainer\s*\("#,
              .database, .databaseLoadInLaunch),
            p(#"\bRealm\s*\(\s*\)"#,
              .database, .databaseLoadInLaunch),
            p(#"\bDatabaseQueue\s*\("#,
              .database, .databaseLoadInLaunch),
            p(#"\bDatabasePool\s*\("#,
              .database, .databaseLoadInLaunch),
            p(#"\bsqlite3_open\b"#,
              .database, .databaseLoadInLaunch),
            p(#"\bFMDatabase\s*\("#,
              .database, .databaseLoadInLaunch),
            // 同步重活：解码 / 编译
            p(#"\bUIImage\s*\(\s*(?:data|contentsOfFile)\s*:"#,
              .heavyWork, .heavyWorkInLaunch),
            p(#"\b(?:JSONDecoder|PropertyListDecoder)\s*\(\s*\)\s*\.decode\b"#,
              .heavyWork, .heavyWorkInLaunch),
            p(#"\b\w*[Dd]ecoder\.decode\s*\("#,
              .heavyWork, .heavyWorkInLaunch),
            p(#"\bNSKeyedUnarchiver\.unarchivedObject\b"#,
              .heavyWork, .heavyWorkInLaunch),
            p(#"\bCIImage\s*\(\s*contentsOf\s*:"#,
              .heavyWork, .heavyWorkInLaunch),
            p(#"\bNSRegularExpression\s*\(\s*pattern\s*:"#,
              .heavyWork, .heavyWorkInLaunch),
            p(#"\bCTFontManagerRegisterFontsForURL\b"#,
              .heavyWork, .heavyWorkInLaunch),
            // 授权请求
            p(#"\.requestWhenInUseAuthorization\s*\("#,
              .authorization, .authorizationPromptInLaunch),
            p(#"\.requestAlwaysAuthorization\s*\("#,
              .authorization, .authorizationPromptInLaunch),
            p(#"\.requestAuthorization\s*\("#,
              .authorization, .authorizationPromptInLaunch),
            p(#"\.requestTrackingAuthorization\s*\("#,
              .authorization, .authorizationPromptInLaunch),
            p(#"\.requestAccess\s*\(\s*for\s*:"#,
              .authorization, .authorizationPromptInLaunch),
            p(#"\.requestRecordPermission\s*\("#,
              .authorization, .authorizationPromptInLaunch),
        ]
        // 常见第三方 SDK 启动初始化（只登记形态，
        // 攒够 3 个才出「多个 SDK」提示，单个不吵）。
        let sdks: [(String, String)] = [
            (#"\bFirebaseApp\.configure\b"#, "Firebase"),
            (#"\bSentrySDK\.start\b"#, "Sentry"),
            (#"\bAmplitude\b[^\n;]*\.(?:instance|initialize)\b"#,
             "Amplitude"),
            (#"\bMixpanel\.initialize\b"#, "Mixpanel"),
            (#"\bAppsFlyerLib\.shared\(\)\.start\b"#, "AppsFlyer"),
            (#"\bGADMobileAds\.sharedInstance\(\)\.start\b"#,
             "Google Mobile Ads"),
            (#"\bOneSignal\.(?:initialize|setAppId)\b"#, "OneSignal"),
            (#"\bPurchases\.configure\b"#, "RevenueCat"),
            (#"\bPostHogSDK\.shared\.setup\b"#, "PostHog"),
            (#"\bBugsnag\.start\b"#, "Bugsnag"),
            (#"\bDatadog\.initialize\b"#, "Datadog"),
            (#"\bInstabug\.start\b"#, "Instabug"),
            (#"\bAdjust\.(?:appDidLaunch|initSdk)\b"#, "Adjust"),
            (#"\bBranch\.getInstance\(\)\.initSession\b"#, "Branch"),
            (#"\bFBSDKApplicationDelegate\.shared\b"#, "Facebook SDK"),
            (#"\bAnalytics\.setup\b"#, "Segment"),
        ]
        for (regex, label) in sdks {
            list.append(p(regex, .sdk, nil, .info, subject: label))
        }
        return list
    }

    // MARK: 主流程

    mutating func run() -> MXLaunchInspectorReport {
        collectDeclarations()
        collectDeferredRanges()
        collectPatternHits()

        var report = MXLaunchInspectorReport()
        report.scannedFileCount = swiftFiles.count
        report.scannedPlistCount = plistFiles.count

        let built = buildScopes()
        report.entryCount = built.entryCount
        var scopes = built.scopes
        scopes.append(contentsOf: expandHelpers(from: scopes))
        scopes = dedupeScopes(scopes)

        var siteByID: [String: MXLaunchSite] = [:]
        var findingByID: [String: MXLaunchFinding] = [:]
        func addSite(_ site: MXLaunchSite) {
            if siteByID[site.id] == nil { siteByID[site.id] = site }
        }
        func addFinding(_ finding: MXLaunchFinding) {
            if let existing = findingByID[finding.id] {
                // 同一处被多个作用域扫到：保留把握更高的。
                if existing.confidence == .possible,
                   finding.confidence == .likely {
                    findingByID[finding.id] = finding
                }
            } else {
                findingByID[finding.id] = finding
            }
        }

        // 入口形态
        for scope in built.entryScopes {
            let scan = scans[scope.fileIndex]
            let offset = scope.ranges.first?.location ?? 0
            addSite(MXLaunchSite(
                kind: .entry, subject: scope.label,
                scope: scope.label, filePath: scan.path,
                line: scan.line(forOffset: offset),
                nameRange: NSRange(location: offset, length: 0)
            ))
        }

        // 急切构造形态 + 聚合计数
        let eager = collectEagerState(
            appAndRootTypes: built.appAndRootTypes
        )
        for site in eager.sites { addSite(site) }
        if eager.counted.count >= 4, let first = eager.counted.first {
            addFinding(MXLaunchFinding(
                kind: .eagerStateObjects, severity: .info,
                confidence: .likely,
                subject: "\(eager.counted.count) × "
                    + eager.counted.map { $0.subject }
                        .joined(separator: ", "),
                scope: first.scope, filePath: first.filePath,
                line: first.line, nameRange: first.nameRange
            ))
        }

        // 启动作用域内的形态命中
        var sdkSites: [MXLaunchSite] = []
        var singletonFirst: [String: MXLaunchSite] = [:]
        for scope in scopes {
            let scan = scans[scope.fileIndex]
            for entry in patternHits[scope.fileIndex] {
                let offset = entry.hit.range.location
                guard scope.contains(offset) else { continue }
                if isDeferred(offset, fileIndex: scope.fileIndex) {
                    continue
                }
                let pattern = entry.pattern
                let subject = pattern.fixedSubject
                    ?? launchCollapsed(scan.ns.substring(
                        with: entry.hit.range
                    ))
                    .trimmingCharacters(
                        in: CharacterSet(charactersIn: " {")
                    )
                let site = MXLaunchSite(
                    kind: pattern.siteKind, subject: subject,
                    scope: scope.label, filePath: scan.path,
                    line: scan.line(forOffset: offset),
                    nameRange: entry.hit.range
                )
                addSite(site)
                if pattern.siteKind == .sdk { sdkSites.append(site) }
                guard let findingKind = pattern.findingKind
                else { continue }
                var severity = pattern.severity
                var confidence = scope.confidence
                if isMainAsync(offset, fileIndex: scope.fileIndex) {
                    // 主队列 async 只是挪到下一轮 runloop：
                    // 仍占主线程，但首帧多半已出，降档。
                    severity = .info
                    confidence = .possible
                }
                addFinding(MXLaunchFinding(
                    kind: findingKind, severity: severity,
                    confidence: confidence, subject: subject,
                    scope: scope.label, filePath: scan.path,
                    line: site.line, nameRange: entry.hit.range
                ))
            }
            // 单例访问（distinct 类型计数，首处登记）
            for hit in launchRegexHits(
                #"\b([A-Z]\w*)\.shared\b"#, in: scan
            ) where scope.contains(hit.range.location)
                && !isDeferred(
                    hit.range.location, fileIndex: scope.fileIndex
                ) {
                guard let name = hit.groups[1] else { continue }
                if singletonFirst[name] == nil {
                    let site = MXLaunchSite(
                        kind: .eagerState, subject: "\(name).shared",
                        scope: scope.label, filePath: scan.path,
                        line: scan.line(
                            forOffset: hit.range.location
                        ),
                        nameRange: hit.range
                    )
                    singletonFirst[name] = site
                    addSite(site)
                }
            }
            // 已延后闭包登记（只登记、不出提示）
            for site in deferredSites(in: scope) { addSite(site) }
            // 过长启动函数
            if scope.isFunctionBody {
                let lines = launchLineCount(scope)
                if lines > 40 {
                    let offset = scope.ranges.first?.location ?? 0
                    addFinding(MXLaunchFinding(
                        kind: .largeLaunchFunction,
                        severity: lines > 80 ? .warning : .info,
                        confidence: scope.confidence,
                        subject: "\(scope.label) · \(lines) lines",
                        scope: scope.label, filePath: scan.path,
                        line: scan.line(forOffset: offset),
                        nameRange: NSRange(
                            location: offset, length: 0
                        )
                    ))
                }
            }
            // TabView 页签数（App / 根视图 body 作用域）
            if scope.label.hasSuffix(".body") {
                let tabItems = launchRegexHits(
                    #"\.tabItem\s*\{"#, in: scan
                ).filter { scope.contains($0.range.location) }
                if tabItems.count >= 5, let first = tabItems.first {
                    addFinding(MXLaunchFinding(
                        kind: .eagerTabViews, severity: .info,
                        confidence: scope.confidence,
                        subject: "\(tabItems.count) × tabItem",
                        scope: scope.label, filePath: scan.path,
                        line: scan.line(
                            forOffset: first.range.location
                        ),
                        nameRange: first.range
                    ))
                }
            }
        }

        // 多个 SDK 聚合
        var sdkLabels: [String] = []
        for site in sdkSites where !sdkLabels.contains(site.subject) {
            sdkLabels.append(site.subject)
        }
        if sdkLabels.count >= 3, let first = sdkSites.first {
            addFinding(MXLaunchFinding(
                kind: .manySDKsInLaunch, severity: .warning,
                confidence: .likely,
                subject: "\(sdkLabels.count) × SDK: "
                    + sdkLabels.joined(separator: ", "),
                scope: first.scope, filePath: first.filePath,
                line: first.line, nameRange: first.nameRange
            ))
        }
        // 多个单例聚合
        if singletonFirst.count >= 5,
           let first = singletonFirst.values.sorted(
               by: { ($0.filePath, $0.line) < ($1.filePath, $1.line) }
           ).first {
            addFinding(MXLaunchFinding(
                kind: .manySingletonsInLaunch, severity: .info,
                confidence: .possible,
                subject: "\(singletonFirst.count) × .shared: "
                    + singletonFirst.keys.sorted()
                        .joined(separator: ", "),
                scope: first.scope, filePath: first.filePath,
                line: first.line, nameRange: first.nameRange
            ))
        }

        // 启动度量（全项目查，有则登记并抑制提示）
        let metrics = collectMetrics(scopes: scopes)
        for site in metrics { addSite(site) }

        // Info.plist 启动屏
        for plist in plistFiles
        where (plist.path as NSString).lastPathComponent
            == "Info.plist"
            && !plist.content.contains("UILaunchScreen")
            && !plist.content.contains("UILaunchStoryboardName") {
            addFinding(MXLaunchFinding(
                kind: .missingLaunchScreen, severity: .info,
                confidence: .likely,
                subject: "UILaunchScreen / UILaunchStoryboardName",
                scope: "Info.plist", filePath: plist.path,
                line: 1, nameRange: NSRange(location: 0, length: 0)
            ))
        }

        report.sites = siteByID.values.sorted {
            ($0.filePath, $0.line, $0.kind.rawValue, $0.subject)
                < ($1.filePath, $1.line, $1.kind.rawValue, $1.subject)
        }
        report.findings = findingByID.values.sorted {
            ($0.severity.sortOrder, $0.filePath, $0.line,
             $0.kind.rawValue, $0.subject)
                < ($1.severity.sortOrder, $1.filePath, $1.line,
                   $1.kind.rawValue, $1.subject)
        }

        // 无启动度量（形态不少却没打点）
        let launchSiteCount = report.sites.filter {
            $0.kind != .entry && $0.kind != .deferred
                && $0.kind != .metrics
        }.count
        if metrics.isEmpty, report.entryCount > 0,
           report.findings.count >= 2 || launchSiteCount >= 6,
           let anchor = report.sites.first(
               where: { $0.kind == .entry }
           ) {
            report.findings.append(MXLaunchFinding(
                kind: .missingLaunchMetrics, severity: .info,
                confidence: .possible,
                subject: "os_signpost / MetricKit",
                scope: anchor.scope, filePath: anchor.filePath,
                line: anchor.line, nameRange: anchor.nameRange
            ))
            report.findings.sort {
                ($0.severity.sortOrder, $0.filePath, $0.line,
                 $0.kind.rawValue, $0.subject)
                    < ($1.severity.sortOrder, $1.filePath, $1.line,
                       $1.kind.rawValue, $1.subject)
            }
        }
        return report
    }

    // MARK: 声明收集

    private mutating func collectDeclarations() {
        let typePattern =
            #"(?:^|\n)[ \t]*((?:@\w+(?:\([^)\n]*\))?[ \t]*\n?[ \t]*)*)"#
            + #"(?:(?:public|internal|private|fileprivate|final|open)[ \t]+)*"#
            + #"(struct|class|actor|enum|extension)[ \t]+([A-Za-z_]\w*)"#
            + #"[ \t]*(?:<[^>{}\n]*>)?[ \t]*(?::([^{]+))?\{"#
        let funcPattern =
            #"(?:^|\n)[ \t]*(?:@\w+(?:\([^)\n]*\))?[ \t]*)*"#
            + #"(?:(?:public|internal|private|fileprivate|final|open|override|static|class|mutating|nonisolated)[ \t]+)*"#
            + #"func[ \t]+([A-Za-z_]\w*)[ \t]*(?:<[^>{}\n]*>)?"#
            + #"[ \t]*\(([^)]*)\)([^{]*)\{"#
        let initPattern =
            #"(?:^|\n)[ \t]*(?:@\w+(?:\([^)\n]*\))?[ \t]*)*"#
            + #"(?:(?:public|internal|private|fileprivate|required|convenience|override)[ \t]+)*"#
            + #"init[?!]?[ \t]*\(([^)]*)\)([^{]*)\{"#
        let bodyPattern =
            #"(?:^|\n)[ \t]*(?:@\w+(?:\([^)\n]*\))?[ \t]*)*"#
            + #"(?:(?:public|internal|private|fileprivate)[ \t]+)*"#
            + #"var[ \t]+body[ \t]*:[ \t]*some[ \t]+(View|Scene)[ \t]*\{"#
        for (fileIndex, scan) in scans.enumerated() {
            for hit in launchRegexHits(typePattern, in: scan) {
                guard let kind = hit.groups[2],
                      let name = hit.groups[3] else { continue }
                let open = hit.range.location + hit.range.length - 1
                let close = scan.matchingBrace(from: open)
                let conformances = (hit.groups[4] ?? "")
                    .split(separator: ",")
                    .map {
                        $0.trimmingCharacters(in: .whitespaces)
                            .split(separator: ".").last
                            .map(String.init) ?? ""
                    }
                    .map {
                        $0.split(separator: "<").first
                            .map(String.init) ?? $0
                    }
                    .filter { !$0.isEmpty }
                let attributes = hit.groups[1] ?? ""
                types.append(LaunchTypeDecl(
                    name: name, kind: kind,
                    conformances: conformances,
                    fileIndex: fileIndex,
                    body: NSRange(
                        location: open + 1,
                        length: max(0, close - open - 1)
                    ),
                    declRange: hit.range,
                    isMain: attributes.contains("@main")
                        || attributes.contains("@UIApplicationMain")
                ))
            }
            func addFunc(
                name: String, params: String, hit: LaunchRegexHit,
                signatureTail: String
            ) {
                // 无函数体的声明（协议要求）后面跟的 { 是
                // 下一个声明的，签名尾巴里有 } / ; / func
                // 就不是这个函数的体，丢弃。
                if signatureTail.contains("}")
                    || signatureTail.contains(";")
                    || signatureTail.contains("func ")
                    || signatureTail.count > 300 {
                    return
                }
                let open = hit.range.location + hit.range.length - 1
                let close = scan.matchingBrace(from: open)
                let owner = types
                    .filter {
                        $0.fileIndex == fileIndex
                            && hit.range.location >= $0.body.location
                            && hit.range.location
                                < $0.body.location + $0.body.length
                    }
                    .min { $0.body.length < $1.body.length }
                funcs.append(LaunchFuncDecl(
                    name: name, params: params,
                    fileIndex: fileIndex,
                    body: NSRange(
                        location: open + 1,
                        length: max(0, close - open - 1)
                    ),
                    declRange: hit.range,
                    typeName: owner?.name
                ))
            }
            for hit in launchRegexHits(funcPattern, in: scan) {
                guard let name = hit.groups[1] else { continue }
                addFunc(
                    name: name, params: hit.groups[2] ?? "",
                    hit: hit, signatureTail: hit.groups[3] ?? ""
                )
            }
            for hit in launchRegexHits(initPattern, in: scan) {
                addFunc(
                    name: "init", params: hit.groups[1] ?? "",
                    hit: hit, signatureTail: hit.groups[2] ?? ""
                )
            }
            for hit in launchRegexHits(bodyPattern, in: scan) {
                addFunc(
                    name: "body", params: hit.groups[1] ?? "",
                    hit: hit, signatureTail: ""
                )
            }
        }
    }

    private mutating func collectDeferredRanges() {
        for scan in scans {
            var deferred: [NSRange] = []
            var mainAsync: [NSRange] = []
            func closureBody(_ hit: LaunchRegexHit) -> NSRange? {
                let open = hit.range.location + hit.range.length - 1
                guard open < scan.units.count,
                      scan.units[open] == 0x7B else { return nil }
                let close = scan.matchingBrace(from: open)
                return NSRange(
                    location: open + 1,
                    length: max(0, close - open - 1)
                )
            }
            for hit in launchRegexHits(
                #"\bTask\s*(?:\.detached)?\s*(?:\([^)]*\))?\s*\{"#,
                in: scan
            ) {
                if let body = closureBody(hit) { deferred.append(body) }
            }
            for hit in launchRegexHits(
                #"\.(async|asyncAfter)\s*(?:\([^)]*\))?\s*\{"#,
                in: scan
            ) {
                guard let body = closureBody(hit) else { continue }
                let lookback = scan.text(
                    from: max(0, hit.range.location - 80),
                    to: hit.range.location
                )
                let isMain = lookback.contains("DispatchQueue.main")
                    || lookback.contains("OperationQueue.main")
                if hit.groups[1] == "asyncAfter" || !isMain {
                    deferred.append(body)
                } else {
                    mainAsync.append(body)
                }
            }
            for hit in launchRegexHits(
                #"\.task\s*(?:\([^)]*\))?\s*\{"#, in: scan
            ) {
                if let body = closureBody(hit) { deferred.append(body) }
            }
            deferredRanges.append(deferred)
            mainAsyncRanges.append(mainAsync)
        }
    }

    private mutating func collectPatternHits() {
        let table = LaunchWorker.patterns
        for scan in scans {
            var hits: [LaunchPatternHit] = []
            for pattern in table {
                for hit in launchRegexHits(pattern.regex, in: scan) {
                    hits.append(LaunchPatternHit(
                        pattern: pattern, hit: hit
                    ))
                }
            }
            patternHits.append(hits)
        }
    }

    private func isDeferred(_ offset: Int, fileIndex: Int) -> Bool {
        deferredRanges[fileIndex].contains {
            offset >= $0.location
                && offset < $0.location + $0.length
        }
    }

    private func isMainAsync(_ offset: Int, fileIndex: Int) -> Bool {
        mainAsyncRanges[fileIndex].contains {
            offset >= $0.location
                && offset < $0.location + $0.length
        }
    }

    // MARK: 启动作用域认定

    private struct BuiltScopes {
        var scopes: [LaunchScope] = []
        var entryScopes: [LaunchScope] = []
        var entryCount: Int = 0
        var appAndRootTypes: [LaunchTypeDecl] = []
    }

    private func typeDecls(named name: String) -> [LaunchTypeDecl] {
        types.filter { $0.name == name }
    }

    private func conforms(
        _ type: LaunchTypeDecl, to protocolName: String
    ) -> Bool {
        // 本体与 extension 任一声明了该遵循即算。
        types.contains {
            $0.name == type.name
                && $0.conformances.contains(protocolName)
        }
    }

    private func funcs(
        named name: String, inType typeName: String?
    ) -> [LaunchFuncDecl] {
        funcs.filter { $0.name == name && $0.typeName == typeName }
    }

    /// 类型体本层（深度 1）片段：存储属性初始化器所在层，
    /// 不含方法/计算属性体内部。
    private func depthOneSegments(
        of type: LaunchTypeDecl
    ) -> [NSRange] {
        let scan = scans[type.fileIndex]
        var segments: [NSRange] = []
        var depth = 1
        var segmentStart: Int? = type.body.location
        let end = type.body.location + type.body.length
        var index = type.body.location
        while index < end {
            let unit = scan.units[index]
            if unit == 0x7B {
                if depth == 1, let start = segmentStart,
                   index > start {
                    segments.append(NSRange(
                        location: start, length: index - start
                    ))
                }
                depth += 1
                segmentStart = nil
            } else if unit == 0x7D {
                depth -= 1
                if depth == 1 { segmentStart = index + 1 }
            }
            index += 1
        }
        if let start = segmentStart, end > start {
            segments.append(NSRange(
                location: start, length: end - start
            ))
        }
        return segments
    }

    private func scope(
        label: String, fileIndex: Int, ranges: [NSRange],
        confidence: MXLaunchConfidence, isFunctionBody: Bool,
        typeName: String?
    ) -> LaunchScope {
        LaunchScope(
            label: label, fileIndex: fileIndex, ranges: ranges,
            confidence: confidence,
            isFunctionBody: isFunctionBody, typeName: typeName
        )
    }

    private func buildScopes() -> BuiltScopes {
        var built = BuiltScopes()
        var rootViewNames: Set<String> = []
        var rootControllerNames: Set<String> = []

        // @main App：init / body / 存储属性
        let appTypes = types.filter {
            $0.isMain || conforms($0, to: "App")
        }
        for type in appTypes where type.kind != "extension" {
            built.entryCount += 1
            built.appAndRootTypes.append(type)
            for decl in funcs(named: "init", inType: type.name) {
                let entry = scope(
                    label: "\(type.name).init",
                    fileIndex: decl.fileIndex, ranges: [decl.body],
                    confidence: .likely, isFunctionBody: true,
                    typeName: type.name
                )
                built.scopes.append(entry)
                built.entryScopes.append(entry)
            }
            for decl in funcs(named: "body", inType: type.name) {
                let entry = scope(
                    label: "\(type.name).body",
                    fileIndex: decl.fileIndex, ranges: [decl.body],
                    confidence: .likely, isFunctionBody: false,
                    typeName: type.name
                )
                built.scopes.append(entry)
                built.entryScopes.append(entry)
                // 根视图：body 里构造的项目内 View 类型
                let scan = scans[decl.fileIndex]
                for hit in launchRegexHits(
                    #"\b([A-Z]\w*)\s*\("#, in: scan
                ) where decl.body.location <= hit.range.location
                    && hit.range.location
                        < decl.body.location + decl.body.length {
                    guard let name = hit.groups[1] else { continue }
                    if typeDecls(named: name).contains(where: {
                        conforms($0, to: "View")
                    }) {
                        rootViewNames.insert(name)
                    }
                }
            }
            let props = scope(
                label: "\(type.name).properties",
                fileIndex: type.fileIndex,
                ranges: depthOneSegments(of: type),
                confidence: .likely, isFunctionBody: false,
                typeName: type.name
            )
            built.scopes.append(props)
            built.entryScopes.append(props)
        }

        // AppDelegate / SceneDelegate 启动回调
        for decl in funcs where decl.name == "application"
            || decl.name == "scene" {
            guard let typeName = decl.typeName else { continue }
            let label: String
            if decl.params.contains("didFinishLaunchingWithOptions") {
                label = "\(typeName).application(didFinishLaunching)"
            } else if decl.params
                .contains("willFinishLaunchingWithOptions") {
                label = "\(typeName).application(willFinishLaunching)"
            } else if decl.params.contains("willConnectTo") {
                label = "\(typeName).scene(willConnectTo)"
            } else {
                continue
            }
            // 类型须是 delegate（遵循协议或名字像 delegate），
            // 避免普通类的同名方法被当启动入口。
            let isDelegate = (typeDecls(named: typeName).contains {
                conforms($0, to: "UIApplicationDelegate")
                    || conforms($0, to: "UIWindowSceneDelegate")
                    || conforms($0, to: "UISceneDelegate")
            }) || typeName.hasSuffix("AppDelegate")
                || typeName.hasSuffix("SceneDelegate")
            guard isDelegate else { continue }
            built.entryCount += 1
            let entry = scope(
                label: label, fileIndex: decl.fileIndex,
                ranges: [decl.body], confidence: .likely,
                isFunctionBody: true, typeName: typeName
            )
            built.scopes.append(entry)
            built.entryScopes.append(entry)
            // UIKit 根控制器：rootViewController = X()
            let scan = scans[decl.fileIndex]
            let bodyText = scan.text(
                from: decl.body.location,
                to: decl.body.location + decl.body.length
            )
            if bodyText.contains("rootViewController") {
                for hit in launchRegexHits(
                    #"\b([A-Z]\w*)\s*\("#, in: scan
                ) where decl.body.location <= hit.range.location
                    && hit.range.location
                        < decl.body.location + decl.body.length {
                    guard let name = hit.groups[1] else { continue }
                    if typeDecls(named: name).contains(where: {
                        conforms($0, to: "UIViewController")
                    }) {
                        rootControllerNames.insert(name)
                    }
                }
            }
        }

        // 根视图：init / body / onAppear + 存储属性
        for name in rootViewNames.sorted() {
            for type in typeDecls(named: name)
            where type.kind != "extension" {
                built.appAndRootTypes.append(type)
                built.scopes.append(scope(
                    label: "\(name).properties",
                    fileIndex: type.fileIndex,
                    ranges: depthOneSegments(of: type),
                    confidence: .likely, isFunctionBody: false,
                    typeName: name
                ))
            }
            for decl in funcs(named: "init", inType: name) {
                built.scopes.append(scope(
                    label: "\(name).init",
                    fileIndex: decl.fileIndex, ranges: [decl.body],
                    confidence: .likely, isFunctionBody: true,
                    typeName: name
                ))
            }
            for decl in funcs(named: "body", inType: name) {
                built.scopes.append(scope(
                    label: "\(name).body",
                    fileIndex: decl.fileIndex, ranges: [decl.body],
                    confidence: .likely, isFunctionBody: false,
                    typeName: name
                ))
                // onAppear 闭包（.task 已按延后处理，不建作用域）
                let scan = scans[decl.fileIndex]
                for hit in launchRegexHits(
                    #"\.onAppear\s*\{"#, in: scan
                ) where decl.body.location <= hit.range.location
                    && hit.range.location
                        < decl.body.location + decl.body.length {
                    let open = hit.range.location
                        + hit.range.length - 1
                    let close = scan.matchingBrace(from: open)
                    built.scopes.append(scope(
                        label: "\(name).onAppear",
                        fileIndex: decl.fileIndex,
                        ranges: [NSRange(
                            location: open + 1,
                            length: max(0, close - open - 1)
                        )],
                        confidence: .likely, isFunctionBody: true,
                        typeName: name
                    ))
                }
            }
        }

        // 根控制器 viewDidLoad；认不出根时所有 VC 的
        // viewDidLoad 按「有可能」算。
        let controllerTypes = types.filter {
            $0.kind == "class"
                && conforms($0, to: "UIViewController")
        }
        for type in controllerTypes {
            let isRoot = rootControllerNames.contains(type.name)
            if !rootControllerNames.isEmpty && !isRoot { continue }
            for decl in funcs(named: "viewDidLoad", inType: type.name) {
                built.scopes.append(scope(
                    label: "\(type.name).viewDidLoad",
                    fileIndex: decl.fileIndex, ranges: [decl.body],
                    confidence: isRoot ? .likely : .possible,
                    isFunctionBody: true, typeName: type.name
                ))
            }
            if isRoot {
                built.appAndRootTypes.append(type)
            }
        }

        // 任意 View 的 init：会被反复调用，重活按「有可能」报
        // （根视图 init 已有 likely 作用域，去重时保留高把握）。
        for type in types where type.kind == "struct"
            && conforms(type, to: "View") {
            for decl in funcs(named: "init", inType: type.name) {
                built.scopes.append(scope(
                    label: "\(type.name).init",
                    fileIndex: decl.fileIndex, ranges: [decl.body],
                    confidence: .possible, isFunctionBody: true,
                    typeName: type.name
                ))
            }
        }
        return built
    }

    private func dedupeScopes(
        _ scopes: [LaunchScope]
    ) -> [LaunchScope] {
        var byKey: [String: LaunchScope] = [:]
        var order: [String] = []
        for scope in scopes {
            if let existing = byKey[scope.key] {
                if existing.confidence == .possible,
                   scope.confidence == .likely {
                    byKey[scope.key] = scope
                }
            } else {
                byKey[scope.key] = scope
                order.append(scope.key)
            }
        }
        return order.compactMap { byKey[$0] }
    }

    /// 一层展开：启动作用域直接调用的辅助函数、直接构造的
    /// 项目内类型的 init 与存储属性。延后闭包里的调用不展开。
    private func expandHelpers(
        from scopes: [LaunchScope]
    ) -> [LaunchScope] {
        var helpers: [LaunchScope] = []
        let containers: Set<String> = [
            "WindowGroup", "Window", "DocumentGroup",
            "NavigationStack", "NavigationSplitView", "TabView",
            "VStack", "HStack", "ZStack", "List", "Form",
            "ScrollView", "Group", "Section", "Text", "Image",
            "Button", "Spacer", "Color", "EmptyView",
        ]
        for scope in scopes where scope.confidence == .likely {
            let scan = scans[scope.fileIndex]
            // 辅助函数调用
            for hit in launchRegexHits(
                #"(?:\b([A-Za-z_]\w*)\s*\.\s*)?\b([a-z]\w*)\s*\("#,
                in: scan
            ) where scope.contains(hit.range.location)
                && !isDeferred(
                    hit.range.location, fileIndex: scope.fileIndex
                ) {
                guard let name = hit.groups[2],
                      name != "body", name != "init" else { continue }
                let receiver = hit.groups[1]
                var candidates = funcs.filter { $0.name == name }
                if let receiver, receiver != "self" {
                    candidates = candidates.filter {
                        $0.typeName == receiver
                    }
                } else {
                    let sameType = candidates.filter {
                        $0.typeName == scope.typeName
                            || $0.typeName == nil
                    }
                    if !sameType.isEmpty {
                        candidates = sameType
                    } else if candidates.count != 1 {
                        // 同名多个又对不上类型：认不出，不展开
                        candidates = []
                    }
                }
                for decl in candidates {
                    helpers.append(LaunchScope(
                        label: "\(name)() ← \(scope.label)",
                        fileIndex: decl.fileIndex,
                        ranges: [decl.body],
                        confidence: .possible,
                        isFunctionBody: true,
                        typeName: decl.typeName
                    ))
                }
            }
            // 构造项目内类型：其 init 与存储属性都在启动路径
            for hit in launchRegexHits(
                #"\b([A-Z]\w*)\s*\("#, in: scan
            ) where scope.contains(hit.range.location)
                && !isDeferred(
                    hit.range.location, fileIndex: scope.fileIndex
                ) {
                guard let name = hit.groups[1],
                      !containers.contains(name) else { continue }
                for type in typeDecls(named: name)
                where type.kind != "extension" {
                    helpers.append(LaunchScope(
                        label: "\(name).properties ← \(scope.label)",
                        fileIndex: type.fileIndex,
                        ranges: depthOneSegments(of: type),
                        confidence: .possible,
                        isFunctionBody: false, typeName: name
                    ))
                }
                for decl in funcs(named: "init", inType: name) {
                    helpers.append(LaunchScope(
                        label: "\(name).init ← \(scope.label)",
                        fileIndex: decl.fileIndex,
                        ranges: [decl.body],
                        confidence: .possible,
                        isFunctionBody: true, typeName: name
                    ))
                }
            }
        }
        return helpers
    }

    // MARK: 急切构造 / 已延后 / 度量

    /// App 与根视图/根控制器的存储属性急切构造清单。
    /// counted 是计入聚合提示的（@StateObject 等与普通
    /// 存储属性构造；@State 值类型只登记不计数）。
    private func collectEagerState(
        appAndRootTypes: [LaunchTypeDecl]
    ) -> (sites: [MXLaunchSite], counted: [MXLaunchSite]) {
        var sites: [MXLaunchSite] = []
        var counted: [MXLaunchSite] = []
        var seen: Set<String> = []
        for type in appAndRootTypes {
            let scan = scans[type.fileIndex]
            func consider(
                hit: LaunchRegexHit, subject: String, counts: Bool
            ) {
                guard scan.depth(
                    of: hit.range.location, in: type.body
                ) == 1 else { return }
                // static 存储属性是懒初始化，不算急切构造
                let lineStart = scan.lineStarts[
                    scan.line(forOffset: hit.range.location) - 1
                ]
                let prefix = scan.text(
                    from: lineStart, to: hit.range.location
                )
                if prefix.contains("static")
                    || prefix.contains("class var")
                    || prefix.contains("class let") {
                    return
                }
                let site = MXLaunchSite(
                    kind: .eagerState, subject: subject,
                    scope: "\(type.name).properties",
                    filePath: scan.path,
                    line: scan.line(forOffset: hit.range.location),
                    nameRange: hit.range
                )
                guard seen.insert(site.id).inserted else { return }
                sites.append(site)
                if counts { counted.append(site) }
            }
            for hit in launchRegexHits(
                #"@(StateObject|ObservedObject|UIApplicationDelegateAdaptor|State)\b[^\n=]*=\s*([A-Z]\w*)\s*\("#,
                in: scan
            ) where hit.range.location >= type.body.location
                && hit.range.location
                    < type.body.location + type.body.length {
                guard let wrapper = hit.groups[1],
                      let constructed = hit.groups[2]
                else { continue }
                consider(
                    hit: hit,
                    subject: "@\(wrapper) \(constructed)()",
                    counts: wrapper != "State"
                )
            }
            for hit in launchRegexHits(
                #"(?m)^[ \t]*(?:private[ \t]+)?(?:let|var)[ \t]+(\w+)[ \t]*(?::[^=\n]+)?=[ \t]*([A-Z]\w*)[ \t]*\("#,
                in: scan
            ) where hit.range.location >= type.body.location
                && hit.range.location
                    < type.body.location + type.body.length {
                guard let property = hit.groups[1],
                      let constructed = hit.groups[2]
                else { continue }
                // body 等计算属性没有 = 构造，不会命中；
                // 视图构造（如 let header = HeaderView()）
                // 同样是急切构造，照登记。
                consider(
                    hit: hit,
                    subject: "\(property) = \(constructed)()",
                    counts: true
                )
            }
        }
        return (sites, counted)
    }

    /// 启动作用域里直接出现的延后闭包登记。
    private func deferredSites(
        in scope: LaunchScope
    ) -> [MXLaunchSite] {
        let scan = scans[scope.fileIndex]
        var sites: [MXLaunchSite] = []
        let probes: [(String, String)] = [
            (#"\bTask\s*(?:\.detached)?\s*(?:\([^)]*\))?\s*\{"#,
             "Task { … }"),
            (#"\.asyncAfter\s*(?:\([^)]*\))?\s*\{"#,
             "asyncAfter { … }"),
            (#"\.async\s*(?:\([^)]*\))?\s*\{"#, "async { … }"),
            (#"\.task\s*(?:\([^)]*\))?\s*\{"#, ".task { … }"),
        ]
        for (pattern, subject) in probes {
            for hit in launchRegexHits(pattern, in: scan)
            where scope.contains(hit.range.location) {
                // 已在更外层延后闭包里的不重复登记
                let opening = hit.range.location
                let nested = deferredRanges[scope.fileIndex].contains {
                    opening > $0.location
                        && opening < $0.location + $0.length
                }
                if nested { continue }
                var label = subject
                if subject.hasPrefix("async ") {
                    let lookback = scan.text(
                        from: max(0, opening - 80), to: opening
                    )
                    if lookback.contains("DispatchQueue.main")
                        || lookback.contains("OperationQueue.main") {
                        label = "DispatchQueue.main.async { … }"
                    }
                }
                sites.append(MXLaunchSite(
                    kind: .deferred, subject: label,
                    scope: scope.label, filePath: scan.path,
                    line: scan.line(forOffset: opening),
                    nameRange: hit.range
                ))
            }
        }
        return sites
    }

    /// 启动度量形态（全项目）：os_signpost / MetricKit。
    private func collectMetrics(
        scopes: [LaunchScope]
    ) -> [MXLaunchSite] {
        var sites: [MXLaunchSite] = []
        let probes: [(String, String)] = [
            (#"\bos_signpost\b"#, "os_signpost"),
            (#"\bOSSignpost\w*\b"#, "OSSignposter"),
            (#"\bMXMetricManager\b"#, "MXMetricManager"),
            (#"\bMXSignpost\w*\b"#, "MXSignpost"),
            (#"\.signpost\s*\("#, "signpost()"),
        ]
        for (fileIndex, scan) in scans.enumerated() {
            for (pattern, subject) in probes {
                for hit in launchRegexHits(pattern, in: scan) {
                    let owner = scopes.first {
                        $0.fileIndex == fileIndex
                            && $0.contains(hit.range.location)
                    }
                    sites.append(MXLaunchSite(
                        kind: .metrics, subject: subject,
                        scope: owner?.label ?? "project",
                        filePath: scan.path,
                        line: scan.line(
                            forOffset: hit.range.location
                        ),
                        nameRange: hit.range
                    ))
                }
            }
        }
        var seen: Set<String> = []
        return sites.filter { seen.insert($0.id).inserted }
    }

    /// 启动函数体非空行数（纯花括号行不算）。
    private func launchLineCount(_ scope: LaunchScope) -> Int {
        let scan = scans[scope.fileIndex]
        var count = 0
        for range in scope.ranges {
            let text = scan.text(
                from: range.location,
                to: range.location + range.length
            )
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(
                    in: .whitespaces
                )
                if !trimmed.isEmpty && trimmed != "{"
                    && trimmed != "}" {
                    count += 1
                }
            }
        }
        return count
    }
}

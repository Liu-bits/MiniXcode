import Foundation

// MARK: - 能耗检查器提示（纯逻辑，UI 在 EnergyInspectorView）
//
// 这是**静态**能耗检查，不是 Xcode 的 Energy Impact 报告 /
// Instruments Energy Log：MiniXcode 没有真机调试后端，测不到
// 运行中 App 的 CPU/GPU/网络/定位真实耗电，也没有唤醒次数与
// 电量曲线。这里从项目源码（编辑缓冲，未保存也算）扫描经典
// 耗电形态——定时器 / 显示刷新 / 定位 / 运动传感器 / 后台
// 持有 / 音视频采集 / 蓝牙扫描 / 无限动画——先给一份「能耗
// 形态清单」，再对经典耗电问题提示：
//
// - 高频重复定时器（<1 秒，<0.1 秒警告）、重复定时器全项目
//   从不 invalidate、空转忙等循环、短间隔轮询循环
//   （while + Task.sleep <5 秒）；
// - CADisplayLink 从不暂停/失效、90/120Hz 高帧率、
//   rendersContinuously、isIdleTimerDisabled 常亮、
//   亮度拉满；
// - 定位最高精度 / 无距离过滤 / 后台定位 / 关自动暂停、
//   startUpdatingLocation/Heading 全项目从不 stop；
// - 运动传感器采样间隔过短（>30Hz）、start…Updates 从不
//   stop；
// - AVCaptureSession startRunning 从不 stopRunning、
//   AVAudioSession setActive(true) 从不失活、蓝牙允许重复
//   扫描结果、scanForPeripherals 从不 stopScan；
// - repeatForever / repeatCount 无限动画、
//   beginBackgroundTask / beginActivity 从不 end、
//   Info.plist 的 UIBackgroundModes 里 location/audio/voip
//   等常驻型后台模式；
// - 项目级：耗电形态不少却全项目没有任何低电量模式 /
//   热状态适配（isLowPowerModeEnabled / thermalState）。
//
// 诚实边界：本地正则 + 字面量数值解析，无类型推断与语义
// 分析。变量算出的间隔看不到；「从不 stop/invalidate/end」
// 是全项目没找到对应调用，封装层、系统自动回收、页面
// 生命周期里别处停的都可能让提示不成立，所以这类标
// 「有可能」。真实耗电须在真机上用 Xcode Energy Impact /
// Instruments Energy Log / 设置里的电池用量复核。注释与
// 字符串先遮罩（SwiftSourceMask），注释里的假 Timer /
// 假定位不误报。

/// 能耗形态清单里的一类形态。
public enum MXEnergySiteKind: String, Equatable, Sendable {
    case timer
    case display
    case location
    case motion
    case background
    case capture
    case bluetooth
    case animation

    public func title(chinese: Bool) -> String {
        switch self {
        case .timer: return chinese ? "定时器" : "Timer"
        case .display: return chinese ? "显示刷新" : "Display"
        case .location: return chinese ? "定位" : "Location"
        case .motion: return chinese ? "运动传感器" : "Motion"
        case .background: return chinese ? "后台" : "Background"
        case .capture: return chinese ? "音视频采集" : "Capture"
        case .bluetooth: return chinese ? "蓝牙" : "Bluetooth"
        case .animation: return chinese ? "动画" : "Animation"
        }
    }

    public var systemImage: String {
        switch self {
        case .timer: return "timer"
        case .display: return "display"
        case .location: return "location"
        case .motion: return "gyroscope"
        case .background: return "moon.zzz"
        case .capture: return "video"
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case .animation: return "play.circle"
        }
    }
}

/// 清单里的一处能耗形态（点按跳源码）。
public struct MXEnergySite: Identifiable, Equatable, Sendable {
    public var kind: MXEnergySiteKind
    public var subject: String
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

public enum MXEnergySeverity: String, Equatable, Sendable {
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
/// （停止调用可能在封装层、生命周期别处处理）。
public enum MXEnergyConfidence: String, Equatable, Sendable {
    case likely
    case possible

    public func title(chinese: Bool) -> String {
        switch self {
        case .likely: return chinese ? "很可能" : "Likely"
        case .possible: return chinese ? "有可能" : "Possible"
        }
    }
}

/// 能耗提示种类。
public enum MXEnergyFindingKind: String, Equatable, Sendable {
    case frequentTimer
    case timerNeverInvalidated
    case busyWaitLoop
    case frequentPolling
    case displayLinkNeverPaused
    case highFrameRate
    case idleTimerDisabled
    case maxBrightness
    case bestLocationAccuracy
    case noDistanceFilter
    case backgroundLocation
    case locationNeverStopped
    case motionHighFrequency
    case motionNeverStopped
    case captureNeverStopped
    case bluetoothDuplicateScan
    case bluetoothNeverStopped
    case endlessAnimation
    case backgroundHoldNeverEnded
    case backgroundModesPlist
    case missingLowPowerAdaptation

    public var systemImage: String {
        switch self {
        case .frequentTimer, .frequentPolling:
            return "timer"
        case .timerNeverInvalidated:
            return "arrow.triangle.2.circlepath"
        case .busyWaitLoop:
            return "cpu"
        case .displayLinkNeverPaused, .highFrameRate:
            return "display"
        case .idleTimerDisabled, .maxBrightness:
            return "sun.max"
        case .bestLocationAccuracy, .noDistanceFilter,
             .backgroundLocation, .locationNeverStopped:
            return "location"
        case .motionHighFrequency, .motionNeverStopped:
            return "gyroscope"
        case .captureNeverStopped:
            return "video"
        case .bluetoothDuplicateScan, .bluetoothNeverStopped:
            return "antenna.radiowaves.left.and.right"
        case .endlessAnimation:
            return "infinity"
        case .backgroundHoldNeverEnded, .backgroundModesPlist:
            return "moon.zzz"
        case .missingLowPowerAdaptation:
            return "battery.25"
        }
    }
}

/// 一条能耗提示。subject 是涉事形态摘要（间隔/模式名等）。
public struct MXEnergyFinding: Identifiable, Equatable, Sendable {
    public var kind: MXEnergyFindingKind
    public var severity: MXEnergySeverity
    public var confidence: MXEnergyConfidence
    public var subject: String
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
        case .frequentTimer:
            return chinese ? "高频重复定时器" : "Frequent Repeating Timer"
        case .timerNeverInvalidated:
            return chinese ? "定时器从不失效"
                : "Timer Never Invalidated"
        case .busyWaitLoop:
            return chinese ? "空转忙等循环" : "Busy-Wait Loop"
        case .frequentPolling:
            return chinese ? "短间隔轮询循环" : "Frequent Polling Loop"
        case .displayLinkNeverPaused:
            return chinese ? "DisplayLink 从不暂停"
                : "Display Link Never Paused"
        case .highFrameRate:
            return chinese ? "高帧率刷新" : "High Frame Rate"
        case .idleTimerDisabled:
            return chinese ? "屏幕常亮（关自动锁定）"
                : "Screen Kept Awake"
        case .maxBrightness:
            return chinese ? "亮度拉满" : "Maximum Brightness"
        case .bestLocationAccuracy:
            return chinese ? "定位最高精度" : "Best Location Accuracy"
        case .noDistanceFilter:
            return chinese ? "定位无距离过滤"
                : "No Location Distance Filter"
        case .backgroundLocation:
            return chinese ? "后台持续定位" : "Background Location"
        case .locationNeverStopped:
            return chinese ? "定位从不停止" : "Location Never Stopped"
        case .motionHighFrequency:
            return chinese ? "运动传感器高频采样"
                : "High-Frequency Motion Sampling"
        case .motionNeverStopped:
            return chinese ? "运动传感器从不停止"
                : "Motion Updates Never Stopped"
        case .captureNeverStopped:
            return chinese ? "音视频采集从不停止"
                : "Capture Never Stopped"
        case .bluetoothDuplicateScan:
            return chinese ? "蓝牙允许重复扫描结果"
                : "Bluetooth Duplicate Scan Results"
        case .bluetoothNeverStopped:
            return chinese ? "蓝牙扫描从不停止"
                : "Bluetooth Scan Never Stopped"
        case .endlessAnimation:
            return chinese ? "无限循环动画" : "Endless Animation"
        case .backgroundHoldNeverEnded:
            return chinese ? "后台持有从不释放"
                : "Background Hold Never Ended"
        case .backgroundModesPlist:
            return chinese ? "常驻型后台模式"
                : "Persistent Background Mode"
        case .missingLowPowerAdaptation:
            return chinese ? "无低电量/热状态适配"
                : "No Low-Power / Thermal Adaptation"
        }
    }

    public func detail(chinese: Bool) -> String {
        switch kind {
        case .frequentTimer:
            return chinese
                ? "\(subject) 每秒唤醒多次：CPU 无法深睡，"
                    + "后台还会持续耗电；间隔越短越贵。"
                : "\(subject) wakes the CPU many times a second, "
                    + "blocking deep sleep; shorter is pricier."
        case .timerNeverInvalidated:
            return chinese
                ? "\(subject) 是重复定时器，但全项目没看到 "
                    + "invalidate()：页面走了它还可能一直跑，"
                    + "且强持有 target。"
                : "\(subject) repeats but nothing in the project "
                    + "calls invalidate(): it may keep firing "
                    + "after its owner is gone, retaining target."
        case .busyWaitLoop:
            return chinese
                ? "\(subject) 循环体是空的：一个核被 100% 占满"
                    + "空转，耗电与发热都拉满，还可能触发看门狗。"
                : "\(subject) has an empty body: a core spins at "
                    + "100%, burning battery and heat, and may "
                    + "trip the watchdog."
        case .frequentPolling:
            return chinese
                ? "\(subject) 在循环里短间隔醒来查状态：多数"
                    + "醒来什么都没变，纯付唤醒与可能的网络/IO 成本。"
                : "\(subject) wakes on a short cycle to poll: "
                    + "most wakeups find nothing changed and just "
                    + "pay wakeup (and maybe network/IO) cost."
        case .displayLinkNeverPaused:
            return chinese
                ? "\(subject) 建出来后全项目没看到 isPaused 或 "
                    + "invalidate：不可见时也可能每帧回调、重绘。"
                : "\(subject) is created but nothing pauses or "
                    + "invalidates it: it may callback and redraw "
                    + "every frame even off-screen."
        case .highFrameRate:
            return chinese
                ? "\(subject) 把刷新率推到 90/120Hz 一档：GPU 与"
                    + "屏幕功耗明显高于 60Hz，内容不动时尤其浪费。"
                : "\(subject) pushes refresh to 90/120Hz: GPU and "
                    + "display power run well above 60Hz, wasteful "
                    + "when nothing moves."
        case .idleTimerDisabled:
            return chinese
                ? "\(subject) 关掉了自动锁定：屏幕是整机最耗电"
                    + "的部件之一，忘了恢复就一直亮到没电。"
                : "\(subject) disables auto-lock: the display is "
                    + "among the priciest parts, and forgetting to "
                    + "restore it drains the battery flat."
        case .maxBrightness:
            return chinese
                ? "\(subject) 把亮度拉到最高：屏幕功耗随亮度陡增，"
                    + "还覆盖了用户的亮度偏好。"
                : "\(subject) forces full brightness: display "
                    + "power climbs steeply with brightness, and it "
                    + "overrides the user's preference."
        case .bestLocationAccuracy:
            return chinese
                ? "\(subject) 要最高精度：GPS 持续满功率工作，"
                    + "是定位耗电的大头；多数场景百米级就够。"
                : "\(subject) demands best accuracy: GPS runs at "
                    + "full power continuously, the bulk of "
                    + "location cost; hundred-meter accuracy "
                    + "usually suffices."
        case .noDistanceFilter:
            return chinese
                ? "\(subject) 不设距离过滤：挪动一米也回调，"
                    + "定位硬件与 App 都被频繁唤醒。"
                : "\(subject) sets no distance filter: every meter "
                    + "of movement callbacks, waking location "
                    + "hardware and the app alike."
        case .backgroundLocation:
            return chinese
                ? "\(subject) 让定位在后台也持续跑（或关掉自动"
                    + "暂停）：App 不在前台也持续耗电，审核也要"
                    + "说明理由。"
                : "\(subject) keeps location running in the "
                    + "background (or disables auto-pause): it "
                    + "drains while off-screen and needs an App "
                    + "Review justification."
        case .locationNeverStopped:
            return chinese
                ? "\(subject) 启动后全项目没看到对应的 stop："
                    + "用完不停，GPS 就一直开着。"
                : "\(subject) starts but no matching stop exists "
                    + "in the project: GPS stays on after use."
        case .motionHighFrequency:
            return chinese
                ? "\(subject) 采样超过 30Hz：传感器与回调处理"
                    + "持续占 CPU，多数手势/计步场景 10–30Hz 足够。"
                : "\(subject) samples above 30Hz: sensor and "
                    + "callback processing hold the CPU; most "
                    + "gesture/step uses need only 10–30Hz."
        case .motionNeverStopped:
            return chinese
                ? "\(subject) 启动后全项目没看到对应的 stop："
                    + "传感器一直采样、回调一直来。"
                : "\(subject) starts but no matching stop exists "
                    + "in the project: the sensor keeps sampling "
                    + "and calling back."
        case .captureNeverStopped:
            return chinese
                ? "\(subject) 启动后全项目没看到停止/失活："
                    + "摄像头/麦克风管线常开是耗电与隐私双高风险。"
                : "\(subject) starts but nothing stops or "
                    + "deactivates it: a camera/mic pipeline left "
                    + "running is costly and privacy-sensitive."
        case .bluetoothDuplicateScan:
            return chinese
                ? "\(subject) 允许重复结果：同一设备每广播一次"
                    + "就回调一次，扫描与处理都无法收敛省电。"
                : "\(subject) allows duplicate results: every "
                    + "advertisement callbacks again, so scanning "
                    + "never settles into a low-power state."
        case .bluetoothNeverStopped:
            return chinese
                ? "\(subject) 开始扫描后全项目没看到 stopScan："
                    + "蓝牙射频一直开着扫。"
                : "\(subject) starts scanning but stopScan never "
                    + "appears: the Bluetooth radio keeps scanning."
        case .endlessAnimation:
            return chinese
                ? "\(subject) 无限循环：GPU 每帧都要合成，"
                    + "页面不可见或用户开减弱动态效果时也可能不停。"
                : "\(subject) loops forever: the GPU composites "
                    + "every frame, possibly even off-screen or "
                    + "with Reduce Motion on."
        case .backgroundHoldNeverEnded:
            return chinese
                ? "\(subject) 申请了后台运行/活动持有，但全项目"
                    + "没看到对应的 end：系统会一直为它留电，"
                    + "超时还可能被杀。"
                : "\(subject) holds background time/activity but "
                    + "no matching end exists: the system keeps "
                    + "power reserved and may kill on timeout."
        case .backgroundModesPlist:
            return chinese
                ? "\(subject) 是常驻型后台模式：声明了就允许"
                    + "对应硬件在后台持续工作，审核要说明，"
                    + "用不上就是白耗电。"
                : "\(subject) is a persistent background mode: it "
                    + "lets that hardware keep working off-screen, "
                    + "needs review justification, and wastes "
                    + "power if unused."
        case .missingLowPowerAdaptation:
            return chinese
                ? "项目里耗电形态不少，但全项目没看到低电量模式"
                    + "或热状态检查：用户开低电量、设备发热时"
                    + "仍全速跑，掉电与降频都会更明显。"
                : "Plenty of energy-hungry shapes, but no "
                    + "low-power-mode or thermal-state check "
                    + "anywhere: it runs full speed on low battery "
                    + "or a hot device."
        }
    }

    public func suggestion(chinese: Bool) -> String {
        switch kind {
        case .frequentTimer:
            return chinese
                ? "间隔拉到业务真正需要的粒度（秒级优先），"
                    + "并设 tolerance 让系统合并唤醒；动画类改 "
                    + "CADisplayLink/TimelineView 按帧驱动。"
                : "Stretch the interval to what the feature "
                    + "needs (seconds first) and set tolerance so "
                    + "wakeups coalesce; drive animation by frame "
                    + "instead."
        case .timerNeverInvalidated:
            return chinese
                ? "页面消失/任务完成时 invalidate() 并置 nil；"
                    + "或改用 async/await + Task 取消管理生命周期。"
                : "invalidate() and nil it when the screen or task "
                    + "ends, or manage lifetime with async/await "
                    + "and Task cancellation."
        case .busyWaitLoop:
            return chinese
                ? "改事件驱动（回调/通知/continuation 等待），"
                    + "实在要等就 await Task.sleep 让出 CPU。"
                : "Wait on events (callback/notification/"
                    + "continuation); if you must wait, await "
                    + "Task.sleep and yield the CPU."
        case .frequentPolling:
            return chinese
                ? "改推送/回调/文件监听等事件驱动；必须轮询就"
                    + "拉长间隔、退避重试，后台与低电量时停轮询。"
                : "Prefer push/callbacks/file watching; if polling "
                    + "is unavoidable, lengthen the interval, back "
                    + "off, and stop in background/low power."
        case .displayLinkNeverPaused:
            return chinese
                ? "不可见时 isPaused = true，用完 invalidate()；"
                    + "SwiftUI 里优先 TimelineView 按需刷新。"
                : "Set isPaused = true off-screen and invalidate() "
                    + "when done; in SwiftUI prefer TimelineView."
        case .highFrameRate:
            return chinese
                ? "只在真有高速运动时升帧率，静止/低电量/发热时"
                    + "降回 60Hz；preferredFrameRateRange 给系统"
                    + "留降档空间。"
                : "Raise the rate only for fast motion; drop to "
                    + "60Hz when still, on low power or hot, and "
                    + "leave room via preferredFrameRateRange."
        case .idleTimerDisabled:
            return chinese
                ? "只在视频/导航等确需常亮的页面开，离开页面"
                    + "立刻恢复 false；能用系统常亮语义就别全局关。"
                : "Enable only on screens that truly need it "
                    + "(video/navigation) and restore false on "
                    + "exit."
        case .maxBrightness:
            return chinese
                ? "别改系统亮度；扫码等场景临时提亮也要离开即"
                    + "恢复用户原值。"
                : "Don't override system brightness; temporary "
                    + "boosts (e.g. scanning) must restore the "
                    + "user's value on exit."
        case .bestLocationAccuracy:
            return chinese
                ? "按场景降到 kCLLocationAccuracyNearestTenMeters "
                    + "或百米级，导航等确需时才 BestForNavigation，"
                    + "拿到位置就降档/停止。"
                : "Drop to nearest-ten-meters or hundred-meter "
                    + "accuracy per scene; reserve BestForNavigation "
                    + "for navigation and downgrade/stop after a fix."
        case .noDistanceFilter:
            return chinese
                ? "设 distanceFilter（如 10–50 米），或改用"
                    + "显著位置变化/区域监控等系统省电模式。"
                : "Set a distanceFilter (e.g. 10–50m), or use "
                    + "significant-change / region monitoring."
        case .backgroundLocation:
            return chinese
                ? "确认业务真需要后台轨迹；需要时用显著变化/"
                    + "区域监控兜底、开自动暂停，并给用户开关。"
                : "Confirm the feature truly needs background "
                    + "tracks; fall back to significant-change/"
                    + "regions, keep auto-pause, add a user toggle."
        case .locationNeverStopped:
            return chinese
                ? "拿到够用的位置就 stopUpdatingLocation()，"
                    + "页面消失时也停；长期需求改显著变化监控。"
                : "stopUpdatingLocation() once the fix is good "
                    + "enough and when the screen exits; use "
                    + "significant-change for long-term needs."
        case .motionHighFrequency:
            return chinese
                ? "间隔降到 1/30–1/10 秒按场景取，处理逻辑"
                    + "别在回调里做重活；低电量时再降一档。"
                : "Lower to 1/30–1/10s per scene, keep callbacks "
                    + "light, and drop another notch on low power."
        case .motionNeverStopped:
            return chinese
                ? "用完 stop…Updates()，页面消失时也停；"
                    + "只在确需时段采样。"
                : "Call the matching stop…Updates() when done and "
                    + "on screen exit; sample only when needed."
        case .captureNeverStopped:
            return chinese
                ? "用完 stopRunning() / setActive(false)，"
                    + "切后台与页面消失时也停；预览不需要时"
                    + "别常开管线。"
                : "stopRunning() / setActive(false) when done, in "
                    + "background and on screen exit; don't keep "
                    + "the pipeline open for idle preview."
        case .bluetoothDuplicateScan:
            return chinese
                ? "去掉 AllowDuplicates（默认去重），只在测距"
                    + "等确需实时 RSSI 时短时开启并设超时停扫。"
                : "Drop AllowDuplicates (dedup is default); enable "
                    + "only briefly for live RSSI ranging, with a "
                    + "scan timeout."
        case .bluetoothNeverStopped:
            return chinese
                ? "找到目标或超时就 stopScan()，页面消失时也停；"
                    + "扫描时带 service UUID 过滤缩小范围。"
                : "stopScan() on found/timeout and on screen exit; "
                    + "filter by service UUID to narrow the scan."
        case .endlessAnimation:
            return chinese
                ? "不可见、开减弱动态效果或低电量时暂停；"
                    + "能用有限次数/状态驱动就别无限循环。"
                : "Pause off-screen, with Reduce Motion, or on low "
                    + "power; prefer finite/state-driven animation."
        case .backgroundHoldNeverEnded:
            return chinese
                ? "任务一完成就 endBackgroundTask/endActivity，"
                    + "过期回调里也释放；长任务改 BGTaskScheduler。"
                : "End the hold as soon as work finishes (and in "
                    + "the expiration handler); use BGTaskScheduler "
                    + "for long work."
        case .backgroundModesPlist:
            return chinese
                ? "删掉用不上的模式；确需的在审核说明里写清，"
                    + "并确保对应硬件用完就停。"
                : "Remove modes you don't use; justify the rest "
                    + "for review and stop the hardware when done."
        case .missingLowPowerAdaptation:
            return chinese
                ? "读 ProcessInfo.isLowPowerModeEnabled 与 "
                    + "thermalState 并监听变化：低电量/发热时降"
                    + "帧率、停轮询、降定位精度。"
                : "Read ProcessInfo.isLowPowerModeEnabled and "
                    + "thermalState and observe changes: drop frame "
                    + "rate, polling and location accuracy when "
                    + "constrained."
        }
    }
}

/// 一次扫描的完整结果：形态清单、提示与计数。
public struct MXEnergyInspectorReport: Equatable, Sendable {
    public var sites: [MXEnergySite] = []
    public var findings: [MXEnergyFinding] = []
    /// 参与扫描的 Swift 文件数。
    public var scannedFileCount: Int = 0
    /// 参与后台模式检查的 plist 文件数。
    public var scannedPlistCount: Int = 0

    public init() {}

    public var warningCount: Int {
        findings.filter { $0.severity == .warning }.count
    }

    public func siteCount(_ kind: MXEnergySiteKind) -> Int {
        sites.filter { $0.kind == kind }.count
    }

    /// 可复制的文本报告（与界面同一份数据）。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode 能耗检查器提示（静态分析，非运行时耗电测量）"
            : "MiniXcode Energy Inspector Hints "
                + "(static analysis, not runtime energy measurement)")
        lines.append(chinese
            ? "扫描 \(scannedFileCount) 个 Swift 文件 · "
                + "\(scannedPlistCount) 个 plist · "
                + "定时器 \(siteCount(.timer)) · "
                + "显示 \(siteCount(.display)) · "
                + "定位 \(siteCount(.location)) · "
                + "运动 \(siteCount(.motion)) · "
                + "后台 \(siteCount(.background)) · "
                + "采集 \(siteCount(.capture)) · "
                + "蓝牙 \(siteCount(.bluetooth)) · "
                + "动画 \(siteCount(.animation))"
            : "Scanned \(scannedFileCount) Swift files · "
                + "\(scannedPlistCount) plists · "
                + "timers \(siteCount(.timer)) · "
                + "display \(siteCount(.display)) · "
                + "location \(siteCount(.location)) · "
                + "motion \(siteCount(.motion)) · "
                + "background \(siteCount(.background)) · "
                + "capture \(siteCount(.capture)) · "
                + "bluetooth \(siteCount(.bluetooth)) · "
                + "animation \(siteCount(.animation))")
        lines.append("")
        lines.append(chinese ? "提示（\(findings.count)）"
                              : "Findings (\(findings.count))")
        if findings.isEmpty {
            lines.append(chinese
                ? "未发现已知耗电形态（静态扫描测不到真实耗电，"
                    + "须真机 Energy Impact / Instruments 复核）。"
                : "No known energy shapes found (static scan "
                    + "cannot measure real drain; verify with "
                    + "Energy Impact / Instruments on device).")
        }
        for finding in findings {
            lines.append("- [\(finding.severity.title(chinese: chinese))·"
                + "\(finding.confidence.title(chinese: chinese))] "
                + "\(finding.title(chinese: chinese))："
                + "\(finding.subject)"
                + "（\(finding.locationText)）")
            lines.append("  \(finding.detail(chinese: chinese))")
            lines.append("  \(chinese ? "建议" : "Fix")："
                + finding.suggestion(chinese: chinese))
        }
        lines.append("")
        lines.append(chinese ? "能耗形态清单" : "Energy Sites")
        if sites.isEmpty {
            lines.append(chinese
                ? "未发现定时器/定位/传感器/后台/采集/蓝牙/动画等能耗形态。"
                : "No timer/location/motion/background/capture/"
                    + "bluetooth/animation sites found.")
        }
        for site in sites {
            lines.append("- [\(site.kind.title(chinese: chinese))] "
                + "\(site.subject)（\(site.locationText)）")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 分析器

public enum MXEnergyInspector {

    /// 扫描项目文件快照（未保存编辑也算），返回形态清单与提示。
    /// Swift 文件查能耗形态；plist 只查 UIBackgroundModes。
    public static func analyze(
        files: [ProjectFileSnapshot]
    ) -> MXEnergyInspectorReport {
        var worker = EnergyWorker(files: files)
        return worker.run()
    }
}

// MARK: 内部工作结构

private struct EnergyFileScan {
    var path: String
    /// 注释与字符串全遮罩（代码形态用，偏移与原文对齐）。
    var masked: String
    var lineStarts: [Int]

    init(path: String, content: String) {
        let units = Array(content.utf16)
        var starts = [0]
        for (index, unit) in units.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        self.path = path
        self.masked = SwiftSourceMask.mask(content)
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
        let ns = masked as NSString
        let lo = max(0, min(start, ns.length))
        let hi = max(lo, min(end, ns.length))
        return ns.substring(
            with: NSRange(location: lo, length: hi - lo)
        )
    }
}

private struct EnergyRegexHit {
    var range: NSRange
    var groups: [String?]
}

private func energyRegexHits(
    _ pattern: String, in source: String
) -> [EnergyRegexHit] {
    guard let regex = try? NSRegularExpression(
        pattern: pattern, options: []
    ) else { return [] }
    let ns = source as NSString
    let full = NSRange(location: 0, length: ns.length)
    return regex.matches(in: source, range: full).map { match in
        var groups: [String?] = []
        for index in 0..<match.numberOfRanges {
            let range = match.range(at: index)
            groups.append(
                range.location == NSNotFound
                    ? nil : ns.substring(with: range)
            )
        }
        return EnergyRegexHit(range: match.range, groups: groups)
    }
}

/// 数值字面量（可带下划线、小数与 a/b 分数，如 1.0/60.0）。
private let energyNumberPattern =
    "([0-9][0-9_]*(?:\\.[0-9]+)?"
    + "(?:\\s*/\\s*[0-9][0-9_]*(?:\\.[0-9]+)?)?)"

private func energyParseNumber(_ text: String?) -> Double? {
    guard let text else { return nil }
    let cleaned = text.replacingOccurrences(of: "_", with: "")
        .replacingOccurrences(of: " ", with: "")
    let parts = cleaned.split(separator: "/")
    guard let first = parts.first, let value = Double(first) else {
        return nil
    }
    if parts.count == 2, let divisor = Double(parts[1]),
       divisor != 0 {
        return value / divisor
    }
    return value
}

/// 秒数展示：0.5s / 2s / 0.0167s（最多 4 位小数去尾零）。
private func energyFormatSeconds(_ value: Double) -> String {
    if value == value.rounded() {
        return "\(Int(value))s"
    }
    var text = String(format: "%.4f", value)
    while text.hasSuffix("0") { text.removeLast() }
    if text.hasSuffix(".") { text.removeLast() }
    return "\(text)s"
}

private struct EnergyWorker {
    var swiftFiles: [ProjectFileSnapshot]
    var plistFiles: [ProjectFileSnapshot]
    var scans: [EnergyFileScan] = []

    // 全项目「停止/释放」类调用是否存在（从不停止类提示用）。
    // invalidate 对 Timer 与 CADisplayLink 共用一个标记：
    // 任一处失效都可能就是涉事对象的，宁可少报（标有可能）。
    var hasInvalidate = false
    var hasDisplayLinkPause = false
    var hasStopLocation = false
    var hasStopHeading = false
    var hasStopMotion = false
    var hasStopCapture = false
    var hasAudioDeactivate = false
    var hasStopScan = false
    var hasEndBackgroundTask = false
    var hasEndActivity = false
    var hasIdleTimerRestore = false
    var hasLowPowerAdaptation = false

    init(files: [ProjectFileSnapshot]) {
        self.swiftFiles = files.filter {
            SymbolIndex.isSwiftPath($0.path)
        }
        self.plistFiles = files.filter {
            ($0.path as NSString).pathExtension.lowercased() == "plist"
        }
        self.scans = swiftFiles.map {
            EnergyFileScan(path: $0.path, content: $0.content)
        }
        for scan in scans {
            let masked = scan.masked
            if masked.contains(".invalidate()") {
                hasInvalidate = true
            }
            if masked.contains("isPaused") {
                hasDisplayLinkPause = true
            }
            if masked.contains("stopUpdatingLocation") {
                hasStopLocation = true
            }
            if masked.contains("stopUpdatingHeading") {
                hasStopHeading = true
            }
            if masked.contains("stopDeviceMotionUpdates")
                || masked.contains("stopAccelerometerUpdates")
                || masked.contains("stopGyroUpdates")
                || masked.contains("stopMagnetometerUpdates") {
                hasStopMotion = true
            }
            if masked.contains("stopRunning") {
                hasStopCapture = true
            }
            if !energyRegexHits(
                "setActive\\s*\\(\\s*false", in: masked
            ).isEmpty {
                hasAudioDeactivate = true
            }
            if masked.contains("stopScan") {
                hasStopScan = true
            }
            if masked.contains("endBackgroundTask") {
                hasEndBackgroundTask = true
            }
            if masked.contains("endActivity") {
                hasEndActivity = true
            }
            if !energyRegexHits(
                "isIdleTimerDisabled\\s*=\\s*false", in: masked
            ).isEmpty {
                hasIdleTimerRestore = true
            }
            if masked.contains("isLowPowerModeEnabled")
                || masked.contains("thermalState")
                || masked.contains("PowerStateDidChange") {
                hasLowPowerAdaptation = true
            }
        }
    }

    mutating func run() -> MXEnergyInspectorReport {
        var report = MXEnergyInspectorReport()
        report.scannedFileCount = swiftFiles.count
        report.scannedPlistCount = plistFiles.count
        for scan in scans {
            let result = scanFile(scan)
            report.sites.append(contentsOf: result.sites)
            report.findings.append(contentsOf: result.findings)
        }
        for plist in plistFiles {
            report.findings.append(
                contentsOf: backgroundModeFindings(plist)
            )
        }
        var seenSites: Set<String> = []
        report.sites = report.sites
            .filter { seenSites.insert($0.id).inserted }
            .sorted {
                ($0.filePath, $0.line, $0.kind.rawValue, $0.subject)
                    < ($1.filePath, $1.line, $1.kind.rawValue, $1.subject)
            }
        // 项目级：耗电形态不少却无低电量/热状态适配。
        let warnings = report.findings.filter {
            $0.severity == .warning
        }.count
        if !hasLowPowerAdaptation,
           report.sites.count >= 4 || warnings >= 2,
           let anchor = report.sites.first {
            report.findings.append(MXEnergyFinding(
                kind: .missingLowPowerAdaptation,
                severity: .info, confidence: .possible,
                subject: "isLowPowerModeEnabled / thermalState",
                filePath: anchor.filePath, line: anchor.line,
                nameRange: anchor.nameRange
            ))
        }
        var seenFindings: Set<String> = []
        report.findings = report.findings
            .filter { seenFindings.insert($0.id).inserted }
            .sorted {
                ($0.severity.sortOrder, $0.filePath, $0.line,
                 $0.kind.rawValue, $0.subject)
                    < ($1.severity.sortOrder, $1.filePath, $1.line,
                       $1.kind.rawValue, $1.subject)
            }
        return report
    }

    // MARK: 单文件扫描

    private func scanFile(
        _ scan: EnergyFileScan
    ) -> (sites: [MXEnergySite], findings: [MXEnergyFinding]) {
        var sites: [MXEnergySite] = []
        var findings: [MXEnergyFinding] = []

        func addSite(
            _ kind: MXEnergySiteKind, _ subject: String,
            _ range: NSRange
        ) {
            sites.append(MXEnergySite(
                kind: kind, subject: subject, filePath: scan.path,
                line: scan.line(forOffset: range.location),
                nameRange: range
            ))
        }
        func addFinding(
            _ kind: MXEnergyFindingKind,
            _ severity: MXEnergySeverity,
            _ confidence: MXEnergyConfidence,
            _ subject: String, _ range: NSRange
        ) {
            findings.append(MXEnergyFinding(
                kind: kind, severity: severity, confidence: confidence,
                subject: subject, filePath: scan.path,
                line: scan.line(forOffset: range.location),
                nameRange: range
            ))
        }

        collectTimers(scan, addSite: addSite, addFinding: addFinding)
        collectLoops(scan, addSite: addSite, addFinding: addFinding)
        collectDisplay(scan, addSite: addSite, addFinding: addFinding)
        collectLocation(scan, addSite: addSite, addFinding: addFinding)
        collectMotion(scan, addSite: addSite, addFinding: addFinding)
        collectBackgroundCaptureBluetooth(
            scan, addSite: addSite, addFinding: addFinding
        )
        collectAnimation(scan, addSite: addSite, addFinding: addFinding)
        return (sites, findings)
    }

    private typealias AddSite = (MXEnergySiteKind, String, NSRange) -> Void
    private typealias AddFinding = (
        MXEnergyFindingKind, MXEnergySeverity,
        MXEnergyConfidence, String, NSRange
    ) -> Void

    // MARK: 定时器

    private func collectTimers(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        // scheduledTimer(withTimeInterval: X, repeats: true/false)
        for hit in energyRegexHits(
            "Timer\\.scheduledTimer\\s*\\(\\s*withTimeInterval\\s*:\\s*"
                + energyNumberPattern
                + "[^;]{0,160}?repeats\\s*:\\s*(true|false)",
            in: masked
        ) {
            let interval = energyParseNumber(hit.groups[1])
            let repeats = hit.groups[2] == "true"
            let subject = interval.map {
                "Timer.scheduledTimer · \(energyFormatSeconds($0))"
                    + (repeats ? " ×∞" : "")
            } ?? "Timer.scheduledTimer"
            addSite(.timer, subject, hit.range)
            checkTimerInterval(
                interval, repeats: repeats, subject: subject,
                range: hit.range, addFinding: addFinding
            )
        }
        // Timer(timeInterval: X, … repeats: true/false)
        for hit in energyRegexHits(
            "\\bTimer\\s*\\(\\s*timeInterval\\s*:\\s*"
                + energyNumberPattern
                + "[^;]{0,200}?repeats\\s*:\\s*(true|false)",
            in: masked
        ) {
            let interval = energyParseNumber(hit.groups[1])
            let repeats = hit.groups[2] == "true"
            let subject = interval.map {
                "Timer(timeInterval:) · \(energyFormatSeconds($0))"
                    + (repeats ? " ×∞" : "")
            } ?? "Timer(timeInterval:)"
            addSite(.timer, subject, hit.range)
            checkTimerInterval(
                interval, repeats: repeats, subject: subject,
                range: hit.range, addFinding: addFinding
            )
        }
        // Timer.publish(every: X, …)（Combine，隐含重复）
        for hit in energyRegexHits(
            "Timer\\.publish\\s*\\(\\s*every\\s*:\\s*"
                + energyNumberPattern,
            in: masked
        ) {
            let interval = energyParseNumber(hit.groups[1])
            let subject = interval.map {
                "Timer.publish · \(energyFormatSeconds($0)) ×∞"
            } ?? "Timer.publish"
            addSite(.timer, subject, hit.range)
            if let interval, interval < 1 {
                addFinding(
                    .frequentTimer,
                    interval < 0.1 ? .warning : .info, .likely,
                    subject, hit.range
                )
            }
        }
        // DispatchSourceTimer：schedule(… repeating: .milliseconds(N))
        for hit in energyRegexHits(
            "\\.schedule\\s*\\([^;]{0,120}?repeating\\s*:\\s*"
                + "\\.(milliseconds|microseconds|nanoseconds|seconds)"
                + "\\s*\\(\\s*" + energyNumberPattern + "\\s*\\)",
            in: masked
        ) {
            guard let unit = hit.groups[1],
                  let value = energyParseNumber(hit.groups[2])
            else { continue }
            let divisor: Double
            switch unit {
            case "milliseconds": divisor = 1_000
            case "microseconds": divisor = 1_000_000
            case "nanoseconds": divisor = 1_000_000_000
            default: divisor = 1
            }
            let interval = value / divisor
            let subject = "DispatchSourceTimer · "
                + "\(energyFormatSeconds(interval)) ×∞"
            addSite(.timer, subject, hit.range)
            if interval < 1 {
                addFinding(
                    .frequentTimer,
                    interval < 0.1 ? .warning : .info, .likely,
                    subject, hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "DispatchSource\\.makeTimerSource\\b", in: masked
        ) {
            addSite(.timer, "DispatchSource.makeTimerSource", hit.range)
        }
    }

    private func checkTimerInterval(
        _ interval: Double?, repeats: Bool, subject: String,
        range: NSRange, addFinding: AddFinding
    ) {
        guard repeats else { return }
        if let interval, interval < 1 {
            addFinding(
                .frequentTimer,
                interval < 0.1 ? .warning : .info, .likely,
                subject, range
            )
        }
        if !hasInvalidate {
            addFinding(
                .timerNeverInvalidated, .info, .possible,
                subject, range
            )
        }
    }

    // MARK: 循环（忙等 / 轮询）

    /// 从开括号偏移找配平的闭括号偏移（遮罩文本，字符串/注释
    /// 里的括号已空白）；找不到返回文本长度。
    private func matchingBrace(
        _ scan: EnergyFileScan, openOffset: Int
    ) -> Int {
        let units = Array(scan.masked.utf16)
        var depth = 0
        var index = openOffset
        while index < units.count {
            if units[index] == 0x7B { depth += 1 } // {
            if units[index] == 0x7D { // }
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return units.count
    }

    /// 循环体里 Task.sleep 的间隔（秒）；认不出数值返回 nil。
    private func sleepInterval(in body: String) -> Double? {
        for hit in energyRegexHits(
            "Task\\.sleep\\s*\\(\\s*for\\s*:\\s*"
                + "\\.(seconds|milliseconds|microseconds|nanoseconds)"
                + "\\s*\\(\\s*" + energyNumberPattern + "\\s*\\)",
            in: body
        ) {
            guard let unit = hit.groups[1],
                  let value = energyParseNumber(hit.groups[2])
            else { continue }
            switch unit {
            case "milliseconds": return value / 1_000
            case "microseconds": return value / 1_000_000
            case "nanoseconds": return value / 1_000_000_000
            default: return value
            }
        }
        for hit in energyRegexHits(
            "Task\\.sleep\\s*\\(\\s*nanoseconds\\s*:\\s*"
                + energyNumberPattern,
            in: body
        ) {
            if let value = energyParseNumber(hit.groups[1]) {
                return value / 1_000_000_000
            }
        }
        return nil
    }

    private func collectLoops(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        // while … { … }（条件不含 { 与换行，闭包条件认不出跳过）
        for hit in energyRegexHits(
            "\\bwhile\\b[^\\{\\n]{0,80}\\{", in: masked
        ) {
            let open = hit.range.location + hit.range.length - 1
            let close = matchingBrace(scan, openOffset: open)
            let body = scan.text(from: open + 1, to: close)
            checkLoopBody(
                body, subject: "while { … }", range: hit.range,
                addSite: addSite, addFinding: addFinding
            )
        }
        // repeat { … } while true
        for hit in energyRegexHits("\\brepeat\\s*\\{", in: masked) {
            let open = hit.range.location + hit.range.length - 1
            let close = matchingBrace(scan, openOffset: open)
            let after = scan.text(from: close, to: close + 40)
            guard after.contains("while"),
                  after.contains("true") else { continue }
            let body = scan.text(from: open + 1, to: close)
            checkLoopBody(
                body, subject: "repeat { … } while true",
                range: hit.range,
                addSite: addSite, addFinding: addFinding
            )
        }
    }

    private func checkLoopBody(
        _ body: String, subject: String, range: NSRange,
        addSite: AddSite, addFinding: AddFinding
    ) {
        if body.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty {
            addFinding(
                .busyWaitLoop, .warning, .likely, subject, range
            )
            return
        }
        guard body.contains("Task.sleep") else { return }
        addSite(.timer, "Task.sleep loop", range)
        if let interval = sleepInterval(in: body), interval < 5 {
            addFinding(
                .frequentPolling,
                interval < 1 ? .warning : .info, .likely,
                "\(subject) · Task.sleep "
                    + energyFormatSeconds(interval),
                range
            )
        }
    }

    // MARK: 显示刷新

    private func collectDisplay(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        for hit in energyRegexHits(
            "\\bCADisplayLink\\s*\\(", in: masked
        ) {
            addSite(.display, "CADisplayLink", hit.range)
            if !hasDisplayLinkPause, !hasInvalidate {
                addFinding(
                    .displayLinkNeverPaused, .info, .possible,
                    "CADisplayLink", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "preferredFramesPerSecond\\s*=\\s*"
                + energyNumberPattern,
            in: masked
        ) {
            guard let fps = energyParseNumber(hit.groups[1])
            else { continue }
            let subject = "preferredFramesPerSecond = \(Int(fps))"
            addSite(.display, subject, hit.range)
            if fps >= 90 {
                addFinding(
                    .highFrameRate, .info, .possible,
                    subject, hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "preferredFrameRateRange\\s*=[^;]{0,120}?"
                + "maximum\\s*:\\s*" + energyNumberPattern,
            in: masked
        ) {
            guard let fps = energyParseNumber(hit.groups[1])
            else { continue }
            let subject = "preferredFrameRateRange maximum "
                + "\(Int(fps))"
            addSite(.display, subject, hit.range)
            if fps >= 90 {
                addFinding(
                    .highFrameRate, .info, .possible,
                    subject, hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "rendersContinuously\\s*=\\s*true", in: masked
        ) {
            addSite(.display, "rendersContinuously = true", hit.range)
            addFinding(
                .highFrameRate, .info, .possible,
                "rendersContinuously = true", hit.range
            )
        }
        for hit in energyRegexHits(
            "\\bMTKView\\s*\\(", in: masked
        ) {
            addSite(.display, "MTKView", hit.range)
        }
        // TimelineView(.animation(minimumInterval: X))
        for hit in energyRegexHits(
            "TimelineView\\s*\\(\\s*\\.animation\\s*\\(\\s*"
                + "minimumInterval\\s*:\\s*" + energyNumberPattern,
            in: masked
        ) {
            let interval = energyParseNumber(hit.groups[1])
            let subject = interval.map {
                "TimelineView(.animation · \(energyFormatSeconds($0)))"
            } ?? "TimelineView(.animation)"
            addSite(.display, subject, hit.range)
            if let interval, interval < 1.0 / 60.0 {
                addFinding(
                    .highFrameRate, .info, .possible,
                    subject, hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "isIdleTimerDisabled\\s*=\\s*true", in: masked
        ) {
            addSite(
                .display, "isIdleTimerDisabled = true", hit.range
            )
            addFinding(
                .idleTimerDisabled,
                hasIdleTimerRestore ? .info : .warning,
                hasIdleTimerRestore ? .possible : .likely,
                "isIdleTimerDisabled = true", hit.range
            )
        }
        for hit in energyRegexHits(
            "\\.brightness\\s*=\\s*1(?:\\.0+)?(?![0-9.])", in: masked
        ) {
            addSite(.display, "brightness = 1", hit.range)
            addFinding(
                .maxBrightness, .info, .possible,
                "brightness = 1", hit.range
            )
        }
    }

    // MARK: 定位

    private func collectLocation(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        for hit in energyRegexHits(
            "\\bCLLocationManager\\s*\\(", in: masked
        ) {
            addSite(.location, "CLLocationManager", hit.range)
        }
        for hit in energyRegexHits(
            "desiredAccuracy\\s*=\\s*"
                + "(kCLLocationAccuracyBestForNavigation"
                + "|kCLLocationAccuracyBest)\\b",
            in: masked
        ) {
            let value = hit.groups[1] ?? "kCLLocationAccuracyBest"
            let subject = "desiredAccuracy = \(value)"
            addSite(.location, subject, hit.range)
            addFinding(
                .bestLocationAccuracy, .info, .likely,
                subject, hit.range
            )
        }
        for hit in energyRegexHits(
            "distanceFilter\\s*=\\s*"
                + "(kCLDistanceFilterNone|0(?:\\.0+)?)(?![0-9.])",
            in: masked
        ) {
            let subject = "distanceFilter = "
                + (hit.groups[1] ?? "kCLDistanceFilterNone")
            addSite(.location, subject, hit.range)
            addFinding(
                .noDistanceFilter, .info, .likely,
                subject, hit.range
            )
        }
        for hit in energyRegexHits(
            "allowsBackgroundLocationUpdates\\s*=\\s*true",
            in: masked
        ) {
            let subject = "allowsBackgroundLocationUpdates = true"
            addSite(.location, subject, hit.range)
            addFinding(
                .backgroundLocation, .warning, .possible,
                subject, hit.range
            )
        }
        for hit in energyRegexHits(
            "pausesLocationUpdatesAutomatically\\s*=\\s*false",
            in: masked
        ) {
            let subject = "pausesLocationUpdatesAutomatically = false"
            addSite(.location, subject, hit.range)
            addFinding(
                .backgroundLocation, .info, .possible,
                subject, hit.range
            )
        }
        for hit in energyRegexHits(
            "\\.startUpdatingLocation\\s*\\(", in: masked
        ) {
            addSite(.location, "startUpdatingLocation()", hit.range)
            if !hasStopLocation {
                addFinding(
                    .locationNeverStopped, .info, .possible,
                    "startUpdatingLocation()", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "\\.startUpdatingHeading\\s*\\(", in: masked
        ) {
            addSite(.location, "startUpdatingHeading()", hit.range)
            if !hasStopHeading {
                addFinding(
                    .locationNeverStopped, .info, .possible,
                    "startUpdatingHeading()", hit.range
                )
            }
        }
        // 省电模式只登记不提示：显著变化 / 区域监控。
        for hit in energyRegexHits(
            "\\.(startMonitoringSignificantLocationChanges"
            + "|startMonitoring)\\s*\\(",
            in: masked
        ) {
            addSite(
                .location, "\(hit.groups[1] ?? "startMonitoring")()",
                hit.range
            )
        }
    }

    // MARK: 运动传感器

    private func collectMotion(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        for hit in energyRegexHits(
            "\\b(CMMotionManager|CMPedometer|CMAltimeter)\\s*\\(",
            in: masked
        ) {
            addSite(.motion, hit.groups[1] ?? "CMMotionManager",
                    hit.range)
        }
        for hit in energyRegexHits(
            "(deviceMotion|accelerometer|gyro|magnetometer)"
                + "UpdateInterval\\s*=\\s*" + energyNumberPattern,
            in: masked
        ) {
            guard let name = hit.groups[1],
                  let interval = energyParseNumber(hit.groups[2])
            else { continue }
            let subject = "\(name)UpdateInterval = "
                + energyFormatSeconds(interval)
            addSite(.motion, subject, hit.range)
            if interval > 0, interval < 1.0 / 30.0 {
                addFinding(
                    .motionHighFrequency,
                    interval <= 0.01 ? .warning : .info, .likely,
                    subject, hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "\\.(startDeviceMotionUpdates|startAccelerometerUpdates"
            + "|startGyroUpdates|startMagnetometerUpdates)\\b",
            in: masked
        ) {
            let name = hit.groups[1] ?? "startDeviceMotionUpdates"
            addSite(.motion, "\(name)", hit.range)
            if !hasStopMotion {
                addFinding(
                    .motionNeverStopped, .info, .possible,
                    "\(name)", hit.range
                )
            }
        }
    }

    // MARK: 后台 / 采集 / 蓝牙

    private func collectBackgroundCaptureBluetooth(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        for hit in energyRegexHits(
            "\\.beginBackgroundTask\\b", in: masked
        ) {
            addSite(.background, "beginBackgroundTask", hit.range)
            if !hasEndBackgroundTask {
                addFinding(
                    .backgroundHoldNeverEnded, .info, .possible,
                    "beginBackgroundTask", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "\\.beginActivity\\s*\\(", in: masked
        ) {
            addSite(.background, "beginActivity(options:…)", hit.range)
            if !hasEndActivity {
                addFinding(
                    .backgroundHoldNeverEnded, .info, .possible,
                    "beginActivity(options:…)", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "\\bBGTaskScheduler\\b|register\\s*\\(\\s*"
                + "forTaskWithIdentifier\\s*:",
            in: masked
        ) {
            addSite(.background, "BGTaskScheduler", hit.range)
        }
        for hit in energyRegexHits(
            "\\bAVCaptureSession\\s*\\(", in: masked
        ) {
            addSite(.capture, "AVCaptureSession", hit.range)
        }
        for hit in energyRegexHits(
            "\\.startRunning\\s*\\(", in: masked
        ) {
            addSite(.capture, "startRunning()", hit.range)
            if !hasStopCapture {
                addFinding(
                    .captureNeverStopped, .info, .possible,
                    "startRunning()", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "\\bAVAudioSession\\b", in: masked
        ) {
            addSite(.capture, "AVAudioSession", hit.range)
        }
        for hit in energyRegexHits(
            "setActive\\s*\\(\\s*true", in: masked
        ) {
            addSite(.capture, "setActive(true)", hit.range)
            if !hasAudioDeactivate {
                addFinding(
                    .captureNeverStopped, .info, .possible,
                    "AVAudioSession setActive(true)", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "\\bCBCentralManager\\s*\\(", in: masked
        ) {
            addSite(.bluetooth, "CBCentralManager", hit.range)
        }
        for hit in energyRegexHits(
            "\\.scanForPeripherals\\s*\\(", in: masked
        ) {
            addSite(.bluetooth, "scanForPeripherals(…)", hit.range)
            if !hasStopScan {
                addFinding(
                    .bluetoothNeverStopped, .info, .possible,
                    "scanForPeripherals(…)", hit.range
                )
            }
        }
        for hit in energyRegexHits(
            "CBCentralManagerScanOptionAllowDuplicatesKey"
                + "[^;]{0,40}?\\btrue\\b",
            in: masked
        ) {
            let subject = "AllowDuplicates = true"
            addSite(.bluetooth, subject, hit.range)
            addFinding(
                .bluetoothDuplicateScan, .warning, .likely,
                subject, hit.range
            )
        }
        for hit in energyRegexHits(
            "\\.startAdvertising\\s*\\(", in: masked
        ) {
            addSite(.bluetooth, "startAdvertising(…)", hit.range)
        }
    }

    // MARK: 动画

    private func collectAnimation(
        _ scan: EnergyFileScan,
        addSite: AddSite, addFinding: AddFinding
    ) {
        let masked = scan.masked
        for hit in energyRegexHits(
            "\\.repeatForever\\s*\\(", in: masked
        ) {
            addSite(.animation, ".repeatForever(…)", hit.range)
            addFinding(
                .endlessAnimation, .info, .possible,
                ".repeatForever(…)", hit.range
            )
        }
        for hit in energyRegexHits(
            "repeatCount\\s*=\\s*"
                + "(\\.infinity|Float\\.greatestFiniteMagnitude"
                + "|\\.greatestFiniteMagnitude)",
            in: masked
        ) {
            let subject = "repeatCount = \(hit.groups[1] ?? ".infinity")"
            addSite(.animation, subject, hit.range)
            addFinding(
                .endlessAnimation, .info, .possible,
                subject, hit.range
            )
        }
        for hit in energyRegexHits(
            "\\b(withAnimation|UIView\\.animate"
                + "|CABasicAnimation)\\b",
            in: masked
        ) {
            addSite(
                .animation, hit.groups[1] ?? "withAnimation",
                hit.range
            )
        }
    }

    // MARK: plist 后台模式

    /// 常驻型后台模式：声明即允许对应硬件后台持续工作。
    /// fetch/processing/remote-notification 是系统调度型，
    /// 本身省电，不报。
    private func backgroundModeFindings(
        _ plist: ProjectFileSnapshot
    ) -> [MXEnergyFinding] {
        let persistent: Set<String> = [
            "location", "audio", "voip", "bluetooth-central",
            "bluetooth-peripheral", "external-accessory",
            "nearby-interaction",
        ]
        var findings: [MXEnergyFinding] = []
        for arrayHit in energyRegexHits(
            "<key>UIBackgroundModes</key>\\s*<array>([\\s\\S]*?)</array>",
            in: plist.content
        ) {
            guard let body = arrayHit.groups[1] else { continue }
            // body 在原文中的起始偏移：整段命中里找 <array> 之后。
            let ns = plist.content as NSString
            let whole = ns.substring(with: arrayHit.range)
            let bodyOffset = arrayHit.range.location
                + (whole as NSString).range(of: body).location
            for modeHit in energyRegexHits(
                "<string>([^<]+)</string>", in: body
            ) {
                guard let mode = modeHit.groups[1]?
                    .trimmingCharacters(in: .whitespaces),
                      persistent.contains(mode) else { continue }
                let offset = bodyOffset + modeHit.range.location
                let prefix = ns.substring(
                    with: NSRange(location: 0, length: offset)
                )
                let line = prefix.filter { $0 == "\n" }.count + 1
                findings.append(MXEnergyFinding(
                    kind: .backgroundModesPlist,
                    severity: .info, confidence: .possible,
                    subject: "UIBackgroundModes: \(mode)",
                    filePath: plist.path, line: line,
                    nameRange: NSRange(
                        location: offset,
                        length: modeHit.range.length
                    )
                ))
            }
        }
        return findings
    }
}

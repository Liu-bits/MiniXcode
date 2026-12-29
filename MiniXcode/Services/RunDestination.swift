import Foundation

// MARK: - 运行目标（真机 / 模拟器）
//
// Scheme.destination 历史上只是一个字符串（「我的 iPhone」/
// 「我的 iPad」），工具栏里模拟器是一个点了没反应的禁用项。
// 本文件把它收敛成单一数据源：
// - 哪些目标能选为构建目标、各自对应哪个 SDK / target triple；
// - 模拟器为什么暂不支持（诚实占位页的文案来源）；
// - 真机目标到底是什么意思、不是什么（真机目标说明的文案来源）。
//
// 诚实边界（与当前实现一致，改实现时同步改这里）：
// - 「我的 iPhone / 我的 iPad」只是构建目标标签，不是已检测、
//   已配对的真机：MiniXcode 在 iOS 沙盒里读不到其他设备，
//   也不能直接把产物安装/启动/调试到真机（无 LLDB/真机后端）。
//   构建产物是 IPA，靠侧载工具安装（未签名包还需再签名）。
// - iPhone / iPad 两个标签目前不改变编译参数：都是
//   arm64-apple-ios<部署目标> + iPhoneOS.sdk，组装 .app 时
//   UIDeviceFamily 默认 [1, 2]（iPhone+iPad 通用），除非项目
//   Info.plist 自己覆盖。选哪个只影响 Scheme 记录与构建日志。
// - 模拟器先放着：iOS App 沙盒里没有 CoreSimulator 服务，
//   槽位也只提取了 iPhoneOS.sdk（真机 SDK），没有
//   iPhoneSimulator.sdk 与模拟器运行时。SwiftUI 预览是本地
//   解释渲染子集，不是模拟器、也不是编译运行。

/// 运行目标种类。rawValue 不落盘（落盘的仍是 Scheme.destination
/// 字符串），只作内存分类；解析认历史字符串与英文写法。
public enum RunDestinationKind: String, CaseIterable, Equatable, Sendable {
    case myIPhone
    case myIPad
    case simulator
    /// 认不出的历史/手改字符串：不当真机、也不当模拟器，
    /// 构建与保存时如实报错让用户改选，不静默猜。
    case unknown

    /// Scheme.destination 里存的规范字符串。
    public var storageValue: String {
        switch self {
        case .myIPhone: return "我的 iPhone"
        case .myIPad: return "我的 iPad"
        case .simulator: return "模拟器"
        case .unknown: return ""
        }
    }

    public func displayName(chinese: Bool) -> String {
        switch self {
        case .myIPhone: return chinese ? "我的 iPhone" : "My iPhone"
        case .myIPad: return chinese ? "我的 iPad" : "My iPad"
        case .simulator: return chinese ? "模拟器" : "Simulator"
        case .unknown: return chinese ? "未知目标" : "Unknown destination"
        }
    }

    public var systemImage: String {
        switch self {
        case .myIPhone, .simulator: return "iphone"
        case .myIPad: return "ipad"
        case .unknown: return "questionmark.circle"
        }
    }

    public var isPhysicalDevice: Bool {
        self == .myIPhone || self == .myIPad
    }

    public var isSimulator: Bool { self == .simulator }

    /// 能否选为 Scheme 的构建目标。模拟器与未知目标不能：
    /// 选了也编不出能装的包，与其构建时才失败，不如选的时候就拦。
    public var canSelectAsBuildTarget: Bool { isPhysicalDevice }

    /// 对应 SDK 名（Xcode 的 -sdk 语义）。
    public var sdkName: String? {
        switch self {
        case .myIPhone, .myIPad: return "iphoneos"
        case .simulator: return "iphonesimulator"
        case .unknown: return nil
        }
    }

    /// swiftc -target 三元组。真机与模拟器是不同的切片：
    /// 模拟器包（-simulator）装不到真机，真机包也进不了模拟器。
    public func targetTriple(deploymentTarget: String) -> String? {
        switch self {
        case .myIPhone, .myIPad:
            return "arm64-apple-ios\(deploymentTarget)"
        case .simulator:
            return "arm64-apple-ios\(deploymentTarget)-simulator"
        case .unknown:
            return nil
        }
    }

    /// 一行状态说明（工具栏菜单/构建页/占位页共用）。
    public func statusText(chinese: Bool) -> String {
        switch self {
        case .myIPhone, .myIPad:
            return chinese ? "真机构建目标" : "Physical-device build target"
        case .simulator:
            return chinese
                ? "当前版本暂不支持"
                : "Not supported in this version"
        case .unknown:
            return chinese
                ? "无法识别的目标，请改选真机目标"
                : "Unrecognized destination; choose a physical-device target"
        }
    }
}

/// 一个运行目标：种类 + 原始字符串（未知目标保留原文展示）。
public struct RunDestination: Equatable, Sendable {
    public var kind: RunDestinationKind
    /// Scheme 里存的原文；规范目标即 storageValue。
    public var rawValue: String

    public init(kind: RunDestinationKind) {
        self.kind = kind
        self.rawValue = kind.storageValue
    }

    /// 从 Scheme.destination 解析。认规范中文、英文与带型号的
    /// 模拟器写法（如「iPhone 16 模拟器」「Simulator」）。
    public init(storageValue: String) {
        let trimmed = storageValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if trimmed == RunDestinationKind.myIPhone.storageValue
            || lowered == "my iphone" {
            kind = .myIPhone
        } else if trimmed == RunDestinationKind.myIPad.storageValue
            || lowered == "my ipad" {
            kind = .myIPad
        } else if trimmed.contains("模拟器")
            || lowered.contains("simulator") {
            kind = .simulator
        } else {
            kind = .unknown
        }
        rawValue = trimmed
    }

    public var isPhysicalDevice: Bool { kind.isPhysicalDevice }
    public var isSimulator: Bool { kind.isSimulator }

    public func displayName(chinese: Bool) -> String {
        kind == .unknown && !rawValue.isEmpty
            ? rawValue
            : kind.displayName(chinese: chinese)
    }

    /// 构建/保存前的拦截说明；nil 表示可以继续。
    /// 模拟器与未知目标都拦，且把原因与下一步说清，
    /// 不让流水线拿真机参数冒充模拟器构建。
    public func buildBlocker(chinese: Bool = true) -> String? {
        switch kind {
        case .myIPhone, .myIPad:
            return nil
        case .simulator:
            return chinese
                ? "模拟器目标暂不支持：MiniXcode 在 iOS 沙盒里没有"
                    + " CoreSimulator 服务，本机也只有真机 iPhoneOS.sdk，"
                    + "编不出能在模拟器跑的包。请改选「我的 iPhone / "
                    + "我的 iPad」真机目标构建 IPA 后侧载，或用 SwiftUI "
                    + "预览看界面（本地解释渲染，非模拟器）。"
                : "Simulator destination is not supported yet: MiniXcode "
                    + "has no CoreSimulator service inside the iOS sandbox "
                    + "and only extracts the device iPhoneOS.sdk. Pick a "
                    + "physical-device destination and sideload the IPA, "
                    + "or use SwiftUI preview (interpreted, not a simulator)."
        case .unknown:
            return chinese
                ? "目标设备「\(rawValue)」认不出：目前只能选"
                    + "「我的 iPhone / 我的 iPad」真机目标，模拟器暂不支持。"
                : "Unrecognized destination \"\(rawValue)\": only "
                    + "physical-device targets are available; "
                    + "the simulator is not supported yet."
        }
    }

    /// 工具栏/Scheme 页可选项：真机两项可直接选，
    /// 模拟器一项点开占位页（不禁用、不点了没反应）。
    public static let catalog: [RunDestination] = [
        RunDestination(kind: .myIPhone),
        RunDestination(kind: .myIPad),
        RunDestination(kind: .simulator),
    ]

    public static var selectableTargets: [RunDestination] {
        catalog.filter { $0.kind.canSelectAsBuildTarget }
    }
}

// MARK: - 说明文案（占位页 / 真机说明共用，纯数据可测）

/// 说明页的一段：标题 + 正文，中英双份。
public struct DestinationExplanation: Identifiable, Equatable, Sendable {
    public var id: String
    public var titleZH: String
    public var titleEN: String
    public var bodyZH: String
    public var bodyEN: String
    public var systemImage: String

    public init(
        id: String,
        titleZH: String,
        titleEN: String,
        bodyZH: String,
        bodyEN: String,
        systemImage: String
    ) {
        self.id = id
        self.titleZH = titleZH
        self.titleEN = titleEN
        self.bodyZH = bodyZH
        self.bodyEN = bodyEN
        self.systemImage = systemImage
    }

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }

    public func body(chinese: Bool) -> String {
        chinese ? bodyZH : bodyEN
    }
}

public enum RunDestinationGuide {

    /// 模拟器诚实占位页：为什么没有、缺什么、现在能用什么替代。
    public static let simulatorSections: [DestinationExplanation] = [
        DestinationExplanation(
            id: "simulator-unavailable",
            titleZH: "模拟器暂不可用",
            titleEN: "Simulator is not available yet",
            bodyZH: "MiniXcode 运行在 iOS 沙盒中，没有 macOS 的 "
                + "CoreSimulator 服务，无法启动模拟器或安装模拟器运行时。",
            bodyEN: "MiniXcode runs in the iOS sandbox and has no "
                + "CoreSimulator service like macOS, so it cannot "
                + "start a simulator or install a simulator runtime.",
            systemImage: "iphone.slash"
        ),
        DestinationExplanation(
            id: "simulator-sdk",
            titleZH: "本机只有真机 SDK",
            titleEN: "Only the device SDK is extracted",
            bodyZH: "工具链只提取 iPhoneOS.sdk（真机 SDK），"
                + "不含 iPhoneSimulator.sdk 与模拟器运行时。"
                + "模拟器包使用不同的架构切片，与真机包不通用。",
            bodyEN: "The toolchain includes only iPhoneOS.sdk (device). "
                + "It has no iPhoneSimulator.sdk or simulator runtime. "
                + "Simulator builds use a different architecture slice "
                + "and do not run from a device build.",
            systemImage: "shippingbox"
        ),
        DestinationExplanation(
            id: "simulator-alternatives",
            titleZH: "可用替代方式",
            titleEN: "What to use instead",
            bodyZH: "界面预览可使用编辑器中的 SwiftUI 预览。"
                + "运行 App：选择真机目标构建 IPA，"
                + "再用侧载工具安装到自己的 iPhone 或 iPad。",
            bodyEN: "For UI previews, use SwiftUI preview in the editor. "
                + "To run the app, build an IPA for a device target and "
                + "sideload it to your iPhone or iPad.",
            systemImage: "arrow.triangle.branch"
        ),
    ]

    /// 真机目标说明：是什么、不是什么、产物怎么装。
    public static let physicalDeviceSections: [DestinationExplanation] = [
        DestinationExplanation(
            id: "device-label",
            titleZH: "真机目标是构建目标",
            titleEN: "Physical-device build targets",
            bodyZH: "「我的 iPhone / 我的 iPad」表示按真机架构（arm64）"
                + "与 iPhoneOS.sdk 构建。",
            bodyEN: "\"My iPhone / My iPad\" builds for the device "
                + "architecture (arm64) with iPhoneOS.sdk.",
            systemImage: "iphone"
        ),
        DestinationExplanation(
            id: "device-iphone-ipad",
            titleZH: "iPhone 与 iPad 目标",
            titleEN: "iPhone and iPad targets",
            bodyZH: "两个目标使用相同的编译参数，默认生成 iPhone 与 "
                + "iPad 通用 App（UIDeviceFamily [1, 2]）；"
                + "选择会记录到 Scheme 与构建日志。",
            bodyEN: "Both targets use the same build settings and "
                + "produce a universal iPhone and iPad app by default "
                + "(UIDeviceFamily [1, 2]); the choice is recorded "
                + "in the scheme and build log.",
            systemImage: "ipad.and.iphone"
        ),
        DestinationExplanation(
            id: "device-install",
            titleZH: "产物是 IPA，通过侧载安装",
            titleEN: "The product is an IPA, installed by sideloading",
            bodyZH: "构建与 Archive 的产物为 IPA（或 .xcarchive）。"
                + "请使用侧载工具安装到设备；未签名包需先签名，"
                + "免费签名到期后需重新签名。",
            bodyEN: "Build and Archive produce an IPA (or .xcarchive). "
                + "Install it on a device with a sideloading tool. "
                + "Re-sign unsigned packages, and renew free signing "
                + "profiles when they expire.",
            systemImage: "square.and.arrow.down"
        ),
    ]
}

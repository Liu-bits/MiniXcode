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
            return chinese
                ? "真机构建目标（标签，非已配对设备）"
                : "Physical-device build target (a label, not a paired device)"
        case .simulator:
            return chinese
                ? "暂不支持，点开看原因与替代路径"
                : "Not supported yet; tap for why and alternatives"
        case .unknown:
            return chinese
                ? "认不出这个目标，请改选真机目标"
                : "Unrecognized destination; pick a physical-device target"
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
            titleZH: "模拟器暂不支持（先放着）",
            titleEN: "Simulator not supported yet",
            bodyZH: "这里不会假装能跑：MiniXcode 本身是 iOS App，"
                + "沙盒里没有 macOS 上的 CoreSimulator 服务，"
                + "起不了模拟器进程，也装不进模拟器运行时。",
            bodyEN: "No pretending here: MiniXcode is an iOS app, and "
                + "the sandbox has no CoreSimulator service like macOS, "
                + "so it cannot boot a simulator or install its runtime.",
            systemImage: "iphone.slash"
        ),
        DestinationExplanation(
            id: "simulator-sdk",
            titleZH: "本机只有真机 SDK",
            titleEN: "Only the device SDK is extracted",
            bodyZH: "导入 Xcode 安装包时只提取 iPhoneOS.sdk"
                + "（真机 SDK）；iPhoneSimulator.sdk 与模拟器运行时"
                + "体积大、只计数不落盘。模拟器包还是另一套切片"
                + "（arm64-apple-ios…-simulator），与真机包互不通用，"
                + "拿真机参数编的包进不了模拟器。",
            bodyEN: "Importing Xcode only extracts iPhoneOS.sdk (device). "
                + "The simulator SDK and runtime are counted, not stored. "
                + "Simulator builds are a different slice "
                + "(arm64-apple-ios…-simulator); device builds cannot "
                + "run in a simulator and vice versa.",
            systemImage: "shippingbox"
        ),
        DestinationExplanation(
            id: "simulator-alternatives",
            titleZH: "现在能用什么替代",
            titleEN: "What to use instead",
            bodyZH: "看界面：编辑器里的 SwiftUI 预览（本地解释渲染"
                + "子集，非编译运行、非模拟器）。真运行：选真机目标"
                + "构建 IPA 后用侧载工具安装到自己的 iPhone/iPad。"
                + "要真模拟器只能去 Mac 上的 Xcode 或云端 CI。",
            bodyEN: "For UI: SwiftUI preview in the editor (interpreted "
                + "subset, not compiled, not a simulator). To really run: "
                + "build for a physical-device destination and sideload "
                + "the IPA. A real simulator needs Xcode on a Mac or CI.",
            systemImage: "arrow.triangle.branch"
        ),
    ]

    /// 真机目标说明：是什么、不是什么、产物怎么装。
    public static let physicalDeviceSections: [DestinationExplanation] = [
        DestinationExplanation(
            id: "device-label",
            titleZH: "真机目标是构建标签，不是已配对设备",
            titleEN: "A build label, not a paired device",
            bodyZH: "「我的 iPhone / 我的 iPad」表示按真机切片构建"
                + "（arm64 + iPhoneOS.sdk）。MiniXcode 检测不到、"
                + "也配对不了任何真机，不会显示某台设备的型号、"
                + "系统版本或连接状态——显示了就是编的。",
            bodyEN: "\"My iPhone / My iPad\" means build the device slice "
                + "(arm64 + iPhoneOS.sdk). MiniXcode cannot detect or "
                + "pair any device, so it shows no model, OS version or "
                + "connection state — that would be made up.",
            systemImage: "iphone"
        ),
        DestinationExplanation(
            id: "device-iphone-ipad",
            titleZH: "选 iPhone 还是 iPad，目前只影响记录",
            titleEN: "iPhone vs iPad currently only affects records",
            bodyZH: "两个标签的编译参数相同，.app 默认 iPhone+iPad "
                + "通用（UIDeviceFamily [1, 2]，项目 Info.plist "
                + "可覆盖）。选择会写进 Scheme 与构建日志，"
                + "方便分清这包是给哪台设备准备的。",
            bodyEN: "Both labels compile identically and the .app is "
                + "universal by default (UIDeviceFamily [1, 2], "
                + "overridable in Info.plist). The choice is recorded "
                + "in the scheme and build log so you know which "
                + "device the package was meant for.",
            systemImage: "ipad.and.iphone"
        ),
        DestinationExplanation(
            id: "device-install",
            titleZH: "产物是 IPA，靠侧载安装",
            titleEN: "The product is an IPA, installed by sideloading",
            bodyZH: "构建/Archive 的产物是 IPA（或 .xcarchive），"
                + "MiniXcode 不能直接把它安装、启动或调试到真机"
                + "（无真机/LLDB 后端，启动参数与环境变量也只登记）。"
                + "已签名包用侧载工具装；未签名包需先再签名。"
                + "免费 Apple ID 的签名有效期短，到期需重签。",
            bodyEN: "Build/Archive produces an IPA (or .xcarchive). "
                + "MiniXcode cannot install, launch or debug it on a "
                + "device directly (no device/LLDB backend; launch "
                + "arguments are recorded only). Sideload signed IPAs; "
                + "re-sign unsigned ones first. Free Apple ID signing "
                + "expires quickly and needs re-signing.",
            systemImage: "square.and.arrow.down"
        ),
    ]
}

import Foundation

// MARK: - Info.plist 能力编辑（URL Schemes / Document Types /
// Background Modes / Required Device Capabilities）
//
// 独立编辑器模型：只管四个键——
//   CFBundleURLTypes、CFBundleDocumentTypes、
//   UIBackgroundModes、UIRequiredDeviceCapabilities。
// 与 InfoPlistDocument 之间双向转换（init(from:) / applying(to:)），
// 条目里不认识的键、以及整体结构畸形无法解析的键都原样保留，
// 不会因为打开这个编辑器就把用户手写内容弄丢。
//
// 诚实边界：这里改的只是项目 Info.plist 的四个键。真正生效还需
// 构建后端把项目 Info.plist 写入最终 .app 的 Info.plist；
// 后台模式还需对应代码/entitlement/权限说明，自定义文档类型
// 还需 UTExportedTypeDeclarations / UTImportedTypeDeclarations，
// URL scheme 还需 App 里处理打开 URL 的代码。本文件只做
// 解析、生成、校验与片段导入导出，不假装已接通构建。

// MARK: - 校验问题

public struct MXCapabilityIssue: Equatable, Sendable, Identifiable {
    public enum Severity: String, Equatable, Sendable {
        case error
        case warning
    }

    public var severity: Severity
    /// 稳定机器码（如 "url.scheme.invalid"），测试与 UI 筛选按它走，
    /// 不依赖文案。
    public var code: String
    public var messageZh: String
    public var messageEn: String

    public var id: String { code + "|" + messageEn }

    public init(
        severity: Severity, code: String,
        messageZh: String, messageEn: String
    ) {
        self.severity = severity
        self.code = code
        self.messageZh = messageZh
        self.messageEn = messageEn
    }

    public func message(chinese: Bool) -> String {
        chinese ? messageZh : messageEn
    }
}

// MARK: - URL Types（CFBundleURLTypes）

/// 一条 URL 类型：一个名字 + 一组 scheme。
/// plist 形态：{ CFBundleURLName, CFBundleTypeRole,
/// CFBundleURLSchemes: [String] }，其余键进 extra 原样保留。
public struct MXURLTypeEntry: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// "Editor" / "Viewer" / ""（不写该键）。
    public var role: String
    public var schemes: [String]
    public var extra: [String: PlistValue]

    public init(
        id: UUID = UUID(), name: String = "", role: String = "Editor",
        schemes: [String] = [], extra: [String: PlistValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.schemes = schemes
        self.extra = extra
    }

    /// id 只是 SwiftUI 行身份，内容相等即相等（往返解析 id 会变）。
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name == rhs.name && lhs.role == rhs.role
            && lhs.schemes == rhs.schemes && lhs.extra == rhs.extra
    }

    public static let knownKeys: Set<String> = [
        "CFBundleURLName", "CFBundleTypeRole", "CFBundleURLSchemes",
    ]
    public static let validRoles = ["Editor", "Viewer"]

    public var plistValue: PlistValue {
        var dict = extra
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if trimmedName.isEmpty {
            dict.removeValue(forKey: "CFBundleURLName")
        } else {
            dict["CFBundleURLName"] = .string(trimmedName)
        }
        if role.isEmpty {
            dict.removeValue(forKey: "CFBundleTypeRole")
        } else {
            dict["CFBundleTypeRole"] = .string(role)
        }
        dict["CFBundleURLSchemes"] = .array(
            MXInfoPlistCapabilities.cleanedList(schemes)
                .map { .string($0) }
        )
        return .dictionary(dict)
    }

    /// 结构不对（不是字典 / schemes 不是字符串数组）返回 nil，
    /// 调用方把整键按未解析保留，不猜、不丢。
    public static func fromPlist(_ value: PlistValue) -> MXURLTypeEntry? {
        guard case .dictionary(let dict) = value else { return nil }
        var entry = MXURLTypeEntry()
        entry.name = dict["CFBundleURLName"]?.stringValue ?? ""
        entry.role = dict["CFBundleTypeRole"]?.stringValue ?? ""
        if let schemesValue = dict["CFBundleURLSchemes"] {
            guard let schemes = MXInfoPlistCapabilities
                .strictStringArray(schemesValue) else { return nil }
            entry.schemes = schemes
        }
        entry.extra = dict.filter { !knownKeys.contains($0.key) }
        return entry
    }
}

// MARK: - Document Types（CFBundleDocumentTypes）

/// 一条文档类型。plist 形态含 CFBundleTypeName / CFBundleTypeRole /
/// LSHandlerRank / LSItemContentTypes / CFBundleTypeExtensions /
/// CFBundleTypeMIMETypes / CFBundleTypeIconFiles / LSTypeIsPackage，
/// 其余键进 extra 原样保留。
public struct MXDocumentTypeEntry: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// "Editor" / "Viewer" / "None" / ""（不写）。
    public var role: String
    /// "Owner" / "Default" / "Alternate" / "None" / ""（不写）。
    public var handlerRank: String
    /// UTI 列表（LSItemContentTypes），现代写法的主力。
    public var contentTypes: [String]
    /// 扩展名列表（不带点），旧式写法，与 UTI 可并存。
    public var extensions: [String]
    public var mimeTypes: [String]
    public var iconFiles: [String]
    public var isPackage: Bool
    public var extra: [String: PlistValue]

    public init(
        id: UUID = UUID(), name: String = "", role: String = "Editor",
        handlerRank: String = "Owner", contentTypes: [String] = [],
        extensions: [String] = [], mimeTypes: [String] = [],
        iconFiles: [String] = [], isPackage: Bool = false,
        extra: [String: PlistValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.handlerRank = handlerRank
        self.contentTypes = contentTypes
        self.extensions = extensions
        self.mimeTypes = mimeTypes
        self.iconFiles = iconFiles
        self.isPackage = isPackage
        self.extra = extra
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name == rhs.name && lhs.role == rhs.role
            && lhs.handlerRank == rhs.handlerRank
            && lhs.contentTypes == rhs.contentTypes
            && lhs.extensions == rhs.extensions
            && lhs.mimeTypes == rhs.mimeTypes
            && lhs.iconFiles == rhs.iconFiles
            && lhs.isPackage == rhs.isPackage
            && lhs.extra == rhs.extra
    }

    public static let knownKeys: Set<String> = [
        "CFBundleTypeName", "CFBundleTypeRole", "LSHandlerRank",
        "LSItemContentTypes", "CFBundleTypeExtensions",
        "CFBundleTypeMIMETypes", "CFBundleTypeIconFiles",
        "LSTypeIsPackage",
    ]
    public static let validRoles = ["Editor", "Viewer", "None"]
    public static let validHandlerRanks = [
        "Owner", "Default", "Alternate", "None",
    ]

    public var plistValue: PlistValue {
        var dict = extra
        func setString(_ key: String, _ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                dict.removeValue(forKey: key)
            } else {
                dict[key] = .string(trimmed)
            }
        }
        func setList(_ key: String, _ values: [String]) {
            let cleaned = MXInfoPlistCapabilities.cleanedList(values)
            if cleaned.isEmpty {
                dict.removeValue(forKey: key)
            } else {
                dict[key] = .array(cleaned.map { .string($0) })
            }
        }
        setString("CFBundleTypeName", name)
        setString("CFBundleTypeRole", role)
        setString("LSHandlerRank", handlerRank)
        setList("LSItemContentTypes", contentTypes)
        setList("CFBundleTypeExtensions", extensions)
        setList("CFBundleTypeMIMETypes", mimeTypes)
        setList("CFBundleTypeIconFiles", iconFiles)
        if isPackage {
            dict["LSTypeIsPackage"] = .bool(true)
        } else {
            dict.removeValue(forKey: "LSTypeIsPackage")
        }
        return .dictionary(dict)
    }

    public static func fromPlist(
        _ value: PlistValue
    ) -> MXDocumentTypeEntry? {
        guard case .dictionary(let dict) = value else { return nil }
        var entry = MXDocumentTypeEntry()
        entry.name = dict["CFBundleTypeName"]?.stringValue ?? ""
        entry.role = dict["CFBundleTypeRole"]?.stringValue ?? ""
        entry.handlerRank = dict["LSHandlerRank"]?.stringValue ?? ""
        // 四个列表键逐个严格解析：任一不是字符串数组，
        // 整条判畸形、整键原样保留（见 unparsedValues）。
        if let raw = dict["LSItemContentTypes"] {
            guard let list = MXInfoPlistCapabilities
                .strictStringArray(raw) else { return nil }
            entry.contentTypes = list
        }
        if let raw = dict["CFBundleTypeExtensions"] {
            guard let list = MXInfoPlistCapabilities
                .strictStringArray(raw) else { return nil }
            entry.extensions = list
        }
        if let raw = dict["CFBundleTypeMIMETypes"] {
            guard let list = MXInfoPlistCapabilities
                .strictStringArray(raw) else { return nil }
            entry.mimeTypes = list
        }
        if let raw = dict["CFBundleTypeIconFiles"] {
            guard let list = MXInfoPlistCapabilities
                .strictStringArray(raw) else { return nil }
            entry.iconFiles = list
        }
        entry.isPackage = dict["LSTypeIsPackage"]?.boolValue ?? false
        entry.extra = dict.filter { !knownKeys.contains($0.key) }
        return entry
    }
}

// MARK: - Background Modes 目录（UIBackgroundModes）

public struct MXBackgroundMode: Equatable, Sendable, Identifiable {
    public var value: String
    public var labelZh: String
    public var labelEn: String
    /// 开了此模式通常必须同时有的权限用途说明键（缺了校验警告）。
    public var requiredUsageKeys: [String]
    /// 还需要 entitlement / 额外键 / 代码配合的说明（双语，界面明说）。
    public var noteZh: String
    public var noteEn: String
    public var isDeprecated: Bool
    public var id: String { value }

    public func label(chinese: Bool) -> String {
        chinese ? labelZh : labelEn
    }
    public func note(chinese: Bool) -> String {
        chinese ? noteZh : noteEn
    }
}

public enum MXBackgroundModeCatalog {
    public static let all: [MXBackgroundMode] = [
        .init(
            value: "audio", labelZh: "音频播放/录制",
            labelEn: "Audio playback/recording",
            requiredUsageKeys: [],
            noteZh: "录音还需 NSMicrophoneUsageDescription；"
                + "只声明不用会被审核追问。",
            noteEn: "Recording also needs "
                + "NSMicrophoneUsageDescription; declaring it "
                + "without using it invites review questions.",
            isDeprecated: false
        ),
        .init(
            value: "location", labelZh: "定位更新",
            labelEn: "Location updates",
            requiredUsageKeys: [
                "NSLocationAlwaysAndWhenInUseUsageDescription",
            ],
            noteZh: "须申请「始终」定位授权，后台才持续收到更新。",
            noteEn: "Needs Always location authorization to keep "
                + "receiving updates in the background.",
            isDeprecated: false
        ),
        .init(
            value: "voip", labelZh: "VoIP 通话",
            labelEn: "Voice over IP",
            requiredUsageKeys: ["NSMicrophoneUsageDescription"],
            noteZh: "配合 PushKit VoIP 推送与 CallKit；"
                + "非通话类 App 声明会被拒。",
            noteEn: "Pair with PushKit VoIP pushes and CallKit; "
                + "non-calling apps get rejected for declaring it.",
            isDeprecated: false
        ),
        .init(
            value: "fetch", labelZh: "后台抓取",
            labelEn: "Background fetch",
            requiredUsageKeys: [],
            noteZh: "系统按使用习惯调度，不保证频率；"
                + "新项目优先 BGTaskScheduler。",
            noteEn: "System-scheduled with no guaranteed cadence; "
                + "prefer BGTaskScheduler for new work.",
            isDeprecated: false
        ),
        .init(
            value: "processing", labelZh: "后台处理",
            labelEn: "Background processing",
            requiredUsageKeys: [],
            noteZh: "须同时在 BGTaskSchedulerPermittedIdentifiers "
                + "里登记任务标识，代码里注册并提交任务。",
            noteEn: "Also register task identifiers in "
                + "BGTaskSchedulerPermittedIdentifiers and submit "
                + "tasks from code.",
            isDeprecated: false
        ),
        .init(
            value: "remote-notification", labelZh: "远程通知",
            labelEn: "Remote notifications",
            requiredUsageKeys: [],
            noteZh: "还需推送 entitlement（aps-environment）"
                + "与静默推送代码；只声明收不到推送。",
            noteEn: "Also needs the push entitlement "
                + "(aps-environment) and silent-push handling code.",
            isDeprecated: false
        ),
        .init(
            value: "external-accessory", labelZh: "外设通信",
            labelEn: "External accessory communication",
            requiredUsageKeys: [],
            noteZh: "须在 UISupportedExternalAccessoryProtocols "
                + "登记协议，并走 MFi 认证。",
            noteEn: "Register protocols in "
                + "UISupportedExternalAccessoryProtocols; MFi "
                + "certification applies.",
            isDeprecated: false
        ),
        .init(
            value: "bluetooth-central", labelZh: "蓝牙中心",
            labelEn: "Bluetooth LE central",
            requiredUsageKeys: ["NSBluetoothAlwaysUsageDescription"],
            noteZh: "后台扫描会被系统节流并合并事件。",
            noteEn: "Background scanning is throttled and events "
                + "are coalesced by the system.",
            isDeprecated: false
        ),
        .init(
            value: "bluetooth-peripheral", labelZh: "蓝牙外设",
            labelEn: "Bluetooth LE peripheral",
            requiredUsageKeys: ["NSBluetoothAlwaysUsageDescription"],
            noteZh: "后台广播内容受限，名称可能不广播。",
            noteEn: "Background advertising is limited; the local "
                + "name may not be advertised.",
            isDeprecated: false
        ),
        .init(
            value: "newsstand-content", labelZh: "报刊杂志下载",
            labelEn: "Newsstand downloads",
            requiredUsageKeys: [],
            noteZh: "Newsstand 已废弃，新项目不要再声明。",
            noteEn: "Newsstand is deprecated; do not declare it "
                + "in new projects.",
            isDeprecated: true
        ),
    ]

    public static func mode(for value: String) -> MXBackgroundMode? {
        all.first { $0.value == value }
    }
}

// MARK: - Required Device Capabilities 目录
// （UIRequiredDeviceCapabilities）

public struct MXRequiredCapability: Equatable, Sendable, Identifiable {
    public var value: String
    public var labelZh: String
    public var labelEn: String
    public var noteZh: String
    public var noteEn: String
    public var id: String { value }

    public func label(chinese: Bool) -> String {
        chinese ? labelZh : labelEn
    }
    public func note(chinese: Bool) -> String {
        chinese ? noteZh : noteEn
    }
}

public enum MXRequiredCapabilityCatalog {
    public static let all: [MXRequiredCapability] = [
        cap("arm64", "64 位处理器", "64-bit processor",
            "现代设备基本都满足；iOS 11+ 只跑 64 位。",
            "Nearly every modern device qualifies; iOS 11+ is "
                + "64-bit only."),
        cap("armv7", "32 位 armv7", "32-bit armv7",
            "已过时：声明它会把 64 位设备排除在外，几乎不该用。",
            "Obsolete: declaring it excludes 64-bit devices; "
                + "almost never correct."),
        cap("metal", "Metal", "Metal",
            "需要 GPU 支持 Metal（A7 及以后）。",
            "Requires a Metal-capable GPU (A7 and later)."),
        cap("opengles-2", "OpenGL ES 2.0", "OpenGL ES 2.0",
            "OpenGL ES 已被 Metal 取代并标记废弃。",
            "OpenGL ES is deprecated in favor of Metal."),
        cap("opengles-3", "OpenGL ES 3.0", "OpenGL ES 3.0",
            "OpenGL ES 已被 Metal 取代并标记废弃。",
            "OpenGL ES is deprecated in favor of Metal."),
        cap("still-camera", "拍照相机", "Still camera",
            "无相机的设备装不了。",
            "Devices without a camera cannot install."),
        cap("video-camera", "摄像相机", "Video camera",
            "无摄像头的设备装不了。",
            "Devices without a video camera cannot install."),
        cap("front-facing-camera", "前置相机", "Front-facing camera",
            "无前置相机的设备装不了。",
            "Devices without a front camera cannot install."),
        cap("auto-focus-camera", "自动对焦相机", "Auto-focus camera",
            "定焦设备装不了。",
            "Fixed-focus devices cannot install."),
        cap("camera-flash", "闪光灯", "Camera flash",
            "无闪光灯的设备（多数 iPad）装不了。",
            "Devices without a flash (most iPads) cannot install."),
        cap("microphone", "麦克风", "Microphone",
            "无麦克风的设备装不了。",
            "Devices without a microphone cannot install."),
        cap("location-services", "定位服务", "Location services",
            "要求设备支持定位服务。",
            "Requires location services support."),
        cap("gps", "GPS", "GPS",
            "仅蜂窝版 iPad 与 iPhone 有 GPS，Wi-Fi 版 iPad 装不了。",
            "Only cellular iPads and iPhones have GPS; Wi-Fi "
                + "iPads cannot install."),
        cap("compass", "指南针", "Compass",
            "无磁力计的设备装不了。",
            "Devices without a magnetometer cannot install."),
        cap("accelerometer", "加速计", "Accelerometer",
            "现代设备基本都满足。",
            "Nearly every modern device qualifies."),
        cap("gyroscope", "陀螺仪", "Gyroscope",
            "无陀螺仪的设备装不了。",
            "Devices without a gyroscope cannot install."),
        cap("telephony", "电话", "Telephony",
            "iPad 装不了（无电话功能）。",
            "iPads cannot install (no telephony)."),
        cap("sms", "短信", "SMS",
            "iPad 装不了。",
            "iPads cannot install."),
        cap("wifi", "Wi-Fi", "Wi-Fi",
            "现代设备基本都满足。",
            "Nearly every modern device qualifies."),
        cap("bluetooth-le", "低功耗蓝牙", "Bluetooth LE",
            "老设备装不了；现代设备基本满足。",
            "Older devices cannot install; modern ones qualify."),
        cap("nfc", "NFC", "NFC",
            "仅带 NFC 的 iPhone 可装，还需 NFC entitlement。",
            "Only NFC iPhones can install; also needs the NFC "
                + "entitlement."),
        cap("healthkit", "HealthKit", "HealthKit",
            "iPad 无 HealthKit；还需 HealthKit entitlement。",
            "iPad has no HealthKit; also needs its entitlement."),
        cap("arkit", "ARKit", "ARKit",
            "需 A9 及以后；还应在代码里做可用性检查。",
            "Requires A9 or later; still check availability "
                + "in code."),
        cap("gamekit", "GameKit", "GameKit",
            "要求 Game Center 支持。",
            "Requires Game Center support."),
        cap("peer-peer", "点对点连接", "Peer-to-peer connectivity",
            "要求 MultipeerConnectivity 类能力。",
            "Requires peer-to-peer connectivity support."),
    ]

    private static func cap(
        _ value: String, _ zh: String, _ en: String,
        _ noteZh: String, _ noteEn: String
    ) -> MXRequiredCapability {
        MXRequiredCapability(
            value: value, labelZh: zh, labelEn: en,
            noteZh: noteZh, noteEn: noteEn
        )
    }

    public static func capability(
        for value: String
    ) -> MXRequiredCapability? {
        all.first { $0.value == value }
    }
}

/// 一条必需能力。字典形态里 required=false 表示「明确不要求」
/// （系统按字典逐项判断），数组形态恒为 true。
public struct MXRequiredCapabilityEntry: Equatable, Sendable,
    Identifiable {
    public var value: String
    public var required: Bool
    public var id: String { value }

    public init(value: String, required: Bool = true) {
        self.value = value
        self.required = required
    }
}

// MARK: - 四键合集

public struct MXInfoPlistCapabilities: Equatable, Sendable {
    public static let urlTypesKey = "CFBundleURLTypes"
    public static let documentTypesKey = "CFBundleDocumentTypes"
    public static let backgroundModesKey = "UIBackgroundModes"
    public static let requiredCapabilitiesKey =
        "UIRequiredDeviceCapabilities"
    public static let managedKeys: [String] = [
        urlTypesKey, documentTypesKey,
        backgroundModesKey, requiredCapabilitiesKey,
    ]

    public var urlTypes: [MXURLTypeEntry]
    public var documentTypes: [MXDocumentTypeEntry]
    /// 原始字符串保留未知值，校验负责指出，不静默删。
    public var backgroundModes: [String]
    public var requiredCapabilities: [MXRequiredCapabilityEntry]
    /// 原文件是字典形态时保持字典形态写回；出现 required=false
    /// 也自动切字典形态（数组表达不了 false）。
    public var capabilitiesAsDictionary: Bool
    /// 结构畸形、无法安全解析的键原样保留，applying 时写回原值；
    /// 用户在编辑器里明确改了对应区时由视图清掉（见 clearUnparsed）。
    public var unparsedValues: [String: PlistValue]

    public init(
        urlTypes: [MXURLTypeEntry] = [],
        documentTypes: [MXDocumentTypeEntry] = [],
        backgroundModes: [String] = [],
        requiredCapabilities: [MXRequiredCapabilityEntry] = [],
        capabilitiesAsDictionary: Bool = false,
        unparsedValues: [String: PlistValue] = [:]
    ) {
        self.urlTypes = urlTypes
        self.documentTypes = documentTypes
        self.backgroundModes = backgroundModes
        self.requiredCapabilities = requiredCapabilities
        self.capabilitiesAsDictionary = capabilitiesAsDictionary
        self.unparsedValues = unparsedValues
    }

    public var isEmpty: Bool {
        urlTypes.isEmpty && documentTypes.isEmpty
            && backgroundModes.isEmpty
            && requiredCapabilities.isEmpty
            && unparsedValues.isEmpty
    }

    // MARK: 从 InfoPlistDocument 解析

    public init(from document: InfoPlistDocument) {
        self.init()
        if let raw = document.values[Self.urlTypesKey] {
            if let entries = Self.parseEntries(
                raw, MXURLTypeEntry.fromPlist
            ) {
                urlTypes = entries
            } else {
                unparsedValues[Self.urlTypesKey] = raw
            }
        }
        if let raw = document.values[Self.documentTypesKey] {
            if let entries = Self.parseEntries(
                raw, MXDocumentTypeEntry.fromPlist
            ) {
                documentTypes = entries
            } else {
                unparsedValues[Self.documentTypesKey] = raw
            }
        }
        if let raw = document.values[Self.backgroundModesKey] {
            if let modes = Self.strictStringArray(raw) {
                backgroundModes = modes
            } else {
                unparsedValues[Self.backgroundModesKey] = raw
            }
        }
        if let raw = document.values[Self.requiredCapabilitiesKey] {
            switch raw {
            case .array:
                if let values = Self.strictStringArray(raw) {
                    requiredCapabilities = values.map {
                        MXRequiredCapabilityEntry(value: $0)
                    }
                } else {
                    unparsedValues[Self.requiredCapabilitiesKey] = raw
                }
            case .dictionary(let dict):
                var entries: [MXRequiredCapabilityEntry] = []
                var malformed = false
                for key in dict.keys.sorted() {
                    guard let flag = dict[key]?.boolValue else {
                        malformed = true
                        break
                    }
                    entries.append(.init(value: key, required: flag))
                }
                if malformed {
                    unparsedValues[Self.requiredCapabilitiesKey] = raw
                } else {
                    requiredCapabilities = entries
                    capabilitiesAsDictionary = true
                }
            default:
                unparsedValues[Self.requiredCapabilitiesKey] = raw
            }
        }
    }

    private static func parseEntries<Entry>(
        _ raw: PlistValue, _ convert: (PlistValue) -> Entry?
    ) -> [Entry]? {
        guard case .array(let items) = raw else { return nil }
        var entries: [Entry] = []
        for item in items {
            guard let entry = convert(item) else { return nil }
            entries.append(entry)
        }
        return entries
    }

    /// 严格字符串数组：任一元素不是字符串就整体判畸形，
    /// 避免把数字/字典元素静默吞掉。
    static func strictStringArray(_ value: PlistValue) -> [String]? {
        guard case .array(let items) = value else { return nil }
        var result: [String] = []
        for item in items {
            guard let text = item.stringValue else { return nil }
            result.append(text)
        }
        return result
    }

    /// 生成时清洗列表：去空白、去空、去重（保序，大小写敏感；
    /// 大小写重复由校验指出，不在这里偷偷改用户写法）。
    static func cleanedList(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values {
            let trimmed = value.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted
            else { continue }
            result.append(trimmed)
        }
        return result
    }

    // MARK: 生成 plist 键值

    /// 四个键的生成结果；空区不产键（applying 时即删键）。
    /// 未解析保留的键优先于生成结果——没动过就不改写。
    public func plistValues() -> [String: PlistValue] {
        var result: [String: PlistValue] = [:]
        if !urlTypes.isEmpty {
            result[Self.urlTypesKey] = .array(
                urlTypes.map { $0.plistValue }
            )
        }
        if !documentTypes.isEmpty {
            result[Self.documentTypesKey] = .array(
                documentTypes.map { $0.plistValue }
            )
        }
        let modes = Self.orderedBackgroundModes(backgroundModes)
        if !modes.isEmpty {
            result[Self.backgroundModesKey] = .array(
                modes.map { .string($0) }
            )
        }
        if !requiredCapabilities.isEmpty {
            result[Self.requiredCapabilitiesKey] =
                capabilitiesPlistValue()
        }
        for (key, raw) in unparsedValues {
            result[key] = raw
        }
        return result
    }

    /// 后台模式按目录顺序写、未知值排后面保序，文件 diff 稳定。
    static func orderedBackgroundModes(_ modes: [String]) -> [String] {
        let cleaned = cleanedList(modes)
        let catalogOrder = MXBackgroundModeCatalog.all.map { $0.value }
        let known = catalogOrder.filter { cleaned.contains($0) }
        let unknown = cleaned.filter { !catalogOrder.contains($0) }
        return known + unknown
    }

    private func capabilitiesPlistValue() -> PlistValue {
        // 同名重复时后写覆盖先写（校验会指出重复）。
        var byValue: [String: Bool] = [:]
        var order: [String] = []
        for entry in requiredCapabilities {
            let value = entry.value.trimmingCharacters(
                in: .whitespaces
            )
            guard !value.isEmpty else { continue }
            if byValue[value] == nil { order.append(value) }
            byValue[value] = entry.required
        }
        let useDictionary = capabilitiesAsDictionary
            || byValue.values.contains(false)
        let catalogOrder = MXRequiredCapabilityCatalog.all
            .map { $0.value }
        let sorted = order.sorted { lhs, rhs in
            let li = catalogOrder.firstIndex(of: lhs) ?? Int.max
            let ri = catalogOrder.firstIndex(of: rhs) ?? Int.max
            return li == ri ? lhs < rhs : li < ri
        }
        if useDictionary {
            var dict: [String: PlistValue] = [:]
            for value in sorted {
                dict[value] = .bool(byValue[value] ?? true)
            }
            return .dictionary(dict)
        }
        return .array(sorted.map { .string($0) })
    }

    /// 写回文档：四键以生成结果为准（空区删键），其余键不动。
    public func applying(to document: inout InfoPlistDocument) {
        let generated = plistValues()
        for key in Self.managedKeys {
            if let value = generated[key] {
                document.values[key] = value
            } else {
                document.values.removeValue(forKey: key)
            }
        }
    }

    /// 用户明确编辑了某区后调用：放弃该键的未解析原值，
    /// 改以编辑器内容为准（视图在增删条目时调用）。
    public mutating func clearUnparsed(forKey key: String) {
        unparsedValues.removeValue(forKey: key)
    }

    // MARK: 片段导入 / 导出

    /// 导出为 plist 片段（只有四键的 <key>…</key> 序列，
    /// 可粘进已有 Info.plist 的根 dict 里）。
    public func exportedFragment() -> String {
        let document = InfoPlistDocument(values: plistValues())
        let lines = document.serialized()
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        // serialized 形态：xml 头 / DOCTYPE / <plist> / <dict> /
        // 子行（tab 缩进）/ </dict> / </plist> / 空行。
        guard lines.count >= 7 else { return "" }
        let inner = lines[4..<(lines.count - 3)]
        return inner.map { line in
            line.hasPrefix("\t") ? String(line.dropFirst()) : line
        }.joined(separator: "\n") + "\n"
    }

    /// 导出为完整 plist 文档（只含四键）。
    public func exportedPlist() -> String {
        InfoPlistDocument(values: plistValues()).serialized()
    }

    /// 导入片段：接受完整 plist、只有根 dict 的 XML、
    /// 或裸 <key>… 片段。只取四键，其余键忽略并在
    /// ignoredKeys 里报出，不静默吞。
    public static func importFragment(
        _ text: String
    ) throws -> (capabilities: MXInfoPlistCapabilities,
                 ignoredKeys: [String]) {
        let trimmed = text.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else {
            throw InfoPlistError.invalidPlist("片段为空")
        }
        let candidates = [
            trimmed,
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
            "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
            \(trimmed)
            </dict>
            </plist>
            """,
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
            "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            \(trimmed)
            </plist>
            """,
        ]
        var lastError: Error?
        for candidate in candidates {
            do {
                let document = try InfoPlistDocument.parse(candidate)
                let ignored = document.values.keys
                    .filter { !managedKeys.contains($0) }
                    .sorted()
                return (MXInfoPlistCapabilities(from: document),
                        ignored)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? InfoPlistError.invalidPlist("无法解析片段")
    }

    // MARK: 便捷编辑

    public mutating func toggleBackgroundMode(
        _ value: String, enabled: Bool
    ) {
        clearUnparsed(forKey: Self.backgroundModesKey)
        if enabled {
            if !backgroundModes.contains(value) {
                backgroundModes.append(value)
            }
        } else {
            backgroundModes.removeAll { $0 == value }
        }
    }

    public mutating func toggleRequiredCapability(
        _ value: String, enabled: Bool
    ) {
        clearUnparsed(forKey: Self.requiredCapabilitiesKey)
        if enabled {
            if let index = requiredCapabilities.firstIndex(
                where: { $0.value == value }
            ) {
                requiredCapabilities[index].required = true
            } else {
                requiredCapabilities.append(.init(value: value))
            }
        } else if capabilitiesAsDictionary {
            // 字典形态下关 = 明确写 false，与删掉语义不同，保留。
            if let index = requiredCapabilities.firstIndex(
                where: { $0.value == value }
            ) {
                requiredCapabilities[index].required = false
            }
        } else {
            requiredCapabilities.removeAll { $0.value == value }
        }
    }

    public func isBackgroundModeEnabled(_ value: String) -> Bool {
        backgroundModes.contains(value)
    }

    public func isCapabilityRequired(_ value: String) -> Bool {
        requiredCapabilities.first { $0.value == value }?.required
            ?? false
    }

    /// 由 Bundle ID 推建议 scheme：取最后一段小写、去掉非法字符。
    /// 只是建议，是否与别人撞名系统不管（先装者先得）。
    public static func suggestedScheme(
        bundleIdentifier: String
    ) -> String {
        let last = bundleIdentifier.split(separator: ".").last
            .map(String.init) ?? ""
        let filtered = last.lowercased().filter {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "+"
        }
        guard let first = filtered.first, first.isLetter else {
            return ""
        }
        return filtered
    }

    /// 常用文档类型预置（系统 UTI，不需要自备类型声明）。
    public static let documentTypePresets: [MXDocumentTypeEntry] = [
        .init(name: "PDF", role: "Viewer", handlerRank: "Alternate",
              contentTypes: ["com.adobe.pdf"],
              extensions: ["pdf"], mimeTypes: ["application/pdf"]),
        .init(name: "Plain Text", role: "Editor",
              handlerRank: "Alternate",
              contentTypes: ["public.plain-text"],
              extensions: ["txt"], mimeTypes: ["text/plain"]),
        .init(name: "JSON", role: "Editor", handlerRank: "Alternate",
              contentTypes: ["public.json"],
              extensions: ["json"], mimeTypes: ["application/json"]),
        .init(name: "Image", role: "Viewer", handlerRank: "Alternate",
              contentTypes: ["public.image"]),
        .init(name: "Markdown", role: "Editor",
              handlerRank: "Alternate",
              contentTypes: ["net.daringfireball.markdown"],
              extensions: ["md", "markdown"],
              mimeTypes: ["text/markdown"]),
    ]
}

// MARK: - 格式判定

extension MXInfoPlistCapabilities {

    /// 系统/知名 App 已占用的 scheme：声明了也抢不过来，
    /// 还可能被审核质疑。不是穷举。
    public static let reservedSchemes: Set<String> = [
        "http", "https", "ftp", "file", "mailto", "tel", "sms",
        "facetime", "facetime-audio", "maps", "music", "photos",
        "itms-apps", "itms", "app-settings", "prefs", "data",
        "javascript", "about", "blob",
    ]

    /// RFC 3986 scheme：字母开头，后接字母/数字/+/-/. 。
    public static func isValidScheme(_ value: String) -> Bool {
        guard let first = value.first, first.isLetter,
              first.isASCII else { return false }
        return value.allSatisfy { char in
            char.isASCII
                && (char.isLetter || char.isNumber
                    || char == "+" || char == "-" || char == ".")
        }
    }

    /// UTI：反向域名式，段由字母/数字/连字符组成、点分隔；
    /// 允许 $ 动态 UTI 前缀段（如 dyn.ah62d4rv4ge81g7a）。
    /// 大小写不敏感但惯例全小写（校验另行提醒）。
    public static func isValidUTI(_ value: String) -> Bool {
        guard !value.isEmpty, !value.hasPrefix("."),
              !value.hasSuffix(".") else { return false }
        let segments = value.split(
            separator: ".", omittingEmptySubsequences: false
        )
        guard segments.count >= 2 else { return false }
        return segments.allSatisfy { segment in
            !segment.isEmpty && segment.allSatisfy { char in
                char.isASCII
                    && (char.isLetter || char.isNumber
                        || char == "-" || char == "$")
            }
        }
    }

    /// 系统/公共 UTI 前缀：这类不需要自备类型声明；
    /// 其余（自有反向域名）通常要 UTExported/Imported 声明。
    public static func isSystemUTI(_ value: String) -> Bool {
        let lower = value.lowercased()
        let prefixes = [
            "public.", "com.apple.", "com.adobe.", "org.openxmlformats.",
            "org.oasis-open.", "net.daringfireball.", "dyn.",
        ]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    /// 扩展名：不带点、字母/数字/连字符/下划线，至少 1 字符。
    public static func isValidExtension(_ value: String) -> Bool {
        guard !value.isEmpty, !value.hasPrefix(".") else {
            return false
        }
        return value.allSatisfy { char in
            char.isASCII
                && (char.isLetter || char.isNumber
                    || char == "-" || char == "_")
        }
    }

    /// 归一化建议值（界面「修正」与测试共用）：
    /// scheme/UTI 小写去空白；扩展名去前导点并小写。
    public static func normalizedScheme(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespaces).lowercased()
    }
    public static func normalizedUTI(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespaces).lowercased()
    }
    public static func normalizedExtension(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespaces)
        while result.hasPrefix(".") { result.removeFirst() }
        return result.lowercased()
    }

    static func isReverseDNSLike(_ value: String) -> Bool {
        let segments = value.split(
            separator: ".", omittingEmptySubsequences: false
        )
        guard segments.count >= 2 else { return false }
        return segments.allSatisfy { segment in
            !segment.isEmpty && segment.allSatisfy {
                $0.isASCII
                    && ($0.isLetter || $0.isNumber || $0 == "-")
            }
        }
    }
}

// MARK: - 校验

extension MXInfoPlistCapabilities {

    /// 全量校验。document 提供上下文：权限说明是否已填、
    /// BGTaskSchedulerPermittedIdentifiers、设备族等；
    /// 不传则只查四键自身（权限类检查跳过，不误报）。
    public func validationIssues(
        in document: InfoPlistDocument? = nil
    ) -> [MXCapabilityIssue] {
        var issues: [MXCapabilityIssue] = []
        for key in unparsedValues.keys.sorted() {
            issues.append(.init(
                severity: .error, code: "structure.unparsed",
                messageZh: "\(key) 结构无法解析，已原样保留；"
                    + "改这一区会以编辑器内容覆盖它。",
                messageEn: "\(key) could not be parsed and is kept "
                    + "as-is; editing this section will replace it."
            ))
        }
        issues += urlTypeIssues()
        issues += documentTypeIssues()
        issues += backgroundModeIssues(in: document)
        issues += capabilityIssues(in: document)
        return issues
    }

    public func hasErrors(in document: InfoPlistDocument? = nil) -> Bool {
        validationIssues(in: document).contains {
            $0.severity == .error
        }
    }

    private func issue(
        _ severity: MXCapabilityIssue.Severity, _ code: String,
        _ zh: String, _ en: String
    ) -> MXCapabilityIssue {
        MXCapabilityIssue(
            severity: severity, code: code,
            messageZh: zh, messageEn: en
        )
    }

    // MARK: URL Types

    private func urlTypeIssues() -> [MXCapabilityIssue] {
        var issues: [MXCapabilityIssue] = []
        var seenSchemes: [String: Int] = [:]  // 小写 -> 条目序号
        var seenNames: Set<String> = []
        for (index, entry) in urlTypes.enumerated() {
            let label = entry.name.isEmpty
                ? "#\(index + 1)" : entry.name
            let schemes = Self.cleanedList(entry.schemes)
            if schemes.isEmpty {
                issues.append(issue(
                    .error, "url.schemes.empty",
                    "URL 类型「\(label)」没有 scheme，等于没声明。",
                    "URL type \"\(label)\" has no schemes."
                ))
            }
            if !entry.role.isEmpty,
               !MXURLTypeEntry.validRoles.contains(entry.role) {
                issues.append(issue(
                    .error, "url.role.invalid",
                    "URL 类型「\(label)」的角色 \(entry.role) "
                        + "不是 Editor/Viewer。",
                    "URL type \"\(label)\" role \(entry.role) is "
                        + "not Editor/Viewer."
                ))
            }
            if entry.name.isEmpty {
                issues.append(issue(
                    .warning, "url.name.empty",
                    "URL 类型 #\(index + 1) 没填 CFBundleURLName，"
                        + "建议用反向域名（如 com.example.app）"
                        + "避免与别人撞名。",
                    "URL type #\(index + 1) has no CFBundleURLName; "
                        + "use a reverse-DNS name to avoid collisions."
                ))
            } else {
                if !Self.isReverseDNSLike(entry.name) {
                    issues.append(issue(
                        .warning, "url.name.notReverseDNS",
                        "CFBundleURLName「\(entry.name)」不是反向"
                            + "域名形态，容易与别的 App 撞名。",
                        "CFBundleURLName \"\(entry.name)\" is not "
                            + "reverse-DNS shaped and may collide."
                    ))
                }
                if !seenNames.insert(entry.name).inserted {
                    issues.append(issue(
                        .warning, "url.name.duplicate",
                        "CFBundleURLName「\(entry.name)」重复声明。",
                        "CFBundleURLName \"\(entry.name)\" is "
                            + "declared more than once."
                    ))
                }
            }
            for scheme in schemes {
                let lower = scheme.lowercased()
                if !Self.isValidScheme(scheme) {
                    issues.append(issue(
                        .error, "url.scheme.invalid",
                        "scheme「\(scheme)」格式不对：须字母开头，"
                            + "只能含字母、数字、+、-、.，"
                            + "不要带 :// 或空格。",
                        "Scheme \"\(scheme)\" is invalid: start with "
                            + "a letter; letters, digits, +, -, . "
                            + "only; no :// or spaces."
                    ))
                    continue
                }
                if scheme != lower {
                    issues.append(issue(
                        .warning, "url.scheme.uppercase",
                        "scheme「\(scheme)」含大写，系统按小写处理，"
                            + "建议直接写小写。",
                        "Scheme \"\(scheme)\" has uppercase; the "
                            + "system lowercases it, so write it "
                            + "lowercase."
                    ))
                }
                if scheme.count == 1 {
                    issues.append(issue(
                        .warning, "url.scheme.tooShort",
                        "scheme「\(scheme)」只有一个字符，"
                            + "极易与别的 App 撞名。",
                        "Scheme \"\(scheme)\" is a single character "
                            + "and will likely collide."
                    ))
                }
                if Self.reservedSchemes.contains(lower) {
                    issues.append(issue(
                        .error, "url.scheme.reserved",
                        "scheme「\(scheme)」是系统已占用的，"
                            + "声明了也抢不过来。",
                        "Scheme \"\(scheme)\" is reserved by the "
                            + "system and cannot be claimed."
                    ))
                }
                if let first = seenSchemes[lower] {
                    issues.append(issue(
                        .error, "url.scheme.duplicate",
                        "scheme「\(scheme)」重复（已在第 "
                            + "\(first + 1) 条 URL 类型里声明）。",
                        "Scheme \"\(scheme)\" is duplicated "
                            + "(already in URL type #\(first + 1))."
                    ))
                } else {
                    seenSchemes[lower] = index
                }
            }
        }
        return issues
    }

    // MARK: Document Types

    private func documentTypeIssues() -> [MXCapabilityIssue] {
        var issues: [MXCapabilityIssue] = []
        var seenContentTypes: [String: Int] = [:]
        for (index, entry) in documentTypes.enumerated() {
            let label = entry.name.isEmpty
                ? "#\(index + 1)" : entry.name
            let contentTypes = Self.cleanedList(entry.contentTypes)
            let extensions = Self.cleanedList(entry.extensions)
            let mimeTypes = Self.cleanedList(entry.mimeTypes)
            if entry.name.isEmpty {
                issues.append(issue(
                    .error, "doc.name.empty",
                    "文档类型 #\(index + 1) 没填名称"
                        + "（CFBundleTypeName）。",
                    "Document type #\(index + 1) has no name "
                        + "(CFBundleTypeName)."
                ))
            }
            if contentTypes.isEmpty && extensions.isEmpty
                && mimeTypes.isEmpty {
                issues.append(issue(
                    .error, "doc.match.empty",
                    "文档类型「\(label)」既没有 UTI 也没有扩展名"
                        + "和 MIME，系统无法据此把文件交给你。",
                    "Document type \"\(label)\" has no UTI, "
                        + "extension, or MIME type to match files."
                ))
            }
            if !entry.role.isEmpty,
               !MXDocumentTypeEntry.validRoles.contains(entry.role) {
                issues.append(issue(
                    .error, "doc.role.invalid",
                    "文档类型「\(label)」的角色 \(entry.role) "
                        + "不是 Editor/Viewer/None。",
                    "Document type \"\(label)\" role \(entry.role) "
                        + "is not Editor/Viewer/None."
                ))
            }
            if !entry.handlerRank.isEmpty,
               !MXDocumentTypeEntry.validHandlerRanks
                   .contains(entry.handlerRank) {
                issues.append(issue(
                    .error, "doc.rank.invalid",
                    "文档类型「\(label)」的 LSHandlerRank "
                        + "\(entry.handlerRank) 不是 "
                        + "Owner/Default/Alternate/None。",
                    "Document type \"\(label)\" LSHandlerRank "
                        + "\(entry.handlerRank) is not "
                        + "Owner/Default/Alternate/None."
                ))
            }
            if entry.handlerRank == "Owner", contentTypes.isEmpty,
               !extensions.isEmpty {
                issues.append(issue(
                    .warning, "doc.owner.noUTI",
                    "文档类型「\(label)」自称 Owner 却只给了"
                        + "扩展名；自有格式应声明 UTI 并配"
                        + " UTExportedTypeDeclarations。",
                    "Document type \"\(label)\" claims Owner with "
                        + "extensions only; declare a UTI plus "
                        + "UTExportedTypeDeclarations."
                ))
            }
            for uti in contentTypes {
                if !Self.isValidUTI(uti) {
                    issues.append(issue(
                        .error, "doc.uti.invalid",
                        "UTI「\(uti)」格式不对：应为反向域名式"
                            + "（如 com.example.myformat），"
                            + "段只能含字母、数字、连字符。",
                        "UTI \"\(uti)\" is invalid: use reverse-DNS "
                            + "form (e.g. com.example.myformat)."
                    ))
                    continue
                }
                if uti != uti.lowercased() {
                    issues.append(issue(
                        .warning, "doc.uti.uppercase",
                        "UTI「\(uti)」含大写，惯例全小写。",
                        "UTI \"\(uti)\" has uppercase; lowercase "
                            + "is the convention."
                    ))
                }
                if !Self.isSystemUTI(uti) {
                    issues.append(issue(
                        .warning, "doc.uti.needsDeclaration",
                        "UTI「\(uti)」不是系统类型：自有格式需在"
                            + " Info.plist 另加 "
                            + "UTExportedTypeDeclarations（别人的"
                            + "格式用 UTImportedTypeDeclarations），"
                            + "否则系统认不出它对应哪些扩展名。",
                        "UTI \"\(uti)\" is not a system type: add "
                            + "UTExportedTypeDeclarations (or "
                            + "UTImportedTypeDeclarations) or the "
                            + "system cannot map it to extensions."
                    ))
                }
                let lower = uti.lowercased()
                if let first = seenContentTypes[lower] {
                    issues.append(issue(
                        .warning, "doc.uti.duplicate",
                        "UTI「\(uti)」已在第 \(first + 1) 条文档"
                            + "类型里声明，重复声明以先到为准。",
                        "UTI \"\(uti)\" is already declared in "
                            + "document type #\(first + 1)."
                    ))
                } else {
                    seenContentTypes[lower] = index
                }
            }
            var seenExtensions: Set<String> = []
            for ext in extensions {
                if ext.hasPrefix(".") {
                    issues.append(issue(
                        .error, "doc.extension.dot",
                        "扩展名「\(ext)」不要带点，应写"
                            + "「\(Self.normalizedExtension(ext))」。",
                        "Extension \"\(ext)\" must not start with "
                            + "a dot; write "
                            + "\"\(Self.normalizedExtension(ext))\"."
                    ))
                    continue
                }
                if !Self.isValidExtension(ext) {
                    issues.append(issue(
                        .error, "doc.extension.invalid",
                        "扩展名「\(ext)」格式不对：只能含字母、"
                            + "数字、连字符、下划线。",
                        "Extension \"\(ext)\" is invalid: letters, "
                            + "digits, hyphens, underscores only."
                    ))
                    continue
                }
                if !seenExtensions.insert(ext.lowercased()).inserted {
                    issues.append(issue(
                        .warning, "doc.extension.duplicate",
                        "扩展名「\(ext)」在「\(label)」里重复。",
                        "Extension \"\(ext)\" is duplicated in "
                            + "\"\(label)\"."
                    ))
                }
            }
            for mime in mimeTypes where !mime.contains("/") {
                issues.append(issue(
                    .warning, "doc.mime.invalid",
                    "MIME「\(mime)」不像 type/subtype 形态。",
                    "MIME type \"\(mime)\" is not in "
                        + "type/subtype form."
                ))
            }
        }
        return issues
    }

    // MARK: Background Modes

    private func backgroundModeIssues(
        in document: InfoPlistDocument?
    ) -> [MXCapabilityIssue] {
        var issues: [MXCapabilityIssue] = []
        var seen: Set<String> = []
        for mode in backgroundModes {
            let trimmed = mode.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if !seen.insert(trimmed).inserted {
                issues.append(issue(
                    .error, "bg.duplicate",
                    "后台模式「\(trimmed)」重复声明。",
                    "Background mode \"\(trimmed)\" is duplicated."
                ))
                continue
            }
            guard let known = MXBackgroundModeCatalog
                .mode(for: trimmed) else {
                issues.append(issue(
                    .error, "bg.unknown",
                    "后台模式「\(trimmed)」不是系统认的值，"
                        + "写错了系统直接忽略。",
                    "Background mode \"\(trimmed)\" is not a "
                        + "recognized value and will be ignored."
                ))
                continue
            }
            if known.isDeprecated {
                issues.append(issue(
                    .warning, "bg.deprecated",
                    "后台模式「\(trimmed)」已废弃，不要再声明。",
                    "Background mode \"\(trimmed)\" is deprecated."
                ))
            }
            if let document {
                for key in known.requiredUsageKeys
                where document.usageDescription(forKey: key)
                    .trimmingCharacters(in: .whitespaces).isEmpty {
                    issues.append(issue(
                        .warning, "bg.usage.missing",
                        "后台模式「\(trimmed)」通常还需权限说明 "
                            + "\(key)，当前 Info.plist 里没填，"
                            + "申请权限时会崩或被拒。",
                        "Background mode \"\(trimmed)\" usually "
                            + "also needs \(key), which is missing "
                            + "from Info.plist."
                    ))
                }
                if trimmed == "processing" {
                    let identifiers = document.values[
                        "BGTaskSchedulerPermittedIdentifiers"
                    ]?.stringArrayValue ?? []
                    if identifiers.isEmpty {
                        issues.append(issue(
                            .warning, "bg.processing.noIdentifiers",
                            "声明了 processing 却没登记 "
                                + "BGTaskSchedulerPermittedIdentifiers，"
                                + "后台任务提交会失败。",
                            "processing is declared but "
                                + "BGTaskSchedulerPermittedIdentifiers "
                                + "is empty; task submission will fail."
                        ))
                    }
                }
                if trimmed == "remote-notification" {
                    issues.append(issue(
                        .warning, "bg.push.entitlement",
                        "remote-notification 还需推送 entitlement"
                            + "（aps-environment）与静默推送处理"
                            + "代码，只写这一键收不到推送。",
                        "remote-notification also needs the push "
                            + "entitlement (aps-environment) and "
                            + "silent-push handling code."
                    ))
                }
            }
        }
        return issues
    }

    // MARK: Required Capabilities

    private func capabilityIssues(
        in document: InfoPlistDocument?
    ) -> [MXCapabilityIssue] {
        var issues: [MXCapabilityIssue] = []
        var seen: Set<String> = []
        let requiredValues = requiredCapabilities
            .filter { $0.required }.map { $0.value }
        for entry in requiredCapabilities {
            let value = entry.value.trimmingCharacters(
                in: .whitespaces
            )
            guard !value.isEmpty else {
                issues.append(issue(
                    .error, "cap.empty",
                    "有一条必需能力是空字符串。",
                    "A required capability entry is empty."
                ))
                continue
            }
            if !seen.insert(value).inserted {
                issues.append(issue(
                    .error, "cap.duplicate",
                    "必需能力「\(value)」重复声明。",
                    "Required capability \"\(value)\" is duplicated."
                ))
                continue
            }
            if MXRequiredCapabilityCatalog.capability(for: value)
                == nil {
                issues.append(issue(
                    .warning, "cap.unknown",
                    "必需能力「\(value)」不在已知目录里，"
                        + "拼写错了会让所有设备都装不了。",
                    "Required capability \"\(value)\" is not in "
                        + "the known catalog; a typo here blocks "
                        + "every device."
                ))
            }
        }
        if requiredValues.contains("armv7"),
           requiredValues.contains("arm64") {
            issues.append(issue(
                .error, "cap.arch.conflict",
                "同时要求 armv7 与 arm64：没有设备能同时满足，"
                    + "等于谁都装不了。",
                "Requiring both armv7 and arm64 excludes every "
                    + "device."
            ))
        } else if requiredValues.contains("armv7") {
            issues.append(issue(
                .warning, "cap.arch.obsolete",
                "要求 armv7 会把所有 64 位设备排除在外，"
                    + "现代项目几乎不该写。",
                "Requiring armv7 excludes all 64-bit devices."
            ))
        }
        if let document, document.deviceFamilies.contains(2) {
            for value in ["telephony", "sms", "healthkit", "nfc"]
            where requiredValues.contains(value) {
                issues.append(issue(
                    .warning, "cap.ipad.conflict",
                    "要求「\(value)」但设备族包含 iPad："
                        + "iPad 不满足这一项，将装不了。",
                    "Requiring \"\(value)\" while including iPad "
                        + "in device families: iPads cannot install."
                ))
            }
        }
        if !requiredValues.isEmpty {
            issues.append(issue(
                .warning, "cap.installGate",
                "必需能力是安装门槛：不满足的设备在商店里"
                    + "根本看不到/装不了这个 App，能不用就不用，"
                    + "优先代码里做可用性检查。",
                "Required capabilities gate installation: devices "
                    + "that lack them cannot install at all. Prefer "
                    + "runtime availability checks."
            ))
        }
        return issues
    }
}

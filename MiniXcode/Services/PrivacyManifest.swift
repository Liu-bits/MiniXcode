import Foundation

// MARK: - PrivacyInfo.xcprivacy 隐私清单编辑
//
// 官方结构（Apple《Privacy manifest files》）：根字典四个键——
//   NSPrivacyTracking            Bool，是否用数据追踪用户
//   NSPrivacyTrackingDomains     [String]，追踪域名（追踪时必填）
//   NSPrivacyCollectedDataTypes  [Dict]，收集的数据类型/用途/
//                                是否关联身份/是否用于追踪
//   NSPrivacyAccessedAPITypes    [Dict]，Required Reason API
//                                类别与理由代码
// 表单不认识的顶层键、条目内额外键原样保留；目录里没有的
// 数据类型/用途/类别/理由代码不删、只提醒（Apple 可能新增，
// 以官方文档为准）。序列化复用 InfoPlistDocument 的确定性
// 输出（键排序、XML 转义），保存时四键齐全。
//
// 诚实边界（界面明说）：
// - 这只是文件编辑。隐私清单必须由构建后端打包进 .app 根目录
//   （每个 framework/SDK 各自一份）才生效；未嵌入 IPA 前，
//   写得再对也不产生任何效果，App Store 审核也看不到。
// - 清单内容须与 App Store Connect 的隐私标签（Nutrition
//   Label）一致，且须如实反映代码与第三方 SDK 的实际行为；
//   本编辑器不扫描二进制，不能替用户判断该声明什么。
// - 第三方 SDK 自带自己的清单，不要把 SDK 的声明抄进 App
//   清单；标了「仅 SDK」的理由代码只该出现在 SDK 清单里。

public enum MXPrivacyManifestError: Error, Equatable, LocalizedError {
    case invalidPlist(String)
    case rootNotDictionary

    public var errorDescription: String? {
        switch self {
        case .invalidPlist(let detail):
            return "PrivacyInfo.xcprivacy 解析失败：\(detail)"
        case .rootNotDictionary:
            return "PrivacyInfo.xcprivacy 根节点必须是字典"
        }
    }
}

/// 目录里的一项可选项：官方字符串值 + 中英文名 + 分组。
public struct MXPrivacyCatalogItem: Identifiable, Equatable, Sendable {
    public var value: String
    public var chineseLabel: String
    public var englishLabel: String
    public var chineseGroup: String
    public var englishGroup: String
    public var id: String { value }

    public init(
        value: String, chineseLabel: String, englishLabel: String,
        chineseGroup: String, englishGroup: String
    ) {
        self.value = value
        self.chineseLabel = chineseLabel
        self.englishLabel = englishLabel
        self.chineseGroup = chineseGroup
        self.englishGroup = englishGroup
    }

    public func label(chinese: Bool) -> String {
        chinese ? chineseLabel : englishLabel
    }

    public func group(chinese: Bool) -> String {
        chinese ? chineseGroup : englishGroup
    }
}

/// Required Reason API 的一个理由代码。
public struct MXPrivacyReasonCode: Identifiable, Equatable, Sendable {
    public var code: String
    public var chineseDetail: String
    public var englishDetail: String
    /// 仅第三方 SDK 清单可用（如 0A2A.1 / C56D.1），
    /// 写进 App 自己的清单会被提醒。
    public var isSDKOnly: Bool
    public var id: String { code }

    public init(
        code: String, chineseDetail: String, englishDetail: String,
        isSDKOnly: Bool = false
    ) {
        self.code = code
        self.chineseDetail = chineseDetail
        self.englishDetail = englishDetail
        self.isSDKOnly = isSDKOnly
    }

    public func detail(chinese: Bool) -> String {
        chinese ? chineseDetail : englishDetail
    }
}

/// Required Reason API 的一个类别及其全部理由代码。
public struct MXPrivacyAccessedAPICategory:
    Identifiable, Equatable, Sendable
{
    public var value: String
    public var chineseLabel: String
    public var englishLabel: String
    /// 触发该类别的典型 API（帮用户对号入座，不保证穷尽）。
    public var exampleAPIs: String
    public var reasons: [MXPrivacyReasonCode]
    public var id: String { value }

    public func label(chinese: Bool) -> String {
        chinese ? chineseLabel : englishLabel
    }

    public func reason(forCode code: String) -> MXPrivacyReasonCode? {
        reasons.first { $0.code == code }
    }
}

public enum MXPrivacyManifestCatalog {

    public static let trackingKey = "NSPrivacyTracking"
    public static let trackingDomainsKey = "NSPrivacyTrackingDomains"
    public static let collectedDataTypesKey =
        "NSPrivacyCollectedDataTypes"
    public static let accessedAPITypesKey = "NSPrivacyAccessedAPITypes"

    /// 官方四键（保存时齐全输出，顺序由序列化按键排序决定）。
    public static let topLevelKeys: [String] = [
        trackingKey, trackingDomainsKey,
        collectedDataTypesKey, accessedAPITypesKey,
    ]

    public static let fileName = "PrivacyInfo.xcprivacy"

    /// 文件名是否就是官方要求的 PrivacyInfo.xcprivacy
    /// （大小写敏感：改名后系统/审核不认）。
    public static func isPrivacyManifestFileName(_ name: String) -> Bool {
        name == fileName
    }

    // MARK: 收集的数据类型（NSPrivacyCollectedDataType 的值）

    private static func dataType(
        _ suffix: String, _ zh: String, _ en: String,
        _ zhGroup: String, _ enGroup: String
    ) -> MXPrivacyCatalogItem {
        MXPrivacyCatalogItem(
            value: "NSPrivacyCollectedDataType" + suffix,
            chineseLabel: zh, englishLabel: en,
            chineseGroup: zhGroup, englishGroup: enGroup
        )
    }

    public static let dataTypes: [MXPrivacyCatalogItem] = [
        dataType("Name", "姓名", "Name", "联系信息", "Contact Info"),
        dataType(
            "EmailAddress", "电子邮件地址", "Email Address",
            "联系信息", "Contact Info"
        ),
        dataType(
            "PhoneNumber", "电话号码", "Phone Number",
            "联系信息", "Contact Info"
        ),
        dataType(
            "PhysicalAddress", "实际地址", "Physical Address",
            "联系信息", "Contact Info"
        ),
        dataType(
            "OtherUserContactInfo", "其他联系信息",
            "Other User Contact Info", "联系信息", "Contact Info"
        ),
        dataType(
            "Health", "健康数据", "Health",
            "健康与健身", "Health & Fitness"
        ),
        dataType(
            "Fitness", "健身数据", "Fitness",
            "健康与健身", "Health & Fitness"
        ),
        dataType(
            "PaymentInfo", "付款信息", "Payment Info",
            "财务信息", "Financial Info"
        ),
        dataType(
            "CreditInfo", "信用信息", "Credit Info",
            "财务信息", "Financial Info"
        ),
        dataType(
            "OtherFinancialInfo", "其他财务信息",
            "Other Financial Info", "财务信息", "Financial Info"
        ),
        dataType(
            "PreciseLocation", "精确位置", "Precise Location",
            "位置", "Location"
        ),
        dataType(
            "CoarseLocation", "粗略位置", "Coarse Location",
            "位置", "Location"
        ),
        dataType(
            "SensitiveInfo", "敏感信息", "Sensitive Info",
            "敏感信息", "Sensitive Info"
        ),
        dataType(
            "Contacts", "通讯录", "Contacts", "通讯录", "Contacts"
        ),
        dataType(
            "EmailsorTextMessages", "电子邮件或短信",
            "Emails or Text Messages", "用户内容", "User Content"
        ),
        dataType(
            "PhotosorVideos", "照片或视频", "Photos or Videos",
            "用户内容", "User Content"
        ),
        dataType(
            "AudioData", "音频数据", "Audio Data",
            "用户内容", "User Content"
        ),
        dataType(
            "GameplayContent", "游戏内容", "Gameplay Content",
            "用户内容", "User Content"
        ),
        dataType(
            "CustomerSupport", "客户支持内容", "Customer Support",
            "用户内容", "User Content"
        ),
        dataType(
            "OtherUserContent", "其他用户内容", "Other User Content",
            "用户内容", "User Content"
        ),
        dataType(
            "BrowsingHistory", "浏览历史", "Browsing History",
            "浏览与搜索", "Browsing & Search"
        ),
        dataType(
            "SearchHistory", "搜索历史", "Search History",
            "浏览与搜索", "Browsing & Search"
        ),
        dataType(
            "UserID", "用户 ID", "User ID", "标识符", "Identifiers"
        ),
        dataType(
            "DeviceID", "设备 ID", "Device ID", "标识符", "Identifiers"
        ),
        dataType(
            "PurchaseHistory", "购买历史", "Purchase History",
            "购买", "Purchases"
        ),
        dataType(
            "ProductInteraction", "产品交互", "Product Interaction",
            "使用数据", "Usage Data"
        ),
        dataType(
            "AdvertisingData", "广告数据", "Advertising Data",
            "使用数据", "Usage Data"
        ),
        dataType(
            "OtherUsageData", "其他使用数据", "Other Usage Data",
            "使用数据", "Usage Data"
        ),
        dataType(
            "CrashData", "崩溃数据", "Crash Data",
            "诊断", "Diagnostics"
        ),
        dataType(
            "PerformanceData", "性能数据", "Performance Data",
            "诊断", "Diagnostics"
        ),
        dataType(
            "OtherDiagnosticData", "其他诊断数据",
            "Other Diagnostic Data", "诊断", "Diagnostics"
        ),
        dataType(
            "EnvironmentScanning", "环境扫描", "Environment Scanning",
            "周围环境与身体", "Surroundings & Body"
        ),
        dataType(
            "Hands", "手部数据", "Hands",
            "周围环境与身体", "Surroundings & Body"
        ),
        dataType(
            "Head", "头部数据", "Head",
            "周围环境与身体", "Surroundings & Body"
        ),
        dataType(
            "OtherDataTypes", "其他数据类型", "Other Data Types",
            "其他", "Other"
        ),
    ]

    // MARK: 用途（NSPrivacyCollectedDataTypePurposes 的值）

    private static func purpose(
        _ suffix: String, _ zh: String, _ en: String
    ) -> MXPrivacyCatalogItem {
        MXPrivacyCatalogItem(
            value: "NSPrivacyCollectedDataTypePurpose" + suffix,
            chineseLabel: zh, englishLabel: en,
            chineseGroup: "用途", englishGroup: "Purposes"
        )
    }

    public static let purposes: [MXPrivacyCatalogItem] = [
        purpose(
            "ThirdPartyAdvertising", "第三方广告",
            "Third-Party Advertising"
        ),
        purpose(
            "DeveloperAdvertising", "开发者自有广告/营销",
            "Developer Advertising"
        ),
        purpose("Analytics", "分析", "Analytics"),
        purpose(
            "ProductPersonalization", "产品个性化",
            "Product Personalization"
        ),
        purpose("AppFunctionality", "App 功能", "App Functionality"),
        purpose("OtherPurposes", "其他用途", "Other Purposes"),
    ]

    // MARK: Required Reason API 类别与理由代码
    //
    // 按 Apple《Describing use of required reason API》常见五类
    // 整理；代码与含义以官方文档为准，Apple 更新时目录可能滞后，
    // 未知代码只提醒不删除、不拦保存。

    public static let accessedAPICategories:
        [MXPrivacyAccessedAPICategory] = [
        MXPrivacyAccessedAPICategory(
            value: "NSPrivacyAccessedAPICategoryFileTimestamp",
            chineseLabel: "文件时间戳",
            englishLabel: "File Timestamp",
            exampleAPIs: "stat / fstat / getattrlist / "
                + "NSFileModificationDate / .contentModificationDateKey",
            reasons: [
                MXPrivacyReasonCode(
                    code: "DDA9.1",
                    chineseDetail: "向用户展示文件时间戳，"
                        + "信息不得传出设备",
                    englishDetail: "Display file timestamps to the "
                        + "user; may not leave the device"
                ),
                MXPrivacyReasonCode(
                    code: "C617.1",
                    chineseDetail: "访问 App 容器 / App Group 容器 / "
                        + "CloudKit 容器内文件的时间戳或元数据",
                    englishDetail: "Timestamps/metadata of files in "
                        + "the app, app group, or CloudKit container"
                ),
                MXPrivacyReasonCode(
                    code: "3B52.1",
                    chineseDetail: "访问用户明确授权的文件/目录"
                        + "（如文档选择器选中的）的时间戳或元数据",
                    englishDetail: "Timestamps/metadata of files the "
                        + "user specifically granted access to"
                ),
                MXPrivacyReasonCode(
                    code: "0A2A.1",
                    chineseDetail: "第三方 SDK 代宿主 App 封装该 API"
                        + "（仅 SDK 清单）",
                    englishDetail: "Third-party SDK wrapping the API "
                        + "for the host app (SDK manifests only)",
                    isSDKOnly: true
                ),
            ]
        ),
        MXPrivacyAccessedAPICategory(
            value: "NSPrivacyAccessedAPICategorySystemBootTime",
            chineseLabel: "系统启动时间",
            englishLabel: "System Boot Time",
            exampleAPIs: "systemUptime / mach_absolute_time()",
            reasons: [
                MXPrivacyReasonCode(
                    code: "35F9.1",
                    chineseDetail: "测量 App 内事件间隔或驱动计时器；"
                        + "只有事件间隔可传出设备",
                    englishDetail: "Measure elapsed time between "
                        + "in-app events, or enable timers"
                ),
                MXPrivacyReasonCode(
                    code: "8FFB.1",
                    chineseDetail: "计算 App 内事件的绝对时间戳；"
                        + "时间戳可传出，启动时间本身不可",
                    englishDetail: "Absolute timestamps for in-app "
                        + "events; boot time itself may not be sent"
                ),
                MXPrivacyReasonCode(
                    code: "3D61.1",
                    chineseDetail: "在用户自愿提交且显著展示的"
                        + "问题报告中包含启动时间",
                    englishDetail: "Boot time in an optional, "
                        + "prominently shown bug report"
                ),
            ]
        ),
        MXPrivacyAccessedAPICategory(
            value: "NSPrivacyAccessedAPICategoryDiskSpace",
            chineseLabel: "磁盘空间",
            englishLabel: "Disk Space",
            exampleAPIs: "volumeAvailableCapacityKey / "
                + "volumeTotalCapacityKey / systemFreeSize / "
                + "statfs / statvfs",
            reasons: [
                MXPrivacyReasonCode(
                    code: "85F4.1",
                    chineseDetail: "向用户展示磁盘空间信息",
                    englishDetail: "Display disk space to the user"
                ),
                MXPrivacyReasonCode(
                    code: "E174.1",
                    chineseDetail: "检查空间是否足够写文件，"
                        + "或空间不足时提示/清理；行为差异用户须可见",
                    englishDetail: "Check space before writing, or "
                        + "react to low space observably"
                ),
                MXPrivacyReasonCode(
                    code: "7D9E.1",
                    chineseDetail: "在用户自愿提交且显著展示的"
                        + "问题报告中包含磁盘空间",
                    englishDetail: "Disk space in an optional, "
                        + "prominently shown bug report"
                ),
                MXPrivacyReasonCode(
                    code: "B728.1",
                    chineseDetail: "健康研究 App 告知参与者"
                        + "空间不足影响数据收集",
                    englishDetail: "Health research apps informing "
                        + "participants about low disk space"
                ),
            ]
        ),
        MXPrivacyAccessedAPICategory(
            value: "NSPrivacyAccessedAPICategoryActiveKeyboards",
            chineseLabel: "活跃键盘",
            englishLabel: "Active Keyboards",
            exampleAPIs: "UITextInputMode.activeInputModes",
            reasons: [
                MXPrivacyReasonCode(
                    code: "3EC4.1",
                    chineseDetail: "自定义键盘扩展 App 读取活跃键盘"
                        + "（仅键盘扩展 App）",
                    englishDetail: "Custom keyboard extension app "
                        + "reading active keyboards"
                ),
                MXPrivacyReasonCode(
                    code: "54BD.1",
                    chineseDetail: "按活跃键盘呈现定制界面；"
                        + "须有文本框且行为差异用户可见",
                    englishDetail: "Customized UI for the active "
                        + "keyboards, observably different"
                ),
            ]
        ),
        MXPrivacyAccessedAPICategory(
            value: "NSPrivacyAccessedAPICategoryUserDefaults",
            chineseLabel: "用户偏好（UserDefaults）",
            englishLabel: "User Defaults",
            exampleAPIs: "UserDefaults / NSUserDefaults / @AppStorage",
            reasons: [
                MXPrivacyReasonCode(
                    code: "CA92.1",
                    chineseDetail: "读写只有本 App 能访问的偏好信息",
                    englishDetail: "Read/write defaults only this "
                        + "app can access"
                ),
                MXPrivacyReasonCode(
                    code: "1C8F.1",
                    chineseDetail: "读写同一 App Group 内共享的"
                        + "偏好信息（扩展/App Clip 共享）",
                    englishDetail: "Read/write defaults shared "
                        + "within the same App Group"
                ),
                MXPrivacyReasonCode(
                    code: "C56D.1",
                    chineseDetail: "第三方 SDK 代宿主 App 封装该 API"
                        + "（仅 SDK 清单）",
                    englishDetail: "Third-party SDK wrapping the API "
                        + "for the host app (SDK manifests only)",
                    isSDKOnly: true
                ),
                MXPrivacyReasonCode(
                    code: "AC6B.1",
                    chineseDetail: "读 MDM 托管配置或写 MDM 反馈",
                    englishDetail: "Managed app configuration / "
                        + "feedback via MDM"
                ),
            ]
        ),
    ]

    // MARK: 目录查询

    public static func dataType(forValue value: String)
        -> MXPrivacyCatalogItem?
    {
        dataTypes.first { $0.value == value }
    }

    public static func purpose(forValue value: String)
        -> MXPrivacyCatalogItem?
    {
        purposes.first { $0.value == value }
    }

    public static func accessedCategory(forValue value: String)
        -> MXPrivacyAccessedAPICategory?
    {
        accessedAPICategories.first { $0.value == value }
    }

    /// 数据类型分组名（按目录出现顺序，供表单分节/菜单）。
    public static func dataTypeGroups(chinese: Bool) -> [String] {
        var seen: [String] = []
        for item in dataTypes {
            let group = item.group(chinese: chinese)
            if !seen.contains(group) { seen.append(group) }
        }
        return seen
    }

    public static func dataTypes(
        inGroup group: String, chinese: Bool
    ) -> [MXPrivacyCatalogItem] {
        dataTypes.filter { $0.group(chinese: chinese) == group }
    }
}

/// NSPrivacyCollectedDataTypes 的一条：一种数据类型 + 用途 +
/// 是否关联身份 + 是否用于追踪。条目内未知键原样保留。
public struct MXPrivacyCollectedDataEntry:
    Identifiable, Equatable, Sendable
{
    /// 仅供 SwiftUI 列表身份，不写进文件、不参与相等比较。
    public let entryID: UUID
    public var type: String
    public var linkedToIdentity: Bool
    public var usedForTracking: Bool
    public var purposes: [String]
    public var extraValues: [String: PlistValue]

    public var id: UUID { entryID }

    public init(
        entryID: UUID = UUID(),
        type: String,
        linkedToIdentity: Bool = false,
        usedForTracking: Bool = false,
        purposes: [String] = [],
        extraValues: [String: PlistValue] = [:]
    ) {
        self.entryID = entryID
        self.type = type
        self.linkedToIdentity = linkedToIdentity
        self.usedForTracking = usedForTracking
        self.purposes = purposes
        self.extraValues = extraValues
    }

    public static func == (
        lhs: MXPrivacyCollectedDataEntry,
        rhs: MXPrivacyCollectedDataEntry
    ) -> Bool {
        lhs.type == rhs.type
            && lhs.linkedToIdentity == rhs.linkedToIdentity
            && lhs.usedForTracking == rhs.usedForTracking
            && lhs.purposes == rhs.purposes
            && lhs.extraValues == rhs.extraValues
    }

    var plistValue: PlistValue {
        var dict = extraValues
        dict["NSPrivacyCollectedDataType"] = .string(type)
        dict["NSPrivacyCollectedDataTypeLinked"] =
            .bool(linkedToIdentity)
        dict["NSPrivacyCollectedDataTypeTracking"] =
            .bool(usedForTracking)
        dict["NSPrivacyCollectedDataTypePurposes"] =
            .array(purposes.map { .string($0) })
        return .dictionary(dict)
    }
}

/// NSPrivacyAccessedAPITypes 的一条：一个类别 + 理由代码。
/// 条目内未知键原样保留。
public struct MXPrivacyAccessedAPIEntry:
    Identifiable, Equatable, Sendable
{
    public let entryID: UUID
    public var category: String
    public var reasons: [String]
    public var extraValues: [String: PlistValue]

    public var id: UUID { entryID }

    public init(
        entryID: UUID = UUID(),
        category: String,
        reasons: [String] = [],
        extraValues: [String: PlistValue] = [:]
    ) {
        self.entryID = entryID
        self.category = category
        self.reasons = reasons
        self.extraValues = extraValues
    }

    public static func == (
        lhs: MXPrivacyAccessedAPIEntry,
        rhs: MXPrivacyAccessedAPIEntry
    ) -> Bool {
        lhs.category == rhs.category
            && lhs.reasons == rhs.reasons
            && lhs.extraValues == rhs.extraValues
    }

    var plistValue: PlistValue {
        var dict = extraValues
        dict["NSPrivacyAccessedAPIType"] = .string(category)
        dict["NSPrivacyAccessedAPITypeReasons"] =
            .array(reasons.map { .string($0) })
        return .dictionary(dict)
    }
}

/// 一份 PrivacyInfo.xcprivacy 文档。
public struct MXPrivacyManifestDocument: Equatable, Sendable {
    public var tracking: Bool
    public var trackingDomains: [String]
    public var collectedDataTypes: [MXPrivacyCollectedDataEntry]
    public var accessedAPITypes: [MXPrivacyAccessedAPIEntry]
    /// 表单不管的顶层键，原样保留。
    public var otherValues: [String: PlistValue]
    /// 导入文件里缺失的官方四键（保存时自动补齐，只提醒）。
    public var missingTopLevelKeys: [String]

    public init(
        tracking: Bool = false,
        trackingDomains: [String] = [],
        collectedDataTypes: [MXPrivacyCollectedDataEntry] = [],
        accessedAPITypes: [MXPrivacyAccessedAPIEntry] = [],
        otherValues: [String: PlistValue] = [:],
        missingTopLevelKeys: [String] = []
    ) {
        self.tracking = tracking
        self.trackingDomains = trackingDomains
        self.collectedDataTypes = collectedDataTypes
        self.accessedAPITypes = accessedAPITypes
        self.otherValues = otherValues
        self.missingTopLevelKeys = missingTopLevelKeys
    }

    /// Xcode 新建同形态模板：不追踪、四键齐全、其余为空。
    /// 不预填任何声明——声明什么须按实际行为由用户选。
    public static func template() -> MXPrivacyManifestDocument {
        MXPrivacyManifestDocument()
    }

    // MARK: 解析 / 序列化 / 导入导出

    public static func parse(
        _ text: String
    ) throws -> MXPrivacyManifestDocument {
        guard let data = text.data(using: .utf8), !data.isEmpty else {
            throw MXPrivacyManifestError.invalidPlist("文件为空")
        }
        return try parse(data)
    }

    /// 导入：从文件字节解析（XML 或二进制 plist 都可）。
    public static func parse(
        _ data: Data
    ) throws -> MXPrivacyManifestDocument {
        guard !data.isEmpty else {
            throw MXPrivacyManifestError.invalidPlist("文件为空")
        }
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            )
        } catch {
            throw MXPrivacyManifestError.invalidPlist(
                error.localizedDescription
            )
        }
        guard let dict = object as? [String: Any] else {
            throw MXPrivacyManifestError.rootNotDictionary
        }
        var values: [String: PlistValue] = [:]
        for (key, item) in dict {
            guard let converted = PlistValue.fromFoundation(item) else {
                throw MXPrivacyManifestError.invalidPlist(
                    "键 \(key) 的值类型不支持"
                )
            }
            values[key] = converted
        }
        return try document(from: values)
    }

    private static func document(
        from values: [String: PlistValue]
    ) throws -> MXPrivacyManifestDocument {
        let catalog = MXPrivacyManifestCatalog.self
        let missing = catalog.topLevelKeys.filter { values[$0] == nil }

        var tracking = false
        if let raw = values[catalog.trackingKey] {
            guard let flag = raw.boolValue else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(catalog.trackingKey) 应为布尔值"
                )
            }
            tracking = flag
        }

        var domains: [String] = []
        if let raw = values[catalog.trackingDomainsKey] {
            guard case .array(let items) = raw,
                  items.allSatisfy({ $0.stringValue != nil })
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(catalog.trackingDomainsKey) 应为字符串数组"
                )
            }
            domains = items.compactMap { $0.stringValue }
        }

        let collected = try parseCollected(
            values[catalog.collectedDataTypesKey]
        )
        let accessed = try parseAccessed(
            values[catalog.accessedAPITypesKey]
        )

        var other = values
        for key in catalog.topLevelKeys { other.removeValue(forKey: key) }

        return MXPrivacyManifestDocument(
            tracking: tracking,
            trackingDomains: domains,
            collectedDataTypes: collected,
            accessedAPITypes: accessed,
            otherValues: other,
            missingTopLevelKeys: missing
        )
    }

    private static func parseCollected(
        _ raw: PlistValue?
    ) throws -> [MXPrivacyCollectedDataEntry] {
        guard let raw else { return [] }
        let key = MXPrivacyManifestCatalog.collectedDataTypesKey
        guard case .array(let items) = raw else {
            throw MXPrivacyManifestError.invalidPlist(
                "\(key) 应为字典数组"
            )
        }
        return try items.enumerated().map { index, item in
            guard case .dictionary(let dict) = item else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条应为字典"
                )
            }
            guard let type =
                dict["NSPrivacyCollectedDataType"]?.stringValue,
                !type.isEmpty
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条缺 "
                        + "NSPrivacyCollectedDataType（字符串，必填）"
                )
            }
            guard let linked =
                dict["NSPrivacyCollectedDataTypeLinked"]?.boolValue
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条缺 "
                        + "NSPrivacyCollectedDataTypeLinked"
                        + "（布尔，必填）"
                )
            }
            guard let tracking =
                dict["NSPrivacyCollectedDataTypeTracking"]?.boolValue
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条缺 "
                        + "NSPrivacyCollectedDataTypeTracking"
                        + "（布尔，必填）"
                )
            }
            guard case .array(let purposeItems)? =
                dict["NSPrivacyCollectedDataTypePurposes"],
                purposeItems.allSatisfy({ $0.stringValue != nil })
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条缺 "
                        + "NSPrivacyCollectedDataTypePurposes"
                        + "（字符串数组，必填）"
                )
            }
            var extra = dict
            for known in [
                "NSPrivacyCollectedDataType",
                "NSPrivacyCollectedDataTypeLinked",
                "NSPrivacyCollectedDataTypeTracking",
                "NSPrivacyCollectedDataTypePurposes",
            ] {
                extra.removeValue(forKey: known)
            }
            return MXPrivacyCollectedDataEntry(
                type: type,
                linkedToIdentity: linked,
                usedForTracking: tracking,
                purposes: purposeItems.compactMap { $0.stringValue },
                extraValues: extra
            )
        }
    }

    private static func parseAccessed(
        _ raw: PlistValue?
    ) throws -> [MXPrivacyAccessedAPIEntry] {
        guard let raw else { return [] }
        let key = MXPrivacyManifestCatalog.accessedAPITypesKey
        guard case .array(let items) = raw else {
            throw MXPrivacyManifestError.invalidPlist(
                "\(key) 应为字典数组"
            )
        }
        return try items.enumerated().map { index, item in
            guard case .dictionary(let dict) = item else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条应为字典"
                )
            }
            guard let category =
                dict["NSPrivacyAccessedAPIType"]?.stringValue,
                !category.isEmpty
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条缺 "
                        + "NSPrivacyAccessedAPIType（字符串，必填）"
                )
            }
            guard case .array(let reasonItems)? =
                dict["NSPrivacyAccessedAPITypeReasons"],
                reasonItems.allSatisfy({ $0.stringValue != nil })
            else {
                throw MXPrivacyManifestError.invalidPlist(
                    "\(key) 第 \(index + 1) 条缺 "
                        + "NSPrivacyAccessedAPITypeReasons"
                        + "（字符串数组，必填）"
                )
            }
            var extra = dict
            extra.removeValue(forKey: "NSPrivacyAccessedAPIType")
            extra.removeValue(forKey: "NSPrivacyAccessedAPITypeReasons")
            return MXPrivacyAccessedAPIEntry(
                category: category,
                reasons: reasonItems.compactMap { $0.stringValue },
                extraValues: extra
            )
        }
    }

    /// 全部顶层键值（官方四键 + 保留的未知键）。
    public var plistValues: [String: PlistValue] {
        var values = otherValues
        values[MXPrivacyManifestCatalog.trackingKey] = .bool(tracking)
        values[MXPrivacyManifestCatalog.trackingDomainsKey] =
            .array(trackingDomains.map { .string($0) })
        values[MXPrivacyManifestCatalog.collectedDataTypesKey] =
            .array(collectedDataTypes.map { $0.plistValue })
        values[MXPrivacyManifestCatalog.accessedAPITypesKey] =
            .array(accessedAPITypes.map { $0.plistValue })
        return values
    }

    /// 确定性 XML 输出（四键齐全，键排序）。
    public func serialized() -> String {
        InfoPlistDocument(values: plistValues).serialized()
    }

    /// 导出字节（UTF-8 XML plist，文件名应为
    /// PrivacyInfo.xcprivacy）。
    public func exportData() -> Data {
        Data(serialized().utf8)
    }

    public var otherKeys: [String] { otherValues.keys.sorted() }

    // MARK: 编辑助手（去重保序，表单与测试共用）

    /// 添加追踪域名：去空白、转小写；返回 nil 成功，
    /// 否则是中文错误文案（格式不对/重复）。
    @discardableResult
    public mutating func addTrackingDomain(_ raw: String) -> String? {
        let domain = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard Self.isValidTrackingDomain(domain) else {
            return "域名格式不对：只写域名本身，如 example.com，"
                + "不要带 https://、路径、端口或通配符"
        }
        guard !trackingDomains.contains(where: {
            $0.lowercased() == domain
        }) else {
            return "域名 \(domain) 已在列表里"
        }
        trackingDomains.append(domain)
        return nil
    }

    public mutating func removeTrackingDomain(_ domain: String) {
        trackingDomains.removeAll {
            $0.lowercased() == domain.lowercased()
        }
    }

    /// 添加一种数据类型；已存在同类型返回 false 不重复加。
    @discardableResult
    public mutating func addCollectedDataType(
        _ type: String
    ) -> Bool {
        guard !collectedDataTypes.contains(where: { $0.type == type })
        else { return false }
        collectedDataTypes.append(
            MXPrivacyCollectedDataEntry(type: type)
        )
        return true
    }

    public mutating func removeCollectedDataType(id: UUID) {
        collectedDataTypes.removeAll { $0.entryID == id }
    }

    /// 切换某条数据类型的某个用途（去重保序）。
    public mutating func togglePurpose(
        entryID: UUID, purpose: String
    ) {
        guard let index = collectedDataTypes.firstIndex(where: {
            $0.entryID == entryID
        }) else { return }
        if collectedDataTypes[index].purposes.contains(purpose) {
            collectedDataTypes[index].purposes.removeAll {
                $0 == purpose
            }
        } else {
            collectedDataTypes[index].purposes.append(purpose)
        }
    }

    /// 开启一个 Required Reason API 类别（先不带理由，
    /// 校验会提醒选理由）；已开启返回 false。
    @discardableResult
    public mutating func addAccessedCategory(
        _ category: String
    ) -> Bool {
        guard !accessedAPITypes.contains(where: {
            $0.category == category
        }) else { return false }
        accessedAPITypes.append(
            MXPrivacyAccessedAPIEntry(category: category)
        )
        return true
    }

    public mutating func removeAccessedCategory(_ category: String) {
        accessedAPITypes.removeAll { $0.category == category }
    }

    public func accessedEntry(
        forCategory category: String
    ) -> MXPrivacyAccessedAPIEntry? {
        accessedAPITypes.first { $0.category == category }
    }

    /// 切换某类别的某个理由代码（类别未开启时先开启）。
    public mutating func toggleReason(
        category: String, reason: String
    ) {
        addAccessedCategory(category)
        guard let index = accessedAPITypes.firstIndex(where: {
            $0.category == category
        }) else { return }
        if accessedAPITypes[index].reasons.contains(reason) {
            accessedAPITypes[index].reasons.removeAll { $0 == reason }
        } else {
            accessedAPITypes[index].reasons.append(reason)
        }
    }

    // MARK: 域名格式

    /// 追踪域名格式：只写域名本身（如 tracking.example.com）。
    /// 不接受协议、路径、端口、通配符、下划线、IP 式纯数字段。
    public static func isValidTrackingDomain(_ raw: String) -> Bool {
        let domain = raw.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !domain.isEmpty, domain.count <= 253,
              !domain.contains("://"), !domain.contains("/"),
              !domain.contains(":"), !domain.contains("*"),
              !domain.contains("_"),
              !domain.contains(where: { $0.isWhitespace }),
              !domain.hasPrefix("."), !domain.hasSuffix("."),
              !domain.contains("..")
        else { return false }
        let labels = domain.split(
            separator: ".", omittingEmptySubsequences: false
        ).map(String.init)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63,
                  !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.allSatisfy({
                      ($0.isLetter && $0.isASCII) || $0.isNumber
                          || $0 == "-"
                  })
            else { return false }
        }
        // 顶级域至少两个字母（punycode xn--… 除外），
        // 挡住 1.2.3.4 这类 IP 写法。
        let tld = labels[labels.count - 1].lowercased()
        return tld.hasPrefix("xn--")
            || (tld.count >= 2 && tld.allSatisfy { $0.isLetter })
    }

    // MARK: 校验与提醒

    private static func text(
        _ chinese: String, _ english: String, _ useChinese: Bool
    ) -> String {
        useChinese ? chinese : english
    }

    /// 保存前的硬性问题；空数组表示通过。
    public func validationIssues(
        chinese: Bool = true
    ) -> [String] {
        var issues: [String] = []
        func add(_ zh: String, _ en: String) {
            issues.append(Self.text(zh, en, chinese))
        }

        // 追踪开关与域名一致性。
        if tracking, trackingDomains.isEmpty {
            add(
                "已开启追踪（NSPrivacyTracking），但追踪域名为空："
                    + "至少填一个追踪域名，或关掉追踪",
                "Tracking is on but no tracking domains are "
                    + "listed: add at least one, or turn tracking off"
            )
        }
        if !tracking, !trackingDomains.isEmpty {
            add(
                "追踪已关闭，但还留着追踪域名：请清空域名，"
                    + "或开启追踪（两者须一致）",
                "Tracking is off but tracking domains remain: "
                    + "clear them, or turn tracking on"
            )
        }
        var seenDomains = Set<String>()
        for domain in trackingDomains {
            if !Self.isValidTrackingDomain(domain) {
                add(
                    "追踪域名「\(domain)」格式不对：只写域名本身，"
                        + "如 example.com，不要带 https://、路径、"
                        + "端口或通配符",
                    "Tracking domain \"\(domain)\" is malformed: "
                        + "domain only, e.g. example.com, no scheme, "
                        + "path, port, or wildcard"
                )
            }
            let normalized = domain.lowercased()
            if seenDomains.contains(normalized) {
                add(
                    "追踪域名「\(domain)」重复",
                    "Tracking domain \"\(domain)\" is duplicated"
                )
            }
            seenDomains.insert(normalized)
        }

        // 收集的数据类型：重复类型、用途必填/重复、追踪一致性。
        var seenTypes = Set<String>()
        for entry in collectedDataTypes {
            let name = MXPrivacyManifestCatalog
                .dataType(forValue: entry.type)?
                .label(chinese: chinese) ?? entry.type
            if seenTypes.contains(entry.type) {
                add(
                    "数据类型「\(name)」重复声明：同一种数据只写一条，"
                        + "用途合并到同一条里",
                    "Data type \"\(name)\" is declared twice: "
                        + "merge purposes into one entry"
                )
            }
            seenTypes.insert(entry.type)
            if entry.purposes.isEmpty {
                add(
                    "数据类型「\(name)」还没选用途（必填，至少一个）",
                    "Data type \"\(name)\" has no purpose "
                        + "(at least one is required)"
                )
            }
            if Set(entry.purposes).count != entry.purposes.count {
                add(
                    "数据类型「\(name)」的用途有重复",
                    "Data type \"\(name)\" has duplicated purposes"
                )
            }
            if entry.usedForTracking, !tracking {
                add(
                    "数据类型「\(name)」标了用于追踪，但总开关"
                        + " NSPrivacyTracking 是关的：两者须一致",
                    "Data type \"\(name)\" is marked for tracking "
                        + "but NSPrivacyTracking is off"
                )
            }
        }

        // Required Reason API：重复类别、理由必填/重复。
        var seenCategories = Set<String>()
        for entry in accessedAPITypes {
            let name = MXPrivacyManifestCatalog
                .accessedCategory(forValue: entry.category)?
                .label(chinese: chinese) ?? entry.category
            if seenCategories.contains(entry.category) {
                add(
                    "Required Reason API 类别「\(name)」重复声明："
                        + "同一类别只写一条，理由合并到同一条里",
                    "Required-reason category \"\(name)\" is "
                        + "declared twice: merge reasons into one entry"
                )
            }
            seenCategories.insert(entry.category)
            if entry.reasons.isEmpty {
                add(
                    "Required Reason API 类别「\(name)」还没选"
                        + "理由代码（必填，至少一个）",
                    "Required-reason category \"\(name)\" has no "
                        + "reason code (at least one is required)"
                )
            }
            if Set(entry.reasons).count != entry.reasons.count {
                add(
                    "Required Reason API 类别「\(name)」的"
                        + "理由代码有重复",
                    "Required-reason category \"\(name)\" has "
                        + "duplicated reason codes"
                )
            }
        }
        return issues
    }

    /// 不拦保存、但要明说的提醒。
    public func warnings(chinese: Bool = true) -> [String] {
        var warnings: [String] = []
        func add(_ zh: String, _ en: String) {
            warnings.append(Self.text(zh, en, chinese))
        }

        if !missingTopLevelKeys.isEmpty {
            let keys = missingTopLevelKeys.joined(separator: "、")
            add(
                "导入的文件缺官方键 \(keys)，保存时会自动补齐"
                    + "（空值）",
                "Imported file is missing \(keys); saving fills "
                    + "them in with empty values"
            )
        }
        for domain in trackingDomains
        where domain != domain.lowercased() {
            add(
                "追踪域名「\(domain)」含大写字母，建议改小写",
                "Tracking domain \"\(domain)\" has uppercase "
                    + "letters; lowercase is recommended"
            )
        }
        for entry in collectedDataTypes {
            if MXPrivacyManifestCatalog
                .dataType(forValue: entry.type) == nil {
                add(
                    "数据类型 \(entry.type) 不在内置目录里"
                        + "（可能为 Apple 新增或写错），原样保留，"
                        + "请按官方文档核对",
                    "Data type \(entry.type) is not in the built-in "
                        + "catalog; kept as-is, verify against "
                        + "Apple's documentation"
                )
            }
            for purpose in entry.purposes
            where MXPrivacyManifestCatalog
                .purpose(forValue: purpose) == nil {
                add(
                    "用途 \(purpose) 不在内置目录里，原样保留，"
                        + "请按官方文档核对",
                    "Purpose \(purpose) is not in the built-in "
                        + "catalog; kept as-is, verify against "
                        + "Apple's documentation"
                )
            }
        }
        if tracking,
           !collectedDataTypes.contains(where: { $0.usedForTracking }) {
            add(
                "已开启追踪，但没有数据类型标为用于追踪："
                    + "请核对是否漏标（或追踪实际不成立）",
                "Tracking is on but no data type is marked for "
                    + "tracking: check for a missing mark"
            )
        }
        for entry in accessedAPITypes {
            guard let category = MXPrivacyManifestCatalog
                .accessedCategory(forValue: entry.category)
            else {
                add(
                    "Required Reason API 类别 \(entry.category) "
                        + "不在内置目录里，原样保留，"
                        + "请按官方文档核对",
                    "Required-reason category \(entry.category) is "
                        + "not in the built-in catalog; kept as-is, "
                        + "verify against Apple's documentation"
                )
                continue
            }
            for code in entry.reasons {
                guard let reason = category.reason(forCode: code)
                else {
                    add(
                        "理由代码 \(code) 不在「\(category
                            .label(chinese: true))」的内置目录里，"
                            + "原样保留，请按官方文档核对"
                            + "（代码写错类别会被审核拒）",
                        "Reason code \(code) is not in the built-in "
                            + "catalog for \(category
                                .label(chinese: false)); kept as-is, "
                            + "verify against Apple's documentation"
                    )
                    continue
                }
                if reason.isSDKOnly {
                    add(
                        "理由代码 \(code) 仅供第三方 SDK 清单使用；"
                            + "若这是 App 自己的清单，请改用与实际"
                            + "用法相符的代码，不要抄 SDK 的声明",
                        "Reason code \(code) is for third-party SDK "
                            + "manifests only; in your app's own "
                            + "manifest use the code matching your "
                            + "actual usage"
                    )
                }
            }
        }
        if !otherKeys.isEmpty {
            add(
                "文件里有表单不管的键（\(otherKeys
                    .joined(separator: "、"))），原样保留",
                "The file has keys the form does not manage "
                    + "(\(otherKeys.joined(separator: ", "))); "
                    + "kept as-is"
            )
        }
        return warnings
    }
}

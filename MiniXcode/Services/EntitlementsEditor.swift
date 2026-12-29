import Foundation

// MARK: - Entitlements 编辑（*.entitlements）
//
// 项目里的 .entitlements 是真实 XML plist（与 Xcode 的
// CODE_SIGN_ENTITLEMENTS 文件同格式）。表单按能力目录编辑常用键，
// 表单不认识的键原样保留、可删，也可手动添加自定义键；源码 XML
// 可直接改。序列化复用 InfoPlistDocument 的确定性输出（键排序、
// XML 转义），同一文档每次写出完全一致。
//
// 诚实边界（界面与构建日志都明说）：
// - entitlements 不是普通资源文件，不进 .app；它由签名步骤嵌入
//   代码签名。未签名 IPA 里它不生效。
// - 能力光写进文件不够：描述文件（provisioning profile）必须在
//   Apple Developer 后台开通对应能力，否则签名会被拒或能力不生效。
// - application-identifier / team-identifier 由签名时按描述文件
//   生成，源文件里手写会被覆盖，表单只读展示并提醒。
//
// 构建接入（见 BuildCoordinator / CompilerBridge）：项目里有
// .entitlements 时真解析 + 校验，解析失败或校验不过构建直接报错，
// 不静默忽略；解析结果进 CompileRequest 并传给签名后端。

public enum EntitlementsError: Error, Equatable, LocalizedError {
    case invalidPlist(String)
    case rootNotDictionary

    public var errorDescription: String? {
        switch self {
        case .invalidPlist(let detail):
            return "Entitlements 解析失败：\(detail)"
        case .rootNotDictionary:
            return "Entitlements 根节点必须是字典"
        }
    }
}

/// 一项能力的编辑形态。
public enum EntitlementKind: Equatable, Sendable {
    /// 布尔开关（如 HealthKit）。关 = 删键（缺省即关）。
    case bool
    /// 固定字符串数组开关（如 Sign in with Apple = ["Default"]、
    /// iCloud 服务 = ["CloudKit"]）。关 = 删键。
    case fixedStringList([String])
    /// 字符串列表（如 App Groups、关联域名），逐项增删。
    case stringList(placeholder: String)
    /// 单个字符串（如 iCloud 键值存储标识）。
    case string(placeholder: String)
    /// 枚举字符串（如 aps-environment），未设置 = 删键。
    case choice(options: [EntitlementOption])
}

public struct EntitlementOption: Identifiable, Equatable, Sendable {
    public var value: String
    public var label: String
    public var id: String { value }

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// 能力目录里的一项：真实 entitlement 键 + 中文名 + 说明。
public struct EntitlementCapability: Identifiable, Equatable, Sendable {
    public var key: String
    public var label: String
    public var detail: String
    public var group: String
    public var kind: EntitlementKind
    public var id: String { key }
}

public enum EntitlementsCatalog {
    /// 签名时按描述文件生成的键：源文件里不该手写。
    public static let managedKeys: Set<String> = [
        "application-identifier",
        "com.apple.developer.team-identifier",
        "com.apple.application-identifier",
    ]

    public static let capabilities: [EntitlementCapability] = [
        // MARK: 调试与推送
        EntitlementCapability(
            key: "get-task-allow",
            label: "允许调试器附加",
            detail: "get-task-allow。Debug 签名需要；上架包必须关掉，"
                + "描述文件也会强制。",
            group: "调试与推送",
            kind: .bool
        ),
        EntitlementCapability(
            key: "aps-environment",
            label: "推送通知环境",
            detail: "aps-environment。开发包用 development，"
                + "分发包用 production，须与描述文件一致。",
            group: "调试与推送",
            kind: .choice(options: [
                EntitlementOption(value: "development", label: "开发"),
                EntitlementOption(value: "production", label: "生产"),
            ])
        ),
        EntitlementCapability(
            key: "com.apple.developer.usernotifications.time-sensitive",
            label: "时效性通知",
            detail: "Time Sensitive Notifications，可突破专注模式提醒。",
            group: "调试与推送",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.usernotifications.communication",
            label: "通讯通知",
            detail: "Communication Notifications，通知带联系人头像。",
            group: "调试与推送",
            kind: .bool
        ),

        // MARK: iCloud
        EntitlementCapability(
            key: "com.apple.developer.icloud-services",
            label: "iCloud / CloudKit",
            detail: "开启后还要在下面填至少一个容器标识，"
                + "且描述文件须开通 iCloud。",
            group: "iCloud",
            kind: .fixedStringList(["CloudKit"])
        ),
        EntitlementCapability(
            key: "com.apple.developer.icloud-container-identifiers",
            label: "iCloud 容器",
            detail: "形如 iCloud.com.example.app，须先在开发者后台创建。",
            group: "iCloud",
            kind: .stringList(placeholder: "iCloud.com.example.app")
        ),
        EntitlementCapability(
            key: "com.apple.developer.icloud-container-environment",
            label: "iCloud 容器环境",
            detail: "CloudKit 容器走开发还是生产环境。",
            group: "iCloud",
            kind: .choice(options: [
                EntitlementOption(value: "Development", label: "开发"),
                EntitlementOption(value: "Production", label: "生产"),
            ])
        ),
        EntitlementCapability(
            key: "com.apple.developer.ubiquity-kvstore-identifier",
            label: "iCloud 键值存储标识",
            detail: "NSUbiquitousKeyValueStore 用的标识，"
                + "通常带 $(TeamIdentifierPrefix) 前缀。",
            group: "iCloud",
            kind: .string(
                placeholder: "$(TeamIdentifierPrefix)com.example.app"
            )
        ),

        // MARK: 共享与关联
        EntitlementCapability(
            key: "com.apple.security.application-groups",
            label: "App Groups",
            detail: "与扩展/同组 App 共享容器，形如 group.com.example.shared，"
                + "须在后台注册并进描述文件。",
            group: "共享与关联",
            kind: .stringList(placeholder: "group.com.example.shared")
        ),
        EntitlementCapability(
            key: "keychain-access-groups",
            label: "钥匙串共享组",
            detail: "与同组 App/扩展共享钥匙串，通常带 "
                + "$(AppIdentifierPrefix) 前缀。",
            group: "共享与关联",
            kind: .stringList(
                placeholder: "$(AppIdentifierPrefix)com.example.app"
            )
        ),
        EntitlementCapability(
            key: "com.apple.developer.associated-domains",
            label: "关联域名（通用链接）",
            detail: "形如 applinks:example.com、webcredentials:example.com、"
                + "appclips:example.com（App Clip 调用），"
                + "域名侧还要放 apple-app-site-association。",
            group: "共享与关联",
            kind: .stringList(placeholder: "applinks:example.com")
        ),
        EntitlementCapability(
            key: "com.apple.developer.applesignin",
            label: "通过 Apple 登录",
            detail: "Sign in with Apple，描述文件须开通。",
            group: "共享与关联",
            kind: .fixedStringList(["Default"])
        ),

        // MARK: App Clip
        EntitlementCapability(
            key: "com.apple.developer.on-demand-install-capable",
            label: "App Clip（按需安装）",
            detail: "只写在 App Clip target 的 entitlements 里，"
                + "标明这个包是 App Clip；完整 App 不要开。",
            group: "App Clip",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.parent-application-identifiers",
            label: "App Clip 的宿主 App",
            detail: "只写在 App Clip target，恰一项："
                + "$(AppIdentifierPrefix) 加完整 App 的 Bundle ID。",
            group: "App Clip",
            kind: .stringList(
                placeholder: "$(AppIdentifierPrefix)com.example.app"
            )
        ),
        EntitlementCapability(
            key: "com.apple.developer.associated-appclip-app-identifiers",
            label: "宿主关联的 App Clip",
            detail: "写在完整 App 的 entitlements 里："
                + "$(AppIdentifierPrefix) 加 App Clip 的 Bundle ID，"
                + "与 Clip 侧的宿主标识配对。",
            group: "App Clip",
            kind: .stringList(
                placeholder:
                    "$(AppIdentifierPrefix)com.example.app.Clip"
            )
        ),

        // MARK: macOS Catalyst
        EntitlementCapability(
            key: "com.apple.security.app-sandbox",
            label: "App Sandbox（Mac 版）",
            detail: "Mac Catalyst 版的沙盒开关，Mac App Store"
                + " 必须开启。只对 Mac 目的地生效：MiniXcode"
                + " 构建的 iOS 版用不到，描述文件没开通时"
                + "嵌进 iOS 签名反而可能装不上，iOS 构建前"
                + "请保持关闭，在 Xcode 里为 Mac 版开启。",
            group: "macOS Catalyst",
            kind: .bool
        ),

        // MARK: 支付与钱包
        EntitlementCapability(
            key: "com.apple.developer.in-app-payments",
            label: "Apple Pay 商户",
            detail: "形如 merchant.com.example.app，须在后台创建商户 ID。",
            group: "支付与钱包",
            kind: .stringList(placeholder: "merchant.com.example.app")
        ),
        EntitlementCapability(
            key: "com.apple.developer.pass-type-identifiers",
            label: "Wallet 凭证类型",
            detail: "形如 $(TeamIdentifierPrefix)pass.com.example.ticket。",
            group: "支付与钱包",
            kind: .stringList(
                placeholder: "$(TeamIdentifierPrefix)pass.com.example.ticket"
            )
        ),

        // MARK: 系统能力
        EntitlementCapability(
            key: "com.apple.developer.healthkit",
            label: "HealthKit 健康",
            detail: "读写健康数据；Info.plist 还要填健康用途说明。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.homekit",
            label: "HomeKit 家居",
            detail: "控制 HomeKit 配件。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.siri",
            label: "SiriKit",
            detail: "Siri 意图与快捷指令捐赠。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.maps",
            label: "地图（Maps）",
            detail: "在地图 App 里提供路线等服务。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.family-controls",
            label: "家长控制（Family Controls）",
            detail: "屏幕使用时间类 App 需要，审核较严。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.HotspotConfiguration",
            label: "热点配置",
            detail: "Hotspot Configuration，加入指定 Wi-Fi 网络。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.wifi-info",
            label: "读取 Wi-Fi 信息",
            detail: "Access WiFi Information，读当前 SSID/BSSID。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.multipath",
            label: "Multipath 多路径",
            detail: "同时走 Wi-Fi 与蜂窝的 Multipath TCP。",
            group: "系统能力",
            kind: .bool
        ),
        EntitlementCapability(
            key: "com.apple.developer.default-data-protection",
            label: "默认数据保护等级",
            detail: "新文件默认的 NSFileProtection 等级。",
            group: "系统能力",
            kind: .choice(options: [
                EntitlementOption(
                    value: "NSFileProtectionComplete",
                    label: "完全保护"
                ),
                EntitlementOption(
                    value: "NSFileProtectionCompleteUnlessOpen",
                    label: "打开后可读"
                ),
                EntitlementOption(
                    value: "NSFileProtectionCompleteUntilFirstUserAuthentication",
                    label: "首次解锁后可读"
                ),
                EntitlementOption(
                    value: "NSFileProtectionNone",
                    label: "无保护"
                ),
            ])
        ),
        EntitlementCapability(
            key: "com.apple.developer.devicecheck.appattest-environment",
            label: "App Attest 环境",
            detail: "DeviceCheck / App Attest 走开发还是生产环境。",
            group: "系统能力",
            kind: .choice(options: [
                EntitlementOption(value: "development", label: "开发"),
                EntitlementOption(value: "production", label: "生产"),
            ])
        ),
    ]

    /// 分组名（按目录出现顺序，供表单分节）。
    public static var groups: [String] {
        var seen: [String] = []
        for capability in capabilities where !seen.contains(capability.group) {
            seen.append(capability.group)
        }
        return seen
    }

    public static func capabilities(inGroup group: String)
        -> [EntitlementCapability]
    {
        capabilities.filter { $0.group == group }
    }

    public static func capability(forKey key: String)
        -> EntitlementCapability?
    {
        capabilities.first { $0.key == key }
    }

    public static var catalogKeys: Set<String> {
        Set(capabilities.map { $0.key })
    }
}

/// 一份 .entitlements 文档：全部键值 + 能力目录的类型化访问。
public struct EntitlementsDocument: Equatable, Sendable {
    public var values: [String: PlistValue]

    public init(values: [String: PlistValue] = [:]) {
        self.values = values
    }

    // MARK: 解析 / 序列化

    public static func parse(_ text: String) throws -> EntitlementsDocument {
        guard let data = text.data(using: .utf8), !data.isEmpty else {
            throw EntitlementsError.invalidPlist("文件为空")
        }
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            )
        } catch {
            throw EntitlementsError.invalidPlist(error.localizedDescription)
        }
        guard let dict = object as? [String: Any] else {
            throw EntitlementsError.rootNotDictionary
        }
        var values: [String: PlistValue] = [:]
        for (key, item) in dict {
            guard let converted = PlistValue.fromFoundation(item) else {
                throw EntitlementsError.invalidPlist(
                    "键 \(key) 的值类型不支持"
                )
            }
            values[key] = converted
        }
        return EntitlementsDocument(values: values)
    }

    /// 确定性 XML 输出（复用 Info.plist 的序列化，键排序）。
    public func serialized() -> String {
        InfoPlistDocument(values: values).serialized()
    }

    /// Xcode 新建时同形态的空 entitlements（空字典，
    /// 能力按需在表单里开）。
    public static func template() -> EntitlementsDocument {
        EntitlementsDocument()
    }

    /// 默认文件名：与 Xcode 一致用项目（目标）名，
    /// 路径分隔符等不合法字符换成连字符。
    public static func defaultFileName(projectName: String) -> String {
        let cleaned = projectName.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar)
                || scalar == "-" || scalar == "_" || scalar == " " {
                return Character(scalar)
            }
            return "-"
        }
        let base = String(cleaned)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(base.isEmpty ? "App" : base).entitlements"
    }

    // MARK: 类型化访问（关/空 = 删除该键）

    public func boolValue(forKey key: String) -> Bool {
        values[key]?.boolValue ?? false
    }

    public mutating func setBool(_ enabled: Bool, forKey key: String) {
        if enabled {
            values[key] = .bool(true)
        } else {
            values.removeValue(forKey: key)
        }
    }

    public func stringValue(forKey key: String) -> String {
        values[key]?.stringValue ?? ""
    }

    public mutating func setString(_ value: String, forKey key: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            values.removeValue(forKey: key)
        } else {
            values[key] = .string(trimmed)
        }
    }

    public func stringList(forKey key: String) -> [String] {
        values[key]?.stringArrayValue ?? []
    }

    /// 写入列表：去空白、丢空项、去重保序；空列表删键。
    public mutating func setStringList(_ list: [String], forKey key: String) {
        var seen = Set<String>()
        var cleaned: [String] = []
        for item in list {
            let trimmed = item.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            cleaned.append(trimmed)
        }
        if cleaned.isEmpty {
            values.removeValue(forKey: key)
        } else {
            values[key] = .array(cleaned.map { .string($0) })
        }
    }

    /// 某项能力当前是否开启（按其编辑形态判断）。
    public func isEnabled(_ capability: EntitlementCapability) -> Bool {
        switch capability.kind {
        case .bool:
            return boolValue(forKey: capability.key)
        case .fixedStringList(let fixed):
            return stringList(forKey: capability.key) == fixed
        case .stringList, .string, .choice:
            return values[capability.key] != nil
        }
    }

    /// 开关类能力（bool / fixedStringList）的开关；
    /// 其余形态由列表/选择器直接改值，这里不处理。
    public mutating func setEnabled(
        _ enabled: Bool, capability: EntitlementCapability
    ) {
        switch capability.kind {
        case .bool:
            setBool(enabled, forKey: capability.key)
        case .fixedStringList(let fixed):
            setStringList(enabled ? fixed : [], forKey: capability.key)
        case .stringList, .string, .choice:
            if !enabled {
                values.removeValue(forKey: capability.key)
            }
        }
    }

    /// 已开启/已填写的能力数（表单头部与构建日志用）。
    public var enabledCapabilityCount: Int {
        EntitlementsCatalog.capabilities.filter { isEnabled($0) }.count
    }

    // MARK: 其他键 / 自定义键

    /// 表单不管的键（手写/导入带来的），排序后供只读展示与删除。
    public var otherKeys: [String] {
        values.keys
            .filter { !EntitlementsCatalog.catalogKeys.contains($0) }
            .filter { !EntitlementsCatalog.managedKeys.contains($0) }
            .sorted()
    }

    /// 文件里手写的签名生成键（只读展示，提醒会被覆盖）。
    public var presentManagedKeys: [String] {
        values.keys
            .filter { EntitlementsCatalog.managedKeys.contains($0) }
            .sorted()
    }

    public func summary(forKey key: String) -> String {
        InfoPlistDocument(values: values).summary(forKey: key)
    }

    /// 添加自定义键；返回 nil 表示成功，否则是错误文案。
    /// 目录内/签名生成键不许在这里加（走表单或由签名生成）。
    @discardableResult
    public mutating func addCustomKey(
        _ key: String, value: PlistValue
    ) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidEntitlementKey(trimmed) else {
            return "键名不合法（只能含字母、数字、点、连字符和下划线，"
                + "如 com.example.my-capability）"
        }
        guard values[trimmed] == nil else {
            return "键 \(trimmed) 已存在"
        }
        guard !EntitlementsCatalog.catalogKeys.contains(trimmed) else {
            return "键 \(trimmed) 是能力目录里的项，请在上方表单里改"
        }
        guard !EntitlementsCatalog.managedKeys.contains(trimmed) else {
            return "键 \(trimmed) 由签名时按描述文件生成，不要手写"
        }
        values[trimmed] = value
        return nil
    }

    public static func isValidEntitlementKey(_ key: String) -> Bool {
        !key.isEmpty
            && !key.hasPrefix(".")
            && !key.hasSuffix(".")
            && !key.contains("..")
            && key.allSatisfy {
                $0.isLetter || $0.isNumber
                    || $0 == "." || $0 == "-" || $0 == "_"
            }
    }

    // MARK: 校验

    /// 保存/构建前的硬性问题；空数组表示通过。
    /// bundleIdentifier 给定时顺带核对 application-identifier
    /// 手写值是否与项目 Bundle ID 对得上。
    public func validationIssues(
        bundleIdentifier: String? = nil
    ) -> [String] {
        var issues: [String] = []

        for capability in EntitlementsCatalog.capabilities {
            guard let value = values[capability.key] else { continue }
            switch capability.kind {
            case .bool:
                if value.boolValue == nil {
                    issues.append(
                        "「\(capability.label)」应为布尔值（true/false）"
                    )
                }
            case .fixedStringList(let fixed):
                if stringList(forKey: capability.key) != fixed {
                    issues.append(
                        "「\(capability.label)」的值应为 "
                            + fixed.joined(separator: "、")
                    )
                }
            case .stringList:
                guard case .array(let items) = value,
                      items.allSatisfy({ $0.stringValue != nil })
                else {
                    issues.append(
                        "「\(capability.label)」应为字符串数组"
                    )
                    continue
                }
                let list = stringList(forKey: capability.key)
                if list.contains(where: {
                    $0.trimmingCharacters(in: .whitespaces).isEmpty
                }) {
                    issues.append("「\(capability.label)」里有空项")
                }
                if Set(list).count != list.count {
                    issues.append("「\(capability.label)」里有重复项")
                }
                for item in list {
                    if let issue = Self.listItemIssue(
                        key: capability.key, item: item,
                        label: capability.label
                    ) {
                        issues.append(issue)
                    }
                }
            case .string:
                if value.stringValue == nil {
                    issues.append("「\(capability.label)」应为字符串")
                } else if stringValue(forKey: capability.key)
                    .contains(where: { $0.isWhitespace }) {
                    issues.append("「\(capability.label)」不能含空格")
                }
            case .choice(let options):
                let current = value.stringValue
                if current == nil
                    || !options.contains(where: { $0.value == current }) {
                    issues.append(
                        "「\(capability.label)」只能是 "
                            + options.map { $0.value }
                                .joined(separator: " / ")
                    )
                }
            }
        }

        let parentIdentifiers = stringList(
            forKey: "com.apple.developer.parent-application-identifiers"
        )
        if parentIdentifiers.count > 1 {
            issues.append(
                "「App Clip 的宿主 App」只能有一项"
                    + "（一个 App Clip 只有一个宿主 App）"
            )
        }
        if let bundleIdentifier, !bundleIdentifier.isEmpty,
           let appID = values["application-identifier"]?.stringValue,
           !appID.hasSuffix("." + bundleIdentifier),
           appID != bundleIdentifier {
            issues.append(
                "application-identifier 与项目 Bundle ID "
                    + "（\(bundleIdentifier)）对不上；该键由签名生成，"
                    + "建议删掉手写值"
            )
        }
        return issues
    }

    /// 不拦保存/构建、但要明说的提醒。
    public func warnings() -> [String] {
        var warnings: [String] = []
        if boolValue(forKey: "com.apple.security.app-sandbox") {
            warnings.append(
                "App Sandbox 已开启：它只对 Mac Catalyst 版"
                    + "生效，MiniXcode 的 iOS 构建嵌进签名时"
                    + "描述文件须开通，否则可能装不上；"
                    + "只出 iOS 版时请关掉"
            )
        }
        if boolValue(forKey: "get-task-allow") {
            warnings.append(
                "get-task-allow 已开启：只适用于开发调试包，"
                    + "分发/上架前请关掉"
            )
        }
        let icloudOn = !stringList(
            forKey: "com.apple.developer.icloud-services"
        ).isEmpty
        let containers = stringList(
            forKey: "com.apple.developer.icloud-container-identifiers"
        )
        if icloudOn, containers.isEmpty {
            warnings.append(
                "已开启 iCloud/CloudKit，但还没填 iCloud 容器标识"
            )
        }
        if !icloudOn, !containers.isEmpty {
            warnings.append(
                "填了 iCloud 容器，但 iCloud/CloudKit 能力没开启"
            )
        }
        if !presentManagedKeys.isEmpty {
            warnings.append(
                "文件里手写了 "
                    + presentManagedKeys.joined(separator: "、")
                    + "：签名时会按描述文件重新生成，手写值会被覆盖"
            )
        }
        if enabledCapabilityCount > 0 {
            warnings.append(
                "能力还须在描述文件里开通才会生效；"
                    + "未签名 IPA 里 entitlements 不嵌入、不生效"
            )
        }
        return warnings
    }

    /// 列表项的格式校验（按能力键分派）；nil 表示没问题。
    private static func listItemIssue(
        key: String, item: String, label: String
    ) -> String? {
        func hasValidSuffix(after prefix: String) -> Bool {
            guard item.hasPrefix(prefix) else { return false }
            let rest = String(item.dropFirst(prefix.count))
            return InfoPlistDocument.isValidBundleIdentifier(rest)
                || (!rest.isEmpty && rest.allSatisfy {
                    $0.isLetter || $0.isNumber || $0 == "-" || $0 == "."
                })
        }
        switch key {
        case "com.apple.security.application-groups":
            return hasValidSuffix(after: "group.")
                ? nil
                : "「\(label)」的「\(item)」应形如 group.com.example.shared"
        case "com.apple.developer.icloud-container-identifiers":
            return hasValidSuffix(after: "iCloud.")
                ? nil
                : "「\(label)」的「\(item)」应形如 iCloud.com.example.app"
        case "com.apple.developer.in-app-payments":
            return hasValidSuffix(after: "merchant.")
                ? nil
                : "「\(label)」的「\(item)」应形如 merchant.com.example.app"
        case "com.apple.developer.pass-type-identifiers":
            return item.contains("pass.")
                && !item.contains(where: { $0.isWhitespace })
                ? nil
                : "「\(label)」的「\(item)」应含 pass. 前缀"
        case "com.apple.developer.parent-application-identifiers",
             "com.apple.developer.associated-appclip-app-identifiers":
            // 形如 $(AppIdentifierPrefix)com.example.app(.Clip)；
            // 也接受已展开的团队 ID 前缀（10 位字母数字加点）。
            let prefixes = [
                "$(AppIdentifierPrefix)", "$(TeamIdentifierPrefix)",
            ]
            if let prefix = prefixes.first(where: {
                item.hasPrefix($0)
            }) {
                let rest = String(item.dropFirst(prefix.count))
                return InfoPlistDocument
                    .isValidBundleIdentifier(rest)
                    ? nil
                    : "「\(label)」的「\(item)」在前缀后应是"
                        + " Bundle ID，如 "
                        + "$(AppIdentifierPrefix)com.example.app"
            }
            let segments = item.split(
                separator: ".", omittingEmptySubsequences: false
            )
            let teamPrefix = segments.first.map(String.init) ?? ""
            let rest = segments.dropFirst().joined(separator: ".")
            return teamPrefix.count == 10
                && teamPrefix.allSatisfy {
                    $0.isLetter || $0.isNumber
                }
                && InfoPlistDocument.isValidBundleIdentifier(rest)
                ? nil
                : "「\(label)」的「\(item)」应形如 "
                    + "$(AppIdentifierPrefix)com.example.app"
        case "keychain-access-groups":
            return !item.contains(where: { $0.isWhitespace })
                ? nil
                : "「\(label)」的「\(item)」不能含空格"
        case "com.apple.developer.associated-domains":
            return isValidAssociatedDomain(item)
                ? nil
                : "「\(label)」的「\(item)」应形如 applinks:example.com"
                    + "（前缀 applinks/webcredentials/appclips/"
                    + "activitycontinuation，域名不带 https:// 和路径）"
        default:
            return nil
        }
    }

    static func isValidAssociatedDomain(_ item: String) -> Bool {
        let prefixes = [
            "applinks:", "webcredentials:", "appclips:",
            "activitycontinuation:", "sharedwebcredentials:",
        ]
        guard let prefix = prefixes.first(where: { item.hasPrefix($0) })
        else { return false }
        var domain = String(item.dropFirst(prefix.count))
        // 允许 ?mode=developer 之类的查询后缀，只校验域名段。
        if let query = domain.firstIndex(of: "?") {
            domain = String(domain[..<query])
        }
        if domain.hasPrefix("*.") {
            domain = String(domain.dropFirst(2))
        }
        guard domain.contains("."),
              !domain.contains("/"),
              !domain.contains(":"),
              !domain.contains(where: { $0.isWhitespace })
        else { return false }
        return domain.split(separator: ".", omittingEmptySubsequences: false)
            .allSatisfy { label in
                !label.isEmpty && label.allSatisfy {
                    $0.isLetter || $0.isNumber || $0 == "-"
                }
            }
    }
}

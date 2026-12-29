import Foundation

// MARK: - Info.plist 表单编辑
//
// 项目里的 Info.plist 是真实 XML plist 文件。表单编辑解析它、改常用键、
// 再以确定性格式（键排序、XML 转义）写回；表单不认识的键原样保留，
// 不会因为用表单改了显示名就把用户手写的键弄丢。
//
// 构建接入（见 BuildCoordinator / AppBundleAssembler）：项目有 Info.plist
// 时，它就是 .app 的 Info.plist 来源（覆盖生成默认值，
// CFBundleExecutable / CFBundlePackageType 由组装器强制）；
// 没有时用生成默认值。解析失败构建直接报错，不静默用默认值蒙混。

/// plist 值（只覆盖 Info.plist 实际会用到的类型）。
public indirect enum PlistValue: Equatable, Sendable {
    case string(String)
    case bool(Bool)
    case integer(Int)
    case double(Double)
    case array([PlistValue])
    case dictionary([String: PlistValue])

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
    public var integerValue: Int? {
        if case .integer(let value) = self { return value }
        return nil
    }
    public var stringArrayValue: [String] {
        guard case .array(let items) = self else { return [] }
        return items.compactMap { $0.stringValue }
    }
    public var intArrayValue: [Int] {
        guard case .array(let items) = self else { return [] }
        return items.compactMap { $0.integerValue }
    }

    /// 转成 PropertyListSerialization / 组装器用的 Any。
    public var foundationValue: Any {
        switch self {
        case .string(let value): return value
        case .bool(let value): return value
        case .integer(let value): return value
        case .double(let value): return value
        case .array(let items): return items.map { $0.foundationValue }
        case .dictionary(let dict):
            return dict.mapValues { $0.foundationValue }
        }
    }

    static func fromFoundation(_ value: Any) -> PlistValue? {
        switch value {
        case let text as String:
            return .string(text)
        case let dict as [String: Any]:
            var result: [String: PlistValue] = [:]
            for (key, item) in dict {
                guard let converted = fromFoundation(item) else { return nil }
                result[key] = converted
            }
            return .dictionary(result)
        case let array as [Any]:
            var result: [PlistValue] = []
            for item in array {
                guard let converted = fromFoundation(item) else { return nil }
                result.append(converted)
            }
            return .array(result)
        case let number as NSNumber:
            // NSNumber 同时装 Bool/Int/Double；Bool 的 objCType 是 "c"。
            if String(cString: number.objCType) == "c" {
                return .bool(number.boolValue)
            }
            if number.doubleValue == Double(number.intValue) {
                return .integer(number.intValue)
            }
            return .double(number.doubleValue)
        default:
            return nil
        }
    }
}

public enum InfoPlistError: Error, Equatable, LocalizedError {
    case invalidPlist(String)
    case rootNotDictionary

    public var errorDescription: String? {
        switch self {
        case .invalidPlist(let detail):
            return "Info.plist 解析失败：\(detail)"
        case .rootNotDictionary:
            return "Info.plist 根节点必须是字典"
        }
    }
}

/// 常用权限用途说明键（表单里逐项填，空着就不写进 plist）。
public struct InfoPlistPermissionKey: Identifiable, Equatable, Sendable {
    public var key: String
    public var label: String
    public var id: String { key }
}

public enum InfoPlistCatalog {
    public static let permissionKeys: [InfoPlistPermissionKey] = [
        .init(key: "NSCameraUsageDescription", label: "相机"),
        .init(key: "NSPhotoLibraryUsageDescription", label: "相册（读取）"),
        .init(key: "NSPhotoLibraryAddUsageDescription", label: "相册（写入）"),
        .init(key: "NSMicrophoneUsageDescription", label: "麦克风"),
        .init(key: "NSLocationWhenInUseUsageDescription", label: "定位（使用期间）"),
        .init(key: "NSLocationAlwaysAndWhenInUseUsageDescription", label: "定位（始终）"),
        .init(key: "NSContactsUsageDescription", label: "通讯录"),
        .init(key: "NSCalendarsUsageDescription", label: "日历"),
        .init(key: "NSRemindersUsageDescription", label: "提醒事项"),
        .init(key: "NSFaceIDUsageDescription", label: "Face ID"),
        .init(key: "NSBluetoothAlwaysUsageDescription", label: "蓝牙"),
        .init(key: "NSLocalNetworkUsageDescription", label: "本地网络"),
        .init(key: "NSUserTrackingUsageDescription", label: "广告跟踪"),
        .init(key: "NSSpeechRecognitionUsageDescription", label: "语音识别"),
        .init(key: "NSHealthShareUsageDescription", label: "健康（读取）"),
        .init(key: "NSHealthUpdateUsageDescription", label: "健康（写入）"),
    ]

    public struct Orientation: Identifiable, Equatable, Sendable {
        public var value: String
        public var label: String
        public var id: String { value }
    }

    public static let orientations: [Orientation] = [
        Orientation(value: "UIInterfaceOrientationPortrait", label: "竖屏"),
        Orientation(value: "UIInterfaceOrientationPortraitUpsideDown", label: "倒竖屏"),
        Orientation(value: "UIInterfaceOrientationLandscapeLeft", label: "横屏（左）"),
        Orientation(value: "UIInterfaceOrientationLandscapeRight", label: "横屏（右）"),
    ]

    /// 表单直接管理的键；其余键在表单「其他键」里只读展示、可删除。
    public static let formManagedKeys: Set<String> = [
        "CFBundleDisplayName", "CFBundleName", "CFBundleIdentifier",
        "CFBundleShortVersionString", "CFBundleVersion",
        "MinimumOSVersion", "UISupportedInterfaceOrientations",
        "UIDeviceFamily", "UIRequiresFullScreen", "UIStatusBarHidden",
        "UILaunchStoryboardName", "CFBundleLocalizations",
        "UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace",
        "NSSupportsLiveActivities",
        "NSSupportsLiveActivitiesFrequentUpdates",
    ]
}

/// 一份 Info.plist 文档：全部键值 + 常用键的类型化访问。
public struct InfoPlistDocument: Equatable, Sendable {
    public var values: [String: PlistValue]

    public init(values: [String: PlistValue] = [:]) {
        self.values = values
    }

    // MARK: 解析 / 序列化

    public static func parse(_ text: String) throws -> InfoPlistDocument {
        guard let data = text.data(using: .utf8), !data.isEmpty else {
            throw InfoPlistError.invalidPlist("文件为空")
        }
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            )
        } catch {
            throw InfoPlistError.invalidPlist(error.localizedDescription)
        }
        guard let dict = object as? [String: Any] else {
            throw InfoPlistError.rootNotDictionary
        }
        var values: [String: PlistValue] = [:]
        for (key, item) in dict {
            guard let converted = PlistValue.fromFoundation(item) else {
                throw InfoPlistError.invalidPlist("键 \(key) 的值类型不支持")
            }
            values[key] = converted
        }
        return InfoPlistDocument(values: values)
    }

    /// 确定性 XML 输出：键按字母排序，同一文档每次写出完全一致。
    public func serialized() -> String {
        var lines = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">"#,
            #"<plist version="1.0">"#,
        ]
        lines += Self.xmlLines(for: .dictionary(values), indent: 0)
        lines.append("</plist>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func xmlLines(for value: PlistValue, indent: Int) -> [String] {
        let pad = String(repeating: "\t", count: indent)
        switch value {
        case .string(let text):
            return ["\(pad)<string>\(escape(text))</string>"]
        case .bool(let flag):
            return ["\(pad)<\(flag ? "true" : "false")/>"]
        case .integer(let number):
            return ["\(pad)<integer>\(number)</integer>"]
        case .double(let number):
            return ["\(pad)<real>\(number)</real>"]
        case .array(let items):
            if items.isEmpty { return ["\(pad)<array/>"] }
            var lines = ["\(pad)<array>"]
            for item in items {
                lines += xmlLines(for: item, indent: indent + 1)
            }
            lines.append("\(pad)</array>")
            return lines
        case .dictionary(let dict):
            if dict.isEmpty { return ["\(pad)<dict/>"] }
            var lines = ["\(pad)<dict>"]
            for key in dict.keys.sorted() {
                lines.append("\(pad)\t<key>\(escape(key))</key>")
                if let item = dict[key] {
                    lines += xmlLines(for: item, indent: indent + 1)
                }
            }
            lines.append("\(pad)</dict>")
            return lines
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: 模板

    /// 与 Xcode 新建 SwiftUI 工程同形态的默认 Info.plist。
    public static func template(
        projectName: String,
        bundleIdentifier: String,
        minimumOSVersion: String = "16.0"
    ) -> InfoPlistDocument {
        InfoPlistDocument(values: [
            "CFBundleDisplayName": .string(projectName),
            "CFBundleName": .string(projectName),
            "CFBundleIdentifier": .string(bundleIdentifier),
            "CFBundleShortVersionString": .string("1.0"),
            "CFBundleVersion": .string("1"),
            "CFBundleInfoDictionaryVersion": .string("6.0"),
            "CFBundlePackageType": .string("APPL"),
            "MinimumOSVersion": .string(minimumOSVersion),
            "UIDeviceFamily": .array([.integer(1), .integer(2)]),
            "UISupportedInterfaceOrientations": .array(
                InfoPlistCatalog.orientations.map { .string($0.value) }
            ),
            "CFBundleLocalizations": .array([.string("en"), .string("zh-Hans")]),
            "UILaunchStoryboardName": .string(""),
            "UIRequiresFullScreen": .bool(false),
        ])
    }

    // MARK: 类型化访问（空字符串 = 删除该键）

    private func string(_ key: String) -> String {
        values[key]?.stringValue ?? ""
    }

    private mutating func setString(_ key: String, _ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            values.removeValue(forKey: key)
        } else {
            values[key] = .string(value)
        }
    }

    public var displayName: String {
        get { string("CFBundleDisplayName") }
        set { setString("CFBundleDisplayName", newValue) }
    }
    public var bundleName: String {
        get { string("CFBundleName") }
        set { setString("CFBundleName", newValue) }
    }
    public var bundleIdentifier: String {
        get { string("CFBundleIdentifier") }
        set { setString("CFBundleIdentifier", newValue) }
    }
    public var shortVersion: String {
        get { string("CFBundleShortVersionString") }
        set { setString("CFBundleShortVersionString", newValue) }
    }
    public var buildVersion: String {
        get { string("CFBundleVersion") }
        set { setString("CFBundleVersion", newValue) }
    }
    public var minimumOSVersion: String {
        get { string("MinimumOSVersion") }
        set { setString("MinimumOSVersion", newValue) }
    }

    public var orientations: [String] {
        get { values["UISupportedInterfaceOrientations"]?.stringArrayValue ?? [] }
        set {
            // 按目录顺序写，勾选顺序不影响文件内容。
            let ordered = InfoPlistCatalog.orientations
                .map { $0.value }
                .filter { newValue.contains($0) }
            values["UISupportedInterfaceOrientations"] =
                .array(ordered.map { .string($0) })
        }
    }

    /// 1 = iPhone，2 = iPad。
    public var deviceFamilies: [Int] {
        get { values["UIDeviceFamily"]?.intArrayValue ?? [] }
        set {
            values["UIDeviceFamily"] =
                .array(Array(Set(newValue)).sorted().map { .integer($0) })
        }
    }

    public var requiresFullScreen: Bool {
        get { values["UIRequiresFullScreen"]?.boolValue ?? false }
        set { values["UIRequiresFullScreen"] = .bool(newValue) }
    }
    public var statusBarHidden: Bool {
        get { values["UIStatusBarHidden"]?.boolValue ?? false }
        set {
            if newValue {
                values["UIStatusBarHidden"] = .bool(true)
            } else {
                values.removeValue(forKey: "UIStatusBarHidden")
            }
        }
    }
    public var fileSharingEnabled: Bool {
        get { values["UIFileSharingEnabled"]?.boolValue ?? false }
        set {
            if newValue {
                values["UIFileSharingEnabled"] = .bool(true)
            } else {
                values.removeValue(forKey: "UIFileSharingEnabled")
            }
        }
    }

    /// Live Activity 总开关（iOS 16.1+）：宿主不写这个键，
    /// Activity.request 会直接失败。关时删键（与 Xcode 一致）。
    public var supportsLiveActivities: Bool {
        get { values["NSSupportsLiveActivities"]?.boolValue ?? false }
        set {
            if newValue {
                values["NSSupportsLiveActivities"] = .bool(true)
            } else {
                values.removeValue(forKey: "NSSupportsLiveActivities")
                // 总开关关了，频繁更新键留着只会误导，一并删。
                values.removeValue(
                    forKey: "NSSupportsLiveActivitiesFrequentUpdates"
                )
            }
        }
    }
    /// 允许频繁更新 Live Activity（系统默认限流；开了用户
    /// 仍可在设置里关）。只在总开关开时有意义。
    public var supportsLiveActivitiesFrequentUpdates: Bool {
        get {
            values["NSSupportsLiveActivitiesFrequentUpdates"]?
                .boolValue ?? false
        }
        set {
            if newValue {
                values["NSSupportsLiveActivitiesFrequentUpdates"] =
                    .bool(true)
            } else {
                values.removeValue(
                    forKey: "NSSupportsLiveActivitiesFrequentUpdates"
                )
            }
        }
    }

    public func usageDescription(forKey key: String) -> String {
        string(key)
    }
    public mutating func setUsageDescription(_ value: String, forKey key: String) {
        setString(key, value)
    }

    /// 表单不管的键（手写/导入带来的），排序后供只读展示与删除。
    public var otherKeys: [String] {
        let permission = Set(InfoPlistCatalog.permissionKeys.map { $0.key })
        return values.keys
            .filter { !InfoPlistCatalog.formManagedKeys.contains($0) }
            .filter { !permission.contains($0) }
            .sorted()
    }

    public func summary(forKey key: String) -> String {
        switch values[key] {
        case .string(let text): return text
        case .bool(let flag): return flag ? "true" : "false"
        case .integer(let number): return "\(number)"
        case .double(let number): return "\(number)"
        case .array(let items): return "[\(items.count) 项]"
        case .dictionary(let dict): return "{\(dict.count) 键}"
        case nil: return ""
        }
    }

    // MARK: 校验

    /// 保存/构建前的硬性问题；空数组表示通过。
    public func validationIssues() -> [String] {
        var issues: [String] = []
        let bundleID = bundleIdentifier
        if bundleID.isEmpty {
            issues.append("Bundle ID 不能为空")
        } else if !Self.isValidBundleIdentifier(bundleID) {
            issues.append("Bundle ID 格式不对（应如 com.example.myapp，只能含字母、数字、连字符和点）")
        }
        if !shortVersion.isEmpty, !Self.isValidVersion(shortVersion) {
            issues.append("版本号格式不对（应如 1.0 或 1.2.3）")
        }
        if !buildVersion.isEmpty, Int(buildVersion) == nil {
            issues.append("构建号应为整数（如 1）")
        }
        if !minimumOSVersion.isEmpty, !Self.isValidVersion(minimumOSVersion) {
            issues.append("最低系统版本格式不对（应如 16.0）")
        }
        if orientations.isEmpty {
            issues.append("至少选一个支持方向")
        }
        if deviceFamilies.isEmpty {
            issues.append("至少选一种设备（iPhone / iPad）")
        }
        if supportsLiveActivitiesFrequentUpdates,
           !supportsLiveActivities {
            issues.append(
                "频繁更新 Live Activity 须先开启"
                    + " NSSupportsLiveActivities"
            )
        }
        return issues
    }

    public static func isValidBundleIdentifier(_ value: String) -> Bool {
        let segments = value.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2 else { return false }
        return segments.allSatisfy { segment in
            !segment.isEmpty && segment.allSatisfy {
                $0.isLetter || $0.isNumber || $0 == "-"
            }
        }
    }

    public static func isValidVersion(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy {
            !$0.isEmpty && $0.allSatisfy { $0.isNumber }
        }
    }
}

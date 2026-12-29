import Foundation

// MARK: - SDK 槽位版本对比（纯逻辑，UI 在 SDKVersionCompareView）
//
// 给定两份 SDK 清单（相对路径 / 大小 / SHA-256 均可选）或两份
// SDKSettings.json / SDKSettings.plist 文本，比较：
// - SDK 版本与部署目标（默认 / 最低 / 最高）变化；
// - 框架（.framework 与 .tbd 链接桩）增删；
// - 头文件（.h/.hh/.hpp/.hxx）与模块（.swiftmodule /
//   .swiftinterface / modulemap）增删；
// - 同路径文件大小变化、哈希变化与总大小变化；
// 并生成中英双语 Markdown 报告。
//
// 诚实边界：只比较用户给的清单与 SDKSettings 文本，不下载 SDK、
// 不读槽位磁盘内容、不联网。清单里没有的文件不会出现在报告里；
// 大小或哈希缺失时，相应变化只能标「未知」，不能当作没变。
// 没有 .swiftinterface 解析时，这不是完整的 API diff：同名头文件
// 内部的声明增删、可用性标注变化都看不出来，报告里会明说。
// 真正的 API 差异须在 Mac 上用 Xcode / swift-api-digester 复核。

// MARK: - SDKSettings 解析

/// SDKSettings.json / SDKSettings.plist 的常见字段。
/// 字段名按真实 SDK 的写法取，另兼容几个别名；拿不到就是 nil，
/// 不从文件名或路径猜版本。
public struct MXSDKSettingsInfo: Equatable, Sendable {
    /// 例如 "iphoneos17.5"。
    public var canonicalName: String?
    /// 例如 "iOS 17.5"。
    public var displayName: String?
    /// 例如 "17.5"。
    public var version: String?
    /// 例如 "21F79"（部分 SDK 才有）。
    public var buildVersion: String?
    /// 例如 "iphoneos"，来自 DefaultProperties.PLATFORM_NAME。
    public var platformName: String?
    public var defaultDeploymentTarget: String?
    public var minimumDeploymentTarget: String?
    public var maximumDeploymentTarget: String?
    /// 例如 "IPHONEOS_DEPLOYMENT_TARGET"。
    public var deploymentTargetSettingName: String?
    /// SupportedTargets 各目标的 Archs 并集，排序去重。
    public var architectures: [String]
    public var isInternal: Bool?
    /// SupportedTargets 的键，排序。
    public var supportedTargetNames: [String]
    /// 顶层键数量，方便判断解析到的是不是真 SDKSettings。
    public var rawKeyCount: Int

    public init(
        canonicalName: String? = nil,
        displayName: String? = nil,
        version: String? = nil,
        buildVersion: String? = nil,
        platformName: String? = nil,
        defaultDeploymentTarget: String? = nil,
        minimumDeploymentTarget: String? = nil,
        maximumDeploymentTarget: String? = nil,
        deploymentTargetSettingName: String? = nil,
        architectures: [String] = [],
        isInternal: Bool? = nil,
        supportedTargetNames: [String] = [],
        rawKeyCount: Int = 0
    ) {
        self.canonicalName = canonicalName
        self.displayName = displayName
        self.version = version
        self.buildVersion = buildVersion
        self.platformName = platformName
        self.defaultDeploymentTarget = defaultDeploymentTarget
        self.minimumDeploymentTarget = minimumDeploymentTarget
        self.maximumDeploymentTarget = maximumDeploymentTarget
        self.deploymentTargetSettingName = deploymentTargetSettingName
        self.architectures = architectures
        self.isInternal = isInternal
        self.supportedTargetNames = supportedTargetNames
        self.rawKeyCount = rawKeyCount
    }

    /// 解析 JSON 或 plist（XML / 二进制）数据。
    /// 不是字典、或一个可识别字段都没有时返回 nil，
    /// 这样调用方能把它和普通清单 JSON 区分开。
    public static func parse(data: Data) -> MXSDKSettingsInfo? {
        let root: [String: Any]?
        if let json = try? JSONSerialization.jsonObject(with: data),
           let dict = json as? [String: Any] {
            root = dict
        } else if let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ), let dict = plist as? [String: Any] {
            root = dict
        } else {
            root = nil
        }
        guard let root else { return nil }
        return parse(root: root)
    }

    public static func parse(text: String) -> MXSDKSettingsInfo? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("<") else {
            return nil
        }
        return parse(data: Data(trimmed.utf8))
    }

    static func parse(root: [String: Any]) -> MXSDKSettingsInfo? {
        func string(_ keys: [String], in dict: [String: Any]) -> String? {
            for key in keys {
                if let value = dict[key] as? String,
                   !value.trimmingCharacters(in: .whitespaces).isEmpty {
                    return value.trimmingCharacters(in: .whitespaces)
                }
                if let value = dict[key] as? NSNumber {
                    return value.stringValue
                }
            }
            return nil
        }

        let defaults = root["DefaultProperties"] as? [String: Any] ?? [:]
        let targets = root["SupportedTargets"] as? [String: Any] ?? [:]

        var archSet = Set<String>()
        for value in targets.values {
            guard let target = value as? [String: Any] else { continue }
            if let archs = target["Archs"] as? [String] {
                archSet.formUnion(archs)
            }
            if let archs = target["Architectures"] as? [String] {
                archSet.formUnion(archs)
            }
        }
        if let archs = root["Architectures"] as? [String] {
            archSet.formUnion(archs)
        }
        if archSet.isEmpty,
           let valid = string(["VALID_ARCHS", "ARCHS"], in: defaults) {
            archSet.formUnion(
                valid.split(separator: " ").map(String.init)
            )
        }

        let info = MXSDKSettingsInfo(
            canonicalName: string(
                ["CanonicalName", "canonicalName"], in: root
            ),
            displayName: string(["DisplayName", "displayName"], in: root),
            version: string(
                ["Version", "ProductVersion", "SDKVersion", "version"],
                in: root
            ),
            buildVersion: string(
                ["BuildVersion", "ProductBuildVersion", "Build"],
                in: root
            ),
            platformName: string(["PLATFORM_NAME"], in: defaults)
                ?? string(["PlatformName", "Platform"], in: root),
            defaultDeploymentTarget: string(
                ["DefaultDeploymentTarget"], in: root
            ),
            minimumDeploymentTarget: string(
                ["MinimumDeploymentTarget"], in: root
            ),
            maximumDeploymentTarget: string(
                ["MaximumDeploymentTarget"], in: root
            ),
            deploymentTargetSettingName: string(
                ["DEPLOYMENT_TARGET_SETTING_NAME"], in: defaults
            ),
            architectures: archSet.sorted(),
            isInternal: (root["IsInternal"] as? NSNumber)?.boolValue,
            supportedTargetNames: targets.keys.sorted(),
            rawKeyCount: root.count
        )
        // 一个标志字段都没有，多半不是 SDKSettings，不硬认。
        guard info.canonicalName != nil || info.version != nil
            || info.displayName != nil else {
            return nil
        }
        return info
    }
}

// MARK: - SDK 清单

/// 清单里的一条：相对路径，大小与哈希可选。
public struct MXSDKManifestEntry: Equatable, Hashable, Sendable {
    public var path: String
    public var byteCount: Int64?
    /// 小写十六进制 SHA-256；格式不对的输入会被丢弃为 nil。
    public var sha256Hex: String?

    public init(
        path: String,
        byteCount: Int64? = nil,
        sha256Hex: String? = nil
    ) {
        self.path = MXSDKManifest.normalize(path: path)
        self.byteCount = (byteCount ?? -1) >= 0 ? byteCount : nil
        self.sha256Hex = MXSDKManifest.normalizeHash(sha256Hex)
    }

    /// 所属框架名：路径里第一个 .framework 组件去后缀；
    /// 独立 .tbd 链接桩用其文件名去后缀（如 libswiftCore）。
    public var frameworkName: String? {
        for component in path.split(separator: "/") {
            if component.hasSuffix(".framework") {
                return String(component.dropLast(".framework".count))
            }
        }
        if path.hasSuffix(".tbd") {
            let base = path.split(separator: "/").last.map(String.init)
                ?? path
            return String(base.dropLast(".tbd".count))
        }
        return nil
    }

    public var isHeader: Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".h") || lower.hasSuffix(".hh")
            || lower.hasSuffix(".hpp") || lower.hasSuffix(".hxx")
    }

    public var isModule: Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".swiftmodule")
            || lower.hasSuffix(".swiftinterface")
            || lower.hasSuffix(".modulemap")
            || lower.hasSuffix("/module.modulemap")
    }

    public var isSwiftInterface: Bool {
        path.lowercased().hasSuffix(".swiftinterface")
    }
}

/// 一份 SDK 清单：可选的 SDKSettings + 文件条目。
public struct MXSDKManifest: Equatable, Sendable {
    public var label: String
    public var settings: MXSDKSettingsInfo?
    /// 按路径排序、同路径只保留最后一条。
    public var entries: [MXSDKManifestEntry]
    /// 输入里同路径重复出现的次数（被后一条覆盖）。
    public var duplicatePathCount: Int
    /// 解析时跳过的行数（空行与注释不算）。
    public var skippedLineCount: Int

    public init(
        label: String,
        settings: MXSDKSettingsInfo? = nil,
        entries: [MXSDKManifestEntry],
        skippedLineCount: Int = 0
    ) {
        self.label = label
        self.settings = settings
        var byPath: [String: MXSDKManifestEntry] = [:]
        var duplicates = 0
        for entry in entries where !entry.path.isEmpty {
            if byPath[entry.path] != nil { duplicates += 1 }
            byPath[entry.path] = entry
        }
        self.entries = byPath.values.sorted { $0.path < $1.path }
        self.duplicatePathCount = duplicates
        self.skippedLineCount = skippedLineCount
    }

    public var fileCount: Int { entries.count }
    /// 已知大小条目的字节合计；不完整时只是下限。
    public var knownByteCount: Int64 {
        entries.reduce(0) { $0 + ($1.byteCount ?? 0) }
    }
    public var sizedEntryCount: Int {
        entries.filter { $0.byteCount != nil }.count
    }
    public var hashedEntryCount: Int {
        entries.filter { $0.sha256Hex != nil }.count
    }
    public var hasCompleteSizes: Bool {
        !entries.isEmpty && sizedEntryCount == entries.count
    }
    public var frameworkNames: Set<String> {
        Set(entries.compactMap(\.frameworkName))
    }
    public var headerPaths: Set<String> {
        Set(entries.filter(\.isHeader).map(\.path))
    }
    public var modulePaths: Set<String> {
        Set(entries.filter(\.isModule).map(\.path))
    }
    public var hasSwiftInterface: Bool {
        entries.contains(where: \.isSwiftInterface)
    }

    // MARK: 路径与哈希规范化

    public static func normalize(path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("./") { result.removeFirst(2) }
        while result.hasPrefix("/") { result.removeFirst() }
        while result.contains("//") {
            result = result.replacingOccurrences(of: "//", with: "/")
        }
        while result.hasSuffix("/") && result.count > 1 {
            result.removeLast()
        }
        return result == "." ? "" : result
    }

    public static func normalizeHash(_ hash: String?) -> String? {
        guard let hash else { return nil }
        let cleaned = hash.trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard cleaned.count == 64,
              cleaned.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return cleaned
    }

    // MARK: 文本解析

    /// 自动识别：SDKSettings JSON/plist 文本，或清单文本。
    /// 两者都不是时按清单解析（可能得到空清单）。
    public static func parseAuto(label: String, text: String) -> MXSDKManifest {
        if let settings = MXSDKSettingsInfo.parse(text: text) {
            return MXSDKManifest(
                label: label, settings: settings, entries: []
            )
        }
        return parse(label: label, text: text)
    }

    /// 解析清单文本，支持：
    /// - JSON 数组 `[{"path": "...", "size": 123, "sha256": "..."}]`
    ///   或 `{"files": [...]}`（size 也可叫 byteCount/bytes，
    ///   sha256 也可叫 hash）；
    /// - 每行一条：`路径`、`路径<TAB>大小`、`路径 大小`、
    ///   `大小 路径`、`哈希  路径`（shasum 风格）、
    ///   `路径<TAB>大小<TAB>哈希` 等组合；
    /// - `#` 开头为注释，空行跳过。
    /// 路径含空格时请用 TAB 分隔，否则按最后一列大小/哈希猜。
    public static func parse(label: String, text: String) -> MXSDKManifest {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // SDKSettings 文本误粘进清单入口时认出来，不按行乱拆。
        if let settings = MXSDKSettingsInfo.parse(text: trimmed) {
            return MXSDKManifest(
                label: label, settings: settings, entries: []
            )
        }
        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{"),
           let entries = parseJSONManifest(text: trimmed) {
            return MXSDKManifest(label: label, entries: entries)
        }
        var entries: [MXSDKManifestEntry] = []
        var skipped = 0
        for rawLine in text.split(
            separator: "\n", omittingEmptySubsequences: false
        ) {
            let line = String(rawLine)
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let entry = parseLine(line) {
                entries.append(entry)
            } else {
                skipped += 1
            }
        }
        return MXSDKManifest(
            label: label, entries: entries, skippedLineCount: skipped
        )
    }

    static func parseJSONManifest(text: String) -> [MXSDKManifestEntry]? {
        guard let object = try? JSONSerialization.jsonObject(
            with: Data(text.utf8)
        ) else { return nil }
        let items: [Any]?
        if let array = object as? [Any] {
            items = array
        } else if let dict = object as? [String: Any] {
            items = (dict["files"] as? [Any])
                ?? (dict["entries"] as? [Any])
                ?? (dict["items"] as? [Any])
        } else {
            items = nil
        }
        guard let items else { return nil }
        var entries: [MXSDKManifestEntry] = []
        for item in items {
            if let path = item as? String {
                entries.append(MXSDKManifestEntry(path: path))
                continue
            }
            guard let dict = item as? [String: Any],
                  let path = (dict["path"] as? String)
                    ?? (dict["name"] as? String) else {
                continue
            }
            let size = (dict["size"] as? NSNumber)?.int64Value
                ?? (dict["byteCount"] as? NSNumber)?.int64Value
                ?? (dict["bytes"] as? NSNumber)?.int64Value
            let hash = (dict["sha256"] as? String)
                ?? (dict["hash"] as? String)
            entries.append(MXSDKManifestEntry(
                path: path, byteCount: size, sha256Hex: hash
            ))
        }
        return entries
    }

    static func parseLine(_ line: String) -> MXSDKManifestEntry? {
        func isHash(_ token: String) -> Bool {
            normalizeHash(token) != nil
        }
        func sizeValue(_ token: String) -> Int64? {
            let cleaned = token.replacingOccurrences(of: ",", with: "")
            guard !cleaned.isEmpty,
                  cleaned.allSatisfy({ $0.isNumber }) else {
                return nil
            }
            return Int64(cleaned)
        }

        // TAB 分隔：逐列分类，第一个非大小非哈希列是路径。
        if line.contains("\t") {
            var path: String?
            var size: Int64?
            var hash: String?
            for field in line.split(separator: "\t") {
                let token = field.trimmingCharacters(in: .whitespaces)
                if token.isEmpty { continue }
                if isHash(token) {
                    hash = token
                } else if let value = sizeValue(token), path != nil || size == nil {
                    // 路径本身是纯数字的极端情况不处理，按大小认。
                    if size == nil { size = value } else if path == nil {
                        path = token
                    }
                } else if path == nil {
                    path = token
                }
            }
            guard let path, !normalize(path: path).isEmpty else {
                return nil
            }
            return MXSDKManifestEntry(
                path: path, byteCount: size, sha256Hex: hash
            )
        }

        let tokens = line.split(separator: " ").map(String.init)
        guard let first = tokens.first else { return nil }
        if tokens.count == 1 {
            return MXSDKManifestEntry(path: first)
        }
        // shasum 风格：哈希在前，路径可能带前导 *。
        if isHash(first) {
            var path = tokens.dropFirst().joined(separator: " ")
            if path.hasPrefix("*") { path.removeFirst() }
            return MXSDKManifestEntry(path: path, sha256Hex: first)
        }
        var rest = tokens
        var size: Int64?
        var hash: String?
        if let last = rest.last, isHash(last) {
            hash = last
            rest.removeLast()
        }
        if let last = rest.last, rest.count > 1,
           let value = sizeValue(last) {
            size = value
            rest.removeLast()
        }
        if size == nil, let head = rest.first, rest.count > 1,
           let value = sizeValue(head) {
            size = value
            rest.removeFirst()
        }
        if hash == nil, let last = rest.last, rest.count > 1,
           isHash(last) {
            hash = last
            rest.removeLast()
        }
        let path = rest.joined(separator: " ")
        guard !normalize(path: path).isEmpty else { return nil }
        return MXSDKManifestEntry(
            path: path, byteCount: size, sha256Hex: hash
        )
    }
}

// MARK: - 对比报告

public enum MXSDKVersionDirection: String, Equatable, Sendable {
    case upgrade
    case downgrade
    case same
    case unknown

    public func title(chinese: Bool) -> String {
        switch self {
        case .upgrade: return chinese ? "升级" : "Upgrade"
        case .downgrade: return chinese ? "降级" : "Downgrade"
        case .same: return chinese ? "版本相同" : "Same version"
        case .unknown: return chinese ? "无法判断" : "Unknown"
        }
    }
}

public struct MXSDKChangedEntry: Equatable, Sendable {
    public var path: String
    public var oldByteCount: Int64?
    public var newByteCount: Int64?
    /// 两边大小都已知时才有值。
    public var sizeDelta: Int64?
    /// 两边哈希都已知时才有值；nil 表示无法用哈希判断。
    public var hashChanged: Bool?
}

public enum MXSDKCompareWarning: String, Equatable, Sendable, CaseIterable {
    case missingSettings
    case missingVersion
    case emptyManifest
    case sizesIncomplete
    case hashesIncomplete
    case noSwiftInterface
    case duplicatePaths

    public func message(chinese: Bool) -> String {
        switch self {
        case .missingSettings:
            return chinese
                ? "至少一份输入没有 SDKSettings，版本与部署目标可能缺失。"
                : "At least one side has no SDKSettings; version and "
                    + "deployment targets may be missing."
        case .missingVersion:
            return chinese
                ? "至少一份 SDKSettings 没有可解析的版本号，升降方向未知。"
                : "At least one SDKSettings has no parseable version; "
                    + "upgrade direction is unknown."
        case .emptyManifest:
            return chinese
                ? "至少一份清单没有文件条目，增删结果只反映已有输入。"
                : "At least one manifest has no file entries; add/remove "
                    + "results only reflect the given input."
        case .sizesIncomplete:
            return chinese
                ? "大小不完整：总大小变化只是已知部分的差，不是完整差值。"
                : "Sizes are incomplete: the total delta only covers "
                    + "entries with known sizes."
        case .hashesIncomplete:
            return chinese
                ? "哈希不完整：同路径同大小的文件内容是否变化无法确认，"
                    + "「未变化」只表示清单层面没看出变化。"
                : "Hashes are incomplete: same-path same-size files may "
                    + "still differ; \"unchanged\" only means the manifest "
                    + "shows no change."
        case .noSwiftInterface:
            return chinese
                ? "清单里没有 .swiftinterface，本报告不是完整的 API diff："
                    + "同名文件内部的声明与可用性变化看不出来。"
                : "No .swiftinterface in the manifests: this is not a "
                    + "complete API diff; declaration and availability "
                    + "changes inside same-named files are invisible."
        case .duplicatePaths:
            return chinese
                ? "输入里有同路径重复条目，已按最后一条为准。"
                : "Duplicate paths in the input; the last entry wins."
        }
    }
}

public struct MXSDKCompareReport: Equatable, Sendable {
    public var oldLabel: String
    public var newLabel: String
    public var oldSettings: MXSDKSettingsInfo?
    public var newSettings: MXSDKSettingsInfo?
    public var direction: MXSDKVersionDirection
    public var addedFrameworks: [String]
    public var removedFrameworks: [String]
    public var addedHeaders: [String]
    public var removedHeaders: [String]
    public var addedModules: [String]
    public var removedModules: [String]
    public var addedFileCount: Int
    public var removedFileCount: Int
    public var changedEntries: [MXSDKChangedEntry]
    /// 同路径且清单层面没看出变化的条目数（见哈希警告）。
    public var unchangedCount: Int
    public var oldFileCount: Int
    public var newFileCount: Int
    public var oldKnownByteCount: Int64
    public var newKnownByteCount: Int64
    /// 两边大小都完整时才是完整差值，否则只是已知部分差。
    public var knownSizeDelta: Int64
    public var sizesComplete: Bool
    public var warnings: [MXSDKCompareWarning]

    public var hasAnyChange: Bool {
        direction == .upgrade || direction == .downgrade
            || !addedFrameworks.isEmpty || !removedFrameworks.isEmpty
            || !addedHeaders.isEmpty || !removedHeaders.isEmpty
            || !addedModules.isEmpty || !removedModules.isEmpty
            || addedFileCount > 0 || removedFileCount > 0
            || !changedEntries.isEmpty
    }

    public func summary(chinese: Bool) -> String {
        func t(_ zh: String, _ en: String) -> String {
            chinese ? zh : en
        }
        let oldVersion = oldSettings?.version ?? "?"
        let newVersion = newSettings?.version ?? "?"
        return t(
            "\(oldLabel) \(oldVersion) → \(newLabel) \(newVersion)"
                + "（\(direction.title(chinese: true))）："
                + "框架 +\(addedFrameworks.count)/-\(removedFrameworks.count)，"
                + "头文件 +\(addedHeaders.count)/-\(removedHeaders.count)，"
                + "模块 +\(addedModules.count)/-\(removedModules.count)，"
                + "文件 +\(addedFileCount)/-\(removedFileCount)，"
                + "同路径变化 \(changedEntries.count) 个。",
            "\(oldLabel) \(oldVersion) → \(newLabel) \(newVersion) "
                + "(\(direction.title(chinese: false))): "
                + "frameworks +\(addedFrameworks.count)"
                + "/-\(removedFrameworks.count), "
                + "headers +\(addedHeaders.count)"
                + "/-\(removedHeaders.count), "
                + "modules +\(addedModules.count)"
                + "/-\(removedModules.count), "
                + "files +\(addedFileCount)/-\(removedFileCount), "
                + "\(changedEntries.count) changed in place."
        )
    }

    /// 双语 Markdown 报告。长列表截断并注明剩余数量，
    /// 不假装列全了。
    public func markdown(chinese: Bool, listLimit: Int = 100) -> String {
        func t(_ zh: String, _ en: String) -> String {
            chinese ? zh : en
        }
        func esc(_ text: String) -> String {
            text.replacingOccurrences(of: "|", with: "\\|")
        }
        func listSection(
            _ title: String, _ items: [String]
        ) -> [String] {
            var lines = ["### \(title)（\(items.count)）", ""]
            if items.isEmpty {
                lines.append(t("无。", "None."))
            } else {
                for item in items.prefix(listLimit) {
                    lines.append("- `\(esc(item))`")
                }
                if items.count > listLimit {
                    lines.append(t(
                        "- …另有 \(items.count - listLimit) 项未列出",
                        "- …and \(items.count - listLimit) more not listed"
                    ))
                }
            }
            lines.append("")
            return lines
        }
        func byteText(_ value: Int64) -> String {
            ByteCountFormatter.string(
                fromByteCount: value, countStyle: .file
            ) + " (\(value) B)"
        }
        func signedByteText(_ value: Int64) -> String {
            (value > 0 ? "+" : "") + byteText(value)
        }

        var lines: [String] = []
        lines.append(t(
            "# SDK 版本对比：\(oldLabel) → \(newLabel)",
            "# SDK version comparison: \(oldLabel) → \(newLabel)"
        ))
        lines.append("")
        lines.append(t(
            "> 只比较给定的清单与 SDKSettings 文本，不下载 SDK。"
                + "没有 .swiftinterface 解析时这不是完整的 API diff，"
                + "同名文件内部的声明变化看不出来。",
            "> Compares only the given manifests and SDKSettings text; "
                + "no SDK is downloaded. Without .swiftinterface parsing "
                + "this is not a complete API diff."
        ))
        lines.append("")
        lines.append("## " + t("概览", "Overview"))
        lines.append("")
        lines.append(summary(chinese: chinese))
        lines.append("")
        lines.append("| " + t("项目", "Item")
            + " | \(esc(oldLabel)) | \(esc(newLabel)) |")
        lines.append("| --- | --- | --- |")
        func row(_ name: String, _ old: String?, _ new: String?) {
            lines.append(
                "| \(name) | \(esc(old ?? "—")) | \(esc(new ?? "—")) |"
            )
        }
        row(t("版本", "Version"),
            oldSettings?.version, newSettings?.version)
        row(t("构建号", "Build"),
            oldSettings?.buildVersion, newSettings?.buildVersion)
        row("CanonicalName",
            oldSettings?.canonicalName, newSettings?.canonicalName)
        row(t("默认部署目标", "Default deployment target"),
            oldSettings?.defaultDeploymentTarget,
            newSettings?.defaultDeploymentTarget)
        row(t("最低部署目标", "Minimum deployment target"),
            oldSettings?.minimumDeploymentTarget,
            newSettings?.minimumDeploymentTarget)
        row(t("最高部署目标", "Maximum deployment target"),
            oldSettings?.maximumDeploymentTarget,
            newSettings?.maximumDeploymentTarget)
        row(t("架构", "Architectures"),
            oldSettings.map { $0.architectures.joined(separator: ", ") },
            newSettings.map { $0.architectures.joined(separator: ", ") })
        row(t("文件数", "Files"),
            "\(oldFileCount)", "\(newFileCount)")
        row(t("已知总大小", "Known total size"),
            byteText(oldKnownByteCount), byteText(newKnownByteCount))
        lines.append("")
        lines.append(t(
            "方向：\(direction.title(chinese: true))；"
                + "已知大小变化：\(signedByteText(knownSizeDelta))"
                + (sizesComplete ? "。" : "（大小不完整，仅已知部分）。"),
            "Direction: \(direction.title(chinese: false)); "
                + "known size delta: \(signedByteText(knownSizeDelta))"
                + (sizesComplete
                    ? "."
                    : " (sizes incomplete, known entries only).")
        ))
        lines.append("")

        lines.append("## " + t("框架增删", "Framework changes"))
        lines.append("")
        lines += listSection(
            t("新增框架", "Added frameworks"), addedFrameworks
        )
        lines += listSection(
            t("移除框架", "Removed frameworks"), removedFrameworks
        )
        lines.append("## " + t("头文件增删", "Header changes"))
        lines.append("")
        lines += listSection(
            t("新增头文件", "Added headers"), addedHeaders
        )
        lines += listSection(
            t("移除头文件", "Removed headers"), removedHeaders
        )
        lines.append("## " + t("模块增删", "Module changes"))
        lines.append("")
        lines += listSection(
            t("新增模块", "Added modules"), addedModules
        )
        lines += listSection(
            t("移除模块", "Removed modules"), removedModules
        )

        lines.append("## " + t(
            "同路径变化文件（\(changedEntries.count)）",
            "Changed in place (\(changedEntries.count))"
        ))
        lines.append("")
        if changedEntries.isEmpty {
            lines.append(t(
                "无（清单层面）。", "None at manifest level."
            ))
        } else {
            lines.append("| " + t("路径", "Path")
                + " | " + t("大小变化", "Size delta")
                + " | " + t("哈希变化", "Hash changed") + " |")
            lines.append("| --- | --- | --- |")
            for entry in changedEntries.prefix(listLimit) {
                let delta = entry.sizeDelta.map(signedByteText) ?? "—"
                let hash: String
                switch entry.hashChanged {
                case .some(true): hash = t("是", "yes")
                case .some(false): hash = t("否", "no")
                case .none: hash = t("未知", "unknown")
                }
                lines.append(
                    "| `\(esc(entry.path))` | \(delta) | \(hash) |"
                )
            }
            if changedEntries.count > listLimit {
                lines.append(t(
                    "…另有 \(changedEntries.count - listLimit) 项未列出。",
                    "…and \(changedEntries.count - listLimit) more "
                        + "not listed."
                ))
            }
        }
        lines.append("")
        lines.append(t(
            "文件增删：+\(addedFileCount) / -\(removedFileCount)；"
                + "同路径未看出变化：\(unchangedCount)。",
            "Files added/removed: +\(addedFileCount) "
                + "/ -\(removedFileCount); unchanged at manifest "
                + "level: \(unchangedCount)."
        ))
        lines.append("")

        if !warnings.isEmpty {
            lines.append("## " + t("注意事项", "Caveats"))
            lines.append("")
            for warning in warnings {
                lines.append("- " + warning.message(chinese: chinese))
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

public enum MXSDKVersionComparer {
    public static func compare(
        old: MXSDKManifest, new: MXSDKManifest
    ) -> MXSDKCompareReport {
        let direction = versionDirection(
            old: old.settings?.version, new: new.settings?.version
        )
        let oldByPath = Dictionary(
            uniqueKeysWithValues: old.entries.map { ($0.path, $0) }
        )
        let newByPath = Dictionary(
            uniqueKeysWithValues: new.entries.map { ($0.path, $0) }
        )
        let addedPaths = Set(newByPath.keys).subtracting(oldByPath.keys)
        let removedPaths = Set(oldByPath.keys).subtracting(newByPath.keys)

        var changed: [MXSDKChangedEntry] = []
        var unchanged = 0
        for path in Set(oldByPath.keys).intersection(newByPath.keys)
            .sorted() {
            guard let oldEntry = oldByPath[path],
                  let newEntry = newByPath[path] else { continue }
            let sizeDelta: Int64?
            if let oldSize = oldEntry.byteCount,
               let newSize = newEntry.byteCount {
                sizeDelta = newSize - oldSize
            } else {
                sizeDelta = nil
            }
            let hashChanged: Bool?
            if let oldHash = oldEntry.sha256Hex,
               let newHash = newEntry.sha256Hex {
                hashChanged = oldHash != newHash
            } else {
                hashChanged = nil
            }
            if (sizeDelta ?? 0) != 0 || hashChanged == true {
                changed.append(MXSDKChangedEntry(
                    path: path,
                    oldByteCount: oldEntry.byteCount,
                    newByteCount: newEntry.byteCount,
                    sizeDelta: sizeDelta,
                    hashChanged: hashChanged
                ))
            } else {
                unchanged += 1
            }
        }

        var warnings: [MXSDKCompareWarning] = []
        if old.settings == nil || new.settings == nil {
            warnings.append(.missingSettings)
        } else if direction == .unknown {
            warnings.append(.missingVersion)
        }
        if old.entries.isEmpty || new.entries.isEmpty {
            warnings.append(.emptyManifest)
        }
        let sizesComplete = old.hasCompleteSizes && new.hasCompleteSizes
        if !old.entries.isEmpty, !new.entries.isEmpty, !sizesComplete {
            warnings.append(.sizesIncomplete)
        }
        let hashesComplete = !old.entries.isEmpty
            && !new.entries.isEmpty
            && old.hashedEntryCount == old.entries.count
            && new.hashedEntryCount == new.entries.count
        if !old.entries.isEmpty, !new.entries.isEmpty, !hashesComplete {
            warnings.append(.hashesIncomplete)
        }
        if !old.hasSwiftInterface && !new.hasSwiftInterface {
            warnings.append(.noSwiftInterface)
        }
        if old.duplicatePathCount > 0 || new.duplicatePathCount > 0 {
            warnings.append(.duplicatePaths)
        }

        return MXSDKCompareReport(
            oldLabel: old.label,
            newLabel: new.label,
            oldSettings: old.settings,
            newSettings: new.settings,
            direction: direction,
            addedFrameworks: new.frameworkNames
                .subtracting(old.frameworkNames).sorted(),
            removedFrameworks: old.frameworkNames
                .subtracting(new.frameworkNames).sorted(),
            addedHeaders: new.headerPaths
                .subtracting(old.headerPaths).sorted(),
            removedHeaders: old.headerPaths
                .subtracting(new.headerPaths).sorted(),
            addedModules: new.modulePaths
                .subtracting(old.modulePaths).sorted(),
            removedModules: old.modulePaths
                .subtracting(new.modulePaths).sorted(),
            addedFileCount: addedPaths.count,
            removedFileCount: removedPaths.count,
            changedEntries: changed,
            unchangedCount: unchanged,
            oldFileCount: old.fileCount,
            newFileCount: new.fileCount,
            oldKnownByteCount: old.knownByteCount,
            newKnownByteCount: new.knownByteCount,
            knownSizeDelta: new.knownByteCount - old.knownByteCount,
            sizesComplete: sizesComplete,
            warnings: warnings
        )
    }

    /// 版本号可解析才判断方向；缺失或格式怪异一律 unknown，
    /// 不按字符串大小硬猜。
    static func versionDirection(
        old: String?, new: String?
    ) -> MXSDKVersionDirection {
        guard let old, let new,
              ArchiveVersion.isValid(old),
              ArchiveVersion.isValid(new) else {
            return .unknown
        }
        switch ArchiveVersion.compare(old, new) {
        case ..<0: return .upgrade
        case 1...: return .downgrade
        default: return .same
        }
    }
}

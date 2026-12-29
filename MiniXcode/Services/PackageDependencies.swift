import Foundation

// MARK: - SPM 包依赖模型

/// Swift Package Manager 依赖的版本规则，对应 Xcode「Add Package
/// Dependencies」里的 Dependency Rule 与 Package.swift 的
/// `.package(url:...)` 各种写法。
// Hashable 显式声明：PackageRequirement 声明 Hashable 且以本枚举为
// 存储属性、PackageSchemeView 又用 ForEach(id: \.self) 遍历 allCases，
// 不靠无关联值枚举的自动 Hashable 隐式满足。
public enum PackageRequirementKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case upToNextMajor
    case upToNextMinor
    case exact
    case range
    case branch
    case revision

    public var displayName: String {
        switch self {
        case .upToNextMajor: return "Up to Next Major"
        case .upToNextMinor: return "Up to Next Minor"
        case .exact: return "Exact Version"
        case .range: return "Version Range"
        case .branch: return "Branch"
        case .revision: return "Revision"
        }
    }
}

/// 一条版本规则。字段按 kind 取用：
/// - upToNextMajor / upToNextMinor / exact：`version`
/// - range：`version`（下限，含）+ `upperVersion`（上限，不含）
/// - branch：`branch`；revision：`revision`
public struct PackageRequirement: Codable, Equatable, Hashable, Sendable {
    public var kind: PackageRequirementKind
    public var version: String
    public var upperVersion: String
    public var branch: String
    public var revision: String

    public init(
        kind: PackageRequirementKind = .upToNextMajor,
        version: String = "",
        upperVersion: String = "",
        branch: String = "",
        revision: String = ""
    ) {
        self.kind = kind
        self.version = version
        self.upperVersion = upperVersion
        self.branch = branch
        self.revision = revision
    }

    public static func upToNextMajor(from version: String) -> PackageRequirement {
        PackageRequirement(kind: .upToNextMajor, version: version)
    }

    /// 列表里展示的一行说明，如「1.2.3 起（< 2.0.0）」。
    public var displayText: String {
        switch kind {
        case .upToNextMajor:
            if let upper = Self.nextMajor(of: version) {
                return "\(version) 起（< \(upper)）"
            }
            return "\(version) 起"
        case .upToNextMinor:
            if let upper = Self.nextMinor(of: version) {
                return "\(version) 起（< \(upper)）"
            }
            return "\(version) 起"
        case .exact:
            return "精确 \(version)"
        case .range:
            return "\(version) ..< \(upperVersion)"
        case .branch:
            return "分支 \(branch)"
        case .revision:
            return "修订 \(revision)"
        }
    }

    /// Package.swift 里 `.package(url: ..., <这里>)` 的参数文本。
    public var manifestArgument: String {
        switch kind {
        case .upToNextMajor:
            return "from: \"\(Self.escaped(version))\""
        case .upToNextMinor:
            return ".upToNextMinor(from: \"\(Self.escaped(version))\")"
        case .exact:
            return "exact: \"\(Self.escaped(version))\""
        case .range:
            return "\"\(Self.escaped(version))\"..<\"\(Self.escaped(upperVersion))\""
        case .branch:
            return "branch: \"\(Self.escaped(branch))\""
        case .revision:
            return "revision: \"\(Self.escaped(revision))\""
        }
    }

    public func validationIssues() -> [String] {
        var issues: [String] = []
        switch kind {
        case .upToNextMajor, .upToNextMinor, .exact:
            if !Self.isValidVersion(version) {
                issues.append("版本号不合法：\(version.isEmpty ? "（空）" : version)"
                    + "，应为语义化版本，如 1.2.3")
            }
        case .range:
            if !Self.isValidVersion(version) {
                issues.append("范围下限不合法：\(version.isEmpty ? "（空）" : version)")
            }
            if !Self.isValidVersion(upperVersion) {
                issues.append("范围上限不合法：\(upperVersion.isEmpty ? "（空）" : upperVersion)")
            }
            if Self.isValidVersion(version), Self.isValidVersion(upperVersion),
               Self.compareVersions(version, upperVersion) >= 0 {
                issues.append("版本范围下限必须小于上限（\(version) ..< \(upperVersion)）")
            }
        case .branch:
            if branch.trimmingCharacters(in: .whitespaces).isEmpty {
                issues.append("分支名不能为空")
            } else if branch.contains(where: { $0.isWhitespace }) {
                issues.append("分支名不能含空格：\(branch)")
            }
        case .revision:
            let trimmed = revision.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                issues.append("修订号（commit）不能为空")
            } else if trimmed.contains(where: { $0.isWhitespace }) {
                issues.append("修订号不能含空格：\(revision)")
            }
        }
        return issues
    }

    // MARK: 版本工具

    /// 语义化版本：1~3 段数字，可带 -预发布 / +构建元数据。
    public static func isValidVersion(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let pattern = #"^\d+(\.\d+){0,2}(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    /// 数字核心段（缺段补 0）；不合法返回 nil。
    public static func versionComponents(_ value: String) -> [Int]? {
        guard isValidVersion(value) else { return nil }
        let core = value.trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: { $0 == "-" || $0 == "+" })
            .first.map(String.init) ?? ""
        var parts = core.split(separator: ".").compactMap { Int($0) }
        while parts.count < 3 { parts.append(0) }
        return parts
    }

    /// 只比数字核心段（预发布段不参与范围上下限判断）。
    public static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = versionComponents(lhs) ?? [0, 0, 0]
        let b = versionComponents(rhs) ?? [0, 0, 0]
        for index in 0..<3 where a[index] != b[index] {
            return a[index] < b[index] ? -1 : 1
        }
        return 0
    }

    public static func nextMajor(of version: String) -> String? {
        guard let parts = versionComponents(version) else { return nil }
        return "\(parts[0] + 1).0.0"
    }

    public static func nextMinor(of version: String) -> String? {
        guard let parts = versionComponents(version) else { return nil }
        return "\(parts[0]).\(parts[1] + 1).0"
    }

    static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// 一个远程 SPM 包依赖。`products` 是要链接进 App 的 product 名
/// （Xcode 添加包时勾选的那些）；为空表示还没指定，界面会提醒，
/// 生成的清单片段里也不会替用户编造 product 名。
public struct SPMPackageDependency: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var url: String
    public var requirement: PackageRequirement
    public var products: [String]

    public init(
        id: UUID = UUID(),
        url: String,
        requirement: PackageRequirement,
        products: [String] = []
    ) {
        self.id = id
        self.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        self.requirement = requirement
        self.products = Self.normalizedProducts(products)
    }

    /// 包名：URL 最后一段去掉 .git，如 swift-collections。
    public var name: String {
        Self.packageName(fromURL: url)
    }

    /// 去重身份：与 scheme 无关的 host/path 小写形式，
    /// https://github.com/A/B.git 与 git@github.com:a/b 视为同一个包。
    public var identity: String {
        Self.identity(fromURL: url)
    }

    public func validationIssues() -> [String] {
        var issues: [String] = []
        if let urlIssue = Self.urlValidationIssue(url) {
            issues.append(urlIssue)
        }
        issues.append(contentsOf: requirement.validationIssues())
        for product in products where !Self.isValidProductName(product) {
            issues.append("Product 名不合法：\(product)"
                + "（只能含字母、数字、-、_、.）")
        }
        return issues
    }

    public var isValid: Bool { validationIssues().isEmpty }

    // MARK: URL 工具

    public static func packageName(fromURL url: String) -> String {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix(".git") { text.removeLast(4) }
        let last = text.split(whereSeparator: { $0 == "/" || $0 == ":" })
            .last.map(String.init) ?? ""
        return last.isEmpty ? text : last
    }

    public static func identity(fromURL url: String) -> String {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        for prefix in ["https://", "http://", "ssh://", "git://"] {
            if text.hasPrefix(prefix) {
                text.removeFirst(prefix.count)
                break
            }
        }
        if text.hasPrefix("git@") {
            text.removeFirst(4)
            // git@host:owner/repo → host/owner/repo
            if let colon = text.firstIndex(of: ":") {
                text.replaceSubrange(colon...colon, with: "/")
            }
        }
        // ssh://git@host/... 去掉用户信息段
        if let at = text.firstIndex(of: "@"),
           let slash = text.firstIndex(of: "/"), at < slash {
            text = String(text[text.index(after: at)...])
        }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix(".git") { text.removeLast(4) }
        return text
    }

    /// nil 表示合法。接受 https/http/ssh/git 与 git@host:path 两种形态，
    /// 与 Xcode 添加包时接受的地址一致；本地路径包暂不支持，明说。
    public static func urlValidationIssue(_ url: String) -> String? {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "包地址不能为空" }
        if text.contains(where: { $0.isWhitespace }) {
            return "包地址不能含空格：\(text)"
        }
        if text.hasPrefix("/") || text.hasPrefix(".") || text.hasPrefix("~") {
            return "暂不支持本地路径包，只支持远程仓库地址（https://… 或 git@…）"
        }
        let identity = identity(fromURL: text)
        let parts = identity.split(separator: "/").map(String.init)
        let hasKnownScheme = ["https://", "http://", "ssh://", "git://"]
            .contains(where: { text.lowercased().hasPrefix($0) })
            || text.lowercased().hasPrefix("git@")
        guard hasKnownScheme else {
            return "包地址应以 https:// 或 git@ 开头，如 https://github.com/apple/swift-collections"
        }
        guard parts.count >= 2, let host = parts.first,
              host.contains(".") || host == "localhost",
              parts.dropFirst().allSatisfy({ !$0.isEmpty }) else {
            return "包地址不完整，应包含主机与仓库路径，如 https://github.com/apple/swift-collections"
        }
        return nil
    }

    public static func isValidProductName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
        }
    }

    /// 逗号/空格/换行分隔的输入 → 去重保序的 product 名列表。
    public static func parseProducts(_ text: String) -> [String] {
        normalizedProducts(
            text.split(whereSeparator: {
                $0 == "," || $0 == "，" || $0.isWhitespace
            }).map(String.init)
        )
    }

    public static func normalizedProducts(_ products: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for product in products {
            let trimmed = product.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            result.append(trimmed)
        }
        return result
    }
}

public enum PackageDependencyError: Error, Equatable, LocalizedError {
    case invalid([String])
    case duplicate(name: String)
    case notFound

    public var errorDescription: String? {
        switch self {
        case .invalid(let issues):
            return issues.joined(separator: "\n")
        case .duplicate(let name):
            return "已经添加过这个包：\(name)"
        case .notFound:
            return "找不到这个包依赖"
        }
    }
}

// MARK: - Package.swift 解析 / 生成

/// 从项目里现有的 Package.swift 真解析 `.package(...)` 依赖
/// （GitHub 导入的仓库常带），供一键导入依赖列表。
/// 注释/字符串里的假 `.package(` 不算（走 SwiftSourceMask 定位，
/// 再回原文同偏移取参数）。本地 path 包与认不出的写法如实计数，
/// 不静默吞掉。
public enum PackageManifestParser {
    public struct Result: Equatable {
        public var dependencies: [SPMPackageDependency] = []
        /// `.package(path:)` 本地包个数（暂不支持导入）。
        public var localPathCount = 0
        /// 认不出版本规则的 `.package(...)` 个数。
        public var unparsedCount = 0
    }

    public static func parse(_ source: String) -> Result {
        var result = Result()
        let masked = SwiftSourceMask.mask(source)
        let nsMasked = masked as NSString
        let nsSource = source as NSString

        // 先收集 .product(name:package:) 以便关联到对应包。
        var productsByPackage: [String: [String]] = [:]
        for call in calls(named: ".product", masked: nsMasked) {
            let text = nsSource.substring(with: call)
            guard let product = labeledString("name", in: text),
                  let package = labeledString("package", in: text)
            else { continue }
            productsByPackage[package.lowercased(), default: []]
                .append(product)
        }

        var seenIdentities: Set<String> = []
        for call in calls(named: ".package", masked: nsMasked) {
            let text = nsSource.substring(with: call)
            if labeledString("path", in: text) != nil {
                result.localPathCount += 1
                continue
            }
            guard let url = labeledString("url", in: text),
                  let requirement = requirement(in: text, maskedText: nsMasked.substring(with: call))
            else {
                result.unparsedCount += 1
                continue
            }
            var dependency = SPMPackageDependency(
                url: url, requirement: requirement
            )
            // product 关联：package: 写的是包名（或 identity 最后一段）。
            let keys = [dependency.name.lowercased(), dependency.identity]
            for key in keys {
                if let products = productsByPackage[key] {
                    dependency.products = SPMPackageDependency
                        .normalizedProducts(dependency.products + products)
                }
            }
            guard dependency.isValid else {
                result.unparsedCount += 1
                continue
            }
            guard !seenIdentities.contains(dependency.identity) else {
                continue
            }
            seenIdentities.insert(dependency.identity)
            result.dependencies.append(dependency)
        }
        return result
    }

    /// 生成可粘贴进 Package.swift 的清单片段：dependencies 数组 +
    /// target 里要链接的 product。没指定 product 的包只出现在
    /// dependencies 里并加注释提醒，不编造 product 名。
    public static func manifestSnippet(
        for dependencies: [SPMPackageDependency]
    ) -> String {
        guard !dependencies.isEmpty else {
            return "// 还没有包依赖"
        }
        var lines: [String] = ["dependencies: ["]
        for dependency in dependencies {
            lines.append(
                "    .package(url: \"\(PackageRequirement.escaped(dependency.url))\", "
                    + "\(dependency.requirement.manifestArgument)),"
            )
        }
        lines.append("],")
        lines.append("")
        lines.append("// target 的 dependencies 里链接要用的 product：")
        var hasProduct = false
        for dependency in dependencies {
            if dependency.products.isEmpty {
                lines.append(
                    "// \(dependency.name)：尚未指定要链接的 product"
                )
            }
            for product in dependency.products {
                hasProduct = true
                lines.append(
                    ".product(name: \"\(PackageRequirement.escaped(product))\", "
                        + "package: \"\(PackageRequirement.escaped(dependency.name))\"),"
                )
            }
        }
        if !hasProduct {
            lines.append("// （给包填上 product 名后这里会生成 .product(...) 行）")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: 内部解析

    /// 在遮罩文本里找 `name(` 并按括号配平返回整段调用的范围。
    /// 遮罩后字符串内容是空格，括号不会被字符串里的假括号干扰。
    private static func calls(
        named name: String, masked: NSString
    ) -> [NSRange] {
        var ranges: [NSRange] = []
        var searchFrom = 0
        while searchFrom < masked.length {
            let found = masked.range(
                of: name,
                range: NSRange(location: searchFrom,
                               length: masked.length - searchFrom)
            )
            guard found.location != NSNotFound else { break }
            var index = found.location + found.length
            // 跳过空白找 '('；找不到说明是 .packageDescription 之类，跳过。
            while index < masked.length,
                  masked.character(at: index) == 0x20
                    || masked.character(at: index) == 0x0A
                    || masked.character(at: index) == 0x09 {
                index += 1
            }
            guard index < masked.length,
                  masked.character(at: index) == 0x28 else { // (
                searchFrom = found.location + found.length
                continue
            }
            var depth = 0
            var end = index
            while end < masked.length {
                let unit = masked.character(at: end)
                if unit == 0x28 { depth += 1 }
                if unit == 0x29 {
                    depth -= 1
                    if depth == 0 { break }
                }
                end += 1
            }
            guard depth == 0, end < masked.length else { break }
            ranges.append(NSRange(
                location: found.location,
                length: end - found.location + 1
            ))
            searchFrom = end + 1
        }
        return ranges
    }

    private static func labeledString(
        _ label: String, in text: String
    ) -> String? {
        let pattern = "\\b\(label)\\s*:\\s*\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                  in: text,
                  range: NSRange(text.startIndex..., in: text)
              ),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    private static func requirement(
        in text: String, maskedText: String
    ) -> PackageRequirement? {
        if let branch = labeledString("branch", in: text) {
            return PackageRequirement(kind: .branch, branch: branch)
        }
        if let revision = labeledString("revision", in: text) {
            return PackageRequirement(kind: .revision, revision: revision)
        }
        if let exact = labeledString("exact", in: text) {
            return PackageRequirement(kind: .exact, version: exact)
        }
        // "1.0.0"..<"2.0.0" 或 .range(from: "1.0.0", to: "2.0.0")
        if let range = versionRange(in: text) {
            return range
        }
        if let from = labeledString("from", in: text) {
            if maskedText.contains("upToNextMinor") {
                return PackageRequirement(kind: .upToNextMinor, version: from)
            }
            // from: 与 .upToNextMajor(from:) 等价。
            return PackageRequirement(kind: .upToNextMajor, version: from)
        }
        return nil
    }

    private static func versionRange(in text: String) -> PackageRequirement? {
        let patterns = [
            #""([^"]+)"\s*\.\.<\s*"([^"]+)""#,
            #"\.range\s*\(\s*from\s*:\s*"([^"]+)"\s*,\s*to\s*:\s*"([^"]+)""#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(
                      in: text,
                      range: NSRange(text.startIndex..., in: text)
                  ),
                  let lower = Range(match.range(at: 1), in: text),
                  let upper = Range(match.range(at: 2), in: text)
            else { continue }
            return PackageRequirement(
                kind: .range,
                version: String(text[lower]),
                upperVersion: String(text[upper])
            )
        }
        return nil
    }
}

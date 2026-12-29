import Foundation

// MARK: - Test Plan (.xctestplan) 编辑器纯逻辑（UI 在 TestPlanView）
//
// 诚实边界（界面里也明说）：
// - MiniXcode 本地没有编译器/测试运行后端，Test Plan 在这里
//   只能编辑、校验、导入导出，**不能真跑**。sanitizer、
//   code coverage、超时、重复、随机顺序等字段只是按官方
//   .xctestplan JSON 写出，要在真 Xcode / xcodebuild /
//   GitHub Actions 上才生效；本机不产生假的运行结果。
// - 字段是官方格式的**子集**：configurations、testTargets、
//   defaultOptions 以及 options 里的 codeCoverage /
//   codeCoverageTargets、language / region、
//   commandLineArgumentEntries、environmentVariableEntries、
//   targetForVariableExpansion、address/thread/undefined-
//   behavior sanitizer、mainThreadChecker、
//   performanceAntipatternChecker、testExecutionOrdering、
//   testRepetitionMode / maximumTestRepetitions、
//   testTimeoutsEnabled 与两个 executionTimeAllowance、
//   preferredScreenCaptureFormat、system/userAttachment-
//   Lifetime。子集之外的官方字段（模拟位置、诊断收集、
//   新版 Xcode 新增项等）解析时原样存进 extra、导出时
//   原样写回，不会因为在这里打开过就丢字段；但界面里
//   改不了它们，要改请回 Xcode 或直接改 JSON 再导入。
// - testTargets[].target.identifier 是真 Xcode 工程里的
//   target 标识，MiniXcode 项目没有 .xcodeproj、编不出来：
//   新建计划时只写 name + containerPath 并在校验里警告，
//   导入 Xcode 后可能需要重新选一次 target。导入的计划
//   里已有的 identifier 会原样保留。
// - 与已发现测试的映射是纯逻辑推断：MiniXcode 发现的
//   用例没有真 target 归属，靠文件路径推断
//   （…/XxxTests/… 目录名、单 target 时全部归它），
//   推断不出的列为「未归属」，不假装对得上。

// MARK: - 未知字段保留

/// 任意 JSON 值，专用来原样保留子集之外的官方字段。
public enum MXJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([MXJSONValue])
    case object([String: MXJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([MXJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode(
            [String: MXJSONValue].self
        ) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .number(let value):
            // 整数写回整数形态（version: 1 不要变成 1.0）。
            if value == value.rounded(),
               abs(value) < 9_007_199_254_740_992 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }
}

private struct MXDynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(_ stringValue: String) { self.stringValue = stringValue }
}

/// 从解码容器里把已知键之外的字段原样收进 extra。
private func mxDecodeExtra(
    from decoder: Decoder, knownKeys: Set<String>
) throws -> [String: MXJSONValue] {
    let container = try decoder.container(
        keyedBy: MXDynamicCodingKey.self
    )
    var extra: [String: MXJSONValue] = [:]
    for key in container.allKeys where !knownKeys.contains(key.stringValue) {
        extra[key.stringValue] = try container.decode(
            MXJSONValue.self, forKey: key
        )
    }
    return extra
}

/// 先写 extra 再写已知字段：同名时已知字段（用户刚改的）赢。
private func mxEncodeExtra(
    _ extra: [String: MXJSONValue], to encoder: Encoder
) throws {
    var container = encoder.container(keyedBy: MXDynamicCodingKey.self)
    for (key, value) in extra {
        try container.encode(value, forKey: MXDynamicCodingKey(key))
    }
}

// MARK: - 枚举字段（未知取值原样保留）

/// 执行顺序。官方文件里随机顺序写 "random"；字母顺序
/// 通常直接省略该字段，这里仍能解析/写回 "alphabetical"，
/// 界面选字母顺序时写 nil（省略），与 Xcode 习惯一致。
public enum MXTestExecutionOrdering: Codable, Equatable, Hashable, Sendable {
    case alphabetical
    case random
    case unknown(String)

    public var rawValue: String {
        switch self {
        case .alphabetical: return "alphabetical"
        case .random: return "random"
        case .unknown(let value): return value
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "alphabetical": self = .alphabetical
        case "random": self = .random
        default: self = .unknown(rawValue)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .alphabetical:
            return chinese ? "字母顺序" : "Alphabetical"
        case .random:
            return chinese ? "随机顺序" : "Random"
        case .unknown(let value):
            return chinese ? "未知取值：\(value)" : "Unknown: \(value)"
        }
    }
}

/// 测试重复模式（官方取值）。
public enum MXTestRepetitionMode: Codable, Equatable, Hashable, Sendable {
    case retryOnFailure
    case untilFailure
    case fixedRepetitions
    case unknown(String)

    public var rawValue: String {
        switch self {
        case .retryOnFailure: return "retryOnFailure"
        case .untilFailure: return "untilFailure"
        case .fixedRepetitions: return "fixedRepetitions"
        case .unknown(let value): return value
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "retryOnFailure": self = .retryOnFailure
        case "untilFailure": self = .untilFailure
        case "fixedRepetitions": self = .fixedRepetitions
        default: self = .unknown(rawValue)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .retryOnFailure:
            return chinese ? "失败才重试" : "Retry on Failure"
        case .untilFailure:
            return chinese ? "跑到失败为止" : "Until Failure"
        case .fixedRepetitions:
            return chinese ? "固定重复次数" : "Fixed Repetitions"
        case .unknown(let value):
            return chinese ? "未知取值：\(value)" : "Unknown: \(value)"
        }
    }
}

/// 附件保留时长（官方取值）。
public enum MXAttachmentLifetime: Codable, Equatable, Hashable, Sendable {
    case keepAlways
    case deleteOnSuccess
    case keepNever
    case unknown(String)

    public var rawValue: String {
        switch self {
        case .keepAlways: return "keepAlways"
        case .deleteOnSuccess: return "deleteOnSuccess"
        case .keepNever: return "keepNever"
        case .unknown(let value): return value
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "keepAlways": self = .keepAlways
        case "deleteOnSuccess": self = .deleteOnSuccess
        case "keepNever": self = .keepNever
        default: self = .unknown(rawValue)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .keepAlways:
            return chinese ? "总是保留" : "Keep Always"
        case .deleteOnSuccess:
            return chinese ? "通过则删除" : "Delete on Success"
        case .keepNever:
            return chinese ? "从不保留" : "Keep Never"
        case .unknown(let value):
            return chinese ? "未知取值：\(value)" : "Unknown: \(value)"
        }
    }
}

/// 自动截屏格式（官方取值子集，未知原样保留）。
public enum MXScreenCaptureFormat: Codable, Equatable, Hashable, Sendable {
    case screenshot
    case video
    case unknown(String)

    public var rawValue: String {
        switch self {
        case .screenshot: return "screenshot"
        case .video: return "video"
        case .unknown(let value): return value
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "screenshot": self = .screenshot
        case "video": self = .video
        default: self = .unknown(rawValue)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .screenshot:
            return chinese ? "截图" : "Screenshot"
        case .video:
            return chinese ? "录屏" : "Video"
        case .unknown(let value):
            return chinese ? "未知取值：\(value)" : "Unknown: \(value)"
        }
    }
}

// MARK: - 条目模型

/// 一条启动参数（commandLineArgumentEntries 的一项）。
/// enabled 省略 = 启用（官方写法）；本地 id 只给界面列表用，
/// 不进 JSON、也不参与相等比较。
public struct MXTestPlanArgumentEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var argument: String
    public var enabled: Bool?
    public var extra: [String: MXJSONValue]

    public init(
        argument: String,
        enabled: Bool? = nil,
        extra: [String: MXJSONValue] = [:]
    ) {
        self.id = UUID()
        self.argument = argument
        self.enabled = enabled
        self.extra = extra
    }

    public var isEnabled: Bool { enabled ?? true }

    public static func == (
        lhs: MXTestPlanArgumentEntry, rhs: MXTestPlanArgumentEntry
    ) -> Bool {
        lhs.argument == rhs.argument
            && lhs.enabled == rhs.enabled
            && lhs.extra == rhs.extra
    }

    private enum CodingKeys: String, CodingKey {
        case argument, enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        argument = try container.decodeIfPresent(
            String.self, forKey: .argument
        ) ?? ""
        enabled = try container.decodeIfPresent(
            Bool.self, forKey: .enabled
        )
        extra = try mxDecodeExtra(
            from: decoder, knownKeys: ["argument", "enabled"]
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(argument, forKey: .argument)
        try container.encodeIfPresent(enabled, forKey: .enabled)
    }
}

/// 一条环境变量（environmentVariableEntries 的一项）。
public struct MXTestPlanEnvironmentEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var key: String
    public var value: String
    public var enabled: Bool?
    public var extra: [String: MXJSONValue]

    public init(
        key: String,
        value: String,
        enabled: Bool? = nil,
        extra: [String: MXJSONValue] = [:]
    ) {
        self.id = UUID()
        self.key = key
        self.value = value
        self.enabled = enabled
        self.extra = extra
    }

    public var isEnabled: Bool { enabled ?? true }

    public static func == (
        lhs: MXTestPlanEnvironmentEntry,
        rhs: MXTestPlanEnvironmentEntry
    ) -> Bool {
        lhs.key == rhs.key && lhs.value == rhs.value
            && lhs.enabled == rhs.enabled && lhs.extra == rhs.extra
    }

    private enum CodingKeys: String, CodingKey {
        case key, value, enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        key = try container.decodeIfPresent(
            String.self, forKey: .key
        ) ?? ""
        value = try container.decodeIfPresent(
            String.self, forKey: .value
        ) ?? ""
        enabled = try container.decodeIfPresent(
            Bool.self, forKey: .enabled
        )
        extra = try mxDecodeExtra(
            from: decoder, knownKeys: ["key", "value", "enabled"]
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(value, forKey: .value)
        try container.encodeIfPresent(enabled, forKey: .enabled)
    }
}

/// 对一个 target 的引用（testTargets[].target、
/// codeCoverageTargets[]、targetForVariableExpansion 共用）。
public struct MXTestPlanTargetRef: Identifiable, Codable, Equatable, Sendable {
    public var name: String
    /// 如 "container:MyApp.xcodeproj"。
    public var containerPath: String?
    /// 真 Xcode 工程里的 target 标识；MiniXcode 新建时没有。
    public var identifier: String?
    /// 如 "com.apple.product-type.application"。
    public var productType: String?
    public var extra: [String: MXJSONValue]

    public var id: String {
        "\(containerPath ?? "")|\(identifier ?? "")|\(name)"
    }

    public init(
        name: String,
        containerPath: String? = nil,
        identifier: String? = nil,
        productType: String? = nil,
        extra: [String: MXJSONValue] = [:]
    ) {
        self.name = name
        self.containerPath = containerPath
        self.identifier = identifier
        self.productType = productType
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case name, containerPath, identifier, productType
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(
            String.self, forKey: .name
        ) ?? ""
        containerPath = try container.decodeIfPresent(
            String.self, forKey: .containerPath
        )
        identifier = try container.decodeIfPresent(
            String.self, forKey: .identifier
        )
        productType = try container.decodeIfPresent(
            String.self, forKey: .productType
        )
        extra = try mxDecodeExtra(
            from: decoder,
            knownKeys: ["name", "containerPath", "identifier", "productType"]
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(containerPath, forKey: .containerPath)
        try container.encodeIfPresent(identifier, forKey: .identifier)
        try container.encodeIfPresent(productType, forKey: .productType)
    }
}

// MARK: - options（defaultOptions 与每个 configuration 共用）

/// 一组测试选项。全部可选：nil = 没写这个字段
/// （configuration 里即继承 Shared Settings / defaultOptions）。
public struct MXTestPlanOptions: Codable, Equatable, Sendable {
    public var codeCoverage: Bool?
    public var codeCoverageTargets: [MXTestPlanTargetRef]?
    public var language: String?
    public var region: String?
    public var commandLineArgumentEntries: [MXTestPlanArgumentEntry]?
    public var environmentVariableEntries: [MXTestPlanEnvironmentEntry]?
    public var targetForVariableExpansion: MXTestPlanTargetRef?
    public var addressSanitizerEnabled: Bool?
    public var threadSanitizerEnabled: Bool?
    public var undefinedBehaviorSanitizerEnabled: Bool?
    public var mainThreadCheckerEnabled: Bool?
    public var performanceAntipatternCheckerEnabled: Bool?
    public var testExecutionOrdering: MXTestExecutionOrdering?
    public var testRepetitionMode: MXTestRepetitionMode?
    public var maximumTestRepetitions: Int?
    public var testTimeoutsEnabled: Bool?
    /// 单个测试默认时限（秒，Xcode 向上取整到分钟）。
    public var defaultTestExecutionTimeAllowance: Int?
    /// 单个测试时限上限（秒）。
    public var maximumTestExecutionTimeAllowance: Int?
    public var preferredScreenCaptureFormat: MXScreenCaptureFormat?
    public var systemAttachmentLifetime: MXAttachmentLifetime?
    public var userAttachmentLifetime: MXAttachmentLifetime?
    /// 子集之外的官方字段，原样保留。
    public var extra: [String: MXJSONValue]

    public init(extra: [String: MXJSONValue] = [:]) {
        self.extra = extra
    }

    public static let knownKeys: Set<String> = [
        "codeCoverage", "codeCoverageTargets", "language", "region",
        "commandLineArgumentEntries", "environmentVariableEntries",
        "targetForVariableExpansion", "addressSanitizerEnabled",
        "threadSanitizerEnabled", "undefinedBehaviorSanitizerEnabled",
        "mainThreadCheckerEnabled",
        "performanceAntipatternCheckerEnabled",
        "testExecutionOrdering", "testRepetitionMode",
        "maximumTestRepetitions", "testTimeoutsEnabled",
        "defaultTestExecutionTimeAllowance",
        "maximumTestExecutionTimeAllowance",
        "preferredScreenCaptureFormat", "systemAttachmentLifetime",
        "userAttachmentLifetime",
    ]

    private enum CodingKeys: String, CodingKey {
        case codeCoverage, codeCoverageTargets, language, region
        case commandLineArgumentEntries, environmentVariableEntries
        case targetForVariableExpansion, addressSanitizerEnabled
        case threadSanitizerEnabled, undefinedBehaviorSanitizerEnabled
        case mainThreadCheckerEnabled
        case performanceAntipatternCheckerEnabled
        case testExecutionOrdering, testRepetitionMode
        case maximumTestRepetitions, testTimeoutsEnabled
        case defaultTestExecutionTimeAllowance
        case maximumTestExecutionTimeAllowance
        case preferredScreenCaptureFormat, systemAttachmentLifetime
        case userAttachmentLifetime
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        codeCoverage = try container.decodeIfPresent(
            Bool.self, forKey: .codeCoverage
        )
        codeCoverageTargets = try container.decodeIfPresent(
            [MXTestPlanTargetRef].self, forKey: .codeCoverageTargets
        )
        language = try container.decodeIfPresent(
            String.self, forKey: .language
        )
        region = try container.decodeIfPresent(
            String.self, forKey: .region
        )
        commandLineArgumentEntries = try container.decodeIfPresent(
            [MXTestPlanArgumentEntry].self,
            forKey: .commandLineArgumentEntries
        )
        environmentVariableEntries = try container.decodeIfPresent(
            [MXTestPlanEnvironmentEntry].self,
            forKey: .environmentVariableEntries
        )
        targetForVariableExpansion = try container.decodeIfPresent(
            MXTestPlanTargetRef.self, forKey: .targetForVariableExpansion
        )
        addressSanitizerEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .addressSanitizerEnabled
        )
        threadSanitizerEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .threadSanitizerEnabled
        )
        undefinedBehaviorSanitizerEnabled =
            try container.decodeIfPresent(
                Bool.self, forKey: .undefinedBehaviorSanitizerEnabled
            )
        mainThreadCheckerEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .mainThreadCheckerEnabled
        )
        performanceAntipatternCheckerEnabled =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .performanceAntipatternCheckerEnabled
            )
        testExecutionOrdering = try container.decodeIfPresent(
            MXTestExecutionOrdering.self, forKey: .testExecutionOrdering
        )
        testRepetitionMode = try container.decodeIfPresent(
            MXTestRepetitionMode.self, forKey: .testRepetitionMode
        )
        maximumTestRepetitions = try container.decodeIfPresent(
            Int.self, forKey: .maximumTestRepetitions
        )
        testTimeoutsEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .testTimeoutsEnabled
        )
        defaultTestExecutionTimeAllowance =
            try container.decodeIfPresent(
                Int.self, forKey: .defaultTestExecutionTimeAllowance
            )
        maximumTestExecutionTimeAllowance =
            try container.decodeIfPresent(
                Int.self, forKey: .maximumTestExecutionTimeAllowance
            )
        preferredScreenCaptureFormat = try container.decodeIfPresent(
            MXScreenCaptureFormat.self,
            forKey: .preferredScreenCaptureFormat
        )
        systemAttachmentLifetime = try container.decodeIfPresent(
            MXAttachmentLifetime.self, forKey: .systemAttachmentLifetime
        )
        userAttachmentLifetime = try container.decodeIfPresent(
            MXAttachmentLifetime.self, forKey: .userAttachmentLifetime
        )
        extra = try mxDecodeExtra(
            from: decoder, knownKeys: Self.knownKeys
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(codeCoverage, forKey: .codeCoverage)
        try container.encodeIfPresent(
            codeCoverageTargets, forKey: .codeCoverageTargets
        )
        try container.encodeIfPresent(language, forKey: .language)
        try container.encodeIfPresent(region, forKey: .region)
        try container.encodeIfPresent(
            commandLineArgumentEntries,
            forKey: .commandLineArgumentEntries
        )
        try container.encodeIfPresent(
            environmentVariableEntries,
            forKey: .environmentVariableEntries
        )
        try container.encodeIfPresent(
            targetForVariableExpansion,
            forKey: .targetForVariableExpansion
        )
        try container.encodeIfPresent(
            addressSanitizerEnabled, forKey: .addressSanitizerEnabled
        )
        try container.encodeIfPresent(
            threadSanitizerEnabled, forKey: .threadSanitizerEnabled
        )
        try container.encodeIfPresent(
            undefinedBehaviorSanitizerEnabled,
            forKey: .undefinedBehaviorSanitizerEnabled
        )
        try container.encodeIfPresent(
            mainThreadCheckerEnabled, forKey: .mainThreadCheckerEnabled
        )
        try container.encodeIfPresent(
            performanceAntipatternCheckerEnabled,
            forKey: .performanceAntipatternCheckerEnabled
        )
        try container.encodeIfPresent(
            testExecutionOrdering, forKey: .testExecutionOrdering
        )
        try container.encodeIfPresent(
            testRepetitionMode, forKey: .testRepetitionMode
        )
        try container.encodeIfPresent(
            maximumTestRepetitions, forKey: .maximumTestRepetitions
        )
        try container.encodeIfPresent(
            testTimeoutsEnabled, forKey: .testTimeoutsEnabled
        )
        try container.encodeIfPresent(
            defaultTestExecutionTimeAllowance,
            forKey: .defaultTestExecutionTimeAllowance
        )
        try container.encodeIfPresent(
            maximumTestExecutionTimeAllowance,
            forKey: .maximumTestExecutionTimeAllowance
        )
        try container.encodeIfPresent(
            preferredScreenCaptureFormat,
            forKey: .preferredScreenCaptureFormat
        )
        try container.encodeIfPresent(
            systemAttachmentLifetime, forKey: .systemAttachmentLifetime
        )
        try container.encodeIfPresent(
            userAttachmentLifetime, forKey: .userAttachmentLifetime
        )
    }

    /// 已启用的启动参数（按登记顺序）。
    public var enabledArguments: [String] {
        (commandLineArgumentEntries ?? [])
            .filter { $0.isEnabled }
            .map(\.argument)
    }

    /// 已启用的环境变量（同名后者赢，与合并口径一致）。
    public var enabledEnvironment: [String: String] {
        var result: [String: String] = [:]
        for entry in environmentVariableEntries ?? []
        where entry.isEnabled {
            result[entry.key] = entry.value
        }
        return result
    }

    /// 把 override 叠到 self 上得到生效选项（纯逻辑预览）：
    /// 标量字段 override 非 nil 才覆盖；环境变量按 key 合并
    /// （override 同名赢、顺序保留）；启动参数默认在前、
    /// override 追加；覆盖目标列表 override 非空才替换。
    /// 这是 MiniXcode 的预览口径，Xcode 对列表类字段的
    /// 最终合并以真 Xcode 为准。
    public func merged(with override: MXTestPlanOptions)
        -> MXTestPlanOptions
    {
        var result = self
        if let value = override.codeCoverage {
            result.codeCoverage = value
        }
        if let value = override.codeCoverageTargets, !value.isEmpty {
            result.codeCoverageTargets = value
        }
        if let value = override.language { result.language = value }
        if let value = override.region { result.region = value }
        if let extra = override.commandLineArgumentEntries,
           !extra.isEmpty {
            result.commandLineArgumentEntries =
                (result.commandLineArgumentEntries ?? []) + extra
        }
        if let extra = override.environmentVariableEntries,
           !extra.isEmpty {
            var merged = result.environmentVariableEntries ?? []
            for entry in extra {
                if let index = merged.firstIndex(
                    where: { $0.key == entry.key }
                ) {
                    merged[index] = entry
                } else {
                    merged.append(entry)
                }
            }
            result.environmentVariableEntries = merged
        }
        if let value = override.targetForVariableExpansion {
            result.targetForVariableExpansion = value
        }
        if let value = override.addressSanitizerEnabled {
            result.addressSanitizerEnabled = value
        }
        if let value = override.threadSanitizerEnabled {
            result.threadSanitizerEnabled = value
        }
        if let value = override.undefinedBehaviorSanitizerEnabled {
            result.undefinedBehaviorSanitizerEnabled = value
        }
        if let value = override.mainThreadCheckerEnabled {
            result.mainThreadCheckerEnabled = value
        }
        if let value = override.performanceAntipatternCheckerEnabled {
            result.performanceAntipatternCheckerEnabled = value
        }
        if let value = override.testExecutionOrdering {
            result.testExecutionOrdering = value
        }
        if let value = override.testRepetitionMode {
            result.testRepetitionMode = value
        }
        if let value = override.maximumTestRepetitions {
            result.maximumTestRepetitions = value
        }
        if let value = override.testTimeoutsEnabled {
            result.testTimeoutsEnabled = value
        }
        if let value = override.defaultTestExecutionTimeAllowance {
            result.defaultTestExecutionTimeAllowance = value
        }
        if let value = override.maximumTestExecutionTimeAllowance {
            result.maximumTestExecutionTimeAllowance = value
        }
        if let value = override.preferredScreenCaptureFormat {
            result.preferredScreenCaptureFormat = value
        }
        if let value = override.systemAttachmentLifetime {
            result.systemAttachmentLifetime = value
        }
        if let value = override.userAttachmentLifetime {
            result.userAttachmentLifetime = value
        }
        for (key, value) in override.extra {
            result.extra[key] = value
        }
        return result
    }
}

// MARK: - configuration / testTarget / plan

/// 一个命名配置（configurations 的一项）：同一批测试
/// 换一套 options 再跑一遍，如中文/英文、开/关 sanitizer。
public struct MXTestPlanConfiguration: Identifiable, Codable, Equatable, Sendable {
    /// 官方是 UUID 字符串。
    public var id: String
    public var name: String
    public var options: MXTestPlanOptions
    public var extra: [String: MXJSONValue]

    public init(
        id: String = UUID().uuidString,
        name: String,
        options: MXTestPlanOptions = MXTestPlanOptions(),
        extra: [String: MXJSONValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.options = options
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, options
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
            ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? ""
        options = try container.decodeIfPresent(
            MXTestPlanOptions.self, forKey: .options
        ) ?? MXTestPlanOptions()
        extra = try mxDecodeExtra(
            from: decoder, knownKeys: ["id", "name", "options"]
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(options, forKey: .options)
    }
}

/// testTargets 的一项：一个测试 target + 选中/跳过清单。
/// selectedTests 省略 = 全部包含（新测试自动进来）；
/// 写了 selectedTests 就只跑清单里的。
public struct MXTestPlanTestTarget: Identifiable, Codable, Equatable, Sendable {
    public var target: MXTestPlanTargetRef
    public var parallelizable: Bool?
    /// 形如 "SuiteName" 或 "SuiteName/testFoo()"。
    public var selectedTests: [String]?
    public var skippedTests: [String]?
    public var extra: [String: MXJSONValue]

    public var id: String { target.id }

    public init(
        target: MXTestPlanTargetRef,
        parallelizable: Bool? = nil,
        selectedTests: [String]? = nil,
        skippedTests: [String]? = nil,
        extra: [String: MXJSONValue] = [:]
    ) {
        self.target = target
        self.parallelizable = parallelizable
        self.selectedTests = selectedTests
        self.skippedTests = skippedTests
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case target, parallelizable, selectedTests, skippedTests
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        target = try container.decodeIfPresent(
            MXTestPlanTargetRef.self, forKey: .target
        ) ?? MXTestPlanTargetRef(name: "")
        parallelizable = try container.decodeIfPresent(
            Bool.self, forKey: .parallelizable
        )
        selectedTests = try container.decodeIfPresent(
            [String].self, forKey: .selectedTests
        )
        skippedTests = try container.decodeIfPresent(
            [String].self, forKey: .skippedTests
        )
        extra = try mxDecodeExtra(
            from: decoder,
            knownKeys: [
                "target", "parallelizable",
                "selectedTests", "skippedTests",
            ]
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(target, forKey: .target)
        try container.encodeIfPresent(
            parallelizable, forKey: .parallelizable
        )
        try container.encodeIfPresent(
            selectedTests, forKey: .selectedTests
        )
        try container.encodeIfPresent(
            skippedTests, forKey: .skippedTests
        )
    }
}

/// 一份完整的 .xctestplan。
public struct MXTestPlan: Codable, Equatable, Sendable {
    /// 官方恒为 1；缺失时为 nil，校验会报错、导出补 1。
    public var version: Int?
    public var configurations: [MXTestPlanConfiguration]
    /// Shared Settings：所有 configuration 的共同底。
    public var defaultOptions: MXTestPlanOptions
    public var testTargets: [MXTestPlanTestTarget]
    public var extra: [String: MXJSONValue]

    public init(
        version: Int? = 1,
        configurations: [MXTestPlanConfiguration] = [],
        defaultOptions: MXTestPlanOptions = MXTestPlanOptions(),
        testTargets: [MXTestPlanTestTarget] = [],
        extra: [String: MXJSONValue] = [:]
    ) {
        self.version = version
        self.configurations = configurations
        self.defaultOptions = defaultOptions
        self.testTargets = testTargets
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case version, configurations, defaultOptions, testTargets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version)
        configurations = try container.decodeIfPresent(
            [MXTestPlanConfiguration].self, forKey: .configurations
        ) ?? []
        defaultOptions = try container.decodeIfPresent(
            MXTestPlanOptions.self, forKey: .defaultOptions
        ) ?? MXTestPlanOptions()
        testTargets = try container.decodeIfPresent(
            [MXTestPlanTestTarget].self, forKey: .testTargets
        ) ?? []
        extra = try mxDecodeExtra(
            from: decoder,
            knownKeys: [
                "version", "configurations",
                "defaultOptions", "testTargets",
            ]
        )
    }

    public func encode(to encoder: Encoder) throws {
        try mxEncodeExtra(extra, to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version ?? 1, forKey: .version)
        try container.encode(configurations, forKey: .configurations)
        try container.encode(defaultOptions, forKey: .defaultOptions)
        try container.encode(testTargets, forKey: .testTargets)
    }

    /// 某个 configuration 的生效选项（Shared 叠上它自己的）。
    public func effectiveOptions(
        for configuration: MXTestPlanConfiguration
    ) -> MXTestPlanOptions {
        defaultOptions.merged(with: configuration.options)
    }

    /// 全部保留的未知字段键（顶层 + 各层），界面明说有几处。
    public var preservedUnknownKeys: [String] {
        var keys = Set(extra.keys)
        keys.formUnion(defaultOptions.extra.keys)
        for configuration in configurations {
            keys.formUnion(configuration.extra.keys)
            keys.formUnion(configuration.options.extra.keys)
        }
        for target in testTargets {
            keys.formUnion(target.extra.keys)
            keys.formUnion(target.target.extra.keys)
        }
        return keys.sorted()
    }
}

// MARK: - 解析 / 生成

public enum MXTestPlanError: Error, Equatable, Sendable {
    case empty
    case notJSON(String)
    case notObject
    case invalidField(String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .empty:
            return chinese
                ? "内容是空的，没有可导入的 Test Plan。"
                : "Empty content; nothing to import."
        case .notJSON(let detail):
            return chinese
                ? "不是合法的 JSON：\(detail)"
                : "Not valid JSON: \(detail)"
        case .notObject:
            return chinese
                ? "顶层不是 JSON 对象，不是 .xctestplan 格式。"
                : "Top level is not a JSON object; "
                    + "not an .xctestplan file."
        case .invalidField(let detail):
            return chinese
                ? "字段类型不对：\(detail)"
                : "Field has the wrong type: \(detail)"
        }
    }
}

public enum MXTestPlanCodec {

    public static func parse(text: String) throws -> MXTestPlan {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }
        let trimmed = cleaned.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else { throw MXTestPlanError.empty }
        guard let data = trimmed.data(using: .utf8) else {
            throw MXTestPlanError.notJSON("UTF-8")
        }
        return try parse(data: data)
    }

    public static func parse(data: Data) throws -> MXTestPlan {
        guard !data.isEmpty else { throw MXTestPlanError.empty }
        // 先确认是 JSON 对象，给出比 DecodingError 更直白的报错。
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw MXTestPlanError.notJSON(error.localizedDescription)
        }
        guard object is [String: Any] else {
            throw MXTestPlanError.notObject
        }
        do {
            return try JSONDecoder().decode(MXTestPlan.self, from: data)
        } catch let error as DecodingError {
            throw MXTestPlanError.invalidField(
                describe(error)
            )
        } catch {
            throw MXTestPlanError.notJSON(error.localizedDescription)
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .typeMismatch(_, let context),
             .valueNotFound(_, let context),
             .keyNotFound(_, let context),
             .dataCorrupted(let context):
            let path = context.codingPath
                .map { key in
                    key.intValue.map { "[\($0)]" } ?? key.stringValue
                }
                .joined(separator: ".")
            return path.isEmpty
                ? context.debugDescription
                : "\(path)：\(context.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }

    /// 生成官方形态的 JSON 文本（键排序、2 空格缩进、
    /// 斜杠不转义，与 Xcode 写出的文件接近；空白细节
    /// 不保证与 Xcode 逐字节一致，语义一致）。
    public static func jsonText(for plan: MXTestPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [
            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
        ]
        let data = try encoder.encode(plan)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    public static func jsonData(for plan: MXTestPlan) throws -> Data {
        Data(try jsonText(for: plan).utf8)
    }

    /// 建议文件名：<项目名>.xctestplan（去掉路径分隔符等）。
    public static func suggestedFileName(projectName: String) -> String {
        let cleaned = projectName
            .components(separatedBy: CharacterSet(
                charactersIn: "/\\:*?\"<>|"
            ))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let base = cleaned.isEmpty ? "TestPlan" : cleaned
        return base.hasSuffix(".xctestplan")
            ? base : "\(base).xctestplan"
    }

    public static func isTestPlanPath(_ path: String) -> Bool {
        (path as NSString).pathExtension.lowercased() == "xctestplan"
    }
}

// MARK: - 项目内发现 / 新建默认计划

/// 项目里已有的一个 .xctestplan 文件（解析成功或失败都登记）。
public struct MXTestPlanFileCandidate: Identifiable, Equatable, Sendable {
    public var path: String
    public var plan: MXTestPlan?
    public var errorMessage: String?

    public var id: String { path }
}

public enum MXTestPlanDiscovery {

    /// 扫描项目文件快照里的 .xctestplan（编辑缓冲也算）。
    public static func find(
        in files: [ProjectFileSnapshot]
    ) -> [MXTestPlanFileCandidate] {
        files
            .filter { MXTestPlanCodec.isTestPlanPath($0.path) }
            .sorted { $0.path < $1.path }
            .map { file in
                do {
                    return MXTestPlanFileCandidate(
                        path: file.path,
                        plan: try MXTestPlanCodec.parse(text: file.content),
                        errorMessage: nil
                    )
                } catch let error as MXTestPlanError {
                    return MXTestPlanFileCandidate(
                        path: file.path, plan: nil,
                        errorMessage: error.message(chinese: true)
                    )
                } catch {
                    return MXTestPlanFileCandidate(
                        path: file.path, plan: nil,
                        errorMessage: error.localizedDescription
                    )
                }
            }
    }

    /// 从用例文件路径推断它属于哪个测试 target：
    /// 路径里有以 Tests/UITests 结尾的目录就用目录名；
    /// 否则返回 nil（推断不出，不硬凑）。
    public static func inferredTargetName(
        for testCase: DiscoveredTestCase
    ) -> String? {
        let components = testCase.filePath
            .split(separator: "/").map(String.init)
        for component in components.dropLast() {
            let lower = component.lowercased()
            if lower.hasSuffix("uitests") || lower.hasSuffix("tests"),
               component.count > 5 {
                return component
            }
        }
        return nil
    }

    /// 按推断出的 target 名分组（保持发现顺序）。
    public static func groupedByInferredTarget(
        _ discovered: [DiscoveredTestCase]
    ) -> [(targetName: String?, tests: [DiscoveredTestCase])] {
        var order: [String?] = []
        var groups: [String?: [DiscoveredTestCase]] = [:]
        for testCase in discovered {
            let key = inferredTargetName(for: testCase)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(testCase)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// 新建一份默认计划：一个 Configuration 1、按推断
    /// target 分组（推断不出/没用例时用 <项目>Tests）、
    /// 全部包含（不写 selectedTests）、可并行。
    /// identifier 编不出来、故意不写，校验会警告。
    public static func makeDefaultPlan(
        projectName: String,
        discovered: [DiscoveredTestCase]
    ) -> MXTestPlan {
        let container = "container:\(projectName).xcodeproj"
        var targetNames: [String] = []
        for group in groupedByInferredTarget(discovered) {
            if let name = group.targetName,
               !targetNames.contains(name) {
                targetNames.append(name)
            }
        }
        if targetNames.isEmpty {
            targetNames = [
                TestTemplateFactory.testSuiteName(
                    projectName: projectName
                )
            ]
        }
        var options = MXTestPlanOptions()
        options.targetForVariableExpansion = MXTestPlanTargetRef(
            name: projectName, containerPath: container
        )
        return MXTestPlan(
            version: 1,
            configurations: [
                MXTestPlanConfiguration(name: "Configuration 1")
            ],
            defaultOptions: options,
            testTargets: targetNames.map { name in
                MXTestPlanTestTarget(
                    target: MXTestPlanTargetRef(
                        name: name, containerPath: container
                    ),
                    parallelizable: true
                )
            }
        )
    }
}

// MARK: - 与已发现测试的映射

/// 一个 target 与已发现用例的对照结果。
public struct MXTestPlanTargetMapping: Identifiable, Equatable, Sendable {
    public var targetName: String
    /// 归到这个 target 且会被跑的用例。
    public var included: [DiscoveredTestCase]
    /// 归到这个 target 但被 skippedTests 排除的用例。
    public var skipped: [DiscoveredTestCase]
    /// selectedTests 里写了、但项目里发现不到的标识
    /// （过期清单，跑的时候 Xcode 会报错或忽略）。
    public var staleSelected: [String]
    /// skippedTests 里写了、但发现不到的标识。
    public var staleSkipped: [String]

    public var id: String { targetName }
}

public struct MXTestPlanMappingReport: Equatable, Sendable {
    public var targets: [MXTestPlanTargetMapping]
    /// 推断不出归属、且计划里有多个 target 时没法归的用例。
    public var unassigned: [DiscoveredTestCase]

    public var includedCount: Int {
        targets.reduce(0) { $0 + $1.included.count }
    }
    public var skippedCount: Int {
        targets.reduce(0) { $0 + $1.skipped.count }
    }
    public var staleCount: Int {
        targets.reduce(0) {
            $0 + $1.staleSelected.count + $1.staleSkipped.count
        }
    }
}

public enum MXTestPlanMapping {

    /// 官方标识形态："SuiteName/testFoo()"。
    public static func identifier(
        for testCase: DiscoveredTestCase
    ) -> String {
        "\(testCase.suiteName)/\(testCase.name)()"
    }

    /// 归一化标识：去掉末尾 ()、去空白。
    public static func normalizedIdentifier(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("()") { value.removeLast(2) }
        return value
    }

    /// 标识是否命中用例：整套件名命中全套件，
    /// "Suite/test" 命中单个用例。
    public static func identifier(
        _ raw: String, matches testCase: DiscoveredTestCase
    ) -> Bool {
        let value = normalizedIdentifier(raw)
        if value == testCase.suiteName { return true }
        return value == "\(testCase.suiteName)/\(testCase.name)"
    }

    public static func isSkipped(
        _ testCase: DiscoveredTestCase,
        in target: MXTestPlanTestTarget
    ) -> Bool {
        (target.skippedTests ?? []).contains {
            identifier($0, matches: testCase)
        }
    }

    public static func isIncluded(
        _ testCase: DiscoveredTestCase,
        in target: MXTestPlanTestTarget
    ) -> Bool {
        if isSkipped(testCase, in: target) { return false }
        guard let selected = target.selectedTests else { return true }
        return selected.contains {
            identifier($0, matches: testCase)
        }
    }

    /// 把计划与已发现用例对照。归属规则：计划只有一个
    /// target 时全部用例归它；多个时按路径推断的 target
    /// 名对（不分大小写），对不上的进 unassigned。
    public static func map(
        plan: MXTestPlan, discovered: [DiscoveredTestCase]
    ) -> MXTestPlanMappingReport {
        var assigned: [String: [DiscoveredTestCase]] = [:]
        var unassigned: [DiscoveredTestCase] = []
        if plan.testTargets.count == 1,
           let only = plan.testTargets.first {
            assigned[only.target.name] = discovered
        } else {
            let namesByLower = Dictionary(
                plan.testTargets.map {
                    ($0.target.name.lowercased(), $0.target.name)
                },
                uniquingKeysWith: { first, _ in first }
            )
            for testCase in discovered {
                if let inferred = MXTestPlanDiscovery
                    .inferredTargetName(for: testCase),
                   let matched = namesByLower[inferred.lowercased()] {
                    assigned[matched, default: []].append(testCase)
                } else {
                    unassigned.append(testCase)
                }
            }
        }
        let targets = plan.testTargets.map { entry in
            let mine = assigned[entry.target.name] ?? []
            let included = mine.filter {
                isIncluded($0, in: entry)
            }
            let skipped = mine.filter {
                isSkipped($0, in: entry)
                    || (entry.selectedTests != nil
                        && !isIncluded($0, in: entry))
            }
            let staleSelected = (entry.selectedTests ?? []).filter {
                raw in !mine.contains {
                    identifier(raw, matches: $0)
                }
            }
            let staleSkipped = (entry.skippedTests ?? []).filter {
                raw in !mine.contains {
                    identifier(raw, matches: $0)
                }
            }
            return MXTestPlanTargetMapping(
                targetName: entry.target.name,
                included: included,
                skipped: skipped,
                staleSelected: staleSelected,
                staleSkipped: staleSkipped
            )
        }
        return MXTestPlanMappingReport(
            targets: targets, unassigned: unassigned
        )
    }
}

// MARK: - 计划编辑小操作（纯逻辑，界面调用）

extension MXTestPlan {

    /// 新增一个 configuration（名字自动去重），返回它的 id。
    @discardableResult
    public mutating func addConfiguration(
        name: String? = nil
    ) -> String {
        let base = name ?? "Configuration \(configurations.count + 1)"
        var candidate = base
        var suffix = 2
        while configurations.contains(where: { $0.name == candidate }) {
            candidate = "\(base) \(suffix)"
            suffix += 1
        }
        let configuration = MXTestPlanConfiguration(name: candidate)
        configurations.append(configuration)
        return configuration.id
    }

    /// 复制一个 configuration（新 id、名字加 Copy）。
    @discardableResult
    public mutating func duplicateConfiguration(id: String) -> String? {
        guard let source = configurations.first(
            where: { $0.id == id }
        ) else { return nil }
        var copy = source
        copy.id = UUID().uuidString
        copy.name = source.name + " Copy"
        var suffix = 2
        while configurations.contains(where: { $0.name == copy.name }) {
            copy.name = "\(source.name) Copy \(suffix)"
            suffix += 1
        }
        configurations.append(copy)
        return copy.id
    }

    /// 删除 configuration；至少保留一个，删最后一个返回 false。
    @discardableResult
    public mutating func removeConfiguration(id: String) -> Bool {
        guard configurations.count > 1,
              configurations.contains(where: { $0.id == id })
        else { return false }
        configurations.removeAll { $0.id == id }
        return true
    }

    /// 在某个 target 里切换用例的跳过状态：
    /// 跳过时写入 "Suite/test()"，取消时移除命中它的条目
    /// （含整套件条目——那种情况移除后同套件其它用例
    /// 也会恢复，界面文案要明说）。返回切换后是否跳过。
    @discardableResult
    public mutating func toggleSkipped(
        _ testCase: DiscoveredTestCase, targetName: String
    ) -> Bool? {
        guard let index = testTargets.firstIndex(
            where: { $0.target.name == targetName }
        ) else { return nil }
        var entry = testTargets[index]
        if MXTestPlanMapping.isSkipped(testCase, in: entry) {
            entry.skippedTests = (entry.skippedTests ?? []).filter {
                !MXTestPlanMapping.identifier($0, matches: testCase)
            }
            if entry.skippedTests?.isEmpty == true {
                entry.skippedTests = nil
            }
            testTargets[index] = entry
            return false
        }
        var skipped = entry.skippedTests ?? []
        skipped.append(MXTestPlanMapping.identifier(for: testCase))
        entry.skippedTests = skipped
        testTargets[index] = entry
        return true
    }

    /// 清掉所有 target 里发现不到的 selected/skipped 条目，
    /// 返回清掉的条数。只在用户明确点「清理过期条目」时用。
    @discardableResult
    public mutating func pruneStaleIdentifiers(
        discovered: [DiscoveredTestCase]
    ) -> Int {
        let report = MXTestPlanMapping.map(
            plan: self, discovered: discovered
        )
        var removed = 0
        for mapping in report.targets {
            guard let index = testTargets.firstIndex(
                where: { $0.target.name == mapping.targetName }
            ) else { continue }
            var entry = testTargets[index]
            let stale = Set(
                mapping.staleSelected + mapping.staleSkipped
            )
            if var selected = entry.selectedTests {
                let before = selected.count
                selected.removeAll { stale.contains($0) }
                removed += before - selected.count
                entry.selectedTests = selected.isEmpty ? nil : selected
            }
            if var skipped = entry.skippedTests {
                let before = skipped.count
                skipped.removeAll { stale.contains($0) }
                removed += before - skipped.count
                entry.skippedTests = skipped.isEmpty ? nil : skipped
            }
            testTargets[index] = entry
        }
        return removed
    }
}

// MARK: - 校验

public enum MXTestPlanIssueSeverity: String, Equatable, Sendable {
    case error
    case warning
    case info

    public var sortOrder: Int {
        switch self {
        case .error: return 0
        case .warning: return 1
        case .info: return 2
        }
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .error: return chinese ? "错误" : "Error"
        case .warning: return chinese ? "警告" : "Warning"
        case .info: return chinese ? "提示" : "Info"
        }
    }

    public var systemImage: String {
        switch self {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

public struct MXTestPlanIssue: Identifiable, Equatable, Sendable {
    public var severity: MXTestPlanIssueSeverity
    /// 稳定代码，测试与界面筛选靠它，不靠文案。
    public var code: String
    public var location: String
    public var messageChinese: String
    public var messageEnglish: String

    public var id: String { "\(code)|\(location)|\(messageChinese)" }

    public func message(chinese: Bool) -> String {
        chinese ? messageChinese : messageEnglish
    }
}

public enum MXTestPlanValidator {

    public static func validate(
        _ plan: MXTestPlan,
        discovered: [DiscoveredTestCase]? = nil
    ) -> [MXTestPlanIssue] {
        var issues: [MXTestPlanIssue] = []
        func add(
            _ severity: MXTestPlanIssueSeverity, _ code: String,
            _ location: String, _ zh: String, _ en: String
        ) {
            issues.append(MXTestPlanIssue(
                severity: severity, code: code, location: location,
                messageChinese: zh, messageEnglish: en
            ))
        }

        if plan.version == nil {
            add(.error, "missingVersion", "version",
                "缺 version 字段，官方 .xctestplan 恒为 1，导出时会自动补。",
                "Missing version; official plans always use 1 "
                    + "and export adds it.")
        } else if plan.version != 1 {
            add(.warning, "unknownVersion", "version",
                "version 是 \(plan.version ?? 0)，不是已知的 1，"
                    + "可能是更新版 Xcode 的格式，未知字段已原样保留。",
                "version is \(plan.version ?? 0), not the known 1; "
                    + "unknown fields are preserved as-is.")
        }

        // configurations
        if plan.configurations.isEmpty {
            add(.error, "noConfigurations", "configurations",
                "没有任何 configuration，Xcode 至少需要一个。",
                "No configurations; Xcode needs at least one.")
        }
        var seenIDs: Set<String> = []
        var seenNames: Set<String> = []
        for configuration in plan.configurations {
            let location = "configurations[\(configuration.name)]"
            if configuration.name.trimmingCharacters(
                in: .whitespaces
            ).isEmpty {
                add(.error, "emptyConfigurationName", location,
                    "configuration 名字为空。",
                    "Configuration name is empty.")
            } else if seenNames.contains(configuration.name) {
                add(.error, "duplicateConfigurationName", location,
                    "configuration 重名：\(configuration.name)，"
                        + "xcodebuild -only-test-configuration 会分不清。",
                    "Duplicate configuration name: "
                        + "\(configuration.name).")
            }
            seenNames.insert(configuration.name)
            if seenIDs.contains(configuration.id) {
                add(.error, "duplicateConfigurationID", location,
                    "configuration id 重复：\(configuration.id)。",
                    "Duplicate configuration id: \(configuration.id).")
            }
            seenIDs.insert(configuration.id)
            if UUID(uuidString: configuration.id) == nil {
                add(.warning, "configurationIDNotUUID", location,
                    "configuration id 不是 UUID（官方写法），"
                        + "Xcode 打开时可能重写它。",
                    "Configuration id is not a UUID; Xcode may "
                        + "rewrite it on open.")
            }
        }

        // options：Shared 与每个 configuration 的生效值都查
        validateOptions(
            plan.defaultOptions, location: "defaultOptions",
            add: add
        )
        for configuration in plan.configurations {
            validateOptions(
                configuration.options,
                location: "configurations[\(configuration.name)].options",
                add: add
            )
            let effective = plan.effectiveOptions(for: configuration)
            if effective.addressSanitizerEnabled == true,
               effective.threadSanitizerEnabled == true {
                add(.error, "asanAndTsan",
                    "configurations[\(configuration.name)]",
                    "Address Sanitizer 与 Thread Sanitizer 不能同时开"
                        + "（含 Shared Settings 叠加后），拆成两个 "
                        + "configuration 分别开。",
                    "Address and Thread Sanitizer cannot both be "
                        + "on; split them into two configurations.")
            }
        }

        // testTargets
        if plan.testTargets.isEmpty {
            add(.error, "noTestTargets", "testTargets",
                "没有任何 test target，这个计划跑不到任何测试。",
                "No test targets; this plan runs nothing.")
        }
        var seenTargets: Set<String> = []
        for entry in plan.testTargets {
            let name = entry.target.name
            let location = "testTargets[\(name)]"
            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                add(.error, "emptyTargetName", location,
                    "test target 名字为空。",
                    "Test target name is empty.")
            } else if seenTargets.contains(name.lowercased()) {
                add(.error, "duplicateTarget", location,
                    "test target 重复：\(name)。",
                    "Duplicate test target: \(name).")
            }
            seenTargets.insert(name.lowercased())
            if entry.target.identifier == nil
                || entry.target.identifier?.isEmpty == true {
                add(.warning, "missingTargetIdentifier", location,
                    "target \(name) 没有 identifier（真 Xcode 工程"
                        + "里的标识，MiniXcode 编不出来），导入 Xcode "
                        + "后可能要重新选一次 target。",
                    "Target \(name) has no identifier; Xcode may "
                        + "ask you to re-select it after import.")
            }
            if entry.target.containerPath == nil
                || entry.target.containerPath?.isEmpty == true {
                add(.warning, "missingContainerPath", location,
                    "target \(name) 没有 containerPath，"
                        + "Xcode 可能找不到它所在的工程。",
                    "Target \(name) has no containerPath.")
            }
            validateIdentifiers(
                entry.selectedTests, field: "selectedTests",
                location: location, add: add
            )
            validateIdentifiers(
                entry.skippedTests, field: "skippedTests",
                location: location, add: add
            )
            let selected = Set(
                (entry.selectedTests ?? []).map {
                    MXTestPlanMapping.normalizedIdentifier($0)
                }
            )
            let skipped = Set(
                (entry.skippedTests ?? []).map {
                    MXTestPlanMapping.normalizedIdentifier($0)
                }
            )
            for overlap in selected.intersection(skipped).sorted() {
                add(.error, "selectedAndSkipped", location,
                    "\(overlap) 同时在 selectedTests 和 skippedTests 里，"
                        + "到底跑不跑说不清。",
                    "\(overlap) is in both selectedTests and "
                        + "skippedTests.")
            }
            if entry.selectedTests?.isEmpty == true {
                add(.warning, "emptySelectedTests", location,
                    "selectedTests 是空数组：这个 target 一个测试"
                        + "都不会跑（想全跑就删掉这个字段）。",
                    "selectedTests is empty; nothing in this "
                        + "target will run.")
            }
        }

        // 与已发现用例对照（给了才查）
        if let discovered {
            let report = MXTestPlanMapping.map(
                plan: plan, discovered: discovered
            )
            for mapping in report.targets {
                for stale in mapping.staleSelected {
                    add(.warning, "staleSelected",
                        "testTargets[\(mapping.targetName)]",
                        "selectedTests 里的 \(stale) 在项目里发现不到"
                            + "（改名/删了？），Xcode 跑时会报错或忽略。",
                        "selectedTests entry \(stale) was not "
                            + "discovered in the project.")
                }
                for stale in mapping.staleSkipped {
                    add(.info, "staleSkipped",
                        "testTargets[\(mapping.targetName)]",
                        "skippedTests 里的 \(stale) 在项目里发现不到，"
                            + "可能是过期条目。",
                        "skippedTests entry \(stale) was not "
                            + "discovered in the project.")
                }
            }
            if !report.unassigned.isEmpty {
                add(.info, "unassignedTests", "testTargets",
                    "有 \(report.unassigned.count) 个已发现用例推断不出"
                        + "属于哪个 target（路径里没有 XxxTests 目录），"
                        + "映射里单独列出，没有硬凑。",
                    "\(report.unassigned.count) discovered tests "
                        + "could not be assigned to a target.")
            }
        }

        let preserved = plan.preservedUnknownKeys
        if !preserved.isEmpty {
            add(.info, "preservedUnknownFields", "extra",
                "有子集之外的官方字段被原样保留（"
                    + preserved.joined(separator: ", ")
                    + "）：导出不会丢，但这里改不了它们。",
                "Fields outside the supported subset are "
                    + "preserved verbatim ("
                    + preserved.joined(separator: ", ")
                    + ") but cannot be edited here.")
        }

        return issues.sorted {
            if $0.severity.sortOrder != $1.severity.sortOrder {
                return $0.severity.sortOrder < $1.severity.sortOrder
            }
            if $0.location != $1.location {
                return $0.location < $1.location
            }
            return $0.code < $1.code
        }
    }

    private typealias AddIssue = (
        MXTestPlanIssueSeverity, String, String, String, String
    ) -> Void

    private static func validateIdentifiers(
        _ identifiers: [String]?, field: String,
        location: String, add: AddIssue
    ) {
        guard let identifiers else { return }
        var seen: Set<String> = []
        for raw in identifiers {
            let value = MXTestPlanMapping.normalizedIdentifier(raw)
            if value.isEmpty || value.contains(" ")
                || value.hasPrefix("/") || value.hasSuffix("/")
                || value.components(separatedBy: "/").count > 2 {
                add(.error, "malformedTestIdentifier", location,
                    "\(field) 里的「\(raw)」不是合法测试标识"
                        + "（应为 Suite 或 Suite/testFoo()）。",
                    "\"\(raw)\" in \(field) is not a valid test "
                        + "identifier (Suite or Suite/testFoo()).")
            } else if seen.contains(value) {
                add(.warning, "duplicateTestIdentifier", location,
                    "\(field) 里 \(value) 重复出现。",
                    "\(value) appears twice in \(field).")
            }
            seen.insert(value)
        }
    }

    private static func validateOptions(
        _ options: MXTestPlanOptions, location: String,
        add: AddIssue
    ) {
        if let language = options.language,
           !isValidLanguage(language) {
            add(.error, "invalidLanguage", location,
                "language「\(language)」不像语言标识"
                    + "（如 en、zh-Hans、ja）。",
                "language \"\(language)\" does not look like a "
                    + "language identifier (en, zh-Hans, ja).")
        }
        if let region = options.region, !isValidRegion(region) {
            add(.error, "invalidRegion", location,
                "region「\(region)」不像地区标识"
                    + "（如 US、CN、JP，两位大写字母）。",
                "region \"\(region)\" does not look like a region "
                    + "identifier (US, CN, JP).")
        }
        var seenEnvKeys: Set<String> = []
        for entry in options.environmentVariableEntries ?? [] {
            let key = entry.key.trimmingCharacters(in: .whitespaces)
            if key.isEmpty {
                add(.error, "emptyEnvironmentKey", location,
                    "有环境变量名字为空。",
                    "An environment variable has an empty name.")
            } else if !SchemeEnvironmentVariable.isValidName(key) {
                add(.error, "invalidEnvironmentKey", location,
                    "环境变量名不合法：\(key)（字母/下划线开头，"
                        + "只能含字母、数字、下划线）。",
                    "Invalid environment variable name: \(key).")
            } else if entry.isEnabled, seenEnvKeys.contains(key) {
                add(.warning, "duplicateEnvironmentKey", location,
                    "环境变量 \(key) 启用了两次，后面的会盖掉前面的。",
                    "Environment variable \(key) is enabled twice; "
                        + "the later value wins.")
            }
            if entry.isEnabled { seenEnvKeys.insert(key) }
        }
        var seenArguments: Set<String> = []
        for entry in options.commandLineArgumentEntries ?? [] {
            let argument = entry.argument.trimmingCharacters(
                in: .whitespaces
            )
            if argument.isEmpty {
                add(.error, "emptyArgument", location,
                    "有启动参数为空。",
                    "A launch argument is empty.")
            } else if entry.isEnabled,
                      seenArguments.contains(argument) {
                add(.warning, "duplicateArgument", location,
                    "启动参数 \(argument) 启用了两次。",
                    "Launch argument \(argument) is enabled twice.")
            }
            if entry.isEnabled { seenArguments.insert(argument) }
        }
        if options.codeCoverage == false,
           let targets = options.codeCoverageTargets,
           !targets.isEmpty {
            add(.warning, "coverageTargetsWithoutCoverage", location,
                "codeCoverage 关着却列了 codeCoverageTargets，"
                    + "这些目标不会被统计。",
                "codeCoverage is off but codeCoverageTargets "
                    + "are listed; they will not be measured.")
        }
        if let ordering = options.testExecutionOrdering,
           case .unknown(let value) = ordering {
            add(.warning, "unknownOrdering", location,
                "testExecutionOrdering 是未知取值「\(value)」"
                    + "（已知：random，字母顺序通常省略该字段），"
                    + "已原样保留。",
                "Unknown testExecutionOrdering \"\(value)\"; "
                    + "preserved as-is.")
        }
        if let mode = options.testRepetitionMode,
           case .unknown(let value) = mode {
            add(.warning, "unknownRepetitionMode", location,
                "testRepetitionMode 是未知取值「\(value)」"
                    + "（已知：retryOnFailure / untilFailure / "
                    + "fixedRepetitions），已原样保留。",
                "Unknown testRepetitionMode \"\(value)\"; "
                    + "preserved as-is.")
        }
        if let maximum = options.maximumTestRepetitions {
            if maximum <= 0 {
                add(.error, "invalidRepetitions", location,
                    "maximumTestRepetitions 是 \(maximum)，"
                        + "必须是正整数。",
                    "maximumTestRepetitions is \(maximum); "
                        + "it must be a positive integer.")
            } else if options.testRepetitionMode == nil {
                add(.warning, "repetitionsWithoutMode", location,
                    "写了 maximumTestRepetitions 却没写 "
                        + "testRepetitionMode，重复可能不生效。",
                    "maximumTestRepetitions is set without "
                        + "testRepetitionMode.")
            }
        } else if options.testRepetitionMode != nil {
            add(.warning, "repetitionModeWithoutMaximum", location,
                "写了 testRepetitionMode 却没写 "
                    + "maximumTestRepetitions，上限按 Xcode 默认。",
                "testRepetitionMode is set without "
                    + "maximumTestRepetitions.")
        }
        let allowances: [(String, Int?)] = [
            ("defaultTestExecutionTimeAllowance",
             options.defaultTestExecutionTimeAllowance),
            ("maximumTestExecutionTimeAllowance",
             options.maximumTestExecutionTimeAllowance),
        ]
        for (field, value) in allowances {
            guard let value else { continue }
            if value <= 0 {
                add(.error, "invalidAllowance", location,
                    "\(field) 是 \(value) 秒，必须是正数。",
                    "\(field) is \(value)s; it must be positive.")
            } else if value < 60 {
                add(.warning, "allowanceRoundsUp", location,
                    "\(field) 是 \(value) 秒，Xcode 会向上取整"
                        + "到 1 分钟，写更小没有区别。",
                    "\(field) is \(value)s; Xcode rounds up "
                        + "to one minute.")
            }
            if options.testTimeoutsEnabled != true {
                add(.warning, "allowanceWithoutTimeouts", location,
                    "写了 \(field) 但 testTimeoutsEnabled 没开，"
                        + "时限不会生效。",
                    "\(field) is set but testTimeoutsEnabled "
                        + "is not on; the limit will not apply.")
            }
        }
        if let fallback = options.defaultTestExecutionTimeAllowance,
           let maximum = options.maximumTestExecutionTimeAllowance,
           fallback > maximum {
            add(.error, "defaultAllowanceExceedsMaximum", location,
                "默认时限 \(fallback) 秒大于上限 \(maximum) 秒，"
                    + "自相矛盾。",
                "Default allowance \(fallback)s exceeds the "
                    + "maximum \(maximum)s.")
        }
    }

    /// 语言标识粗校验：en / zh-Hans / zh-Hant-TW / pt-BR。
    public static func isValidLanguage(_ value: String) -> Bool {
        let pattern = "^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$"
        return value.range(
            of: pattern, options: .regularExpression
        ) != nil
    }

    /// 地区标识粗校验：US / CN / JP 或三位数字（如 001）。
    public static func isValidRegion(_ value: String) -> Bool {
        value.range(
            of: "^([A-Z]{2}|[0-9]{3})$", options: .regularExpression
        ) != nil
    }
}

// MARK: - 文本报告

extension MXTestPlan {

    /// 可复制的文本摘要（与界面同一份数据）。
    public func textReport(
        chinese: Bool,
        discovered: [DiscoveredTestCase]? = nil
    ) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode Test Plan 摘要（本地不能真跑，"
                + "字段要在 Xcode/xcodebuild 上才生效）"
            : "MiniXcode Test Plan Summary (cannot run locally; "
                + "fields take effect in Xcode/xcodebuild)")
        lines.append(chinese
            ? "version \(version ?? 0) · "
                + "\(configurations.count) 个 configuration · "
                + "\(testTargets.count) 个 test target"
            : "version \(version ?? 0) · "
                + "\(configurations.count) configurations · "
                + "\(testTargets.count) test targets")
        for configuration in configurations {
            let effective = effectiveOptions(for: configuration)
            var traits: [String] = []
            if let language = effective.language {
                traits.append(language)
            }
            if let region = effective.region { traits.append(region) }
            if effective.codeCoverage == true {
                traits.append(chinese ? "覆盖率" : "coverage")
            }
            if effective.addressSanitizerEnabled == true {
                traits.append("ASan")
            }
            if effective.threadSanitizerEnabled == true {
                traits.append("TSan")
            }
            if effective.testExecutionOrdering == .random {
                traits.append(chinese ? "随机顺序" : "random order")
            }
            if let mode = effective.testRepetitionMode {
                traits.append(
                    "\(mode.rawValue)"
                        + "×\(effective.maximumTestRepetitions ?? 0)"
                )
            }
            lines.append("- \(configuration.name)"
                + (traits.isEmpty
                    ? "" : "（\(traits.joined(separator: " · "))）"))
        }
        for entry in testTargets {
            let selected = entry.selectedTests.map {
                chinese ? "选中 \($0.count)" : "selected \($0.count)"
            } ?? (chinese ? "全部包含" : "all included")
            lines.append(
                "- target \(entry.target.name) · \(selected)"
                    + (chinese
                        ? " · 跳过 \(entry.skippedTests?.count ?? 0)"
                        : " · skipped "
                            + "\(entry.skippedTests?.count ?? 0)")
            )
        }
        if let discovered {
            let report = MXTestPlanMapping.map(
                plan: self, discovered: discovered
            )
            lines.append(chinese
                ? "已发现用例映射：会跑 \(report.includedCount) · "
                    + "跳过/未选中 \(report.skippedCount) · "
                    + "过期条目 \(report.staleCount) · "
                    + "未归属 \(report.unassigned.count)"
                : "Discovered mapping: included "
                    + "\(report.includedCount) · skipped "
                    + "\(report.skippedCount) · stale "
                    + "\(report.staleCount) · unassigned "
                    + "\(report.unassigned.count)")
        }
        let issues = MXTestPlanValidator.validate(
            self, discovered: discovered
        )
        lines.append(chinese
            ? "校验问题 \(issues.count) 条"
            : "Validation issues: \(issues.count)")
        for issue in issues {
            lines.append("- [\(issue.severity.title(chinese: chinese))] "
                + "\(issue.location)："
                + issue.message(chinese: chinese))
        }
        return lines.joined(separator: "\n")
    }
}

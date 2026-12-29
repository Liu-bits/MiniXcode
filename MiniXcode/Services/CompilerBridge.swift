//
//  CompilerBridge.swift
//  MiniXcode
//
//  编译器内部库桥：MiniXcode 在 iOS 上不能运行外部 Mac 程序（swiftc/ld64
//  都是 macOS 二进制），编译必须由链进 App 的内部库完成。本文件定义
//  桥接口与流水线状态机：
//    校验槽位 -> 编译 -> 链接 -> 组装 .app -> 签名 -> 打包 IPA
//
//  诚实边界：
//  - 真正的 Swift 前端/后端、链接器、签名器不在本文件里，它们通过
//    CompilerBackend 协议接入。没有后端时用 UnavailableCompilerBackend，
//    每一步都会明确报 backendNotLinked，绝不生成假的 .o / IPA 冒充成功。
//  - 本文件能真做的部分：请求校验、swiftc 参数构造（供内部库复用/展示）、
//    诊断文本解析、.app 组装（Info.plist/资源/描述文件）、
//    stored 方式 ZIP 写出 IPA（不压缩，体积大但格式真实可用）。
//  - 只依赖 Foundation，iOS 16+。
//

import Foundation

// MARK: - 错误

public enum CompilerBridgeError: Error, Equatable, LocalizedError, Sendable {
    /// 没有链入真正的编译器内部库。这是当前默认状态，必须明说。
    case backendNotLinked(backendName: String, detail: String)
    case capabilityMissing(backendName: String, capability: String)
    case slotNotReady(kind: ArchiveSlotKind, stateDescription: String)
    case invalidRequest(String)
    case sourceMissing(path: String)
    case compilationFailed(diagnosticCount: Int)
    case linkFailed(String)
    case signingIdentityMissing
    case signingFailed(String)
    case packagingFailed(String)
    case invalidStateTransition(from: String, to: String)
    case cancelled
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .backendNotLinked(let name, let detail):
            return "编译器后端未接入（\(name)）：\(detail)。当前版本还不能真编译，不会生成假产物"
        case .capabilityMissing(let name, let capability):
            return "编译器后端 \(name) 不支持：\(capability)"
        case .slotNotReady(let kind, let state):
            return "工具链未就绪：\(kind.displayName)（\(state)），请先在工具链页导入 Xcode .aea/.xip"
        case .invalidRequest(let detail):
            return "编译请求不合法：\(detail)"
        case .sourceMissing(let path):
            return "源文件不存在：\(path)"
        case .compilationFailed(let count):
            return "编译失败，共 \(count) 条诊断"
        case .linkFailed(let detail):
            return "链接失败：\(detail)"
        case .signingIdentityMissing:
            return "没有签名材料（证书/描述文件），无法签名；如只需未签名 IPA 请显式允许"
        case .signingFailed(let detail):
            return "签名失败：\(detail)"
        case .packagingFailed(let detail):
            return "IPA 打包失败：\(detail)"
        case .invalidStateTransition(let from, let to):
            return "流水线状态不允许从 \(from) 跳到 \(to)"
        case .cancelled:
            return "已取消"
        case .ioFailure(let detail):
            return "文件读写失败：\(detail)"
        }
    }
}

// MARK: - 诊断

public enum CompilerDiagnosticSeverity: String, Codable, Equatable, Sendable {
    case error
    case warning
    case note
    case remark
}

/// 一条编译诊断。line/column 从 1 开始；未知为 nil，不填 0 冒充。
public struct CompilerDiagnostic: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var severity: CompilerDiagnosticSeverity
    public var message: String
    public var filePath: String?
    public var line: Int?
    public var column: Int?
    /// 诊断代码或分类，例如 "typecheck"；后端没给就为 nil。
    public var code: String?

    public init(
        id: UUID = UUID(),
        severity: CompilerDiagnosticSeverity,
        message: String,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        code: String? = nil
    ) {
        self.id = id
        self.severity = severity
        self.message = message
        self.filePath = filePath
        self.line = line
        self.column = column
        self.code = code
    }

    public var displayText: String {
        var location = ""
        if let filePath {
            location = (filePath as NSString).lastPathComponent
            if let line { location += ":\(line)" }
            if let column { location += ":\(column)" }
            location += " "
        }
        return "\(location)\(severity.rawValue): \(message)"
    }

    /// 解析 swiftc 风格诊断行：
    ///   /path/File.swift:12:5: error: cannot find 'x' in scope
    ///   /path/File.swift:12: warning: ...
    /// 解析不了的行返回 nil，由调用方决定是否作为普通日志展示。
    public static func parse(swiftcLine line: String) -> CompilerDiagnostic? {
        let pattern = #"^(.+?):(\d+)(?::(\d+))?: (error|warning|note|remark): (.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: line, range: NSRange(line.startIndex..., in: line)
              ) else { return nil }
        func group(_ index: Int) -> String? {
            guard index < match.numberOfRanges,
                  let range = Range(match.range(at: index), in: line) else { return nil }
            return String(line[range])
        }
        guard let severityText = group(4),
              let severity = CompilerDiagnosticSeverity(rawValue: severityText),
              let message = group(5) else { return nil }
        return CompilerDiagnostic(
            severity: severity,
            message: message,
            filePath: group(1),
            line: group(2).flatMap(Int.init),
            column: group(3).flatMap(Int.init)
        )
    }

    public static func parse(swiftcOutput output: String) -> [CompilerDiagnostic] {
        output.split(separator: "\n").compactMap { parse(swiftcLine: String($0)) }
    }
}

// MARK: - 编译请求

public struct CompilerSourceFile: Codable, Equatable, Sendable {
    /// 项目内相对路径，例如 "Sources/ContentView.swift"。
    public var relativePath: String
    public var url: URL

    public init(relativePath: String, url: URL) {
        self.relativePath = relativePath
        self.url = url
    }
}

public enum CompilerOptimization: String, Codable, Equatable, Sendable {
    case none        // -Onone，Debug
    case speed       // -O
    case size        // -Osize

    public var swiftcFlag: String {
        switch self {
        case .none: return "-Onone"
        case .speed: return "-O"
        case .size: return "-Osize"
        }
    }
}

/// 签名材料引用。只存文件位置与团队标识，不存私钥明文；
/// 私钥应留在 Keychain，由签名后端按引用取用。
public struct SigningIdentity: Codable, Equatable, Sendable {
    public var teamIdentifier: String
    /// 描述文件（.mobileprovision）位置。
    public var provisioningProfileURL: URL?
    /// 证书在 Keychain 中的标签/标识，后端据此查找。
    public var certificateLabel: String?

    public init(
        teamIdentifier: String,
        provisioningProfileURL: URL? = nil,
        certificateLabel: String? = nil
    ) {
        self.teamIdentifier = teamIdentifier
        self.provisioningProfileURL = provisioningProfileURL
        self.certificateLabel = certificateLabel
    }
}

public struct CompileRequest: Equatable, Sendable {
    public var projectName: String
    public var bundleIdentifier: String
    public var sources: [CompilerSourceFile]
    /// 要拷进 .app 的资源文件/目录。
    public var resources: [URL]
    /// 最低系统版本，例如 "16.0"。
    public var deploymentTarget: String
    public var optimization: CompilerOptimization
    /// Scheme 的 Run 配置：Debug 时 swiftc 参数带 `-D DEBUG`，
    /// 与官方 Xcode 行为一致（源码里 #if DEBUG 才成立）。
    public var buildConfiguration: BuildConfiguration
    /// 槽位快照与槽位根目录，用于定位 SDK 与 Swift 标准库。
    public var slots: [ArchiveSlot]
    public var slotRootURL: URL
    public var signingIdentity: SigningIdentity?
    /// true 时允许产出未签名 IPA（只能侧载工具再签名，不能直接安装）。
    /// 默认 false，避免用户拿到装不上的包还以为成功。
    public var allowUnsignedIPA: Bool
    public var outputDirectoryURL: URL
    /// App 显示名；nil 时用 projectName。
    public var displayName: String?
    public var marketingVersion: String
    public var buildVersion: String
    /// 项目 Info.plist 的键值（表单编辑的那份），组装时覆盖生成默认值；
    /// CFBundleExecutable / CFBundlePackageType 仍由组装器强制。
    public var infoPlistOverrides: [String: PlistValue]
    /// 资源文件路径 → .app 内相对路径（如本地化编译产物
    /// "zh-Hans.lproj/Localizable.strings"）。没登记的资源平铺到 .app 根。
    public var resourceRelativePaths: [String: String]
    /// 项目 .entitlements 的键值。不是资源文件、不进 .app，
    /// 签名时传给签名后端嵌入代码签名；未签名 IPA 里不生效。
    public var entitlements: [String: PlistValue]

    public init(
        projectName: String,
        bundleIdentifier: String,
        sources: [CompilerSourceFile],
        resources: [URL] = [],
        deploymentTarget: String = "16.0",
        optimization: CompilerOptimization = .none,
        buildConfiguration: BuildConfiguration = .debug,
        slots: [ArchiveSlot],
        slotRootURL: URL,
        signingIdentity: SigningIdentity? = nil,
        allowUnsignedIPA: Bool = false,
        outputDirectoryURL: URL,
        displayName: String? = nil,
        marketingVersion: String = "1.0",
        buildVersion: String = "1",
        infoPlistOverrides: [String: PlistValue] = [:],
        resourceRelativePaths: [String: String] = [:],
        entitlements: [String: PlistValue] = [:]
    ) {
        self.projectName = projectName
        self.bundleIdentifier = bundleIdentifier
        self.sources = sources
        self.resources = resources
        self.deploymentTarget = deploymentTarget
        self.optimization = optimization
        self.buildConfiguration = buildConfiguration
        self.slots = slots
        self.slotRootURL = slotRootURL
        self.signingIdentity = signingIdentity
        self.allowUnsignedIPA = allowUnsignedIPA
        self.outputDirectoryURL = outputDirectoryURL
        self.displayName = displayName
        self.marketingVersion = marketingVersion
        self.buildVersion = buildVersion
        self.infoPlistOverrides = infoPlistOverrides
        self.resourceRelativePaths = resourceRelativePaths
        self.entitlements = entitlements
    }

    /// 资源在 .app 内的相对路径（登记过用登记的，否则文件名平铺）。
    public func bundleRelativePath(forResource resource: URL) -> String {
        if let registered = resourceRelativePaths[resource.path],
           !registered.isEmpty,
           !registered.hasPrefix("/"),
           !registered.split(separator: "/").contains("..") {
            return registered
        }
        return resource.lastPathComponent
    }

    /// Swift 模块名：只保留字母数字下划线，数字开头时加前缀。
    public var moduleName: String {
        let sanitized = projectName.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
                return Character(scalar)
            }
            return "_"
        }
        var name = String(sanitized)
        if name.isEmpty { name = "App" }
        if let first = name.first, first.isNumber { name = "_" + name }
        return name
    }

    public var appBundleName: String { "\(projectName).app" }
    public var executableName: String { projectName }

    public func slot(_ kind: ArchiveSlotKind) -> ArchiveSlot? {
        ArchiveSlotCatalog.slot(kind, in: slots)
    }

    public func resolvedSlotURL(_ kind: ArchiveSlotKind) -> URL? {
        slot(kind)?.resolvedURL(under: slotRootURL)
    }

    /// 校验请求本身与槽位就绪度。任何一项不过就抛错，
    /// 不进入编译阶段浪费时间。
    public func validate() throws {
        guard !projectName.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw CompilerBridgeError.invalidRequest("项目名为空")
        }
        guard CompileRequest.isValidBundleIdentifier(bundleIdentifier) else {
            throw CompilerBridgeError.invalidRequest(
                "Bundle ID 不合法：\(bundleIdentifier)（应为反域名形式，如 com.example.app）"
            )
        }
        guard !sources.isEmpty else {
            throw CompilerBridgeError.invalidRequest("没有源文件")
        }
        guard ArchiveVersion.isValid(deploymentTarget) else {
            throw CompilerBridgeError.invalidRequest("部署目标版本不合法：\(deploymentTarget)")
        }
        if ArchiveVersion.compare(deploymentTarget, "16.0") < 0 {
            throw CompilerBridgeError.invalidRequest(
                "MiniXcode 最低支持 iOS 16.0，部署目标 \(deploymentTarget) 过低"
            )
        }
        for source in sources {
            guard FileManager.default.fileExists(atPath: source.url.path) else {
                throw CompilerBridgeError.sourceMissing(path: source.relativePath)
            }
        }
        for kind in ArchiveSlotKind.allCases where kind.isRequiredForCompile {
            guard let slot = slot(kind), slot.isReady else {
                throw CompilerBridgeError.slotNotReady(
                    kind: kind,
                    stateDescription: slot(kind)?.state.displayText ?? "未登记"
                )
            }
            guard slot.resolvedURL(under: slotRootURL) != nil else {
                throw CompilerBridgeError.slotNotReady(
                    kind: kind, stateDescription: "工具链路径未登记或不安全"
                )
            }
        }
        if signingIdentity == nil, !allowUnsignedIPA {
            throw CompilerBridgeError.signingIdentityMissing
        }
        let entitlementIssues = EntitlementsDocument(values: entitlements)
            .validationIssues(bundleIdentifier: bundleIdentifier)
        if !entitlementIssues.isEmpty {
            throw CompilerBridgeError.invalidRequest(
                "Entitlements 校验不过："
                    + entitlementIssues.joined(separator: "；")
            )
        }
    }

    public static func isValidBundleIdentifier(_ identifier: String) -> Bool {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    /// 构造等价的 swiftc 参数表。
    /// 用途：内部库后端复用同一套参数语义、UI 展示、日志复现。
    /// 注意这只是参数构造，不代表能在 iOS 上执行外部 swiftc。
    public func swiftcArguments(objectOutputDirectory: URL) -> [String] {
        var arguments: [String] = [
            "-target", "arm64-apple-ios\(deploymentTarget)",
            "-module-name", moduleName,
            optimization.swiftcFlag,
            "-parse-as-library",
        ]
        if buildConfiguration == .debug {
            arguments.append("-DDEBUG")
        }
        arguments += [
            "-emit-object",
            "-output-file-map", objectOutputDirectory
                .appendingPathComponent("output-file-map.json").path,
        ]
        if let sdkURL = resolvedSlotURL(.sdk) {
            arguments += ["-sdk", sdkURL.path]
        }
        if let swiftLibraryURL = resolvedSlotURL(.swiftStandardLibrary) {
            arguments += ["-I", swiftLibraryURL.path, "-L", swiftLibraryURL.path]
        }
        if let frameworksURL = resolvedSlotURL(.frameworks) {
            arguments += ["-F", frameworksURL.path]
        }
        arguments += sources.map(\.url.path)
        return arguments
    }
}

// MARK: - 后端协议

public struct CompilerCapabilities: Equatable, Sendable {
    public var canCompileSwift: Bool
    public var canLink: Bool
    public var canSign: Bool
    public var supportsDebugInfo: Bool
    public var supportsIncremental: Bool
    /// 后端自述，例如内部库版本；未接入时写清原因。
    public var detail: String

    public init(
        canCompileSwift: Bool,
        canLink: Bool,
        canSign: Bool,
        supportsDebugInfo: Bool = false,
        supportsIncremental: Bool = false,
        detail: String
    ) {
        self.canCompileSwift = canCompileSwift
        self.canLink = canLink
        self.canSign = canSign
        self.supportsDebugInfo = supportsDebugInfo
        self.supportsIncremental = supportsIncremental
        self.detail = detail
    }

    public static let unavailable = CompilerCapabilities(
        canCompileSwift: false,
        canLink: false,
        canSign: false,
        detail: "尚未链入 Swift 编译器/链接器/签名内部库"
    )
}

public struct CompilerProgress: Equatable, Sendable {
    public var stageDescription: String
    /// 0...1；后端无法估算时为 nil，不要编造百分比。
    public var fraction: Double?
    public var currentFile: String?

    public init(stageDescription: String, fraction: Double? = nil, currentFile: String? = nil) {
        self.stageDescription = stageDescription
        self.fraction = fraction.map { min(max($0, 0), 1) }
        self.currentFile = currentFile
    }
}

public struct CompileOutput: Equatable, Sendable {
    public var objectFiles: [URL]
    public var diagnostics: [CompilerDiagnostic]
    /// 后端原始日志，供控制台展示。
    public var log: String

    public init(objectFiles: [URL], diagnostics: [CompilerDiagnostic] = [], log: String = "") {
        self.objectFiles = objectFiles
        self.diagnostics = diagnostics
        self.log = log
    }

    public var hasErrors: Bool {
        diagnostics.contains { $0.severity == .error }
    }
}

public struct LinkOutput: Equatable, Sendable {
    /// 链接出的 Mach-O 可执行文件位置。
    public var executableURL: URL
    public var diagnostics: [CompilerDiagnostic]
    public var log: String

    public init(executableURL: URL, diagnostics: [CompilerDiagnostic] = [], log: String = "") {
        self.executableURL = executableURL
        self.diagnostics = diagnostics
        self.log = log
    }
}

/// 编译器内部库后端。真后端把 Swift 前端/后端、链接器、签名器
/// 以库形式链进 App 后实现本协议；流水线只依赖协议，不关心内部实现。
public protocol CompilerBackend: Sendable {
    var name: String { get }
    var capabilities: CompilerCapabilities { get }

    func compile(
        _ request: CompileRequest,
        objectOutputDirectory: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> CompileOutput

    func link(
        _ request: CompileRequest,
        objectFiles: [URL],
        executableOutputURL: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> LinkOutput

    /// 对组装好的 .app 做代码签名（写 _CodeSignature 等），
    /// entitlements 须嵌入代码签名（等价 codesign --entitlements）。
    func sign(
        appBundleURL: URL,
        identity: SigningIdentity,
        entitlements: [String: PlistValue],
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws
}

/// 默认后端：什么都没接入。每一步都诚实报错，
/// 让 UI 能明确告诉用户「还不能真编译」，而不是转圈后给假包。
public struct UnavailableCompilerBackend: CompilerBackend {
    public init() {}

    public var name: String { "未接入的编译器后端" }
    public var capabilities: CompilerCapabilities { .unavailable }

    private var notLinkedError: CompilerBridgeError {
        .backendNotLinked(
            backendName: name,
            detail: "Swift 编译器、链接器与签名器内部库尚未链入 MiniXcode"
        )
    }

    public func compile(
        _ request: CompileRequest,
        objectOutputDirectory: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> CompileOutput {
        throw notLinkedError
    }

    public func link(
        _ request: CompileRequest,
        objectFiles: [URL],
        executableOutputURL: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> LinkOutput {
        throw notLinkedError
    }

    public func sign(
        appBundleURL: URL,
        identity: SigningIdentity,
        entitlements: [String: PlistValue],
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws {
        throw notLinkedError
    }
}

// MARK: - 流水线状态机

public enum CompilerPipelineState: Equatable, Sendable {
    case idle
    case validatingSlots
    case compiling
    case linking
    case bundling
    case signing
    case packagingIPA
    case finished(ipaURL: URL, isSigned: Bool)
    case failed(message: String)
    case cancelled

    public var displayText: String {
        switch self {
        case .idle: return "待命"
        case .validatingSlots: return "校验工具链"
        case .compiling: return "编译中"
        case .linking: return "链接中"
        case .bundling: return "组装 App 包"
        case .signing: return "签名中"
        case .packagingIPA: return "打包 IPA"
        case .finished(_, let isSigned): return isSigned ? "完成（已签名 IPA）" : "完成（未签名 IPA）"
        case .failed(let message): return "失败：\(message)"
        case .cancelled: return "已取消"
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .finished, .failed, .cancelled: return true
        case .idle, .validatingSlots, .compiling, .linking,
             .bundling, .signing, .packagingIPA: return false
        }
    }

    /// 合法迁移表。终态只能回到 idle 重新开始；
    /// 运行中任何阶段都可失败/取消，但不能跳阶段（例如没编译就打包）。
    public func canTransition(to next: CompilerPipelineState) -> Bool {
        switch (self, next) {
        case (.idle, .validatingSlots),
             (.validatingSlots, .compiling),
             (.compiling, .linking),
             (.linking, .bundling),
             (.bundling, .signing),
             (.bundling, .packagingIPA),   // 显式允许未签名时跳过签名
             (.signing, .packagingIPA),
             (.packagingIPA, .finished):
            return true
        case (_, .failed), (_, .cancelled):
            return !isTerminal
        case (.finished, .idle), (.failed, .idle), (.cancelled, .idle):
            return true
        default:
            return false
        }
    }
}

public struct CompilerPipelineResult: Equatable, Sendable {
    public var ipaURL: URL
    public var appBundleURL: URL
    public var isSigned: Bool
    public var diagnostics: [CompilerDiagnostic]
    public var log: String
}

/// 编译流水线。用 actor 串行化状态迁移，避免 UI 并发触发两次构建
/// 互相覆盖产物目录。
public actor CompilerPipeline {
    public private(set) var state: CompilerPipelineState = .idle
    private let backend: any CompilerBackend

    public init(backend: any CompilerBackend = UnavailableCompilerBackend()) {
        self.backend = backend
    }

    public var backendName: String { backend.name }
    public var capabilities: CompilerCapabilities { backend.capabilities }

    private func transition(
        to next: CompilerPipelineState,
        onStateChange: @Sendable (CompilerPipelineState) -> Void
    ) throws {
        guard state.canTransition(to: next) else {
            throw CompilerBridgeError.invalidStateTransition(
                from: state.displayText, to: next.displayText
            )
        }
        state = next
        onStateChange(next)
    }

    /// 跑完整流水线。任何一步失败都会把状态置为 failed 并原样抛错；
    /// 后端未接入时在 compiling 阶段报 backendNotLinked，
    /// 不会产出任何假 .app/IPA。
    ///
    /// `onDiagnostics` / `onLog` 在编译、链接各阶段一结束就回调，
    /// 即使随后因 error 诊断抛 `compilationFailed`，诊断页也能拿到
    /// 完整诊断而不是只有一个计数。
    public func run(
        _ request: CompileRequest,
        onStateChange: @escaping @Sendable (CompilerPipelineState) -> Void = { _ in },
        onProgress: @escaping @Sendable (CompilerProgress) -> Void = { _ in },
        onDiagnostics: @escaping @Sendable ([CompilerDiagnostic]) -> Void = { _ in },
        onLog: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> CompilerPipelineResult {
        if state.isTerminal {
            try transition(to: .idle, onStateChange: onStateChange)
        }
        do {
            try transition(to: .validatingSlots, onStateChange: onStateChange)
            try request.validate()

            let fileManager = FileManager.default
            let buildDirectory = request.outputDirectoryURL
                .appendingPathComponent("Build", isDirectory: true)
            let objectDirectory = buildDirectory
                .appendingPathComponent("Objects", isDirectory: true)
            try fileManager.createDirectory(at: objectDirectory, withIntermediateDirectories: true)

            // 编译
            try transition(to: .compiling, onStateChange: onStateChange)
            guard backend.capabilities.canCompileSwift else {
                throw CompilerBridgeError.backendNotLinked(
                    backendName: backend.name,
                    detail: backend.capabilities.detail
                )
            }
            let compileOutput = try await backend.compile(
                request, objectOutputDirectory: objectDirectory, progress: onProgress
            )
            onDiagnostics(compileOutput.diagnostics)
            if !compileOutput.log.isEmpty { onLog(compileOutput.log) }
            if compileOutput.hasErrors {
                throw CompilerBridgeError.compilationFailed(
                    diagnosticCount: compileOutput.diagnostics.count
                )
            }
            guard !compileOutput.objectFiles.isEmpty else {
                throw CompilerBridgeError.compilationFailed(diagnosticCount: 0)
            }
            try Task.checkCancellation()

            // 链接
            try transition(to: .linking, onStateChange: onStateChange)
            guard backend.capabilities.canLink else {
                throw CompilerBridgeError.capabilityMissing(
                    backendName: backend.name, capability: "链接 Mach-O 可执行文件"
                )
            }
            let executableURL = buildDirectory.appendingPathComponent(request.executableName)
            let linkOutput = try await backend.link(
                request,
                objectFiles: compileOutput.objectFiles,
                executableOutputURL: executableURL,
                progress: onProgress
            )
            onDiagnostics(linkOutput.diagnostics)
            if !linkOutput.log.isEmpty { onLog(linkOutput.log) }
            guard fileManager.fileExists(atPath: linkOutput.executableURL.path) else {
                throw CompilerBridgeError.linkFailed("后端未产出可执行文件")
            }
            try Task.checkCancellation()

            // 组装 .app（本文件真做：Info.plist、资源、描述文件、PkgInfo）
            try transition(to: .bundling, onStateChange: onStateChange)
            let appBundleURL = request.outputDirectoryURL
                .appendingPathComponent(request.appBundleName, isDirectory: true)
            try AppBundleAssembler.assemble(
                request: request,
                executableURL: linkOutput.executableURL,
                into: appBundleURL
            )

            // 签名（可显式跳过产未签名包，但结果里 isSigned=false 明说）
            var isSigned = false
            if let identity = request.signingIdentity {
                try transition(to: .signing, onStateChange: onStateChange)
                guard backend.capabilities.canSign else {
                    throw CompilerBridgeError.capabilityMissing(
                        backendName: backend.name, capability: "代码签名"
                    )
                }
                try await backend.sign(
                    appBundleURL: appBundleURL,
                    identity: identity,
                    entitlements: request.entitlements,
                    progress: onProgress
                )
                isSigned = true
            } else if !request.entitlements.isEmpty {
                onLog("未签名 IPA：\(request.entitlements.count) 个 "
                    + "entitlements 键未嵌入代码签名，能力不生效；"
                    + "侧载工具再签名时须带上 .entitlements。")
            }

            // 打包 IPA（stored ZIP，Payload/<App>.app/...）
            try transition(to: .packagingIPA, onStateChange: onStateChange)
            let ipaURL = request.outputDirectoryURL
                .appendingPathComponent("\(request.projectName).ipa")
            try IPAPackager.package(appBundleURL: appBundleURL, to: ipaURL)

            let finishedState = CompilerPipelineState.finished(ipaURL: ipaURL, isSigned: isSigned)
            try transition(to: finishedState, onStateChange: onStateChange)
            return CompilerPipelineResult(
                ipaURL: ipaURL,
                appBundleURL: appBundleURL,
                isSigned: isSigned,
                diagnostics: compileOutput.diagnostics + linkOutput.diagnostics,
                log: [compileOutput.log, linkOutput.log]
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
            )
        } catch is CancellationError {
            state = .cancelled
            onStateChange(.cancelled)
            throw CompilerBridgeError.cancelled
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            state = .failed(message: message)
            onStateChange(.failed(message: message))
            throw error
        }
    }

    public func reset() {
        if state.isTerminal {
            state = .idle
        }
    }
}

// MARK: - .app 组装

/// 把链接产物组装成 .app 目录结构。这一步不依赖编译器后端，
/// 是真实可用的文件操作。
public enum AppBundleAssembler {

    /// .app 内部布局（供 UI 展示与校验）：
    ///   <App>.app/<Executable>
    ///   <App>.app/Info.plist
    ///   <App>.app/PkgInfo
    ///   <App>.app/embedded.mobileprovision（有描述文件时）
    ///   <App>.app/<资源...>
    public static func expectedLayout(request: CompileRequest) -> [String] {
        var layout = [
            "\(request.appBundleName)/\(request.executableName)",
            "\(request.appBundleName)/Info.plist",
            "\(request.appBundleName)/PkgInfo",
        ]
        if request.signingIdentity?.provisioningProfileURL != nil {
            layout.append("\(request.appBundleName)/embedded.mobileprovision")
        }
        layout += request.resources.map {
            "\(request.appBundleName)/\(request.bundleRelativePath(forResource: $0))"
        }
        return layout
    }

    public static func assemble(
        request: CompileRequest,
        executableURL: URL,
        into appBundleURL: URL
    ) throws {
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: appBundleURL.path) {
                try fileManager.removeItem(at: appBundleURL)
            }
            try fileManager.createDirectory(at: appBundleURL, withIntermediateDirectories: true)

            // 可执行文件
            let executableDestination = appBundleURL
                .appendingPathComponent(request.executableName)
            try fileManager.copyItem(at: executableURL, to: executableDestination)
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o755)],
                ofItemAtPath: executableDestination.path
            )

            // Info.plist
            let infoPlist = makeInfoPlist(request: request)
            let infoData = try PropertyListSerialization.data(
                fromPropertyList: infoPlist, format: .xml, options: 0
            )
            try infoData.write(to: appBundleURL.appendingPathComponent("Info.plist"))

            // PkgInfo
            try Data("APPL????".utf8).write(
                to: appBundleURL.appendingPathComponent("PkgInfo")
            )

            // 描述文件
            if let profileURL = request.signingIdentity?.provisioningProfileURL {
                guard fileManager.fileExists(atPath: profileURL.path) else {
                    throw CompilerBridgeError.signingFailed(
                        "描述文件不存在：\(profileURL.lastPathComponent)"
                    )
                }
                try fileManager.copyItem(
                    at: profileURL,
                    to: appBundleURL.appendingPathComponent("embedded.mobileprovision")
                )
            }

            // 资源（登记了相对路径的按路径放，如 zh-Hans.lproj/…，
            // 其余平铺到 .app 根）
            for resource in request.resources {
                guard fileManager.fileExists(atPath: resource.path) else {
                    throw CompilerBridgeError.ioFailure(
                        "资源不存在：\(resource.lastPathComponent)"
                    )
                }
                let destination = appBundleURL.appendingPathComponent(
                    request.bundleRelativePath(forResource: resource)
                )
                try fileManager.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: resource, to: destination)
            }
        } catch let error as CompilerBridgeError {
            throw error
        } catch {
            throw CompilerBridgeError.ioFailure(error.localizedDescription)
        }
    }

    public static func makeInfoPlist(request: CompileRequest) -> [String: Any] {
        var plist: [String: Any] = [
            "CFBundleName": request.projectName,
            "CFBundleDisplayName": request.displayName ?? request.projectName,
            "CFBundleIdentifier": request.bundleIdentifier,
            "CFBundleExecutable": request.executableName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": request.marketingVersion,
            "CFBundleVersion": request.buildVersion,
            "CFBundleInfoDictionaryVersion": "6.0",
            "MinimumOSVersion": request.deploymentTarget,
            "UIDeviceFamily": [1, 2],
            "UISupportedInterfaceOrientations": [
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight",
            ],
            "UILaunchStoryboardName": "",
        ]
        // 项目 Info.plist（表单编辑的那份）覆盖生成默认值，
        // 权限文案/方向/本地化列表等都从这里进包。
        for (key, value) in request.infoPlistOverrides {
            plist[key] = value.foundationValue
        }
        // 这两个键必须与实际产物一致，不许被项目文件改掉。
        plist["CFBundleExecutable"] = request.executableName
        plist["CFBundlePackageType"] = "APPL"
        plist["CFBundleInfoDictionaryVersion"] = "6.0"
        return plist
    }
}

// MARK: - IPA 打包（stored ZIP）

/// IPA 本质是 ZIP：Payload/<App>.app/...。
/// 这里用 stored（不压缩）方式写出，格式真实、侧载工具可识别；
/// 缺点是体积等于 .app 原始大小。将来接 DEFLATE 压缩时只需换写入方式，
/// 目录结构不变。ZIP64 未实现，单文件/总大小超过 4 GB 时明确报错。
public enum IPAPackager {

    public static func package(appBundleURL: URL, to ipaURL: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: appBundleURL.path) else {
            throw CompilerBridgeError.packagingFailed(
                ".app 不存在：\(appBundleURL.lastPathComponent)"
            )
        }
        let appName = appBundleURL.lastPathComponent
        var entries: [(archivePath: String, fileURL: URL?, isDirectory: Bool)] = [
            ("Payload/", nil, true),
            ("Payload/\(appName)/", nil, true),
        ]

        guard let enumerator = fileManager.enumerator(
            at: appBundleURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            throw CompilerBridgeError.packagingFailed("无法枚举 .app 内容")
        }
        let basePath = appBundleURL.standardizedFileURL.path
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )
            let isDirectory = values?.isDirectory ?? false
            let relative = String(
                fileURL.standardizedFileURL.path.dropFirst(basePath.count + 1)
            )
            guard !relative.isEmpty else { continue }
            entries.append((
                archivePath: "Payload/\(appName)/\(relative)" + (isDirectory ? "/" : ""),
                fileURL: isDirectory ? nil : fileURL,
                isDirectory: isDirectory
            ))
        }
        entries.sort { $0.archivePath < $1.archivePath }

        do {
            try StoredZipWriter.write(entries: entries, to: ipaURL)
        } catch let error as CompilerBridgeError {
            throw error
        } catch {
            throw CompilerBridgeError.packagingFailed(error.localizedDescription)
        }
    }
}

/// 最小 stored ZIP 写入器：local header + central directory + EOCD。
/// CRC-32 现算；时间戳用固定值保证产物可复现。
enum StoredZipWriter {
    struct CentralRecord {
        var archivePath: String
        var crc32: UInt32
        var size: UInt32
        var localHeaderOffset: UInt32
        var isDirectory: Bool
    }

    static func write(
        entries: [(archivePath: String, fileURL: URL?, isDirectory: Bool)],
        to destinationURL: URL
    ) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        _ = fileManager.createFile(atPath: destinationURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }

        var offset: UInt64 = 0
        var centralRecords: [CentralRecord] = []

        func writeData(_ data: Data) throws {
            try handle.write(contentsOf: data)
            offset += UInt64(data.count)
        }
        func appendUInt16(_ value: UInt16, to data: inout Data) {
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        func appendUInt32(_ value: UInt32, to data: inout Data) {
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
            data.append(UInt8(truncatingIfNeeded: value >> 16))
            data.append(UInt8(truncatingIfNeeded: value >> 24))
        }

        for entry in entries {
            let fileData: Data
            if let fileURL = entry.fileURL {
                fileData = try Data(contentsOf: fileURL)
            } else {
                fileData = Data()
            }
            guard fileData.count <= Int(UInt32.max), offset <= UInt64(UInt32.max) else {
                throw CompilerBridgeError.packagingFailed(
                    "产物超过 4 GB，stored ZIP（无 ZIP64）无法打包"
                )
            }
            let crc = CRC32.checksum(of: fileData)
            let nameBytes = Data(entry.archivePath.utf8)
            let localHeaderOffset = UInt32(offset)

            var header = Data()
            appendUInt32(0x0403_4B50, to: &header)          // local file header
            appendUInt16(20, to: &header)                    // version needed
            appendUInt16(0x0800, to: &header)                // UTF-8 文件名标记
            appendUInt16(0, to: &header)                     // stored
            appendUInt16(0, to: &header)                     // DOS 时间（固定）
            appendUInt16(0x21, to: &header)                  // DOS 日期 1980-01-01
            appendUInt32(crc, to: &header)
            appendUInt32(UInt32(fileData.count), to: &header)
            appendUInt32(UInt32(fileData.count), to: &header)
            appendUInt16(UInt16(nameBytes.count), to: &header)
            appendUInt16(0, to: &header)                     // extra 长度
            header.append(nameBytes)
            try writeData(header)
            try writeData(fileData)

            centralRecords.append(CentralRecord(
                archivePath: entry.archivePath,
                crc32: crc,
                size: UInt32(fileData.count),
                localHeaderOffset: localHeaderOffset,
                isDirectory: entry.isDirectory
            ))
        }

        let centralDirectoryOffset = offset
        for record in centralRecords {
            let nameBytes = Data(record.archivePath.utf8)
            var header = Data()
            appendUInt32(0x0201_4B50, to: &header)          // central directory
            appendUInt16(20, to: &header)                    // version made by
            appendUInt16(20, to: &header)                    // version needed
            appendUInt16(0x0800, to: &header)
            appendUInt16(0, to: &header)
            appendUInt16(0, to: &header)
            appendUInt16(0x21, to: &header)
            appendUInt32(record.crc32, to: &header)
            appendUInt32(record.size, to: &header)
            appendUInt32(record.size, to: &header)
            appendUInt16(UInt16(nameBytes.count), to: &header)
            appendUInt16(0, to: &header)                     // extra
            appendUInt16(0, to: &header)                     // comment
            appendUInt16(0, to: &header)                     // disk number
            appendUInt16(0, to: &header)                     // internal attributes
            // external attributes：目录 0o40755、文件 0o100644（Unix 模式 << 16）
            let unixMode: UInt32 = record.isDirectory ? 0o40755 : 0o100644
            appendUInt32(unixMode << 16, to: &header)
            appendUInt32(record.localHeaderOffset, to: &header)
            header.append(nameBytes)
            try writeData(header)
        }
        let centralDirectorySize = offset - centralDirectoryOffset

        var end = Data()
        appendUInt32(0x0605_4B50, to: &end)                  // end of central directory
        appendUInt16(0, to: &end)
        appendUInt16(0, to: &end)
        appendUInt16(UInt16(centralRecords.count), to: &end)
        appendUInt16(UInt16(centralRecords.count), to: &end)
        appendUInt32(UInt32(centralDirectorySize), to: &end)
        appendUInt32(UInt32(centralDirectoryOffset), to: &end)
        appendUInt16(0, to: &end)                            // comment 长度
        try writeData(end)
    }
}

/// CRC-32（IEEE，多项式 0xEDB88320），ZIP 校验用。
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 {
            crc = (crc & 1) != 0 ? (0xEDB8_8320 ^ (crc >> 1)) : (crc >> 1)
        }
        return crc
    }

    static func checksum(of data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

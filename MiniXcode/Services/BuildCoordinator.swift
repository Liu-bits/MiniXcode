import Combine
import Foundation

// MARK: - 构建日志

public enum BuildLogLevel: String, Codable, Equatable, Sendable {
    case info
    case success
    case warning
    case error
}

/// 日志页的级别筛选。
public enum BuildLogFilter: String, CaseIterable, Equatable, Sendable {
    case all
    case errors
    case warnings

    public func title(chinese: Bool) -> String {
        switch self {
        case .all: return chinese ? "全部" : "All"
        case .errors: return chinese ? "错误" : "Errors"
        case .warnings: return chinese ? "警告" : "Warnings"
        }
    }

    public func includes(_ level: BuildLogLevel) -> Bool {
        switch self {
        case .all: return true
        case .errors: return level == .error
        case .warnings: return level == .warning
        }
    }
}

/// 一条构建日志：阶段 + 时间 + 内容。日志页与持久化记录共用。
public struct BuildLogEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    /// 阶段名，如「校验工具链」「编译中」「打包 IPA」。
    public var stage: String
    public var level: BuildLogLevel
    public var message: String

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        stage: String,
        level: BuildLogLevel = .info,
        message: String
    ) {
        self.id = id
        self.date = date
        self.stage = stage
        self.level = level
        self.message = message
    }
}

// MARK: - 诊断汇总

/// 诊断计数与排序（错误在前，其次警告/注记，再按文件与行号）。
public struct DiagnosticSummary: Equatable, Sendable {
    public var errorCount: Int
    public var warningCount: Int
    public var noteCount: Int

    public init(diagnostics: [CompilerDiagnostic]) {
        errorCount = diagnostics.filter { $0.severity == .error }.count
        warningCount = diagnostics.filter { $0.severity == .warning }.count
        noteCount = diagnostics.count - errorCount - warningCount
    }

    public static func sorted(_ diagnostics: [CompilerDiagnostic]) -> [CompilerDiagnostic] {
        diagnostics.sorted { lhs, rhs in
            let leftRank = severityRank(lhs.severity)
            let rightRank = severityRank(rhs.severity)
            if leftRank != rightRank { return leftRank < rightRank }
            let leftFile = lhs.filePath ?? ""
            let rightFile = rhs.filePath ?? ""
            if leftFile != rightFile { return leftFile < rightFile }
            return (lhs.line ?? 0) < (rhs.line ?? 0)
        }
    }

    private static func severityRank(_ severity: CompilerDiagnosticSeverity) -> Int {
        switch severity {
        case .error: return 0
        case .warning: return 1
        case .note: return 2
        case .remark: return 3
        }
    }
}

/// 按文件聚合的构建诊断（Issue Navigator 式分组）。
/// filePath 为 nil 表示编译器没给出文件位置（归到「其他」组）。
public struct DiagnosticFileGroup: Identifiable, Equatable, Sendable {
    public let filePath: String?
    public let diagnostics: [CompilerDiagnostic]

    public var id: String { filePath ?? "__no_file__" }

    /// 文件名（路径最后一段）；无路径返回 nil。
    public var fileName: String? {
        guard let filePath, !filePath.isEmpty else { return nil }
        let name = (filePath as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }

    public var counts: DiagnosticSummary {
        DiagnosticSummary(diagnostics: diagnostics)
    }

    /// 按文件分组：组内按行号→列号→严重度排序；组间按
    /// 错误多的在前、总数多的在前、路径字典序；无文件组殿后。
    public static func groupedByFile(
        _ diagnostics: [CompilerDiagnostic]
    ) -> [DiagnosticFileGroup] {
        var byFile: [String: [CompilerDiagnostic]] = [:]
        var noFile: [CompilerDiagnostic] = []
        for diagnostic in diagnostics {
            if let path = diagnostic.filePath, !path.isEmpty {
                byFile[path, default: []].append(diagnostic)
            } else {
                noFile.append(diagnostic)
            }
        }
        var groups = byFile.map { path, items in
            DiagnosticFileGroup(
                filePath: path,
                diagnostics: sortWithinFile(items)
            )
        }.sorted { lhs, rhs in
            let left = lhs.counts
            let right = rhs.counts
            if left.errorCount != right.errorCount {
                return left.errorCount > right.errorCount
            }
            if lhs.diagnostics.count != rhs.diagnostics.count {
                return lhs.diagnostics.count > rhs.diagnostics.count
            }
            return (lhs.filePath ?? "") < (rhs.filePath ?? "")
        }
        if !noFile.isEmpty {
            groups.append(DiagnosticFileGroup(
                filePath: nil,
                diagnostics: sortWithinFile(noFile)
            ))
        }
        return groups
    }

    private static func sortWithinFile(
        _ items: [CompilerDiagnostic]
    ) -> [CompilerDiagnostic] {
        items.sorted { lhs, rhs in
            let leftLine = lhs.line ?? Int.max
            let rightLine = rhs.line ?? Int.max
            if leftLine != rightLine { return leftLine < rightLine }
            let leftColumn = lhs.column ?? Int.max
            let rightColumn = rhs.column ?? Int.max
            if leftColumn != rightColumn { return leftColumn < rightColumn }
            let leftRank = severityRank(lhs.severity)
            let rightRank = severityRank(rhs.severity)
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.message < rhs.message
        }
    }

    private static func severityRank(
        _ severity: CompilerDiagnosticSeverity
    ) -> Int {
        switch severity {
        case .error: return 0
        case .warning: return 1
        case .note: return 2
        case .remark: return 3
        }
    }
}

// MARK: - 构建记录 / 产物

/// 最近一次构建的完整记录，落盘为 JSON，重启后诊断/日志页仍可看。
public struct BuildRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var projectName: String
    public var backendName: String
    public var startedAt: Date
    public var finishedAt: Date?
    public var succeeded: Bool
    public var failureMessage: String?
    public var diagnostics: [CompilerDiagnostic]
    public var logEntries: [BuildLogEntry]
    /// IPA 相对构建根目录的路径；没产出为 nil，不编造。
    public var ipaRelativePath: String?
    public var isSigned: Bool
    /// 构建用途（run/archive）；老记录没有此字段，解码默认 run。
    public var purpose: BuildPurpose
    /// .xcarchive 相对构建根目录的路径（仅 Archive 成功时）。
    public var archiveRelativePath: String?

    public init(
        id: UUID = UUID(),
        projectName: String,
        backendName: String,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        succeeded: Bool = false,
        failureMessage: String? = nil,
        diagnostics: [CompilerDiagnostic] = [],
        logEntries: [BuildLogEntry] = [],
        ipaRelativePath: String? = nil,
        isSigned: Bool = false,
        purpose: BuildPurpose = .run,
        archiveRelativePath: String? = nil
    ) {
        self.id = id
        self.projectName = projectName
        self.backendName = backendName
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.succeeded = succeeded
        self.failureMessage = failureMessage
        self.diagnostics = diagnostics
        self.logEntries = logEntries
        self.ipaRelativePath = ipaRelativePath
        self.isSigned = isSigned
        self.purpose = purpose
        self.archiveRelativePath = archiveRelativePath
    }

    // 老版本 last-build.json 没有 purpose/archiveRelativePath：
    // 解码给默认值，不让旧记录因为加字段就读不出来。
    private enum CodingKeys: String, CodingKey {
        case id, projectName, backendName, startedAt, finishedAt
        case succeeded, failureMessage, diagnostics, logEntries
        case ipaRelativePath, isSigned, purpose, archiveRelativePath
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        projectName = try container.decode(String.self, forKey: .projectName)
        backendName = try container.decode(String.self, forKey: .backendName)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        finishedAt = try container.decodeIfPresent(
            Date.self, forKey: .finishedAt
        )
        succeeded = try container.decode(Bool.self, forKey: .succeeded)
        failureMessage = try container.decodeIfPresent(
            String.self, forKey: .failureMessage
        )
        diagnostics = try container.decode(
            [CompilerDiagnostic].self, forKey: .diagnostics
        )
        logEntries = try container.decode(
            [BuildLogEntry].self, forKey: .logEntries
        )
        ipaRelativePath = try container.decodeIfPresent(
            String.self, forKey: .ipaRelativePath
        )
        isSigned = try container.decode(Bool.self, forKey: .isSigned)
        purpose = try container.decodeIfPresent(
            BuildPurpose.self, forKey: .purpose
        ) ?? .run
        archiveRelativePath = try container.decodeIfPresent(
            String.self, forKey: .archiveRelativePath
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(projectName, forKey: .projectName)
        try container.encode(backendName, forKey: .backendName)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encodeIfPresent(finishedAt, forKey: .finishedAt)
        try container.encode(succeeded, forKey: .succeeded)
        try container.encodeIfPresent(failureMessage, forKey: .failureMessage)
        try container.encode(diagnostics, forKey: .diagnostics)
        try container.encode(logEntries, forKey: .logEntries)
        try container.encodeIfPresent(ipaRelativePath, forKey: .ipaRelativePath)
        try container.encode(isSigned, forKey: .isSigned)
        try container.encode(purpose, forKey: .purpose)
        try container.encodeIfPresent(
            archiveRelativePath, forKey: .archiveRelativePath
        )
    }
}

/// 磁盘上真实存在的 IPA 产物（扫描构建目录得到，不是登记表）。
public struct BuildArtifact: Identifiable, Equatable, Sendable {
    public var url: URL
    public var byteCount: Int64
    public var modifiedAt: Date

    public var id: String { url.path }
    public var fileName: String { url.lastPathComponent }
}

// MARK: - 构建输入

public struct BuildInput: Sendable {
    public var project: MiniXcodeProject
    public var slots: [ArchiveSlot]
    public var slotRootURL: URL
    public var signingIdentity: SigningIdentity?
    public var allowUnsignedIPA: Bool
    public var optimization: CompilerOptimization
    /// 构建用的 Scheme（名称/Run 配置/启动参数/环境变量）。
    /// 配置进 CompileRequest（Debug → -D DEBUG），其余进构建日志。
    public var scheme: MiniXcodeScheme?
    /// 用途：run 用 Run 配置，archive 用 Archive 配置并在
    /// 成功后组装 .xcarchive（见 ArchiveExport.swift）。
    public var purpose: BuildPurpose

    public init(
        project: MiniXcodeProject,
        slots: [ArchiveSlot],
        slotRootURL: URL,
        signingIdentity: SigningIdentity? = nil,
        allowUnsignedIPA: Bool = false,
        optimization: CompilerOptimization = .none,
        scheme: MiniXcodeScheme? = nil,
        purpose: BuildPurpose = .run
    ) {
        self.project = project
        self.slots = slots
        self.slotRootURL = slotRootURL
        self.signingIdentity = signingIdentity
        self.allowUnsignedIPA = allowUnsignedIPA
        self.optimization = optimization
        self.scheme = scheme
        self.purpose = purpose
    }
}

// MARK: - 流水线事件队列

/// 流水线回调在 actor 线程触发，UI 状态在主线程。
/// 回调先同步入队再调度主线程排空，保证日志顺序不乱。
private final class BuildEventQueue: @unchecked Sendable {
    enum Event {
        case state(CompilerPipelineState)
        case progress(CompilerProgress)
        case diagnostics([CompilerDiagnostic])
        case backendLog(String)
    }

    private let lock = NSLock()
    private var events: [Event] = []

    func push(_ event: Event) {
        lock.lock()
        events.append(event)
        lock.unlock()
    }

    func drain() -> [Event] {
        lock.lock()
        defer { lock.unlock() }
        let drained = events
        events = []
        return drained
    }
}

// MARK: - 构建协调器

/// 构建页/诊断页/日志页/IPA 页的单一数据源，接 `CompilerPipeline`。
///
/// 真做的事情：把项目文件落盘成源文件、构造 CompileRequest、
/// 跑流水线、聚合阶段/进度/诊断/后端日志、持久化构建记录、
/// 扫描与导出真实 IPA。后端未接入时流水线如实失败，
/// 这里不会生成任何假诊断或假 IPA。
/// 类本身不绑 MainActor（App/WorkspaceStore 要同步创建它），
/// 构建与状态变更方法绑主线程，@Published 只在主线程改。
public final class BuildCoordinator: ObservableObject {
    @Published public private(set) var pipelineState: CompilerPipelineState = .idle
    @Published public private(set) var progress: CompilerProgress?
    @Published public private(set) var diagnostics: [CompilerDiagnostic] = []
    @Published public private(set) var logEntries: [BuildLogEntry] = []
    @Published public private(set) var lastRecord: BuildRecord?
    @Published public private(set) var artifacts: [BuildArtifact] = []
    /// 已有 .xcarchive（扫描 Archives/ 得到，Organizer 式列表）。
    @Published public private(set) var archives: [ProductArchiveArtifact] = []
    @Published public private(set) var isBuilding = false

    /// 构建选项（构建页可改）：允许未签名 IPA、优化等级。
    /// 默认不允许未签名，避免拿到装不上的包还以为成功。
    @Published public var allowUnsignedIPA = false
    @Published public var optimization: CompilerOptimization = .none

    public let backendName: String
    public let capabilities: CompilerCapabilities
    /// 构建根目录：<root>/<项目>/Sources、<root>/<项目>/Output、last-build.json。
    public let buildsRoot: URL

    private let pipeline: CompilerPipeline
    private var buildTask: Task<Void, Never>?
    private var currentStage = "待命"

    public init(
        backend: any CompilerBackend = UnavailableCompilerBackend(),
        buildsRoot: URL = BuildCoordinator.defaultBuildsRoot()
    ) {
        self.backendName = backend.name
        self.capabilities = backend.capabilities
        self.buildsRoot = buildsRoot
        self.pipeline = CompilerPipeline(backend: backend)
        restoreLastRecord()
        refreshArtifacts()
        refreshArchives()
    }

    public static func defaultBuildsRoot() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("Builds", isDirectory: true)
    }

    public var diagnosticSummary: DiagnosticSummary {
        DiagnosticSummary(diagnostics: diagnostics)
    }

    public var sortedDiagnostics: [CompilerDiagnostic] {
        DiagnosticSummary.sorted(diagnostics)
    }

    public var hasBuilt: Bool { lastRecord != nil }

    /// 最近一次构建产出的 IPA（文件仍在磁盘上才返回）。
    public var lastIPAURL: URL? {
        guard let relative = lastRecord?.ipaRelativePath else { return nil }
        let url = buildsRoot.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 归档根目录：<buildsRoot>/Archives/*.xcarchive。
    public var archivesRoot: URL {
        buildsRoot.appendingPathComponent("Archives", isDirectory: true)
    }

    /// 最近一次 Archive 产出的 .xcarchive（仍在磁盘上才返回）。
    public var lastArchiveURL: URL? {
        guard let relative = lastRecord?.archiveRelativePath else {
            return nil
        }
        let url = buildsRoot.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 项目含 C/C++ 文件时不能在本机编译，构建入口统一用这段用户文案。
    public static let cFamilyBuildUnsupportedMessage =
        "这个项目包含 C/C++ 文件：当前版本可以在设备上编辑，"
        + "但不支持在本机编译 C/C++。要生成 IPA，请在 Mac 上用 Xcode 构建。"

    /// 项目里是否有 C/C++ 源文件或头文件（.c/.cpp/.cc/.h/.hpp 等）。
    public static func containsCFamilySources(
        in project: MiniXcodeProject
    ) -> Bool {
        project.files.contains {
            MXSourceLanguage.isCFamily(
                fileExtension: ($0.relativePath as NSString).pathExtension
            )
        }
    }

    public func refreshArchives() {
        archives = ProductArchiveExporter.scanArchives(in: archivesRoot)
    }

    // MARK: 启动 / 取消

    public func startBuild(_ input: BuildInput) {
        guard !isBuilding else { return }
        buildTask = Task { @MainActor [weak self] in
            await self?.build(input)
        }
    }

    public func cancelBuild() {
        buildTask?.cancel()
    }

    /// 跑一次完整构建。失败不抛错给 UI，原因进日志与 lastRecord。
    @MainActor
    public func build(_ input: BuildInput) async {
        guard !isBuilding else { return }
        isBuilding = true
        diagnostics = []
        logEntries = []
        progress = nil
        currentStage = "准备"
        var record = BuildRecord(
            projectName: input.project.name,
            backendName: backendName,
            purpose: input.purpose
        )
        appendLog(
            stage: "准备",
            message: "\(input.purpose.displayName(chinese: true)) "
                + "\(input.project.name)（\(input.project.bundleIdentifier)）"
        )
        if Self.containsCFamilySources(in: input.project) {
            let message = Self.cFamilyBuildUnsupportedMessage
            appendLog(stage: "准备", level: .warning, message: message)
            record.succeeded = false
            record.failureMessage = message
            pipelineState = .failed(message: message)
            record.finishedAt = Date()
            record.diagnostics = diagnostics
            record.logEntries = logEntries
            lastRecord = record
            persist(record)
            refreshArtifacts()
            refreshArchives()
            isBuilding = false
            buildTask = nil
            return
        }
        appendLog(stage: "准备", message: "编译器：\(backendName)；\(capabilities.detail)")
        if let scheme = input.scheme {
            let configuration = input.purpose.configuration(in: scheme)
            appendLog(
                stage: "准备",
                message: "Scheme \(scheme.name)："
                    + "\(input.purpose == .archive ? "Archive" : "Run") "
                    + "\(configuration.displayName)"
                    + " · \(input.optimization.swiftcFlag) · \(scheme.destination)"
            )
            if input.purpose == .archive {
                appendLog(
                    stage: "准备",
                    message: "Archive 用 Archive 配置与该配置默认优化"
                        + "（\(input.optimization.swiftcFlag)），不借用 Run 的"
                        + "优化等级；成功后组装 .xcarchive（无 dSYM）"
                )
            }
            // 启动参数/环境变量只对 Run 有意义，Archive 不登记注入。
            let arguments = input.purpose == .run
                ? scheme.enabledLaunchArguments : []
            if !arguments.isEmpty {
                appendLog(
                    stage: "准备",
                    level: .warning,
                    message: "启动参数已登记（\(arguments.joined(separator: " "))），"
                        + "当前版本还不能启用真机里的 App，启动参数暂未生效"
                )
            }
            let variables = input.purpose == .run
                ? scheme.enabledEnvironmentVariables : []
            if !variables.isEmpty {
                appendLog(
                    stage: "准备",
                    level: .warning,
                    message: "环境变量已登记（"
                        + variables.map { "\($0.name)=\($0.value)" }
                            .joined(separator: ", ")
                        + "），当前版本还不能启用真机里的 App，环境变量暂未生效"
                )
            }
        }
        if !input.project.packageDependencies.isEmpty {
            // 包依赖只登记/校验，编译器内部库未接入前不下载、不链接，
            // 日志明说，避免以为依赖已经进包。
            appendLog(
                stage: "准备",
                level: .warning,
                message: "\(input.project.packageDependencies.count) 个 SPM 包依赖"
                    + "（\(input.project.packageDependencies.map(\.name).joined(separator: "、"))）"
                    + "尚未参与编译：当前版本暂不下载源码，也不链接到 App"
            )
        }
        if input.signingIdentity == nil {
            appendLog(
                stage: "准备",
                level: .warning,
                message: input.allowUnsignedIPA
                    ? "无签名材料，已显式允许未签名 IPA（需侧载工具再签名）"
                    : "无签名材料且未允许未签名 IPA，校验阶段会失败"
            )
        }

        let queue = BuildEventQueue()
        do {
            // 模拟器/未知目标在进流水线前拦下：不能拿真机参数
            // 冒充模拟器构建，也不能对认不出的目标乱猜。
            if let scheme = input.scheme,
               let blocker = RunDestination(
                   storageValue: scheme.destination
               ).buildBlocker() {
                throw CompilerBridgeError.invalidRequest(blocker)
            }
            let request = try makeRequest(input: input)
            appendLog(
                stage: "准备",
                message: "swiftc " + request.swiftcArguments(
                    objectOutputDirectory: request.outputDirectoryURL
                        .appendingPathComponent("Build/Objects", isDirectory: true)
                ).joined(separator: " ")
            )
            let result = try await pipeline.run(
                request,
                onStateChange: { [weak self] state in
                    queue.push(.state(state))
                    Task { @MainActor in self?.drain(queue) }
                },
                onProgress: { [weak self] progress in
                    queue.push(.progress(progress))
                    Task { @MainActor in self?.drain(queue) }
                },
                onDiagnostics: { [weak self] diagnostics in
                    queue.push(.diagnostics(diagnostics))
                    Task { @MainActor in self?.drain(queue) }
                },
                onLog: { [weak self] log in
                    queue.push(.backendLog(log))
                    Task { @MainActor in self?.drain(queue) }
                }
            )
            drain(queue)
            record.isSigned = result.isSigned
            record.ipaRelativePath = relativePath(of: result.ipaURL)
            appendLog(
                stage: "完成",
                level: .success,
                message: "IPA 已生成：\(result.ipaURL.lastPathComponent)"
                    + (result.isSigned ? "（已签名）" : "（未签名）")
            )
            if input.purpose == .archive {
                // 组装 .xcarchive：失败则整次 Archive 算失败
                // （IPA 虽已生成，日志与记录如实保留）。
                let scheme = input.scheme
                let archive = try ProductArchiveExporter.createArchive(
                    appBundleURL: result.appBundleURL,
                    projectName: input.project.name,
                    schemeName: scheme?.name ?? input.project.name,
                    configuration: input.purpose.configuration(in: scheme),
                    optimization: input.optimization,
                    destination: scheme?.destination ?? "我的 iPhone",
                    isSigned: result.isSigned,
                    teamIdentifier: input.signingIdentity?.teamIdentifier,
                    backendName: backendName,
                    into: archivesRoot
                )
                record.archiveRelativePath = relativePath(of: archive.url)
                appendLog(
                    stage: "Archive",
                    level: .success,
                    message: "归档已生成：\(archive.fileName)"
                        + (result.isSigned ? "（已签名）" : "（未签名）")
                        + "；无 dSYM，可在构建页「归档」导出 IPA/ZIP"
                )
            }
            record.succeeded = true
        } catch {
            drain(queue)
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            record.succeeded = false
            record.failureMessage = message
            // 进流水线前就失败（目标拦截/落盘/归档组装）时流水线
            // 状态可能还停在旧值，这里补终态，顶部状态才不假装
            // 还在构建。流水线内部失败已由回调置终态，不覆盖。
            if !pipelineState.isTerminal {
                pipelineState = (error as? CompilerBridgeError) == .cancelled
                    ? .cancelled
                    : .failed(message: message)
            }
            if case CompilerBridgeError.cancelled = error {
                appendLog(stage: currentStage, level: .warning, message: "构建已取消")
            } else {
                appendLog(stage: currentStage, level: .error, message: message)
            }
        }

        record.finishedAt = Date()
        record.diagnostics = diagnostics
        record.logEntries = logEntries
        lastRecord = record
        persist(record)
        refreshArtifacts()
        refreshArchives()
        isBuilding = false
        buildTask = nil
    }

    @MainActor
    private func drain(_ queue: BuildEventQueue) {
        for event in queue.drain() {
            switch event {
            case .state(let state):
                pipelineState = state
                currentStage = state.displayText
                appendLog(stage: state.displayText, message: "阶段：\(state.displayText)")
            case .progress(let progress):
                self.progress = progress
                let file = progress.currentFile.map { "（\($0)）" } ?? ""
                let message = progress.stageDescription + file
                // 后端可能高频报进度，相同内容不重复进日志。
                if logEntries.last?.message != message {
                    appendLog(stage: currentStage, message: message)
                }
            case .diagnostics(let incoming):
                diagnostics.append(contentsOf: incoming)
                for diagnostic in incoming {
                    appendLog(
                        stage: currentStage,
                        level: diagnostic.severity == .error ? .error
                            : diagnostic.severity == .warning ? .warning : .info,
                        message: diagnostic.displayText
                    )
                }
            case .backendLog(let log):
                for line in log.split(separator: "\n") where !line.isEmpty {
                    // 后端日志里能解析的诊断行，若后端没单独给诊断，补进诊断列表。
                    if let parsed = CompilerDiagnostic.parse(swiftcLine: String(line)),
                       !diagnostics.contains(where: {
                           $0.message == parsed.message
                               && $0.filePath == parsed.filePath
                               && $0.line == parsed.line
                       }) {
                        diagnostics.append(parsed)
                    }
                    appendLog(stage: currentStage, message: String(line))
                }
            }
        }
    }

    private func appendLog(
        stage: String,
        level: BuildLogLevel = .info,
        message: String
    ) {
        logEntries.append(BuildLogEntry(stage: stage, level: level, message: message))
    }

    public func clearLog() {
        guard !isBuilding else { return }
        logEntries = []
    }

    /// 按级别与关键词过滤日志；关键词分词后全部命中
    /// （消息、阶段名、级别），大小写不敏感。
    public static func filteredLogEntries(
        _ entries: [BuildLogEntry],
        filter: BuildLogFilter = .all,
        searchText: String = ""
    ) -> [BuildLogEntry] {
        let tokens = searchText.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
        return entries.filter { entry in
            guard filter.includes(entry.level) else { return false }
            if tokens.isEmpty { return true }
            let haystack = (entry.stage + "\n" + entry.level.rawValue
                + "\n" + entry.message).lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    public var plainTextLog: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return logEntries.map { entry in
            "[\(formatter.string(from: entry.date))] [\(entry.stage)] \(entry.message)"
        }.joined(separator: "\n")
    }

    // MARK: 请求构造（项目文件落盘）

    /// 资源文件扩展名：其余非 Swift 文件不进 .app，避免把 README 等塞进包。
    static let resourceExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "pdf", "json", "plist",
        "txt", "strings", "storyboard", "xib", "ttf", "otf",
        "mp3", "wav", "m4a", "mov", "mp4", "xcassets",
    ]

    private func makeRequest(input: BuildInput) throws -> CompileRequest {
        let projectDirectory = buildsRoot.appendingPathComponent(
            Self.directoryName(for: input.project.name), isDirectory: true
        )
        let sourcesDirectory = projectDirectory
            .appendingPathComponent("Sources", isDirectory: true)
        let outputDirectory = projectDirectory
            .appendingPathComponent("Output", isDirectory: true)
        let materialized = try Self.materialize(
            project: input.project, into: sourcesDirectory
        )
        if materialized.ignoredCount > 0 {
            appendLog(
                stage: "准备",
                message: "\(materialized.ignoredCount) 个非源码/非资源文件未参与构建"
            )
        }
        for note in materialized.notes {
            appendLog(stage: "准备", message: note)
        }
        // Info.plist 表单值优先：显示名/版本/最低系统与项目记录不一致时
        // 以 plist 为准（保存表单时已同步回项目，这里再兜一层）。
        let overrides = materialized.infoPlistOverrides
        func overrideString(_ key: String) -> String? {
            let value = overrides[key]?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (value?.isEmpty == false) ? value : nil
        }
        return CompileRequest(
            projectName: input.project.name,
            bundleIdentifier: overrideString("CFBundleIdentifier")
                ?? input.project.bundleIdentifier,
            sources: materialized.sources,
            resources: materialized.resources,
            deploymentTarget: overrideString("MinimumOSVersion")
                ?? input.project.minimumOSVersion,
            optimization: input.optimization,
            buildConfiguration: input.purpose.configuration(
                in: input.scheme
            ),
            slots: input.slots,
            slotRootURL: input.slotRootURL,
            signingIdentity: input.signingIdentity,
            allowUnsignedIPA: input.allowUnsignedIPA,
            outputDirectoryURL: outputDirectory,
            displayName: overrideString("CFBundleDisplayName"),
            marketingVersion: overrideString("CFBundleShortVersionString")
                ?? "1.0",
            buildVersion: overrideString("CFBundleVersion") ?? "1",
            infoPlistOverrides: overrides,
            resourceRelativePaths: materialized.resourceRelativePaths,
            entitlements: materialized.entitlements
        )
    }

    /// 把项目文件写到磁盘：.swift 是源文件，资源扩展名是资源，其余忽略。
    /// 每次构建前清空目录，删掉的文件不会残留参与编译。
    ///
    /// 特殊文件真处理，不平铺乱塞：
    /// - 根目录 Info.plist：解析成覆盖键值进 CompileRequest（组装器合并），
    ///   解析失败直接报错，不静默用默认值。
    /// - *.xcstrings：编译成各语言 <lang>.lproj/<名>.strings 资源。
    /// - *.lproj/*.strings：保留 lproj 路径进 .app。
    /// - *.entitlements：解析 + 校验成键值进 CompileRequest，
    ///   签名时嵌入代码签名，不当资源进 .app；多份取层级最浅的，
    ///   其余在 notes 里说明未使用。解析/校验失败直接报错。
    /// - *.xcassets/**：actool 未接入，不编译 Assets.car，跳过并在
    ///   notes 里如实说明（图标/颜色暂不进包）。
    /// - 次级 target（目录下 Info.plist 含 NSExtension，如
    ///   Widget/Live Activity/分享/通知服务；含 NSAppClip
    ///   的 App Clip；含 WK* 键的 watchOS App；
    ///   UIDeviceFamily=[3]+APPL 的 tvOS App）：独立
    ///   target 的文件整目录排除出主 App 编译（其
    ///   @main/Info.plist/entitlements 都不混进宿主），
    ///   notes 里明说多 target 后端未接入、本次 IPA 不含
    ///   该扩展/App Clip/watchOS/tvOS App，不假装已嵌入
    ///   PlugIns/、AppClips/ 或 Watch/（手表/电视 App
    ///   还须 watchOS / AppleTVOS SDK 编，iOS SDK 编
    ///   不了；tvOS 版本来也不嵌进 iOS IPA，是独立的
    ///   电视构建）。
    /// - Mac Catalyst 适配源码是宿主源码，照常参与 iOS
    ///   编译（Catalyst 分支不取）；开启说明与沙盒示例
    ///   不进 .app。notes 里明说本次 IPA 只有 iOS 版、
    ///   不含 Mac 版，不假装已构建 Catalyst。
    /// - visionOS 适配源码同理是宿主源码，照常参与 iOS
    ///   编译（visionOS 分支不取，沉浸空间整文件为空）；
    ///   开启说明不进 .app。notes 里明说本次 IPA 只有
    ///   iOS 版、不含 visionOS 版（槽位无 XROS.sdk），
    ///   不假装已构建 visionOS，Designed for iPad
    ///   兼容模式也不算适配。
    /// - SwiftData/Core Data 模型源码是宿主源码，照常
    ///   参与 iOS 编译；接线说明不进 .app。
    ///   .xcdatamodeld/**：momc 未接入，不编译成
    ///   .momd、不进 .app，notes 明说靠 Persistence
    ///   程序化同构模型兜底。SwiftData 项目最低系统
    ///   低于 17.0 时 notes 警告可用性错误。
    static func materialize(
        project: MiniXcodeProject,
        into directory: URL
    ) throws -> (
        sources: [CompilerSourceFile],
        resources: [URL],
        ignoredCount: Int,
        infoPlistOverrides: [String: PlistValue],
        resourceRelativePaths: [String: String],
        entitlements: [String: PlistValue],
        notes: [String]
    ) {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var sources: [CompilerSourceFile] = []
        var resources: [URL] = []
        var ignoredCount = 0
        var infoPlistOverrides: [String: PlistValue] = [:]
        var resourceRelativePaths: [String: String] = [:]
        var entitlementsCandidates: [ProjectFile] = []
        var notes: [String] = []
        var assetCatalogFileCount = 0
        var dataModelFileCount = 0
        // 扩展根目录按 Info.plist 内容预扫描（见
        // ExtensionTemplateFactory.extensionRoots）。
        let extensionRoots = ExtensionTemplateFactory
            .extensionRoots(in: project.files)
        let appClipRoots = ExtensionTemplateFactory
            .appClipRoots(in: project.files)
        let watchAppRoots = ExtensionTemplateFactory
            .watchAppRoots(in: project.files)
        let tvAppRoots = ExtensionTemplateFactory
            .tvAppRoots(in: project.files)
        var extensionFileCounts: [String: Int] = [:]

        func write(_ content: String, to url: URL) throws {
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(content.utf8).write(to: url)
        }

        for file in project.files.sorted(by: { $0.relativePath < $1.relativePath }) {
            guard ArchiveSlot.isSafeRelativePath(file.relativePath) else {
                throw CompilerBridgeError.invalidRequest(
                    "文件路径不安全：\(file.relativePath)"
                )
            }
            let components = file.relativePath.split(separator: "/").map(String.init)
            let ext = (file.relativePath as NSString).pathExtension.lowercased()

            // 扩展 target 整目录排除：源码不编进主 App，
            // 其 Info.plist/entitlements 也不冒充宿主的。
            if let root = extensionRoots
                .filter({ file.relativePath.hasPrefix($0 + "/") })
                .max(by: { $0.count < $1.count }) {
                extensionFileCounts[root, default: 0] += 1
                continue
            }

            // 资源目录：actool 未接入，如实跳过。
            if components.contains(where: {
                $0.lowercased().hasSuffix(".xcassets")
            }) {
                assetCatalogFileCount += 1
                continue
            }

            // Core Data 模型包：momc 未接入，contents
            // 不编译成 .momd、不进 .app，如实跳过并在
            // notes 明说（Persistence 程序化模型兜底，
            // 见 DataStoreTemplates）。不当普通忽略文件
            // 计数，免得用户以为模型已进包。
            if components.contains(where: {
                $0.lowercased().hasSuffix(".xcdatamodeld")
            }) {
                dataModelFileCount += 1
                continue
            }

            // 根目录 Package.swift 是 SPM 清单不是 App 源码，
            // 编进去会因 import PackageDescription 直接失败；排除并说明。
            if file.relativePath == "Package.swift" {
                notes.append(
                    "Package.swift：SPM 清单不参与 App 编译"
                        + "（包依赖在「包依赖」页管理）"
                )
                continue
            }

            // 根目录 Info.plist：解析为覆盖键值。
            if file.relativePath == "Info.plist" {
                do {
                    let document = try InfoPlistDocument.parse(file.content)
                    infoPlistOverrides = document.values
                    notes.append(
                        "Info.plist：已解析 \(document.values.count) 个键，"
                            + "组装 .app 时覆盖生成默认值"
                    )
                } catch {
                    throw CompilerBridgeError.invalidRequest(
                        error.localizedDescription
                    )
                }
                continue
            }

            // Entitlements：先收集，循环后选一份解析（见下方）。
            if ext == "entitlements" {
                entitlementsCandidates.append(file)
                continue
            }

            // 文案表：编译成各语言 .strings。
            if ext == "xcstrings" {
                let catalog: LocalizationCatalog
                do {
                    catalog = try LocalizationCatalog.parse(file.content)
                } catch {
                    throw CompilerBridgeError.invalidRequest(
                        "\(file.relativePath)：\(error.localizedDescription)"
                    )
                }
                let baseName = (file.fileName as NSString)
                    .deletingPathExtension
                for language in catalog.languages {
                    let relativePath =
                        "\(language).lproj/\(baseName).strings"
                    let url = directory.appendingPathComponent(relativePath)
                    try write(
                        catalog.compiledStrings(language: language), to: url
                    )
                    resources.append(url)
                    resourceRelativePaths[url.path] = relativePath
                }
                notes.append(
                    "\(file.relativePath)：已编译 \(catalog.entries.count) 条文案"
                        + "为 \(catalog.languages.joined(separator: "、")) 的 .strings"
                )
                continue
            }

            let isSource = ext == "swift"
            guard isSource || resourceExtensions.contains(ext) else {
                ignoredCount += 1
                continue
            }
            let url = directory.appendingPathComponent(file.relativePath)
            try write(file.content, to: url)
            if isSource {
                sources.append(CompilerSourceFile(
                    relativePath: file.relativePath, url: url
                ))
            } else {
                resources.append(url)
                // .lproj 里的资源保留语言目录路径，其余平铺。
                if let lprojIndex = components.firstIndex(where: {
                    $0.lowercased().hasSuffix(".lproj")
                }) {
                    resourceRelativePaths[url.path] =
                        components[lprojIndex...].joined(separator: "/")
                }
            }
        }
        if MacCatalystTemplateFactory.isInstalled(
            in: project.files
        ) {
            notes.append(
                "Mac Catalyst：适配源码已参与 iOS 编译"
                    + "（Catalyst 分支在 iOS 编译时不取），"
                    + "开启说明/沙盒示例不进 .app；本次 IPA"
                    + " 只有 iOS 版、不含 Mac 版，Mac 版须在"
                    + " Mac 上用 Xcode 开启 Mac 目的地"
                    + "（SUPPORTS_MACCATALYST=YES）构建签名"
            )
        }
        if VisionOSTemplateFactory.isInstalled(
            in: project.files
        ) {
            notes.append(
                "visionOS：适配源码已参与 iOS 编译"
                    + "（visionOS 分支在 iOS 编译时不取，"
                    + "沉浸空间整文件为空），开启说明不进"
                    + " .app；本次 IPA 只有 iOS 版、不含"
                    + " visionOS 版（本机没有 XROS.sdk），"
                    + "visionOS 版须在 Mac 上用 Xcode 添加"
                    + " Apple Vision 目的地构建签名，"
                    + "Designed for iPad 兼容模式不算适配"
            )
        }
        if DataStoreTemplateFactory.isInstalled(
            kind: .swiftData, in: project.files
        ) {
            var note = "SwiftData：模型源码已参与 iOS 编译"
                + "（@Model 是宏，须本机 Swift 工具链带"
                + " SwiftData 宏插件），接线说明不进"
                + " .app；本机存储、未开 CloudKit 同步"
            if !DataStoreTemplateFactory.version(
                project.minimumOSVersion, isAtLeast: "17.0"
            ) {
                note += "；警告：当前最低系统 iOS "
                    + "\(project.minimumOSVersion) 低于 "
                    + "SwiftData 要求的 17.0，编译会报"
                    + "可用性错误，请把 MinimumOSVersion "
                    + "抬到 17.0"
            }
            notes.append(note)
        }
        if DataStoreTemplateFactory.isInstalled(
            kind: .coreData, in: project.files
        ) {
            var note = "Core Data：模型与 Persistence "
                + "源码已参与 iOS 编译，接线说明不进"
                + " .app；本机存储、未开 CloudKit 同步"
            if dataModelFileCount > 0 {
                note += "；.xcdatamodeld 共 "
                    + "\(dataModelFileCount) 个文件未编译"
                    + "（当前版本暂不编译数据模型，不生成 .momd 进"
                    + " .app），运行时靠 Persistence "
                    + "程序化同构模型兜底真存数据，改"
                    + "模型时 contents 与程序化模型两处"
                    + "都要改并保持一致"
            }
            notes.append(note)
        }
        for root in extensionFileCounts.keys.sorted() {
            if watchAppRoots.contains(root) {
                notes.append(
                    "watchOS App target \(root)/："
                        + "\(extensionFileCounts[root] ?? 0) 个文件"
                        + "未参与主 App 构建（手表 App 是独立"
                        + " target，须用 watchOS SDK 编成 .app"
                        + " 嵌进宿主的 Watch/ 并单独签名；"
                        + "当前版本暂不支持多 target 编译，本次 IPA 不含"
                        + "该 watchOS App，也不能在 iPhone 上"
                        + "运行它）"
                )
            } else if tvAppRoots.contains(root) {
                notes.append(
                    "tvOS App target \(root)/："
                        + "\(extensionFileCounts[root] ?? 0) 个文件"
                        + "未参与主 App 构建（电视 App 是独立"
                        + "平台 target，须用 AppleTVOS SDK "
                        + "单独编译签名成 tvOS 构建，本来就"
                        + "不嵌进 iOS IPA；本机只有 "
                        + "iPhoneOS.sdk，本次 IPA 不含该 "
                        + "tvOS App、不能装到 Apple TV，"
                        + "也不能在本机运行/调试电视版）"
                )
            } else if appClipRoots.contains(root) {
                notes.append(
                    "App Clip target \(root)/："
                        + "\(extensionFileCounts[root] ?? 0) 个文件"
                        + "未参与主 App 构建（App Clip 是独立"
                        + " target，须编成 .app 嵌进宿主的"
                        + " AppClips/ 并单独签名；多 target "
                        + "当前版本暂不支持多 target 编译，本次 IPA 不含该 App Clip）"
                )
            } else {
                notes.append(
                    "扩展 target \(root)/："
                        + "\(extensionFileCounts[root] ?? 0) 个文件"
                        + "未参与主 App 构建（扩展是独立 target，"
                        + "须编成 .appex 嵌进 PlugIns/；多 target "
                        + "当前版本暂不支持多 target 编译，本次 IPA 不含该扩展）"
                )
            }
        }
        if assetCatalogFileCount > 0 {
            notes.append(
                "Assets.xcassets：\(assetCatalogFileCount) 个文件未编译"
                    + "（当前版本暂不打包图标/颜色进 .app）"
            )
        }
        // Entitlements 选一份：层级最浅、路径字典序最前
        // （与 WorkspaceStore.entitlementsPath 同口径）。
        var entitlements: [String: PlistValue] = [:]
        let sortedCandidates = entitlementsCandidates.sorted {
            let depth0 = $0.relativePath.split(separator: "/").count
            let depth1 = $1.relativePath.split(separator: "/").count
            return depth0 != depth1
                ? depth0 < depth1
                : $0.relativePath < $1.relativePath
        }
        if let chosen = sortedCandidates.first {
            do {
                let document = try EntitlementsDocument.parse(
                    chosen.content
                )
                let issues = document.validationIssues(
                    bundleIdentifier: project.bundleIdentifier
                )
                guard issues.isEmpty else {
                    throw CompilerBridgeError.invalidRequest(
                        "\(chosen.relativePath) 校验不过："
                            + issues.joined(separator: "；")
                    )
                }
                entitlements = document.values
                notes.append(
                    "\(chosen.relativePath)：已解析 "
                        + "\(document.values.count) 个键"
                        + "（已开启 \(document.enabledCapabilityCount) "
                        + "项能力），签名时嵌入代码签名，不进 .app；"
                        + "未签名 IPA 里不生效，能力还须描述文件开通"
                )
            } catch let error as CompilerBridgeError {
                throw error
            } catch {
                throw CompilerBridgeError.invalidRequest(
                    "\(chosen.relativePath)：\(error.localizedDescription)"
                )
            }
            for extra in sortedCandidates.dropFirst() {
                notes.append(
                    "\(extra.relativePath)：项目里有多份 "
                        + ".entitlements，这份未使用"
                        + "（使用 \(chosen.relativePath)）"
                )
            }
        }
        return (
            sources, resources, ignoredCount,
            infoPlistOverrides, resourceRelativePaths,
            entitlements, notes
        )
    }

    /// 项目名转目录名：保留字母数字与 -_，其余换下划线。
    static func directoryName(for projectName: String) -> String {
        let cleaned = projectName.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar)
                || scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "_"
        }
        let name = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return name.isEmpty ? "App" : name
    }

    // MARK: IPA 产物扫描 / 导出 / 删除

    public func refreshArtifacts() {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: buildsRoot,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            artifacts = []
            return
        }
        var found: [BuildArtifact] = []
        for case let url as URL in enumerator
        where url.pathExtension.lowercased() == "ipa" {
            let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey]
            )
            found.append(BuildArtifact(
                url: url,
                byteCount: Int64(values?.fileSize ?? 0),
                modifiedAt: values?.contentModificationDate ?? .distantPast
            ))
        }
        artifacts = found.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// 把 IPA 复制到目标目录导出；同名自动加 -2、-3，不覆盖已有文件。
    @discardableResult
    public func exportIPA(_ artifact: BuildArtifact, to directory: URL) throws -> URL {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: artifact.url.path) else {
            throw CompilerBridgeError.packagingFailed(
                "IPA 不存在：\(artifact.fileName)"
            )
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let baseName = artifact.url.deletingPathExtension().lastPathComponent
        var destination = directory.appendingPathComponent(artifact.fileName)
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(baseName)-\(suffix).ipa")
            suffix += 1
        }
        try fileManager.copyItem(at: artifact.url, to: destination)
        return destination
    }

    public func deleteArtifact(_ artifact: BuildArtifact) throws {
        try FileManager.default.removeItem(at: artifact.url)
        refreshArtifacts()
    }

    // MARK: Archive 导出 / 删除

    /// 从归档导出 IPA 到目录（签名状态不变，不做分发重签）。
    @discardableResult
    public func exportArchiveIPA(
        _ archive: ProductArchiveArtifact,
        to directory: URL
    ) throws -> URL {
        try ProductArchiveExporter.exportIPA(from: archive, to: directory)
    }

    /// 把整个 .xcarchive 打 ZIP 导出到目录。
    @discardableResult
    public func exportArchiveZip(
        _ archive: ProductArchiveArtifact,
        to directory: URL
    ) throws -> URL {
        try ProductArchiveExporter.exportArchiveZip(archive, to: directory)
    }

    public func deleteArchive(_ archive: ProductArchiveArtifact) throws {
        try ProductArchiveExporter.deleteArchive(archive)
        refreshArchives()
    }

    // MARK: 记录持久化

    private var recordURL: URL {
        buildsRoot.appendingPathComponent("last-build.json")
    }

    private func persist(_ record: BuildRecord) {
        do {
            try FileManager.default.createDirectory(
                at: buildsRoot, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(record).write(to: recordURL)
        } catch {
            appendLog(
                stage: "完成",
                level: .warning,
                message: "构建记录保存失败：\(error.localizedDescription)"
            )
        }
    }

    private func restoreLastRecord() {
        guard let data = try? Data(contentsOf: recordURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(BuildRecord.self, from: data) else {
            return
        }
        lastRecord = record
        diagnostics = record.diagnostics
        logEntries = record.logEntries
        pipelineState = record.succeeded
            ? .finished(
                ipaURL: buildsRoot.appendingPathComponent(
                    record.ipaRelativePath ?? ""
                ),
                isSigned: record.isSigned
            )
            : .failed(message: record.failureMessage ?? "构建失败")
    }

    private func relativePath(of url: URL) -> String? {
        let rootPath = buildsRoot.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return nil }
        return String(path.dropFirst(rootPath.count + 1))
    }
}

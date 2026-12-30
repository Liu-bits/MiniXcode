import Combine
import Foundation

/// 安装包解析/提取后台任务的失败载体。Result 的 Failure 必须
/// 符合 Error，不能直接用 String 装 localizedDescription。
private struct ArchiveFailure: Error {
    var message: String
    /// 用户主动取消（XcodeArchiveError.cancelled），不是真实失败。
    var isCancelled: Bool = false
}

// MARK: - 文件树节点

/// 项目文件/文件夹节点（UI 树形投影）。
///
/// 真相源是 `ProjectStore` 里的 `MiniXcodeProject.files`：文件节点用
/// `projectFileID` + `relativePath` 对回 `ProjectFile`，编辑后经
/// `WorkspaceStore.save(_:)` 写回并持久化。断点不在这里存——统一由
/// `DebuggerEngine.breakpoints` 管理，避免两处断点状态不一致。
final class FileNode: ObservableObject, Identifiable {
    let id: UUID
    /// 节点实例的唯一标识（每次建树都是新节点、新标识）。
    /// 缓存指纹用它而不是 ObjectIdentifier——后者在旧节点释放后
    /// 可能被新节点复用同地址，配上相同的 contentRevision 会误命中。
    let instanceID = UUID()
    /// 对应的 ProjectFile.id；文件夹为 nil。
    let projectFileID: UUID?
    let name: String
    /// 相对项目根的路径，如 "Views/ContentView.swift"；项目根文件夹为 ""。
    let relativePath: String
    let isFolder: Bool
    var children: [FileNode]

    @Published var content: String {
        didSet { contentRevision += 1 }
    }
    /// content 每被赋值一次 +1（不比较新旧值，避免大文件逐键
    /// 全文比较；赋同值只是让缓存多失效一次，无正确性问题）。
    /// WorkspaceStore 的 fileSnapshots / gitStatus 缓存靠它判断
    /// 「这个文件自上次计算后有没有被编辑过」。
    private(set) var contentRevision = 0
    /// 已保存内容；与 content 不同即为未保存（文件树/标签页显示圆点）。
    @Published var savedContent: String

    init(
        id: UUID = UUID(),
        projectFileID: UUID? = nil,
        name: String,
        relativePath: String,
        isFolder: Bool = false,
        children: [FileNode] = [],
        content: String = ""
    ) {
        self.id = id
        self.projectFileID = projectFileID
        self.name = name
        self.relativePath = relativePath
        self.isFolder = isFolder
        self.children = children
        self.content = content
        self.savedContent = content
    }

    var isDirty: Bool { content != savedContent }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    /// OutlineGroup 用：文件夹才有子级，文件返回 nil 表示叶子。
    var childrenIfFolder: [FileNode]? { isFolder ? children : nil }

    func find(id: UUID) -> FileNode? {
        if self.id == id { return self }
        for child in children {
            if let hit = child.find(id: id) { return hit }
        }
        return nil
    }

    func flattenFiles(into result: inout [FileNode]) {
        if isFolder {
            children.forEach { $0.flattenFiles(into: &result) }
        } else {
            result.append(self)
        }
    }
}

// MARK: - 控制台

enum ConsoleLevel {
    case info, success, warning, error, debug, command

    var symbolName: String {
        switch self {
        case .info: return "info.circle"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .debug: return "ant.fill"
        case .command: return "chevron.right"
        }
    }
}

struct ConsoleEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let level: ConsoleLevel
    let message: String
}

// MARK: - 构建/运行状态

enum BuildState: Equatable {
    case idle
    case building
    case running
    case paused(line: Int)
    case succeeded
    case failed

    var label: String {
        switch self {
        case .idle: return "就绪"
        case .building: return "正在构建…"
        case .running: return "正在运行"
        case .paused(let line): return "已暂停 · 第 \(line) 行"
        case .succeeded: return "构建成功"
        case .failed: return "构建失败"
        }
    }

    var isActive: Bool {
        switch self {
        case .building, .running, .paused: return true
        case .idle, .succeeded, .failed: return false
        }
    }
}

// MARK: - 安装包导入/提取工作流状态

/// SlotsView 的工作流状态。槽位本身的状态在 `ArchiveSlot.state`，
/// 这里只描述「当前选中的安装包」走到哪一步。
enum ArchiveWorkflowState: Equatable {
    case idle
    case inspecting(fileName: String)
    /// inspect 真解析完成，archiveInfo / extractionPlan 已填充，可提取。
    case inspected
    case extracting(progress: ArchiveExtractionProgress)
    case clearing
    case failed(message: String)

    var isBusy: Bool {
        switch self {
        case .inspecting, .extracting, .clearing: return true
        case .idle, .inspected, .failed: return false
        }
    }
}

/// GitHub 仓库导入状态（ProjectsView 展示进度/错误）。
enum GitHubImportState: Equatable {
    case idle
    case importing(message: String)
    case failed(message: String)

    var isImporting: Bool {
        if case .importing = self { return true }
        return false
    }
}

/// 项目 ZIP 导入状态（ProjectsView 展示进度/错误，
/// 与 GitHub 导入同口径）。
enum ProjectZipImportState: Equatable {
    case idle
    case importing(message: String)
    case failed(message: String)

    var isImporting: Bool {
        if case .importing = self { return true }
        return false
    }
}

/// 跨线程取消标记（提取在后台线程跑，取消按钮在主线程）。
final class CancellationFlag {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// 提取进度节流：扫描/写出会回调成千上万次，不能每次都刷主线程。
/// 阶段切换必报；同一阶段内进度推进 ≥0.5% 或距上次 ≥0.25 秒才放行，
/// 避免主线程被频繁刷新卡住。
final class ExtractionProgressReporter {
    private let lock = NSLock()
    private var lastPhase: ArchiveExtractionPhase?
    private var lastFraction = -1.0
    private var lastScannedEntryCount = -1
    private var lastReportTime: TimeInterval = 0

    func shouldReport(_ progress: ArchiveExtractionProgress) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSinceReferenceDate
        if lastPhase != progress.phase {
            lastPhase = progress.phase
            lastFraction = progress.fraction
            lastScannedEntryCount = progress.scannedEntryCount
            lastReportTime = now
            return true
        }
        guard progress.fraction >= lastFraction else {
            // 同一阶段进度不应回退；万一发生也放行，避免界面停在旧值。
            lastFraction = progress.fraction
            lastReportTime = now
            return true
        }
        let finished = progress.fraction >= 1 && lastFraction < 1
        let changed = progress.fraction > lastFraction
            || progress.scannedEntryCount != lastScannedEntryCount
        guard changed else { return false }
        if finished
            || progress.fraction - lastFraction >= 0.005
            || now - lastReportTime >= 0.25 {
            lastFraction = progress.fraction
            lastScannedEntryCount = progress.scannedEntryCount
            lastReportTime = now
            return true
        }
        return false
    }
}

// MARK: - 工作区状态（桥接层）

/// 工作区 UI 状态 + 服务层桥接。单一数据源原则：
/// - 项目/文件：`ProjectStore`（持久化），这里只做树形投影与编辑缓冲；
/// - 断点/变量/调用栈/调试状态：`DebuggerEngine`；
/// - Apple ID/证书/描述文件：`SigningManager`，并同步进
///   `ArchiveSlotKind.signingTools` 槽位；
/// - 工具链槽位：`ArchiveSlot` + manifest 落盘，安装包解析/提取走
///   `XcodeArchive.inspect` / `extract` 真解析真提取。
/// 没有示例/假数据：无项目就是空状态，引导新建。
/// 跳转定义请求：EditorView 收到后选中符号名并滚到可见。
/// token 递增区分连续跳到同一位置的两次请求。
struct DefinitionJumpRequest: Equatable {
    var filePath: String
    var range: NSRange
    var line: Int
    var token: Int
}

/// 最近项目条目 + 解析出的真项目（ProjectsView / QuickOpenView 展示）。
struct RecentProjectItem: Identifiable {
    var entry: RecentProjectEntry
    var project: MiniXcodeProject
    var id: UUID { entry.projectID }
}

/// 最近文件条目 + 所属项目名（QuickOpenView 展示）。
struct RecentFileItem: Identifiable {
    var entry: RecentFileEntry
    var projectName: String
    var isCurrentProject: Bool
    var id: String { entry.id }
}

final class WorkspaceStore: ObservableObject {
    let projectStore: ProjectStore
    let signingManager: SigningManager
    let debugger: DebuggerEngine
    /// 构建/诊断/日志/IPA 产物：接 CompilerPipeline 的协调器。
    let build: BuildCoordinator
    /// 单元测试：源码发现 + 日志解析结果（诊断页测试页签）。
    let testRunner: TestRunCoordinator
    /// 性能日志：MiniXcode 自身进程采样（诊断页性能页签）。
    let performance: PerformanceMonitor
    /// 崩溃日志库：导入的 .ips/.crash 真解析（诊断页崩溃页签）。
    let crashLogs: CrashLogStore
    /// 本地 Git：每项目一个仓库（提交/差异/分支），非 .git 格式。
    let git: LocalGitStore
    /// 最近项目/最近文件记录（Open Recent / 快速打开），
    /// 与项目修改时间分开记，打开旧项目也能冒头。
    let recentItems: RecentItemsStore
    /// 槽位根目录：提取结果在 toolchainRoot/iPhoneOS.sdk/...，
    /// manifest 在 toolchainRoot/manifest.json。
    let toolchainRoot: URL

    @Published var projectName = "MiniXcode"
    @Published var rootNodes: [FileNode] = []
    @Published var selectedFileID: UUID?
    @Published var openTabIDs: [UUID] = []
    @Published var consoleEntries: [ConsoleEntry] = []
    @Published var buildState: BuildState = .idle
    /// 编辑器光标行（1 起）；调试暂停时会跳到执行行。
    @Published var currentLine: Int?
    /// 待执行的跳转定义（EditorView 消费后不清掉，靠 token 去重）。
    @Published var pendingDefinitionJump: DefinitionJumpRequest?
    private var definitionJumpToken = 0
    /// 当前 Scheme 名（工具栏展示）；真相源是项目记录里的
    /// selectedScheme，这里只读投影。无项目时显示 App 名。
    var scheme: String {
        selectedScheme?.name ?? currentProject?.name ?? "MiniXcode"
    }

    /// 目标设备读选中 Scheme；工具栏菜单改它时写回 Scheme 并持久化。
    var destination: String {
        get { selectedScheme?.destination ?? "我的 iPhone" }
        set {
            guard var scheme = selectedScheme,
                  scheme.destination != newValue else { return }
            scheme.destination = newValue
            _ = updateScheme(scheme)
        }
    }

    /// 当前项目选中的 Scheme（老项目打开时已补默认 Scheme）。
    var selectedScheme: MiniXcodeScheme? {
        currentProject?.selectedScheme
    }

    var packageDependencies: [SPMPackageDependency] {
        currentProject?.packageDependencies ?? []
    }
    /// 最近一次操作错误，WorkspaceView 用 alert 展示后清掉。
    @Published var lastError: String?

    @Published var archiveSlots: [ArchiveSlot] = ArchiveSlotCatalog.defaultSlots()
    @Published var archiveInfo: XcodeArchiveInfo?
    @Published var extractionPlan: ArchiveExtractionPlan?
    @Published var archiveState: ArchiveWorkflowState = .idle
    @Published var githubImportState: GitHubImportState = .idle
    @Published var zipImportState: ProjectZipImportState = .idle
    /// 高级设置：Anisette V1 服务地址与可选 UDID（不含密码）。
    @Published var signingAnisetteServerURL: String = AppleIDAuthService.defaultAnisetteServer
    @Published var signingUDID: String = ""

    private var loadedProjectID: UUID?
    private var cancellables: Set<AnyCancellable> = []

    // MARK: 派生数据缓存（fileSnapshots / gitStatus）
    //
    // 这两个计算属性在每次视图重绘时都会被读（工具栏 Git 角标、
    // 传给 EditorView 的 projectFiles），光标移动、控制台日志、
    // 构建状态变化都会触发重绘。无缓存时 gitStatus 每读一次就对
    // 全部文件跑一遍 SHA256，fileSnapshots 每读一次就重建整个
    // 数组。缓存指纹 = 每个文件节点的 (instanceID, contentRevision)
    // 序列：任一文件被编辑、文件树重建（新节点新 instanceID）、
    // 切换项目都会让指纹变化而失效；gitStatus 另带 git.revision，
    // 仓库任何变更（提交/切分支/合并/初始化/删仓库）都失效。
    // 与本类其余状态一样只在主线程访问（视图与测试均如此）。

    /// 一个文件节点在某时刻的版本指纹。
    private struct FileFingerprint: Equatable {
        let instanceID: UUID
        let contentRevision: Int
    }

    private var cachedFileSnapshots: (
        fingerprint: [FileFingerprint], snapshots: [ProjectFileSnapshot]
    )?
    private var cachedGitStatus: (
        projectID: UUID, gitRevision: Int,
        fingerprint: [FileFingerprint], status: [GitFileChange]
    )?
    /// 逐文件 blob 哈希缓存：按键只重算被编辑的那一个文件，
    /// 其余文件命中这里，不再全项目 SHA256。
    private var blobHashCache: [UUID: (contentRevision: Int, hash: String)] = [:]

    private static func fingerprint(of files: [FileNode]) -> [FileFingerprint] {
        files.map {
            FileFingerprint(
                instanceID: $0.instanceID,
                contentRevision: $0.contentRevision
            )
        }
    }

    /// 当前安装包的安全作用域 URL：inspect/extract 期间保持访问，
    /// 移除/更换时释放。不复制几 GB 的包进沙盒。
    private var archiveURL: URL?
    private var archiveAccessGranted = false
    /// 文件选择器给的地址读不到时，复制到临时目录的副本。
    private var archiveTemporaryURL: URL?
    private var extractionCancellation: CancellationFlag?
    /// 重新提取前的工具链状态：取消时恢复，不丢原来已就绪的工具链。
    private var slotsBeforeExtraction: [ArchiveSlot]?
    private var lastDebuggerEventCount = 0

    init(
        projectStore: ProjectStore,
        signingManager: SigningManager,
        debugger: DebuggerEngine,
        build: BuildCoordinator = BuildCoordinator(),
        testRunner: TestRunCoordinator = TestRunCoordinator(),
        performance: PerformanceMonitor = PerformanceMonitor(),
        crashLogs: CrashLogStore = CrashLogStore(),
        git: LocalGitStore? = nil,
        recentItems: RecentItemsStore? = nil,
        toolchainRoot: URL = WorkspaceStore.defaultToolchainRoot()
    ) {
        self.projectStore = projectStore
        self.signingManager = signingManager
        self.debugger = debugger
        self.build = build
        self.testRunner = testRunner
        self.performance = performance
        self.crashLogs = crashLogs
        // 未注入时仓库文件放工具链根的上一级（与 projects.json 同目录），
        // 测试传临时 toolchainRoot 时 Git 存储自动跟着进临时目录。
        self.git = git ?? LocalGitStore(
            storageURL: toolchainRoot.deletingLastPathComponent()
                .appendingPathComponent("git-repositories.json")
        )
        // 同理：最近记录放 projects.json 同目录，测试传临时
        // toolchainRoot 时自动隔离，不碰用户真记录。
        self.recentItems = recentItems ?? RecentItemsStore(
            storageURL: toolchainRoot.deletingLastPathComponent()
                .appendingPathComponent("recent-items.json")
        )
        self.toolchainRoot = toolchainRoot
        self.archiveSlots = Self.restoredSlots(under: toolchainRoot)
        signingManager.onProvisionedMaterials = { [weak self] materials in
            self?.storeProvisionedMaterials(materials) ?? false
        }
        loadSigningSettings()
        loadSigningSlots()
        subscribe()
        syncSigningSlot()
        syncSigningSessionFromImportedMaterials()
        let assessment = signingManager.checkRenewal()
        if assessment.shouldRemindNow {
            log(.warning, assessment.message)
        }
        log(.info, "MiniXcode 已就绪。导入 .aea / .xip 安装包后会自动提取工具链。")
    }

    static func defaultToolchainRoot() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("Toolchain", isDirectory: true)
    }

    private var manifestURL: URL {
        toolchainRoot.appendingPathComponent("manifest.json")
    }

    // MARK: 订阅：服务层变化转发给只观察 store 的子视图

    private func subscribe() {
        // 子视图（文件树/控制台/槽位/检查器）只 @ObservedObject store，
        // 服务层 @Published 变化必须转发，否则断点/签名/项目列表不刷新。
        projectStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        signingManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        debugger.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        build.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        testRunner.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        performance.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        crashLogs.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        git.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        recentItems.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // 流水线状态 → 顶部构建状态 + 终态时往控制台报一句汇总。
        build.$pipelineState
            .sink { [weak self] state in self?.syncPipelineState(state) }
            .store(in: &cancellables)
        // Archive 的终态以归档记录为准：流水线 finished 时
        // .xcarchive 可能还没组装完、甚至组装失败。
        build.$lastRecord
            .dropFirst()
            .sink { [weak self] record in
                self?.syncArchiveRecord(record)
            }
            .store(in: &cancellables)

        // 选中项目变化（新建/删除/在项目列表切换）→ 重建文件树。
        // 保存文件只改 projects 不改 selection，不会触发重建冲掉编辑缓冲。
        projectStore.$selectedProjectID
            .sink { [weak self] id in self?.loadProject(id: id) }
            .store(in: &cancellables)

        // 签名材料变化 → 同步 signingTools 槽位 + 持久化登记（只存元数据）。
        // @Published 在 willSet 发新值，此时 signingManager.slots 还是旧值，
        // 必须用 sink 收到的新数组判断就绪，否则槽位永远慢一拍。
        signingManager.$slots
            .sink { [weak self] slots in
                self?.syncSigningSlot(slots: slots)
                self?.persistSigningSlots(slots: slots)
            }
            .store(in: &cancellables)

        // 调试状态 → 顶部构建状态 + 跳到执行行 + 事件进控制台。
        debugger.$state
            .sink { [weak self] state in self?.syncBuildState(state) }
            .store(in: &cancellables)
        debugger.$currentLocation
            .sink { [weak self] location in self?.jumpToExecution(location) }
            .store(in: &cancellables)
        debugger.$events
            .sink { [weak self] events in self?.appendDebuggerEvents(events) }
            .store(in: &cancellables)
    }

    private func syncBuildState(_ state: DebugSessionState) {
        switch state {
        case .launching, .stepping:
            buildState = .building
        case .running:
            buildState = .running
        case .paused:
            buildState = .paused(line: debugger.currentLocation?.line ?? currentLine ?? 1)
        case .finished:
            if buildState.isActive { buildState = .idle }
        case .failed:
            buildState = .failed
        case .idle:
            if buildState.isActive { buildState = .idle }
        }
    }

    /// 订阅时立刻收到的是上次构建的恢复状态，不算新事件，跳过首个值。
    private var hasSeenPipelineState = false
    /// 最近一次发起的构建用途（终态文案区分构建/Archive）。
    private var lastBuildPurpose: BuildPurpose = .run

    private func syncArchiveRecord(_ record: BuildRecord?) {
        guard let record, record.purpose == .archive else { return }
        if record.succeeded, record.archiveRelativePath != nil {
            buildState = .succeeded
            log(.success, "Archive 完成，.xcarchive 在「构建」页「归档」"
                + "页签，可导出 IPA/ZIP。")
        } else if !record.succeeded {
            buildState = .failed
            log(.error, "Archive 失败：\(record.failureMessage ?? "原因见构建日志")")
        }
    }

    private func syncPipelineState(_ state: CompilerPipelineState) {
        guard hasSeenPipelineState else {
            hasSeenPipelineState = true
            return
        }
        switch state {
        case .validatingSlots, .compiling, .linking,
             .bundling, .signing, .packagingIPA:
            buildState = .building
        case .finished(_, let isSigned):
            buildState = .succeeded
            if lastBuildPurpose == .archive {
                log(.success, "Archive 构建成功，正在组装 .xcarchive，"
                    + "结果看「构建」页「归档/日志」。")
            } else {
                log(.success, isSigned
                    ? "构建成功，已签名 IPA 可在「构建」页导出/分享。"
                    : "构建成功，未签名 IPA 可在「构建」页导出/分享（需侧载工具再签名）。")
            }
        case .failed(let message):
            buildState = .failed
            // Archive 的失败汇总由 syncArchiveRecord 发，避免重复两条。
            if lastBuildPurpose != .archive {
                log(.error, "构建失败：\(message)。诊断与完整日志在「构建」页。")
            }
        case .cancelled:
            buildState = .idle
            log(.warning, "构建已取消。")
        case .idle:
            if buildState == .building { buildState = .idle }
        }
    }

    private func jumpToExecution(_ location: SourceLocation?) {
        guard let location, debugger.state.isPaused else { return }
        if let node = allFiles.first(where: { $0.relativePath == location.filePath }) {
            if selectedFileID != node.id {
                selectedFileID = node.id
                if !openTabIDs.contains(node.id) { openTabIDs.append(node.id) }
            }
            currentLine = location.line
        }
    }

    private func appendDebuggerEvents(_ events: [DebugEvent]) {
        guard events.count > lastDebuggerEventCount else {
            lastDebuggerEventCount = events.count
            return
        }
        for event in events[lastDebuggerEventCount...] {
            log(.debug, event.message)
        }
        lastDebuggerEventCount = events.count
    }

    // MARK: 项目投影

    var currentProject: MiniXcodeProject? {
        guard let loadedProjectID else { return nil }
        return projectStore.project(id: loadedProjectID)
    }

    var selectedFile: FileNode? {
        guard let selectedFileID else { return nil }
        for node in rootNodes {
            if let hit = node.find(id: selectedFileID) { return hit }
        }
        return nil
    }

    var allFiles: [FileNode] {
        var result: [FileNode] = []
        rootNodes.forEach { $0.flattenFiles(into: &result) }
        return result
    }

    private func loadProject(id: UUID?) {
        guard id != loadedProjectID else {
            if let project = currentProject {
                projectName = project.name
            }
            return
        }
        saveAllDirty()
        loadedProjectID = id
        guard let id, projectStore.project(id: id) != nil else {
            projectName = "MiniXcode"
            rootNodes = []
            selectedFileID = nil
            openTabIDs = []
            currentLine = nil
            return
        }
        // 老项目没有 Scheme：打开时补一个默认 Scheme 并持久化，
        // 之后工具栏/Scheme 页读的都是同一份。
        _ = try? projectStore.ensureDefaultScheme(projectID: id)
        guard let project = projectStore.project(id: id) else { return }
        projectName = project.name
        rootNodes = [Self.buildTree(project: project)]
        // 记最近项目（只更新打开记录，不动项目 modifiedAt，
        // 项目列表的修改时间排序不受打开动作污染）。
        recentItems.recordProject(id: id)
        // 恢复该项目最近打开的文件（Xcode 重开工程回到上次
        // 位置的口径）；记录对不上现存文件就清掉、退回
        // 第一个 Swift 文件，不留假恢复。
        var restored: FileNode?
        if let recentPath = recentItems.mostRecentFilePath(
            forProjectID: id
        ) {
            restored = self.node(atPath: recentPath)
            if restored == nil {
                recentItems.removeFile(
                    projectID: id, relativePath: recentPath
                )
            }
        }
        let initial = restored
            ?? allFiles.first(where: { $0.fileExtension == "swift" })
            ?? allFiles.first
        selectedFileID = initial?.id
        // .xcassets 是文件夹：可作选中（专用编辑器），不进标签栏，
        // 与 select(_:) 口径一致。
        if let initial, !initial.isFolder {
            openTabIDs = [initial.id]
        } else {
            openTabIDs = []
        }
        currentLine = nil
        log(.info, "已打开项目 \(project.name)（\(project.files.count) 个文件）。")
    }

    /// 按 relativePath 的目录组件建树；文件夹节点 id 每次重建都变，
    /// 所以重建后按 projectFileID 恢复选中/标签（见 reloadTree）。
    private static func buildTree(project: MiniXcodeProject) -> FileNode {
        let root = FileNode(
            name: project.name, relativePath: "", isFolder: true
        )
        // 空文件夹/分组（ProjectStore.folders）先建节点，
        // 再由文件路径补全中间目录；无文件的文件夹也能显示。
        for folder in project.folders.sorted() {
            let components = folder.split(separator: "/").map(String.init)
            guard !components.isEmpty else { continue }
            var parent = root
            var prefix = ""
            for folderName in components {
                prefix = prefix.isEmpty ? folderName : "\(prefix)/\(folderName)"
                if let existing = parent.children.first(where: {
                    $0.isFolder && $0.relativePath == prefix
                }) {
                    parent = existing
                } else {
                    let node = FileNode(
                        name: folderName, relativePath: prefix, isFolder: true
                    )
                    parent.children.append(node)
                    parent = node
                }
            }
        }
        for file in project.files.sorted(by: { $0.relativePath < $1.relativePath }) {
            let components = file.relativePath.split(separator: "/").map(String.init)
            guard let fileName = components.last else { continue }
            var parent = root
            var prefix = ""
            for folderName in components.dropLast() {
                prefix = prefix.isEmpty ? folderName : "\(prefix)/\(folderName)"
                if let existing = parent.children.first(where: {
                    $0.isFolder && $0.relativePath == prefix
                }) {
                    parent = existing
                } else {
                    let folder = FileNode(
                        name: folderName, relativePath: prefix, isFolder: true
                    )
                    parent.children.append(folder)
                    parent = folder
                }
            }
            parent.children.append(FileNode(
                id: file.id,
                projectFileID: file.id,
                name: fileName,
                relativePath: file.relativePath,
                content: file.content
            ))
        }
        sortChildren(root)
        return root
    }

    private static func sortChildren(_ node: FileNode) {
        node.children.sort {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        node.children.forEach(sortChildren)
    }

    /// 文件增删后重建树，保留选中与标签（按 projectFileID 对回新节点）。
    private func reloadTree(selecting fileID: UUID? = nil) {
        guard let project = currentProject else {
            rootNodes = []
            selectedFileID = nil
            openTabIDs = []
            return
        }
        let previousSelected = selectedFile?.projectFileID
        let previousTabs = openTabIDs.compactMap { tabID in
            allFiles.first(where: { $0.id == tabID })?.projectFileID
        }
        rootNodes = [Self.buildTree(project: project)]
        openTabIDs = previousTabs.compactMap { fileID in
            allFiles.first(where: { $0.projectFileID == fileID })?.id
        }
        let target = fileID ?? previousSelected
        if let target,
           let node = allFiles.first(where: { $0.projectFileID == target }) {
            selectedFileID = node.id
            if !openTabIDs.contains(node.id) { openTabIDs.append(node.id) }
        } else {
            selectedFileID = openTabIDs.last ?? allFiles.first?.id
            if let selectedFileID, !openTabIDs.contains(selectedFileID) {
                openTabIDs.append(selectedFileID)
            }
        }
    }

    func select(_ node: FileNode) {
        if let current = selectedFile, current.id != node.id, current.isDirty {
            save(current)
        }
        selectedFileID = node.id
        currentLine = nil
        if !node.isFolder, !openTabIDs.contains(node.id) {
            openTabIDs.append(node.id)
        }
        noteFileOpened(node)
    }

    /// 记一条最近文件。主窗格打开走 select(_:) 自动记；
    /// 副窗格/新窗口打开不经 select，由 WorkspaceView 调这里。
    /// 普通文件夹没有可编辑内容不记，.xcassets 有专用编辑器要记。
    func noteFileOpened(_ node: FileNode) {
        guard let loadedProjectID, !node.relativePath.isEmpty else {
            return
        }
        guard !node.isFolder
            || node.name.lowercased().hasSuffix(".xcassets") else {
            return
        }
        recentItems.recordFile(
            projectID: loadedProjectID,
            relativePath: node.relativePath
        )
    }

    func closeTab(id: UUID) {
        if let node = allFiles.first(where: { $0.id == id }), node.isDirty {
            save(node)
        }
        openTabIDs.removeAll { $0 == id }
        if selectedFileID == id {
            selectedFileID = openTabIDs.last
            // 选中文件变了，光标行是上一个文件的，清掉避免错行高亮
            // （与 select(_:) 的口径一致）。
            currentLine = nil
        }
    }

    // MARK: 分屏窗格桥接（布局状态机在 EditorLayout，UI 在 WorkspaceView）

    /// 按节点 id 找文件或文件夹节点（副窗格可能打开
    /// .xcassets 文件夹，它不在 allFiles 里）。
    func node(id: UUID) -> FileNode? {
        for node in rootNodes {
            if let hit = node.find(id: id) { return hit }
        }
        return nil
    }

    /// 全部节点 id（含文件夹），副窗格 prune 判定存活用。
    var allNodeIDs: Set<UUID> {
        var result: Set<UUID> = []
        func collect(_ node: FileNode) {
            result.insert(node.id)
            node.children.forEach(collect)
        }
        rootNodes.forEach(collect)
        return result
    }

    /// 主窗格当前状态快照（交换窗格时交给布局状态机）。
    var primaryPaneState: EditorPaneState {
        EditorPaneState(
            fileID: selectedFileID,
            tabIDs: openTabIDs,
            currentLine: currentLine
        )
    }

    /// 把一份窗格状态写回主窗格（交换窗格 / 关闭分屏保留
    /// 副窗格时用）。不存在的节点过滤掉；标签只保留文件
    /// （.xcassets 文件夹可作选中但不进主窗格标签栏，
    /// 与 select(_:) 的口径一致）。不保存脏文件——两个窗格
    /// 的文件都还开着，只是换了位置。
    func applyPrimaryPane(_ pane: EditorPaneState) {
        let fileIDs = Set(allFiles.map(\.id))
        openTabIDs = pane.tabIDs.filter { fileIDs.contains($0) }
        if let fileID = pane.fileID, node(id: fileID) != nil {
            selectedFileID = fileID
            if fileIDs.contains(fileID),
               !openTabIDs.contains(fileID) {
                openTabIDs.append(fileID)
            }
        } else {
            selectedFileID = openTabIDs.last
        }
        currentLine = selectedFileID == pane.fileID
            ? pane.currentLine : nil
    }

    /// 生成一次跳转请求（token 全局递增去重）。主窗格跳转、
    /// 副窗格大纲/定义跳转、独立文件窗口共用同一 token 空间，
    /// 各 EditorView 实例按 token 消费、互不误触发。
    func makeJumpRequest(
        filePath: String, range: NSRange, line: Int
    ) -> DefinitionJumpRequest {
        definitionJumpToken += 1
        return DefinitionJumpRequest(
            filePath: filePath,
            range: range,
            line: line,
            token: definitionJumpToken
        )
    }

    /// 符号定义所在文件节点（副窗格/新窗口跳转先定位文件，
    /// 不动主窗格选中）。
    func node(forSymbol symbol: ProjectSymbol) -> FileNode? {
        allFiles.first { $0.relativePath == symbol.filePath }
    }

    /// 跳转到项目内符号定义：切到目标文件、开标签、定位到符号名。
    /// 符号来自 SymbolIndex（本地索引，系统符号不在内）。
    func jumpToDefinition(_ symbol: ProjectSymbol) {
        guard let node = node(forSymbol: symbol) else {
            lastError = "定义所在文件 \(symbol.filePath) 已不在项目中。"
            return
        }
        if selectedFileID != node.id {
            select(node)
        }
        if !openTabIDs.contains(node.id) {
            openTabIDs.append(node.id)
        }
        currentLine = symbol.line
        pendingDefinitionJump = makeJumpRequest(
            filePath: symbol.filePath,
            range: symbol.nameRange,
            line: symbol.line
        )
        log(.info, "已跳转到定义 \(symbol.name)"
            + "（\(symbol.locationText)）。")
    }

    /// 全部文件的编辑缓冲快照（符号索引/预览跨文件展开用，
    /// 未保存的改动也算）。文件集合与各文件版本都没变时返回
    /// 缓存的同一数组，避免每次重绘重建并让下游做等值比较。
    var fileSnapshots: [ProjectFileSnapshot] {
        let files = allFiles
        let fingerprint = Self.fingerprint(of: files)
        if let cached = cachedFileSnapshots,
           cached.fingerprint == fingerprint {
            return cached.snapshots
        }
        let snapshots = files.map {
            ProjectFileSnapshot(path: $0.relativePath, content: $0.content)
        }
        cachedFileSnapshots = (fingerprint, snapshots)
        return snapshots
    }

    // MARK: 项目/文件操作（错误统一进 lastError + 控制台）

    @discardableResult
    func createProject(name: String, template: ProjectTemplateKind) -> Bool {
        do {
            _ = try projectStore.createProject(name: name, template: template)
            return true
        } catch {
            report(error)
            return false
        }
    }

    func selectProject(id: UUID) {
        saveAllDirty()
        projectStore.selectedProjectID = id
    }

    func deleteProject(id: UUID) {
        do {
            try projectStore.deleteProject(id: id)
            // 项目没了，它的本地 Git 仓库与最近记录一并清掉，
            // 不留孤儿历史/点开是空的最近条目。
            try? git.removeRepository(projectID: id)
            recentItems.removeProject(id: id)
        } catch {
            report(error)
        }
    }

    func addFile(path: String) {
        _ = addFile(path: path, content: "")
    }

    /// 按文件模板生成新文件（content 是变量已替换的正文）：
    /// 新建即打开并记最近文件；失败（无项目/重名）进
    /// lastError 并返回 false，模板库弹层据此保留让用户改名。
    @discardableResult
    func addFile(
        path: String,
        content: String,
        templateTitle: String? = nil
    ) -> Bool {
        guard let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目再添加文件。"
            return false
        }
        do {
            let file = try projectStore.addFile(
                projectID: loadedProjectID,
                relativePath: path,
                content: content
            )
            reloadTree(selecting: file.id)
            // 新建即打开（reloadTree 直接设选中、不经 select），
            // 最近文件手动记一条。
            if let node = selectedFile { noteFileOpened(node) }
            if let templateTitle {
                log(.success, "已用模板「\(templateTitle)」新建 "
                    + "\(file.relativePath)。")
            } else {
                log(.success, "已新建 \(file.relativePath)。")
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    func deleteFile(_ node: FileNode) {
        guard let loadedProjectID, let fileID = node.projectFileID else { return }
        do {
            try projectStore.removeFile(projectID: loadedProjectID, fileID: fileID)
            recentItems.removeFile(
                projectID: loadedProjectID,
                relativePath: node.relativePath
            )
            for breakpoint in debugger.breakpoints(inFile: node.relativePath) {
                debugger.removeBreakpoint(id: breakpoint.id)
            }
            reloadTree()
            log(.info, "已删除 \(node.relativePath)。")
        } catch {
            report(error)
        }
    }

    /// 新建文件夹/分组（在 selectedFile 所在或指定父目录下）。
    @discardableResult
    func addFolder(path: String) -> Bool {
        guard let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目再添加文件夹。"
            return false
        }
        do {
            try projectStore.addFolder(
                projectID: loadedProjectID, relativePath: path
            )
            reloadTree()
            log(.success, "已新建文件夹 \(path)。")
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 兼容命名。
    @discardableResult
    func createFolder(path: String) -> Bool { addFolder(path: path) }

    /// 删除文件或文件夹节点（文件夹含其内容）。
    func deleteNode(_ node: FileNode) {
        if node.isFolder {
            guard let loadedProjectID else { return }
            do {
                try projectStore.removeFolder(
                    projectID: loadedProjectID, relativePath: node.relativePath
                )
                reloadTree()
                log(.info, "已删除 \(node.relativePath)。")
            } catch {
                report(error)
            }
        } else {
            deleteFile(node)
        }
    }

    /// 兼容命名。
    func deleteFolder(_ node: FileNode) { deleteNode(node) }

    /// 重命名文件或文件夹节点（仅改名，保留父目录）。
    @discardableResult
    func renameNode(_ node: FileNode, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "名称不能为空。"
            return false
        }
        guard let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目。"
            return false
        }
        let parentPath = (node.relativePath as NSString).deletingLastPathComponent
        let newPath: String
        if parentPath == "." || parentPath.isEmpty
            || parentPath == node.relativePath {
            newPath = trimmed
        } else {
            newPath = "\(parentPath)/\(trimmed)"
        }
        do {
            if node.isFolder {
                try projectStore.renameFolder(
                    projectID: loadedProjectID,
                    from: node.relativePath, to: newPath
                )
            } else if let fileID = node.projectFileID {
                try projectStore.renameFile(
                    projectID: loadedProjectID, fileID: fileID,
                    toRelativePath: newPath
                )
                recentItems.renameFile(
                    projectID: loadedProjectID,
                    from: node.relativePath, to: newPath
                )
            } else {
                return false
            }
            reloadTree()
            if let renamed = self.node(atPath: newPath) {
                select(renamed)
            }
            log(.success, "已重命名为 \(trimmed)。")
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 兼容命名。
    @discardableResult
    func renameFile(_ node: FileNode, to newName: String) -> Bool {
        renameNode(node, to: newName)
    }

    @discardableResult
    func renameFolder(_ node: FileNode, to newName: String) -> Bool {
        renameNode(node, to: newName)
    }

    @discardableResult
    func renameFile(atPath path: String, to newName: String) -> Bool {
        guard let node = self.node(atPath: path) else { return false }
        return renameNode(node, to: newName)
    }

    // MARK: 最近项目 / 快速打开文件

    /// 最近项目（已解析成真项目，对不上的条目不展示；
    /// 清理走 pruneRecentItems，不在 getter 里改状态）。
    var recentProjects: [RecentProjectItem] {
        recentItems.projects.compactMap { entry in
            projectStore.project(id: entry.projectID).map {
                RecentProjectItem(entry: entry, project: $0)
            }
        }
    }

    /// 最近文件（已解析项目名；项目已删的条目不展示）。
    var recentFiles: [RecentFileItem] {
        recentItems.files.compactMap { entry in
            projectStore.project(id: entry.projectID).map { project in
                RecentFileItem(
                    entry: entry,
                    projectName: project.name,
                    isCurrentProject: entry.projectID == loadedProjectID
                )
            }
        }
    }

    /// 清掉对不上现存项目/文件的最近条目，返回清掉条数。
    /// .xcassets 文件夹本身不在 project.files 里，单独补进
    /// 合法路径集，否则资源目录的最近记录会被误清。
    @discardableResult
    func pruneRecentItems() -> Int {
        var validPaths: [UUID: Set<String>] = [:]
        for project in projectStore.projects {
            var paths = Set(project.files.map(\.relativePath))
            for file in project.files {
                let components = file.relativePath
                    .split(separator: "/").map(String.init)
                var prefix = ""
                for component in components.dropLast() {
                    prefix = prefix.isEmpty
                        ? component : "\(prefix)/\(component)"
                    if component.lowercased().hasSuffix(".xcassets") {
                        paths.insert(prefix)
                    }
                }
            }
            validPaths[project.id] = paths
        }
        return recentItems.prune(
            validProjectIDs: Set(projectStore.projects.map(\.id)),
            validFilePathsByProject: validPaths
        )
    }

    /// 打开一个最近项目。项目已不在时清掉条目、如实报错。
    @discardableResult
    func openRecentProject(id: UUID) -> Bool {
        guard projectStore.project(id: id) != nil else {
            recentItems.removeProject(id: id)
            lastError = "这个项目已经不在了，已从最近记录里移除。"
            return false
        }
        selectProject(id: id)
        // 已是当前项目时 selectProject 不触发 loadProject，
        // 最近名次手动刷新到最前。
        recentItems.recordProject(id: id)
        return true
    }

    /// 打开一条最近文件：跨项目先切项目（脏文件由
    /// loadProject 的 saveAllDirty 兜底保存），再选中文件。
    /// 文件/项目已不在时清掉条目、如实报错，不假装打开。
    @discardableResult
    func openRecentFile(_ entry: RecentFileEntry) -> Bool {
        guard projectStore.project(id: entry.projectID) != nil else {
            recentItems.removeProject(id: entry.projectID)
            lastError = "这个文件所在的项目已经不在了，"
                + "已从最近记录里移除。"
            return false
        }
        if entry.projectID != loadedProjectID {
            selectProject(id: entry.projectID)
        }
        guard let node = self.node(atPath: entry.relativePath) else {
            recentItems.removeFile(
                projectID: entry.projectID,
                relativePath: entry.relativePath
            )
            lastError = "文件 \(entry.relativePath) 已不在项目中，"
                + "已从最近记录里移除。"
            return false
        }
        select(node)
        return true
    }

    /// 快速打开候选：当前项目全部文件（含 .xcassets 文件夹）
    /// + 其他项目的最近文件（仍存在的才算，打开时切项目）。
    /// 当前项目文件带已打开/最近名次，排序加权见 QuickOpen。
    var quickOpenCandidates: [QuickOpenCandidate] {
        var candidates: [QuickOpenCandidate] = []
        if let project = currentProject, let loadedProjectID {
            let openIDs = Set(openTabIDs)
            var paths: [(path: String, isOpen: Bool)] = allFiles.map {
                ($0.relativePath, openIDs.contains($0.id))
            }
            // .xcassets 文件夹不在 allFiles 里，单独收集。
            func collectCatalogs(_ node: FileNode) {
                if node.isFolder,
                   node.name.lowercased().hasSuffix(".xcassets"),
                   !node.relativePath.isEmpty {
                    paths.append((node.relativePath, false))
                }
                node.children.forEach(collectCatalogs)
            }
            rootNodes.forEach(collectCatalogs)
            for item in paths {
                candidates.append(QuickOpenCandidate(
                    projectID: loadedProjectID,
                    projectName: project.name,
                    relativePath: item.path,
                    isCurrentProject: true,
                    isOpen: item.isOpen,
                    recentRank: recentItems.recentRank(
                        projectID: loadedProjectID,
                        relativePath: item.path
                    )
                ))
            }
        }
        for entry in recentItems.files
        where entry.projectID != loadedProjectID {
            guard let project = projectStore.project(
                id: entry.projectID
            ) else { continue }
            // 文件已不在该项目（或不是现存 .xcassets）不进候选，
            // 不让快速打开搜出点开是空的结果。
            let exists = project.file(atPath: entry.relativePath) != nil
                || (entry.relativePath.lowercased()
                        .hasSuffix(".xcassets")
                    && project.files.contains {
                        $0.relativePath.hasPrefix(
                            entry.relativePath + "/"
                        )
                    })
            guard exists else { continue }
            candidates.append(QuickOpenCandidate(
                projectID: entry.projectID,
                projectName: project.name,
                relativePath: entry.relativePath,
                isCurrentProject: false,
                isOpen: false,
                recentRank: recentItems.recentRank(
                    projectID: entry.projectID,
                    relativePath: entry.relativePath
                )
            ))
        }
        return candidates
    }

    func quickOpen(query: String) -> QuickOpenOutcome {
        QuickOpen.search(candidates: quickOpenCandidates, query: query)
    }

    /// 打开快速打开选中的结果（当前项目直接选，其他项目
    /// 的最近文件切项目再选，与 openRecentFile 同口径）。
    @discardableResult
    func openQuickOpenResult(_ result: QuickOpenResult) -> Bool {
        let candidate = result.candidate
        if candidate.isCurrentProject,
           candidate.projectID == loadedProjectID {
            guard let node = self.node(atPath: candidate.relativePath)
            else {
                lastError = "文件 \(candidate.relativePath) "
                    + "已不在项目中。"
                return false
            }
            select(node)
            return true
        }
        return openRecentFile(RecentFileEntry(
            projectID: candidate.projectID,
            relativePath: candidate.relativePath,
            lastOpenedAt: Date()
        ))
    }

    // MARK: 资源目录 / Info.plist / 本地化文案表 / Entitlements

    var hasAssetCatalog: Bool {
        guard let project = currentProject else { return false }
        return AssetCatalogService.hasCatalog(in: project.files)
    }
    var hasInfoPlist: Bool {
        currentProject?.file(atPath: "Info.plist") != nil
    }
    var hasLocalizationCatalog: Bool {
        currentProject?.files.contains {
            $0.relativePath.hasSuffix(".xcstrings")
        } ?? false
    }
    /// 宿主 App 生效的 .entitlements 路径（多个时取层级最浅、
    /// 路径字典序最前的，与构建 materialize 同口径）。
    /// 扩展 target 自己的 entitlements 不算宿主的，排除在外，
    /// 免得把扩展的能力当成主 App 的。
    var entitlementsPath: String? {
        guard let project = currentProject else { return nil }
        let roots = ExtensionTemplateFactory.extensionRoots(
            in: project.files
        )
        return project.files
            .map { $0.relativePath }
            .filter { $0.lowercased().hasSuffix(".entitlements") }
            .filter {
                !ExtensionTemplateFactory.isExtensionPath(
                    $0, roots: roots
                )
            }
            .sorted {
                let depth0 = $0.split(separator: "/").count
                let depth1 = $1.split(separator: "/").count
                return depth0 != depth1 ? depth0 < depth1 : $0 < $1
            }
            .first
    }
    var hasEntitlements: Bool { entitlementsPath != nil }

    /// 在文件树里按相对路径找节点（含文件夹）。
    func node(atPath relativePath: String) -> FileNode? {
        func search(_ node: FileNode) -> FileNode? {
            if node.relativePath == relativePath { return node }
            for child in node.children {
                if let hit = search(child) { return hit }
            }
            return nil
        }
        for root in rootNodes {
            if let hit = search(root) { return hit }
        }
        return nil
    }

    /// 按路径写入项目文件并持久化。已存在的文件原地更新节点内容
    /// （不重建树，表单/颜色编辑不丢选中与滚动位置）；
    /// 新文件重建树并选中它。
    @discardableResult
    func writeProjectFile(path: String, content: String) -> Bool {
        guard let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目。"
            return false
        }
        let existed = currentProject?.file(atPath: path) != nil
        do {
            let file = try projectStore.upsertFile(
                projectID: loadedProjectID,
                relativePath: path,
                content: content
            )
            if existed, let node = self.node(atPath: path) {
                node.content = content
                node.savedContent = content
                objectWillChange.send()
            } else {
                reloadTree(selecting: file.id)
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 批量删除项目文件（删资源集合/文件夹），之后重建树。
    func deleteProjectFiles(paths: [String], selectingPath: String? = nil) {
        guard let loadedProjectID else { return }
        do {
            try projectStore.removeFiles(
                projectID: loadedProjectID, relativePaths: paths
            )
            recentItems.removeFiles(
                projectID: loadedProjectID, relativePaths: paths
            )
            reloadTree()
            if let selectingPath, let node = self.node(atPath: selectingPath) {
                select(node)
            }
        } catch {
            report(error)
        }
    }

    /// 重命名资源集合：移动其 Contents.json（集合内目前只有它），
    /// 重建树后选中资源目录。
    func renameAssetSet(_ set: AssetSet, to newName: String) {
        guard let loadedProjectID,
              let project = currentProject,
              let file = project.file(atPath: set.contentsPath) else { return }
        let newPath = "\(set.catalogPath)/\(newName)."
            + "\(set.kind.folderExtension)/Contents.json"
        do {
            try projectStore.renameFile(
                projectID: loadedProjectID,
                fileID: file.id,
                toRelativePath: newPath
            )
            recentItems.renameFile(
                projectID: loadedProjectID,
                from: set.contentsPath, to: newPath
            )
            reloadTree()
            if let node = self.node(atPath: set.catalogPath) {
                select(node)
            }
            log(.success, "已重命名为 \(newName)。")
        } catch {
            report(error)
        }
    }

    func createAssetCatalog() {
        guard currentProject != nil else {
            lastError = "还没有项目，先新建一个项目。"
            return
        }
        guard !hasAssetCatalog else {
            if let node = self.node(atPath: AssetCatalogService.defaultCatalogPath) {
                select(node)
            }
            return
        }
        for file in AssetCatalogService.defaultCatalogFiles() {
            guard writeProjectFile(path: file.path, content: file.content)
            else { return }
        }
        if let node = self.node(atPath: AssetCatalogService.defaultCatalogPath) {
            select(node)
        }
        log(.success, "已新建 Assets.xcassets（AppIcon + AccentColor）。")
    }

    func createInfoPlist() {
        guard let project = currentProject else {
            lastError = "还没有项目，先新建一个项目。"
            return
        }
        if hasInfoPlist {
            if let node = self.node(atPath: "Info.plist") { select(node) }
            return
        }
        let document = InfoPlistDocument.template(
            projectName: project.name,
            bundleIdentifier: project.bundleIdentifier,
            minimumOSVersion: project.minimumOSVersion
        )
        if writeProjectFile(path: "Info.plist", content: document.serialized()) {
            log(.success, "已新建 Info.plist，可在表单里编辑。")
        }
    }

    func createLocalizationCatalog() {
        guard currentProject != nil else {
            lastError = "还没有项目，先新建一个项目。"
            return
        }
        if hasLocalizationCatalog {
            if let path = currentProject?.files.first(where: {
                $0.relativePath.hasSuffix(".xcstrings")
            })?.relativePath, let node = self.node(atPath: path) {
                select(node)
            }
            return
        }
        if writeProjectFile(
            path: "Localizable.xcstrings",
            content: LocalizationCatalog.template().serialized()
        ) {
            log(.success, "已新建 Localizable.xcstrings（en + zh-Hans）。")
        }
    }

    /// Info.plist 表单保存：写文件 + 把 Bundle ID / 最低系统同步回
    /// 项目记录。校验不过不保存，原因进 lastError。
    @discardableResult
    func saveInfoPlist(_ document: InfoPlistDocument) -> Bool {
        let issues = document.validationIssues()
        guard issues.isEmpty else {
            lastError = issues.joined(separator: "\n")
            return false
        }
        guard writeProjectFile(
            path: "Info.plist", content: document.serialized()
        ) else { return false }
        guard let loadedProjectID else { return false }
        do {
            try projectStore.updateProjectMetadata(
                projectID: loadedProjectID,
                bundleIdentifier: document.bundleIdentifier,
                minimumOSVersion: document.minimumOSVersion
            )
            objectWillChange.send()
            log(.success, "Info.plist 已保存。")
            return true
        } catch {
            report(error)
            return false
        }
    }

    func createEntitlements() {
        guard let project = currentProject else {
            lastError = "还没有项目，先新建一个项目。"
            return
        }
        if let path = entitlementsPath {
            if let node = self.node(atPath: path) { select(node) }
            return
        }
        let path = EntitlementsDocument.defaultFileName(
            projectName: project.name
        )
        if writeProjectFile(
            path: path,
            content: EntitlementsDocument.template().serialized()
        ) {
            log(.success, "已新建 \(path)，可在表单里开启能力。")
        }
    }

    /// 当前项目已有的扩展种类（文件树 + 菜单标「打开/添加」用）。
    var installedExtensionKinds: Set<AppExtensionKind> {
        guard let project = currentProject else { return [] }
        return ExtensionTemplateFactory.installedKinds(
            in: project.files
        )
    }

    /// 给现有项目添加一整套扩展模板（Widget/Live Activity/
    /// 分享/通知服务/App Clip/watchOS/tvOS App）：整批事务落盘并
    /// 打开入口源码。已添加过
    /// （含导入工程改名、Widget 与 Live Activity 合并在同一
    /// 扩展）则只打开入口、不覆盖用户改动；宿主 entitlements /
    /// Shared 已存在时跳过并在控制台说明。Live Activity 另把
    /// NSSupportsLiveActivities 合并进宿主 Info.plist（没有
    /// 就新建，解析失败如实警告不覆盖）。诚实边界（单 target
    /// 后端暂不编 .appex/App Clip/watchOS/tvOS App 等）同步进
    /// 控制台。
    @discardableResult
    func addExtensionTemplate(_ kind: AppExtensionKind) -> Bool {
        guard let project = currentProject,
              let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目。"
            return false
        }
        saveAllDirty()
        let plan = ExtensionTemplateFactory.makePlan(
            kind: kind,
            projectName: project.name,
            hostBundleIdentifier: project.bundleIdentifier,
            minimumOSVersion: project.minimumOSVersion
        )
        // 已有该种类（含改名/合并型扩展）：只打开入口，
        // 不再重复添加一套；Live Activity 顺手补宿主开关。
        if let existingPath = ExtensionTemplateFactory
            .existingEntryPath(kind: kind, in: project.files) {
            if let node = self.node(atPath: existingPath) {
                select(node)
            }
            log(.info, "\(kind.displayName) 已存在"
                + "（\(existingPath)），已打开入口源码，"
                + "未覆盖现有文件。")
            applyHostInfoPlistEntries(plan: plan, project: project)
            return true
        }
        let existingPaths = Set(project.files.map { $0.relativePath })
        let addition = ExtensionTemplateFactory.filesToAdd(
            plan: plan, existingPaths: existingPaths
        )
        if addition.alreadyExists {
            if let node = self.node(atPath: plan.mainSourcePath) {
                select(node)
            }
            log(.info, "\(kind.displayName) 已存在"
                + "（\(plan.targetName)/），已打开入口源码，"
                + "未覆盖现有文件。")
            applyHostInfoPlistEntries(plan: plan, project: project)
            return true
        }
        do {
            let created = try projectStore.addFiles(
                projectID: loadedProjectID, files: addition.files
            )
            if let main = created.first(where: {
                $0.relativePath == plan.mainSourcePath
            }) {
                reloadTree(selecting: main.id)
                if let node = selectedFile { noteFileOpened(node) }
            } else {
                reloadTree()
            }
            log(.success, "已添加\(kind.displayName)模板："
                + "\(created.count) 个文件"
                + "（target \(plan.targetName)）。")
            for note in addition.skippedNotes {
                log(.warning, note)
            }
            for note in plan.notes {
                log(.info, note)
            }
            applyHostInfoPlistEntries(plan: plan, project: project)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 当前项目是否已有 Catalyst 适配代码（文件树 + 菜单
    /// 标「打开/添加」用；注释里提一句不算）。
    var hasMacCatalystTemplate: Bool {
        guard let project = currentProject else { return false }
        return MacCatalystTemplateFactory.isInstalled(
            in: project.files
        )
    }

    /// 给现有项目添加 Mac Catalyst 适配模板：整批事务
    /// 落盘并打开适配源码。已有适配代码（含导入工程）
    /// 则只打开、不覆盖；同路径文件已存在时跳过该份并
    /// 说明。诚实边界（不是独立 target、MiniXcode 只出
    /// iOS 版 IPA、Mac 版须在 Mac 上用 Xcode 构建）
    /// 同步进控制台。
    @discardableResult
    func addMacCatalystTemplate() -> Bool {
        guard let project = currentProject,
              let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目。"
            return false
        }
        saveAllDirty()
        if let existingPath = MacCatalystTemplateFactory
            .existingSupportPath(in: project.files) {
            if let node = self.node(atPath: existingPath) {
                select(node)
            }
            log(.info, "Mac Catalyst 适配已存在"
                + "（\(existingPath)），已打开适配源码，"
                + "未覆盖现有文件。MiniXcode 只能构建 iOS"
                + " 版 IPA，Mac 版须在 Mac 上用 Xcode 开启"
                + " Mac 目的地构建。")
            return true
        }
        let plan = MacCatalystTemplateFactory.makePlan(
            projectName: project.name,
            hostBundleIdentifier: project.bundleIdentifier
        )
        let addition = MacCatalystTemplateFactory.filesToAdd(
            plan: plan,
            existingPaths: Set(project.files.map { $0.relativePath })
        )
        do {
            let created = try projectStore.addFiles(
                projectID: loadedProjectID, files: addition.files
            )
            if let main = created.first(where: {
                $0.relativePath == plan.mainSourcePath
            }) {
                reloadTree(selecting: main.id)
                if let node = selectedFile { noteFileOpened(node) }
            } else {
                reloadTree()
            }
            log(.success, "已添加 Mac Catalyst 适配模板："
                + "\(created.count) 个文件"
                + "（与 iOS 共用同一 target）。")
            for note in addition.skippedNotes {
                log(.warning, note)
            }
            for note in plan.notes {
                log(.info, note)
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 当前项目是否已有 visionOS 适配代码（文件树 +
    /// 菜单标「打开/添加」用；注释里提一句不算）。
    var hasVisionOSTemplate: Bool {
        guard let project = currentProject else { return false }
        return VisionOSTemplateFactory.isInstalled(
            in: project.files
        )
    }

    /// 给现有项目添加 visionOS 适配模板：整批事务落盘
    /// 并打开适配源码。已有适配代码（含导入工程）则只
    /// 打开、不覆盖；同路径文件已存在时跳过该份并说明。
    /// 不改用户的 @main 入口——沉浸空间场景那一行须
    /// 手动加，控制台与开启说明明说。诚实边界（不是
    /// 扩展、MiniXcode 只出 iOS 版 IPA、visionOS 版须
    /// 在 Mac 上用 Xcode 添加 Apple Vision 目的地
    /// 构建、Designed for iPad 不算适配）同步进控制台。
    @discardableResult
    func addVisionOSTemplate() -> Bool {
        guard let project = currentProject,
              let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目。"
            return false
        }
        saveAllDirty()
        if let existingPath = VisionOSTemplateFactory
            .existingSupportPath(in: project.files) {
            if let node = self.node(atPath: existingPath) {
                select(node)
            }
            log(.info, "visionOS 适配已存在"
                + "（\(existingPath)），已打开适配源码，"
                + "未覆盖现有文件。MiniXcode 只能构建 iOS"
                + " 版 IPA，visionOS 版须在 Mac 上用 Xcode"
                + " 添加 Apple Vision 目的地构建；"
                + "Designed for iPad 兼容模式不算适配。")
            return true
        }
        let plan = VisionOSTemplateFactory.makePlan(
            projectName: project.name,
            hostBundleIdentifier: project.bundleIdentifier
        )
        let addition = VisionOSTemplateFactory.filesToAdd(
            plan: plan,
            existingPaths: Set(project.files.map { $0.relativePath })
        )
        do {
            let created = try projectStore.addFiles(
                projectID: loadedProjectID, files: addition.files
            )
            if let main = created.first(where: {
                $0.relativePath == plan.mainSourcePath
            }) {
                reloadTree(selecting: main.id)
                if let node = selectedFile { noteFileOpened(node) }
            } else {
                reloadTree()
            }
            log(.success, "已添加 visionOS 适配模板："
                + "\(created.count) 个文件"
                + "（与 iOS 共用同一 target；沉浸空间场景"
                + " VisionOSImmersiveScene() 须手动加进"
                + " @main App 的 body）。")
            for note in addition.skippedNotes {
                log(.warning, note)
            }
            for note in plan.notes {
                log(.info, note)
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 当前项目是否已有 SwiftData 代码（文件树 + 菜单
    /// 标「打开/添加」用；注释里提一句不算）。
    var hasSwiftDataTemplate: Bool {
        guard let project = currentProject else { return false }
        return DataStoreTemplateFactory.isInstalled(
            kind: .swiftData, in: project.files
        )
    }

    /// 当前项目是否已有 Core Data 代码（同上）。
    var hasCoreDataTemplate: Bool {
        guard let project = currentProject else { return false }
        return DataStoreTemplateFactory.isInstalled(
            kind: .coreData, in: project.files
        )
    }

    @discardableResult
    func addSwiftDataTemplate() -> Bool {
        addDataStoreTemplate(kind: .swiftData)
    }

    @discardableResult
    func addCoreDataTemplate() -> Bool {
        addDataStoreTemplate(kind: .coreData)
    }

    /// 给现有项目添加 SwiftData / Core Data 模板：
    /// 整批事务落盘并打开模型源码。已有同方案代码
    /// （含导入工程）则只打开、不覆盖；同路径文件已
    /// 存在时跳过该份并说明（两套都生成 Item.swift，
    /// 叠加添加时第二套的 Item.swift 会被跳过，控制台
    /// 警告二选一）。不自动改用户的 @main 入口——
    /// 存储注入那一行须手动加；SwiftData 还须最低
    /// 系统抬到 17.0，当前不够时控制台警告。诚实
    /// 边界（SwiftData 宏插件、Core Data momc 未接
    /// 靠程序化模型兜底、未开 CloudKit）同步进控制台。
    @discardableResult
    func addDataStoreTemplate(kind: MXDataStoreKind) -> Bool {
        guard let project = currentProject,
              let loadedProjectID else {
            lastError = "还没有项目，先新建一个项目。"
            return false
        }
        saveAllDirty()
        if let existingPath = DataStoreTemplateFactory
            .existingPath(kind: kind, in: project.files) {
            if let node = self.node(atPath: existingPath) {
                select(node)
            }
            log(.info, "\(kind.displayName) 已存在"
                + "（\(existingPath)），已打开模型源码，"
                + "未覆盖现有文件。")
            return true
        }
        let otherKind: MXDataStoreKind = kind == .swiftData
            ? .coreData : .swiftData
        if DataStoreTemplateFactory.isInstalled(
            kind: otherKind, in: project.files
        ) {
            log(.warning, "项目里已有 "
                + "\(otherKind.displayName)，与 "
                + "\(kind.displayName) 是二选一方案且都"
                + "生成 Item.swift；继续添加会跳过同名"
                + "文件，模型源码须自己对齐，不要叠加用。")
        }
        let plan = DataStoreTemplateFactory.makePlan(
            kind: kind, projectName: project.name
        )
        let addition = DataStoreTemplateFactory.filesToAdd(
            plan: plan,
            existingPaths: Set(project.files.map { $0.relativePath })
        )
        do {
            let created = try projectStore.addFiles(
                projectID: loadedProjectID, files: addition.files
            )
            if let main = created.first(where: {
                $0.relativePath == plan.mainSourcePath
            }) {
                reloadTree(selecting: main.id)
                if let node = selectedFile { noteFileOpened(node) }
            } else {
                reloadTree()
            }
            log(.success, "已添加 \(kind.displayName) 模板："
                + "\(created.count) 个文件"
                + "（模型源码进宿主 target）。")
            for note in addition.skippedNotes {
                log(.warning, note)
            }
            for note in plan.notes {
                log(.info, note)
            }
            if kind == .swiftData,
               !DataStoreTemplateFactory.version(
                   project.minimumOSVersion,
                   isAtLeast: kind.minimumOSVersion
               ) {
                log(.warning, "当前最低系统 iOS "
                    + "\(project.minimumOSVersion)，低于 "
                    + "SwiftData 要求的 17.0：请在 "
                    + "Info.plist 表单把 MinimumOSVersion "
                    + "抬到 17.0，否则编译报可用性错误。")
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 把扩展计划要求的键合并进宿主 Info.plist 并落盘，
    /// 结果进控制台（已含/已写入/解析失败未写入都明说）。
    private func applyHostInfoPlistEntries(
        plan: ExtensionTemplatePlan, project: MiniXcodeProject
    ) {
        guard !plan.hostInfoPlistEntries.isEmpty else { return }
        let existing = currentProject?
            .file(atPath: "Info.plist")?.content
        let merged = ExtensionTemplateFactory.mergedHostInfoPlist(
            plan: plan,
            existingContent: existing,
            projectName: project.name,
            hostBundleIdentifier: project.bundleIdentifier,
            minimumOSVersion: project.minimumOSVersion
        )
        if let content = merged.content, merged.changed {
            // 新建 Info.plist 时 writeProjectFile 会选中它；
            // 记下当前选中，写完恢复，不抢走入口源码。
            let selectedPath = selectedFile?.relativePath
            if writeProjectFile(path: "Info.plist", content: content) {
                if let selectedPath,
                   selectedFile?.relativePath != selectedPath,
                   let node = self.node(atPath: selectedPath) {
                    select(node)
                }
                if let note = merged.note { log(.success, note) }
            } else if let note = merged.note {
                log(.warning, note + "（写入失败，见上方错误）")
            }
        } else if let note = merged.note {
            log(merged.content == nil && existing != nil
                && !note.contains("已含") ? .warning : .info, note)
        }
    }

    /// Entitlements 表单保存：写回原文件路径（导入项目的
    /// .entitlements 可能不在根目录）。校验不过不保存。
    @discardableResult
    func saveEntitlements(
        _ document: EntitlementsDocument, path: String
    ) -> Bool {
        let issues = document.validationIssues(
            bundleIdentifier: currentProject?.bundleIdentifier
        )
        guard issues.isEmpty else {
            lastError = issues.joined(separator: "\n")
            return false
        }
        guard writeProjectFile(
            path: path, content: document.serialized()
        ) else { return false }
        log(.success, "Entitlements 已保存（已开启 "
            + "\(document.enabledCapabilityCount) 项能力，签名时嵌入；"
            + "描述文件须开通对应能力）。")
        return true
    }

    // MARK: SPM 包依赖 / Scheme
    //
    // 以下操作返回 nil 表示成功，否则是给弹层内联展示的错误文案
    // （与本地 Git 同口径：弹层打开时全局 alert 会被挡住）。

    @discardableResult
    func addPackageDependency(_ dependency: SPMPackageDependency) -> String? {
        guard let loadedProjectID else { return "还没有项目，先新建一个项目。" }
        do {
            _ = try projectStore.addPackageDependency(
                projectID: loadedProjectID, dependency: dependency
            )
            log(.success, "已添加包依赖 \(dependency.name)"
                + "（\(dependency.requirement.displayText)）。"
                + "当前版本只登记与校验，不下载、不链接。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func updatePackageDependency(_ dependency: SPMPackageDependency) -> String? {
        guard let loadedProjectID else { return "还没有项目，先新建一个项目。" }
        do {
            try projectStore.updatePackageDependency(
                projectID: loadedProjectID, dependency: dependency
            )
            log(.success, "已更新包依赖 \(dependency.name)"
                + "（\(dependency.requirement.displayText)）。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func removePackageDependency(id: UUID) -> String? {
        guard let loadedProjectID else { return "还没有项目，先新建一个项目。" }
        let name = packageDependencies.first { $0.id == id }?.name ?? "包依赖"
        do {
            try projectStore.removePackageDependency(
                projectID: loadedProjectID, dependencyID: id
            )
            log(.info, "已移除包依赖 \(name)。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    /// 项目根有 Package.swift 时可一键导入其中声明的依赖。
    var packageManifestContent: String? {
        // 编辑缓冲优先：Package.swift 正打开且未保存时按缓冲内容解析。
        if let node = allFiles.first(where: {
            $0.relativePath == "Package.swift"
        }) {
            return node.content
        }
        return currentProject?.file(atPath: "Package.swift")?.content
    }

    /// 解析 Package.swift 并导入依赖；返回给界面展示的结果说明。
    /// 已添加的跳过，本地 path 包/认不出的写法如实计数。
    @discardableResult
    func importPackageDependenciesFromManifest() -> String {
        guard let loadedProjectID else { return "还没有项目，先新建一个项目。" }
        guard let content = packageManifestContent else {
            return "项目里没有 Package.swift，没什么可导入的。"
        }
        let parsed = PackageManifestParser.parse(content)
        do {
            let added = try projectStore.importPackageDependencies(
                projectID: loadedProjectID,
                dependencies: parsed.dependencies
            )
            var parts = ["从 Package.swift 解析到 "
                + "\(parsed.dependencies.count) 个远程包依赖，"
                + "新增 \(added) 个"]
            let skipped = parsed.dependencies.count - added
            if skipped > 0 {
                parts.append("\(skipped) 个已添加过，跳过")
            }
            if parsed.localPathCount > 0 {
                parts.append("\(parsed.localPathCount) 个本地 path 包"
                    + "暂不支持，未导入")
            }
            if parsed.unparsedCount > 0 {
                parts.append("\(parsed.unparsedCount) 条认不出版本规则，未导入")
            }
            let message = parts.joined(separator: "；") + "。"
            log(added > 0 ? .success : .info, message)
            return message
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    /// 新建 Scheme（自动避开同名：名字后加序号）并选中。
    @discardableResult
    func addScheme(name: String) -> String? {
        guard let loadedProjectID, let project = currentProject else {
            return "还没有项目，先新建一个项目。"
        }
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "Scheme 名不能为空" }
        var unique = base
        var suffix = 2
        while project.schemes.contains(where: {
            $0.name.caseInsensitiveCompare(unique) == .orderedSame
        }) {
            unique = "\(base) \(suffix)"
            suffix += 1
        }
        // 新 Scheme 以当前选中为模板（配置/设备一致，参数变量不带）。
        var scheme = selectedScheme.map {
            MiniXcodeScheme(
                name: unique,
                runConfiguration: $0.runConfiguration,
                archiveConfiguration: $0.archiveConfiguration,
                optimization: $0.optimization,
                destination: $0.destination
            )
        } ?? MiniXcodeScheme(name: unique)
        scheme.name = unique
        do {
            _ = try projectStore.addScheme(
                projectID: loadedProjectID, scheme: scheme
            )
            log(.success, "已新建 Scheme \(unique) 并选中。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    /// 复制当前选中 Scheme（参数/环境变量一并复制）。
    @discardableResult
    func duplicateSelectedScheme() -> String? {
        guard let loadedProjectID, let project = currentProject,
              let current = selectedScheme else {
            return "还没有项目或 Scheme。"
        }
        var name = "\(current.name) 副本"
        var suffix = 2
        while project.schemes.contains(where: {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) {
            name = "\(current.name) 副本 \(suffix)"
            suffix += 1
        }
        do {
            _ = try projectStore.addScheme(
                projectID: loadedProjectID,
                scheme: current.duplicated(name: name)
            )
            log(.success, "已复制 Scheme 为 \(name) 并选中。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func updateScheme(_ scheme: MiniXcodeScheme) -> String? {
        guard let loadedProjectID else { return "还没有项目，先新建一个项目。" }
        do {
            try projectStore.updateScheme(
                projectID: loadedProjectID, scheme: scheme
            )
            // 优化等级同步给构建页显示（同一数据源是 Scheme）。
            if scheme.id == selectedScheme?.id {
                build.optimization = scheme.optimization
            }
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func deleteScheme(id: UUID) -> String? {
        guard let loadedProjectID else { return "还没有项目，先新建一个项目。" }
        let name = currentProject?.schemes.first { $0.id == id }?.name
            ?? "Scheme"
        do {
            try projectStore.deleteScheme(
                projectID: loadedProjectID, schemeID: id
            )
            log(.info, "已删除 Scheme \(name)，当前 Scheme \(scheme)。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    func selectScheme(id: UUID) {
        guard let loadedProjectID else { return }
        do {
            try projectStore.selectScheme(
                projectID: loadedProjectID, schemeID: id
            )
            if let selected = selectedScheme {
                build.optimization = selected.optimization
                log(.info, "已切换 Scheme：\(selected.name)"
                    + "（\(selected.summaryText)）。")
            }
        } catch {
            report(error)
        }
    }

    func save(_ node: FileNode) {
        guard node.isDirty else { return }
        guard let loadedProjectID, let fileID = node.projectFileID else { return }
        do {
            try projectStore.updateFileContent(
                projectID: loadedProjectID, fileID: fileID, content: node.content
            )
            node.savedContent = node.content
        } catch {
            report(error)
        }
    }

    func saveSelected() {
        if let selectedFile { save(selectedFile) }
    }

    func saveAllDirty() {
        for node in allFiles where node.isDirty {
            save(node)
        }
    }

    private func report(_ error: Error) {
        lastError = error.localizedDescription
        log(.error, error.localizedDescription)
    }

    func log(_ level: ConsoleLevel, _ message: String) {
        consoleEntries.append(ConsoleEntry(level: level, message: message))
    }

    // MARK: 断点（DebuggerEngine 为真相源）

    func breakpointLines(for node: FileNode) -> Set<Int> {
        Set(debugger.breakpoints(inFile: node.relativePath).map(\.line))
    }

    func hasBreakpoints(_ node: FileNode) -> Bool {
        !debugger.breakpoints(inFile: node.relativePath).isEmpty
    }

    func toggleBreakpoint(node: FileNode, line: Int) {
        debugger.toggleBreakpoint(filePath: node.relativePath, line: line)
    }

    func clearBreakpoints(_ node: FileNode) {
        for breakpoint in debugger.breakpoints(inFile: node.relativePath) {
            debugger.removeBreakpoint(id: breakpoint.id)
        }
    }

    // MARK: 运行 / 调试控制

    var readiness: ArchiveSlotReadiness {
        ArchiveSlotCatalog.readiness(of: archiveSlots)
    }

    var readySlotCount: Int { archiveSlots.filter(\.isReady).count }
    var toolchainReady: Bool { readiness.canCompile }

    /// 签名材料组装成流水线要的 SigningIdentity。
    /// 证书/描述文件没齐或没团队 ID 时返回 nil，由构建页的
    /// 「允许未签名」决定是否继续；描述文件实体在沙盒里时一并传入。
    var signingIdentity: SigningIdentity? {
        guard signingReady else { return nil }
        let certificate = signingManager.slot(for: .certificate)
        let profile = signingManager.slot(for: .provisioningProfile)
        guard let teamID = profile.teamID ?? certificate.teamID,
              !teamID.isEmpty else { return nil }
        // 描述文件导入时已复制进沙盒 Signing/；存在就把实体路径交给
        // 打包步骤嵌入 embedded.mobileprovision。
        var profileURL: URL?
        if let fileName = profile.fileName, !fileName.isEmpty {
            let candidate = signingFilesDirectory
                .appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: candidate.path) {
                profileURL = candidate
            }
        }
        return SigningIdentity(
            teamIdentifier: teamID,
            provisioningProfileURL: profileURL,
            certificateLabel: certificate.displayName.isEmpty
                ? nil : certificate.displayName
        )
    }

    /// 构建入口：真跑 CompilerPipeline（校验槽位 → 编译 → 链接 →
    /// 组装 → 签名 → 打包 IPA）。槽位不齐或编译器内部库未接入时
    /// 流水线如实失败，诊断/日志进「构建」页，不假装成功。
    @discardableResult
    func run() -> Bool {
        startBuild(purpose: .run)
    }

    /// Archive 入口（Product → Archive）：用 Scheme 的 Archive
    /// 配置构建，成功后组装 .xcarchive 到构建页「归档」页签，
    /// 可再导出 IPA/ZIP。后端未接入时与构建一样如实失败，
    /// 不产假归档。真机目标说明见 RunDestinationGuide。
    @discardableResult
    func archive() -> Bool {
        startBuild(purpose: .archive)
    }

    @discardableResult
    private func startBuild(purpose: BuildPurpose) -> Bool {
        guard !build.isBuilding, !debugger.state.isActive else { return false }
        lastBuildPurpose = purpose
        guard let project = currentProject else {
            buildState = .failed
            log(.error, "还没有项目，先新建或打开一个项目。")
            return false
        }
        saveAllDirty()
        // 保存后重新取项目，确保落盘的是最新内容。
        guard let freshProject = currentProject else { return false }
        let activeScheme = freshProject.selectedScheme
        // Run 优化以 Scheme 为准（构建页选择器改的也是 Scheme）；
        // Archive 用 Archive 配置默认优化，不覆盖 Run 的登记值。
        let optimization = purpose == .run
            ? (activeScheme?.optimization ?? build.optimization)
            : purpose.optimization(in: activeScheme)
        if purpose == .run, let activeScheme {
            build.optimization = activeScheme.optimization
        }
        log(.info, "\(purpose == .archive ? "Archive" : "Build") scheme \(scheme) → \(destination)（\(project.bundleIdentifier)）")
        let input = BuildInput(
            project: freshProject,
            slots: archiveSlots,
            slotRootURL: toolchainRoot,
            signingIdentity: signingIdentity,
            allowUnsignedIPA: build.allowUnsignedIPA,
            optimization: optimization,
            scheme: activeScheme,
            purpose: purpose
        )
        if BuildCoordinator.containsCFamilySources(in: freshProject) {
            buildState = .failed
            lastError = BuildCoordinator.cFamilyBuildUnsupportedMessage
            log(.warning, BuildCoordinator.cFamilyBuildUnsupportedMessage)
            build.startBuild(input)
            return false
        }
        buildState = .building
        build.startBuild(input)
        return true
    }

    func stop() {
        if build.isBuilding {
            build.cancelBuild()
        }
        if debugger.state.isActive {
            debugger.stop()
        }
        if !build.isBuilding {
            buildState = .idle
        }
        log(.info, "已停止。")
    }

    /// 点诊断跳到对应文件与行。诊断里的路径可能是落盘后的绝对路径，
    /// 按项目相对路径后缀匹配；匹配不到返回 false，不乱跳。
    @discardableResult
    func openDiagnostic(_ diagnostic: CompilerDiagnostic) -> Bool {
        guard let filePath = diagnostic.filePath else { return false }
        return openFile(atPath: filePath, line: diagnostic.line)
    }

    /// 按路径跳到文件与行（诊断/测试用例/断言失败共用）。
    /// 路径可能是项目相对路径，也可能是日志里的绝对路径，
    /// 按相对路径后缀匹配，其次按文件名匹配；匹配不到返回 false。
    @discardableResult
    func openFile(atPath filePath: String, line: Int? = nil) -> Bool {
        let node = allFiles.first { file in
            filePath == file.relativePath
                || filePath.hasSuffix("/" + file.relativePath)
        } ?? allFiles.first {
            $0.name == (filePath as NSString).lastPathComponent
        }
        guard let node else { return false }
        select(node)
        currentLine = line
        return true
    }

    // MARK: 全项目搜索替换 / TODO 标记导航

    /// 跳到项目内某文件的某处并选中区间（全项目搜索结果、
    /// TODO 标记共用；与跳转定义同一 pendingDefinitionJump
    /// 通道，EditorView 按 token 消费）。路径须是项目相对
    /// 路径精确命中——结果来自当前项目快照，不做后缀猜测，
    /// 文件已被删时返回 false 不乱跳。跳转落主窗格（与诊断
    /// openDiagnostic 同一口径），分屏时副窗格不动。
    @discardableResult
    func jumpToLocation(
        filePath: String, range: NSRange, line: Int
    ) -> Bool {
        guard let node = allFiles.first(where: {
            $0.relativePath == filePath
        }) else { return false }
        if selectedFileID != node.id {
            select(node)
        }
        if !openTabIDs.contains(node.id) {
            openTabIDs.append(node.id)
        }
        currentLine = line
        pendingDefinitionJump = makeJumpRequest(
            filePath: filePath, range: range, line: line
        )
        return true
    }

    /// 全项目全部替换：对编辑缓冲快照（含未保存改动）计算，
    /// 写回各文件节点并逐个保存落盘。返回实际应用的改动
    /// （文件在计算后被删的跳过、不计入）；正则不合法时
    /// errorMessage 非空且不改任何文件。错误不进 lastError——
    /// 调用方是弹层，根视图 alert 会被弹层挡住，由弹层自己展示。
    @discardableResult
    func replaceInProject(
        query: String,
        replacement: String,
        options: ProjectSearchOptions
    ) -> ProjectReplaceOutcome {
        let planned = ProjectSearch.replaceAll(
            files: fileSnapshots, query: query,
            replacement: replacement, options: options
        )
        return applyProjectReplace(
            planned, query: query, replacement: replacement
        )
    }

    /// 把后台算好的全项目替换计划写回当前节点并保存。
    /// 与 replaceInProject 同一落盘口径，供 UI 把纯计算移到后台后调用。
    @discardableResult
    func applyProjectReplace(
        _ planned: ProjectReplaceOutcome,
        query: String,
        replacement: String
    ) -> ProjectReplaceOutcome {
        guard planned.errorMessage == nil else { return planned }
        var applied = ProjectReplaceOutcome()
        for change in planned.changes {
            guard let node = allFiles.first(where: {
                $0.relativePath == change.filePath
            }) else { continue }
            node.content = change.newContent
            save(node)
            applied.changes.append(change)
        }
        if applied.totalReplacements > 0 {
            log(.info, "全项目替换「\(query)」→「\(replacement)」："
                + "\(applied.changedFileCount) 个文件共 "
                + "\(applied.totalReplacements) 处，已保存。")
        }
        return applied
    }

    /// 替换搜索结果中的一处。文件已删或该处内容已变（搜索后
    /// 又编辑过）返回 false、不改动，调用方提示后重新搜索。
    @discardableResult
    func replaceProjectMatch(
        _ match: ProjectSearchMatch,
        query: String,
        replacement: String,
        options: ProjectSearchOptions
    ) -> Bool {
        guard let node = allFiles.first(where: {
            $0.relativePath == match.filePath
        }), let newContent = ProjectSearch.replaceMatch(
            in: node.content, match: match, query: query,
            replacement: replacement, options: options
        ) else { return false }
        node.content = newContent
        save(node)
        log(.info, "已替换 \(match.locationText) 的「\(query)」"
            + "为「\(replacement)」，已保存。")
        return true
    }

    /// 应用重构计划（重命名符号/提取方法）：先逐文件核对
    /// 当前编辑缓冲与计划生成时的原文一致，任一文件已变或
    /// 已删则整批中止、不改任何文件，避免按旧偏移误改。
    /// 核对通过才逐个写回节点并保存落盘。
    @discardableResult
    func applyRefactorChanges(
        _ changes: [RefactorFileChange], summary: String
    ) -> RefactorApplyOutcome {
        guard !changes.isEmpty else {
            return RefactorApplyOutcome(
                errorMessage: "没有要应用的改动。"
            )
        }
        var nodes: [(FileNode, RefactorFileChange)] = []
        for change in changes {
            guard let node = allFiles.first(where: {
                $0.relativePath == change.filePath
            }) else {
                return RefactorApplyOutcome(
                    errorMessage: "文件 \(change.filePath) 已不在项目中，"
                        + "重构未应用，请重新打开重构预览。"
                )
            }
            guard node.content == change.originalContent else {
                return RefactorApplyOutcome(
                    errorMessage: "文件 \(change.filePath) 在预览后被改过，"
                        + "重构未应用，请重新打开重构预览。"
                )
            }
            nodes.append((node, change))
        }
        var outcome = RefactorApplyOutcome()
        for (node, change) in nodes {
            node.content = change.newContent
            save(node)
            outcome.appliedFileCount += 1
            outcome.appliedEditCount += change.editCount
        }
        log(.success, "\(summary)：\(outcome.appliedFileCount) 个文件"
            + "共 \(outcome.appliedEditCount) 处，已保存。")
        objectWillChange.send()
        return outcome
    }

    /// 全部 TODO/FIXME/MARK 等标记（编辑缓冲口径，未保存也算）。
    /// 每次读都全量扫——调用方是标记弹层打开/刷新时读一次，
    /// 不要放进每帧重绘路径。
    var codeMarkers: [CodeMarker] {
        TodoMarkers.scan(files: fileSnapshots)
    }

    // MARK: 单元测试（发现 / 模板 / 运行拦截 / 日志导入）

    /// 重新扫描当前项目的测试用例（诊断页打开/点重新扫描时调）。
    func refreshTestDiscovery() {
        // 编辑缓冲里未保存的改动也要算：先落盘再扫，
        // 与构建入口同一口径，避免扫到旧内容。
        saveAllDirty()
        testRunner.refreshDiscovery(project: currentProject)
    }

    /// 新建测试文件（Tests/<项目>Tests.swift），已存在则直接打开它，
    /// 不覆盖用户已写的内容。
    @discardableResult
    func createTestFile() -> Bool {
        guard let project = currentProject else {
            lastError = "还没有项目，先新建或打开一个项目。"
            return false
        }
        let path = TestTemplateFactory.testFilePath(projectName: project.name)
        if project.file(atPath: path) != nil {
            _ = openFile(atPath: path)
            log(.info, "测试文件已存在：\(path)，已打开。")
            return true
        }
        guard writeProjectFile(
            path: path,
            content: TestTemplateFactory.makeTestFileContent(
                projectName: project.name
            )
        ) else { return false }
        refreshTestDiscovery()
        log(.success, "已新建测试文件 \(path)，发现 \(testRunner.discovered.count) 个用例。")
        return true
    }

    /// 运行勾选的测试。编译器内部库未接入前无法在本机编译运行，
    /// 按顺序报清卡在哪一步（无项目/无用例/未勾选/槽位未就绪/
    /// 后端未接入），控制台同步记录，不假装跑过。
    /// 返回给界面内联展示的说明。
    @discardableResult
    func attemptRunTests() -> String {
        let message: String
        if currentProject == nil {
            message = "还没有项目，先新建或打开一个项目再运行测试。"
        } else if testRunner.discovered.isEmpty {
            message = "当前项目没有发现测试用例。先新建测试文件，"
                + "或在源码里写 XCTestCase 子类 / @Test 函数。"
        } else if testRunner.selectedTests.isEmpty {
            message = "没有勾选任何用例，先勾选要运行的测试。"
        } else if !toolchainReady {
            message = "工具链未就绪，"
                + "先在「工具链」页导入 Xcode 安装包并提取。"
        } else if !build.capabilities.canCompileSwift {
            message = "已勾选 \(testRunner.selectedTests.count) 个用例，"
                + "但当前版本暂不支持本机编译运行测试（\(build.backendName)："
                + "\(build.capabilities.detail)）。"
                + "可把 Xcode / GitHub Actions 的测试日志粘贴导入看结果。"
        } else {
            message = "当前版本暂不支持本机运行测试；"
                + "可粘贴测试日志导入结果。"
        }
        log(.warning, message)
        return message
    }

    /// 导入粘贴的测试日志。解析不到结果如实报错，不覆盖旧记录。
    @discardableResult
    func importTestLog(_ text: String) -> Bool {
        let projectName = currentProject?.name ?? scheme
        guard let record = testRunner.importLog(
            text, projectName: projectName
        ) else {
            lastError = "这段文本里没解析到测试结果。"
                + "请粘贴 Xcode / xcodebuild 的完整测试输出"
                + "（含 Test Case ... passed/failed 行）。"
            return false
        }
        let summary = record.summary
        log(
            summary.failedCount > 0 ? .warning : .success,
            "已导入测试结果：\(summary.passedCount) 通过 · "
                + "\(summary.failedCount) 失败 · \(summary.skippedCount) 跳过"
                + "（共 \(summary.totalCount) 个）。"
        )
        return true
    }

    /// 启动调试会话（断点模型 + 单步状态机；真机 LLDB 后端未接入，
    /// 见 debugger.backendNotice）。起点：第一个断点，否则当前文件当前行。
    func startDebugSession() {
        saveAllDirty()
        let location: SourceLocation?
        if let first = debugger.breakpoints.first(where: \.isEnabled) {
            location = first.location
        } else if let file = selectedFile, !file.isFolder {
            location = SourceLocation(
                filePath: file.relativePath, line: currentLine ?? 1, column: 1
            )
        } else {
            location = nil
        }
        if debugger.start(at: location) {
            log(.info, debugger.backendNotice)
            if let location {
                _ = debugger.registerHit(at: location)
            }
        } else {
            log(.warning, "调试会话已在进行中（\(debugger.state.displayText)）。")
        }
    }

    func pauseDebug() {
        if !debugger.pause() {
            log(.warning, "当前状态不能暂停（\(debugger.state.displayText)）。")
        }
    }

    func resumeDebug() {
        if !debugger.resume() {
            log(.warning, "当前状态不能继续（\(debugger.state.displayText)）。")
        }
    }

    func stepDebug(_ kind: StepKind) {
        if !debugger.step(kind) {
            log(.warning, "当前状态不能单步（\(debugger.state.displayText)），先在断点暂停。")
        }
    }

    /// 控制台 (lldb) 命令：真走 DebuggerEngine 状态机/快照，
    /// 不支持的命令如实说明，不伪造变量值。
    func executeDebugCommand(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        log(.command, "(lldb) \(trimmed)")
        let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
        let verb = parts[0].lowercased()
        let argument = parts.count > 1 ? parts[1] : ""
        switch verb {
        case "po", "p", "print":
            guard !argument.isEmpty else {
                log(.warning, "用法：po <变量名>（按名查当前变量快照）。")
                return
            }
            if let variable = debugger.variable(named: argument) {
                log(.debug, "(\(variable.typeName)) \(variable.name) = \(variable.valueDescription)")
            } else {
                log(.warning, "变量快照里没有「\(argument)」。\(debugger.backendNotice)")
            }
        case "bt", "backtrace":
            if debugger.callStack.isEmpty {
                log(.warning, "调用栈为空（尚未在断点暂停或后端未提供快照）。")
            } else {
                for (index, frame) in debugger.callStack.enumerated() {
                    let location = frame.location.map { " \($0.filePath):\($0.line)" } ?? ""
                    log(.debug, "#\(index) \(frame.functionName)\(location)")
                }
            }
        case "c", "continue":
            resumeDebug()
        case "n", "next":
            stepDebug(.over)
        case "s", "step":
            stepDebug(.into)
        case "finish":
            stepDebug(.out)
        case "pause":
            pauseDebug()
        case "run", "r":
            startDebugSession()
        case "stop", "kill":
            stop()
        case "b", "breakpoint", "breakpoints":
            if debugger.breakpoints.isEmpty {
                log(.info, "没有断点。在编辑器行号左侧点击即可添加。")
            } else {
                for breakpoint in debugger.breakpoints {
                    log(.debug, "\(breakpoint.filePath):\(breakpoint.line)"
                        + (breakpoint.isEnabled ? "" : "（已禁用）")
                        + " 命中 \(breakpoint.hitCount) 次")
                }
            }
        case "help", "h":
            log(.info, "可用命令：po <变量名>、bt、c、n、s、finish、pause、run、stop、breakpoints、clear。")
        case "clear":
            consoleEntries = []
        default:
            log(.warning, "不支持的命令「\(verb)」，输入 help 看可用命令。")
        }
    }

    // MARK: 签名（SigningManager 为真相源）

    var signingReady: Bool {
        Self.isSigningReady(
            slots: signingManager.slots,
            isPaidDeveloper: signingManager.loginState.isPaidDeveloper
        )
    }

    private static func isSigningReady(
        slots: [SigningSlot], isPaidDeveloper: Bool
    ) -> Bool {
        let installed = slots.filter(\.isInstalled)
        guard installed.count == SigningSlotKind.allCases.count else {
            return false
        }
        return installed.allSatisfy {
            let status = $0.status(
                now: Date(), isPaidDeveloper: isPaidDeveloper
            )
            return status == .valid || status == .expiringSoon
        }
    }

    /// 用 Apple ID 邮箱 + 密码真登录，成功后自动申请证书/描述文件并装入槽位。
    @MainActor
    @discardableResult
    func signIn(email: String, password: String, rememberMe: Bool) async -> String {
        let trimmedURL = signingAnisetteServerURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = AppleIDAuthService.defaultAnisetteServer
        var serverURL = URL(string: trimmedURL)
        if serverURL?.host == nil || !["http", "https"].contains(serverURL?.scheme?.lowercased() ?? "") {
            if !trimmedURL.isEmpty {
                log(.warning, "Anisette 服务地址无效，已改用默认地址 \(fallback)。")
            }
            serverURL = URL(string: fallback)
        }
        let anisetteURL = serverURL ?? URL(string: fallback)!

        let outcome = await signingManager.signIn(
            email: email,
            password: password,
            rememberMe: rememberMe,
            anisetteServerURL: anisetteURL,
            bundleIdentifier: currentProject?.bundleIdentifier,
            udid: signingUDID,
            deviceName: "MiniXcode"
        )
        switch outcome {
        case .failure(let error):
            if error != .cancelled {
                log(.warning, error == .invalidCredentials ? "Apple ID 邮箱或密码不正确。" : error.localizedDescription)
            }
            return error.localizedDescription
        case .success:
            switch signingManager.loginState {
            case .awaitingTwoFactor:
                log(.info, "Apple 已接受邮箱和密码，请查看受信任设备并输入 6 位验证码。")
                return signingManager.loginState.displayText
            case .signedIn(let signedInEmail, let teamID, _):
                let message = "Apple ID 登录成功：\(signedInEmail)"
                    + (teamID.map { "（Team \($0)）" } ?? "")
                    + "，开发证书与描述文件已自动申请并装入槽位。"
                log(.success, message)
                return message
            default:
                return signingManager.loginState.displayText
            }
        }
    }

    /// 提交双重认证验证码；成功后继续自动申请签名材料。
    @MainActor
    @discardableResult
    func submitSigningVerificationCode(_ code: String) async -> String {
        let outcome = await signingManager.submitVerificationCode(code)
        switch outcome {
        case .failure(let error):
            if error != .cancelled {
                log(.warning, error.localizedDescription)
            }
            return error.localizedDescription
        case .success:
            if let email = signingManager.loginState.email, signingManager.loginState.isSignedIn {
                let message = "双重认证通过：\(email)，开发证书与描述文件已自动申请并装入槽位。"
                log(.success, message)
                return message
            }
            return signingManager.loginState.displayText
        }
    }

    func cancelSigning() {
        signingManager.cancelSignIn()
        log(.info, "已取消 Apple ID 登录，内存中的密码已清空。")
    }

    func signOut() {
        signingManager.signOut()
        log(.info, "已退出 Apple ID 登录。")
    }

    func forgetRememberedSigningLogin() {
        signingManager.clearRememberedLogin()
        log(.info, "已从 Keychain 删除记住的 Apple ID 登录。")
    }

    // MARK: 签名高级设置（Anisette 地址 / UDID，不含密码）

    private struct SigningSettings: Codable {
        var anisetteServerURL: String
        var udid: String
    }

    private var signingSettingsURL: URL {
        toolchainRoot.appendingPathComponent("signing-settings.json")
    }

    private func loadSigningSettings() {
        guard let data = try? Data(contentsOf: signingSettingsURL),
              let settings = try? JSONDecoder().decode(SigningSettings.self, from: data) else {
            return
        }
        if !settings.anisetteServerURL.isEmpty {
            signingAnisetteServerURL = settings.anisetteServerURL
        }
        signingUDID = settings.udid
    }

    private func persistSigningSettings() {
        do {
            try FileManager.default.createDirectory(
                at: toolchainRoot, withIntermediateDirectories: true
            )
            let settings = SigningSettings(
                anisetteServerURL: signingAnisetteServerURL,
                udid: signingUDID
            )
            try JSONEncoder().encode(settings).write(
                to: signingSettingsURL, options: [.atomic]
            )
        } catch {
            log(.warning, "签名高级设置保存失败：\(error.localizedDescription)")
        }
    }

    func updateSigningSettings(anisetteServerURL: String, udid: String) {
        let trimmedURL = anisetteServerURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveURL = trimmedURL.isEmpty
            ? AppleIDAuthService.defaultAnisetteServer : trimmedURL
        let trimmedUDID = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        if signingAnisetteServerURL != effectiveURL {
            signingAnisetteServerURL = effectiveURL
        }
        if signingUDID != trimmedUDID {
            signingUDID = trimmedUDID
        }
        persistSigningSettings()
    }

    /// 自动申请成功：证书/描述文件写入沙盒 Signing/，私钥（不是 Apple ID 密码）
    /// 存入 Keychain。任一步失败返回 false，由 SigningManager 回滚槽位并报告失败。
    private func storeProvisionedMaterials(_ materials: SigningProvisionedMaterials) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: signingFilesDirectory, withIntermediateDirectories: true
            )
            let certificateURL = signingFilesDirectory
                .appendingPathComponent(materials.certificateFileName)
            let profileURL = signingFilesDirectory
                .appendingPathComponent(materials.profileFileName)
            try materials.certificateData.write(to: certificateURL, options: [.atomic])
            try materials.profileData.write(to: profileURL, options: [.atomic])
        } catch {
            log(.warning, "自动申请的签名材料写入沙盒失败：\(error.localizedDescription)")
            return false
        }
        let keySaved = KeychainSecretStore().save(
            materials.privateKeyData,
            service: WorkspaceStore.signingPrivateKeyService,
            account: materials.teamID
        )
        if keySaved {
            log(.info, "开发证书、描述文件已存入 App 沙盒，证书私钥已存入 Keychain。")
            return true
        }
        log(.warning, "证书私钥写入 Keychain 失败，本次登录按失败处理。")
        return false
    }

    static let signingPrivateKeyService = "com.minixcode.signing.privatekey"

    // MARK: 签名材料导入/移除（证书 .cer/.p12、描述文件 .mobileprovision）

    private var signingSlotsURL: URL {
        toolchainRoot.appendingPathComponent("signing-slots.json")
    }

    private var signingFilesDirectory: URL {
        toolchainRoot.appendingPathComponent("Signing", isDirectory: true)
    }

    private func loadSigningSlots() {
        guard let data = try? Data(contentsOf: signingSlotsURL) else { return }
        do {
            try signingManager.loadSlots(from: data)
        } catch {
            log(.warning, "签名材料登记读取失败，已按未导入启动：\(error.localizedDescription)")
        }
    }

    private func persistSigningSlots(slots: [SigningSlot]? = nil) {
        do {
            try FileManager.default.createDirectory(
                at: toolchainRoot, withIntermediateDirectories: true
            )
            try signingManager.encodeSlots(slots ?? signingManager.slots).write(
                to: signingSlotsURL, options: [.atomic]
            )
        } catch {
            log(.warning, "签名材料登记保存失败：\(error.localizedDescription)")
        }
    }

    /// 选文件后调用：真解析登记进 SigningManager 槽位，文件本体复制进
    /// 沙盒 Signing/ 供后续签名。成功返回说明文字，失败返回 nil 并
    /// 把原因放进 lastError，不登记假材料。
    @discardableResult
    func importSigningMaterial(url: URL) -> String? {
        lastError = nil
        let granted = url.startAccessingSecurityScopedResource()
        defer {
            if granted { url.stopAccessingSecurityScopedResource() }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            // LiveContainer 等环境下选择器给的地址可能直接读不到，
            // 再试一次复制到临时目录读取。
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
                "mx-signing-\(UUID().uuidString).\(url.pathExtension)"
            )
            defer { try? FileManager.default.removeItem(at: temp) }
            if (try? FileManager.default.copyItem(at: url, to: temp)) != nil,
               let copied = try? Data(contentsOf: temp) {
                data = copied
            } else {
                lastError = "读取文件失败：\(error.localizedDescription)"
                log(.error, lastError ?? "")
                return nil
            }
        }
        switch signingManager.importMaterial(
            data: data, fileName: url.lastPathComponent
        ) {
        case .failure(let error):
            lastError = error.localizedDescription
            log(.error, error.localizedDescription)
            return nil
        case .success(let outcome):
            do {
                try FileManager.default.createDirectory(
                    at: signingFilesDirectory, withIntermediateDirectories: true
                )
                let destination = signingFilesDirectory
                    .appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: destination)
                try data.write(to: destination, options: [.atomic])
                log(.success, outcome.message + "，文件已存入 App 沙盒。")
            } catch {
                log(.warning, outcome.message
                    + "，但文件复制进沙盒失败：\(error.localizedDescription)")
            }
            persistSigningSlots()
            syncSigningSessionFromImportedMaterials()
            return outcome.message
        }
    }

    func clearSigningMaterial(kind: SigningSlotKind) {
        let slot = signingManager.slot(for: kind)
        if let fileName = slot.fileName {
            try? FileManager.default.removeItem(
                at: signingFilesDirectory.appendingPathComponent(fileName)
            )
        }
        if kind == .certificate, let teamID = slot.teamID {
            KeychainSecretStore().delete(
                service: WorkspaceStore.signingPrivateKeyService,
                account: teamID
            )
        }
        signingManager.clearSlot(kind: kind)
        persistSigningSlots()
        syncSigningSessionFromImportedMaterials()
        log(.info, "已移除\(kind.displayName)登记与沙盒内文件。")
    }

    /// 证书与描述文件都导入后，用描述文件的 Team 与有效期
    /// 建立本机签名会话（不联网，不假装连接了 Apple 服务）。
    private func syncSigningSessionFromImportedMaterials() {
        let certificate = signingManager.slot(for: .certificate)
        let profile = signingManager.slot(for: .provisioningProfile)
        guard certificate.isInstalled, profile.isInstalled else {
            signingManager.signOut()
            return
        }
        // 已通过真实 Apple ID 登录拿到签名材料：不要用导入材料的合成会话覆盖登录邮箱。
        if signingManager.loginState.isSignedIn {
            syncSigningSlot()
            return
        }
        let teamID = profile.teamID ?? certificate.teamID
        let subject = certificate.displayName.isEmpty
            ? (profile.displayName.isEmpty ? "本机签名材料" : profile.displayName)
            : certificate.displayName
        let email = teamID.map { "\(subject)（Team \($0)）" } ?? subject
        let isPaid: Bool
        if let issued = profile.issuedAt, let expires = profile.expiresAt {
            let days = expires.timeIntervalSince(issued) / 86400
            isPaid = days > Double(SigningManager.freeProfileLifetimeDays + 1)
        } else {
            isPaid = false
        }
        if Self.isSigningReady(
            slots: signingManager.slots, isPaidDeveloper: isPaid
        ) {
            signingManager.recordExternallyVerifiedSession(
                email: email, teamID: teamID, isPaidDeveloper: isPaid
            )
        } else {
            signingManager.recordExpiredSession(email: email)
        }
        // 付费/免费身份会影响推导出的到期时间，会话更新后重算一次。
        syncSigningSlot()
    }

    // MARK: GitHub 仓库导入（与 PocketCommit 打通）

    /// 填 owner/repo（或完整 GitHub URL）拉公开仓库文件树存为项目。
    /// 免登录只支持公开仓库；成功后自动选中新项目进工作区。
    func importGitHubRepo(input: String, branch: String? = nil) {
        guard !githubImportState.isImporting else { return }
        guard let ref = GitHubRepoRef.parse(input) else {
            let message = GitHubImportError.invalidRef(input).localizedDescription
            githubImportState = .failed(message: message)
            log(.error, message)
            return
        }
        githubImportState = .importing(message: "正在连接 GitHub…")
        log(.info, "开始从 GitHub 导入 \(ref.slug)（公开仓库免登录拉取）…")
        let store = self
        Task.detached(priority: .userInitiated) {
            let importer = GitHubImporter()
            do {
                let imported = try await importer.fetchProject(
                    ref: ref, branch: branch
                ) { message in
                    DispatchQueue.main.async {
                        if store.githubImportState.isImporting {
                            store.githubImportState = .importing(message: message)
                        }
                    }
                }
                await MainActor.run { store.finishGitHubImport(imported) }
            } catch {
                let message = error.localizedDescription
                await MainActor.run {
                    store.githubImportState = .failed(message: message)
                    store.log(.error, "GitHub 导入失败：\(message)")
                }
            }
        }
    }

    /// 同名项目已存在时加序号，避免列表里分不清哪次导入。
    private func uniqueProjectName(_ desired: String) -> String {
        let existingNames = Set(projectStore.projects.map(\.name))
        guard existingNames.contains(desired) else { return desired }
        var suffix = 2
        while existingNames.contains("\(desired) (\(suffix))") {
            suffix += 1
        }
        return "\(desired) (\(suffix))"
    }

    private func finishGitHubImport(_ imported: ImportedGitHubProject) {
        let name = uniqueProjectName(imported.ref.repo)
        let now = Date()
        let project = MiniXcodeProject(
            name: name,
            bundleIdentifier: ProjectTemplateFactory.defaultBundleIdentifier(
                for: imported.ref.repo
            ),
            template: .blank,
            createdAt: now,
            modifiedAt: now,
            files: imported.files
        )
        do {
            saveAllDirty()
            _ = try projectStore.insertProject(project)
            githubImportState = .idle
            log(.success, imported.summary)
            // 仓库带 Package.swift 时顺手把声明的 SPM 依赖导入
            // 依赖列表（只登记，解析结果进控制台，不静默）。
            if packageManifestContent != nil {
                _ = importPackageDependenciesFromManifest()
            }
        } catch {
            githubImportState = .failed(message: error.localizedDescription)
            log(.error, "GitHub 导入保存失败：\(error.localizedDescription)")
        }
    }

    // MARK: 项目 ZIP 导出 / 导入

    /// 把指定项目打包成 ZIP 数据（界面再走 fileExporter 落盘）。
    /// 导的是当前项目时先保存未保存编辑，缓冲内容也进包；
    /// 失败进 lastError + 控制台，返回 nil。
    func makeProjectZip(projectID: UUID) -> ProjectZipExport? {
        if projectID == loadedProjectID {
            saveAllDirty()
        }
        guard let project = projectStore.project(id: projectID) else {
            lastError = "找不到这个项目，无法导出 ZIP。"
            return nil
        }
        do {
            let exported = try ProjectArchiver.export(project: project)
            log(.success, exported.summary)
            return exported
        } catch {
            report(error)
            return nil
        }
    }

    /// 从文件导入项目 ZIP（fileImporter 的安全作用域 URL）：
    /// 后台读文件+解析，主线程落盘建项目，进度走 zipImportState。
    func importProjectZip(from url: URL) {
        guard !zipImportState.isImporting else { return }
        let fileName = url.lastPathComponent
        zipImportState = .importing(message: "正在解析 \(fileName)…")
        log(.info, "开始从 ZIP 导入项目：\(fileName)…")
        let store = self
        Task.detached(priority: .userInitiated) {
            do {
                let limits = ProjectArchiveLimits()
                let granted = url.startAccessingSecurityScopedResource()
                defer {
                    if granted { url.stopAccessingSecurityScopedResource() }
                }
                let fileSize = (try? url.resourceValues(
                    forKeys: [.fileSizeKey]
                ))?.fileSize
                if let fileSize, fileSize > limits.maxArchiveBytes {
                    throw ProjectArchiveError.tooLarge(
                        "ZIP 文件 \(fileSize / 1024 / 1024) MB 超过上限 "
                            + "\(limits.maxArchiveBytes / 1024 / 1024) MB"
                    )
                }
                let data = try Data(contentsOf: url)
                let imported = try ProjectArchiver.importProject(
                    data: data, fileName: fileName, limits: limits
                )
                await MainActor.run {
                    if store.finishZipImport(imported) {
                        store.zipImportState = .idle
                    }
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run {
                    store.zipImportState = .failed(message: message)
                    store.log(.error, "ZIP 导入失败：\(message)")
                }
            }
        }
    }

    /// 同步版导入（解析 + 落盘），测试与小包直调用；
    /// 失败进 lastError + 控制台并返回 false，不产生半个项目。
    @discardableResult
    func importProjectZip(data: Data, fileName: String) -> Bool {
        do {
            let imported = try ProjectArchiver.importProject(
                data: data, fileName: fileName
            )
            return finishZipImport(imported)
        } catch {
            zipImportState = .failed(
                message: error.localizedDescription
            )
            report(error)
            return false
        }
    }

    @discardableResult
    private func finishZipImport(_ imported: ImportedZipProject) -> Bool {
        let now = Date()
        let project = MiniXcodeProject(
            name: uniqueProjectName(imported.name),
            bundleIdentifier: imported.bundleIdentifier,
            template: imported.template,
            minimumOSVersion: imported.minimumOSVersion,
            createdAt: now,
            modifiedAt: now,
            files: imported.files,
            packageDependencies: imported.packageDependencies,
            schemes: imported.schemes.isEmpty ? nil : imported.schemes,
            selectedSchemeID: imported.selectedSchemeID
        )
        do {
            saveAllDirty()
            _ = try projectStore.insertProject(project)
            zipImportState = .idle
            log(.success, imported.summary)
            // 元数据没带依赖但包里有 Package.swift 时，
            // 与 GitHub 导入同口径顺手登记 SPM 依赖。
            if imported.packageDependencies.isEmpty,
               packageManifestContent != nil {
                _ = importPackageDependenciesFromManifest()
            }
            return true
        } catch {
            zipImportState = .failed(
                message: error.localizedDescription
            )
            log(.error, "ZIP 导入保存失败：\(error.localizedDescription)")
            return false
        }
    }

    // MARK: 本地 Git（提交 / 差异 / 分支）

    /// 当前项目的本地仓库；未初始化为 nil。
    var gitRepository: GitRepository? {
        loadedProjectID.flatMap { git.repository(for: $0) }
    }

    /// 工作区文件（含编辑器未保存缓冲），Git 状态/提交以它为准。
    var gitWorkingFiles: [ProjectFile] {
        allFiles.compactMap { node in
            node.projectFileID.map {
                ProjectFile(
                    id: $0, relativePath: node.relativePath,
                    content: node.content
                )
            }
        }
    }

    /// 工作区相对 HEAD 的改动。工具栏角标与 Git 页在每次重绘
    /// 都读它，所以整表缓存：项目、仓库版本、各文件版本指纹
    /// 都没变就直接返回上次结果（光标移动/日志/构建状态等
    /// 无关重绘零成本）。真有文件被编辑时也只对被编辑的文件
    /// 重算 SHA256，其余文件用 blobHashCache 里的哈希。
    var gitStatus: [GitFileChange] {
        guard let loadedProjectID else { return [] }
        let nodes = allFiles.filter { $0.projectFileID != nil }
        let fingerprint = Self.fingerprint(of: nodes)
        if let cached = cachedGitStatus,
           cached.projectID == loadedProjectID,
           cached.gitRevision == git.revision,
           cached.fingerprint == fingerprint {
            return cached.status
        }
        var knownHashes: [String: String] = [:]
        knownHashes.reserveCapacity(nodes.count)
        for node in nodes {
            if let entry = blobHashCache[node.instanceID],
               entry.contentRevision == node.contentRevision {
                knownHashes[node.relativePath] = entry.hash
            } else {
                let hash = LocalGitStore.blobHash(of: node.content)
                blobHashCache[node.instanceID] = (
                    node.contentRevision, hash
                )
                knownHashes[node.relativePath] = hash
            }
        }
        // 文件树重建后旧节点的哈希条目不再有用，及时清掉，
        // 免得长时间编辑后缓存只增不减。
        if blobHashCache.count > nodes.count {
            let liveIDs = Set(nodes.map(\.instanceID))
            blobHashCache = blobHashCache.filter {
                liveIDs.contains($0.key)
            }
        }
        let status = git.status(
            projectID: loadedProjectID,
            workingFiles: nodes.compactMap { node in
                node.projectFileID.map {
                    ProjectFile(
                        id: $0, relativePath: node.relativePath,
                        content: node.content
                    )
                }
            },
            knownHashes: knownHashes
        )
        cachedGitStatus = (
            loadedProjectID, git.revision, fingerprint, status
        )
        return status
    }

    /// 以下 Git 操作返回 nil 表示成功，否则是给界面展示的错误文案
    /// （不走 lastError：Git 页是弹层，全局 alert 会被它挡住）。
    @discardableResult
    func gitInitialize(author: GitAuthor) -> String? {
        guard let loadedProjectID, let project = currentProject else {
            return "还没有项目，先新建一个项目。"
        }
        do {
            _ = try git.initializeRepository(
                projectID: loadedProjectID, author: author
            )
            log(.success, "已为 \(project.name) 初始化本地 Git 仓库（分支 main）。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func gitSetAuthor(_ author: GitAuthor) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        do {
            try git.setAuthor(projectID: loadedProjectID, author: author)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func gitCommit(message: String, selectedPaths: Set<String>?) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        saveAllDirty()
        do {
            let commit = try git.commit(
                projectID: loadedProjectID, message: message,
                workingFiles: gitWorkingFiles, selectedPaths: selectedPaths
            )
            log(.success, "已提交 \(commit.shortHash)：\(commit.summary)")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func gitCreateBranch(name: String, fromCommitID: UUID? = nil) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        do {
            let branch = try git.createBranch(
                projectID: loadedProjectID, name: name,
                fromCommitID: fromCommitID
            )
            log(.success, "已创建分支 \(branch.name)。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    /// 切分支并把目标快照写回项目文件。脏工作区会被服务层拦下。
    @discardableResult
    func gitCheckout(branchName: String, force: Bool = false) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        saveAllDirty()
        do {
            let snapshot = try git.checkout(
                projectID: loadedProjectID, branchName: branchName,
                workingFiles: gitWorkingFiles, force: force
            )
            try applyGitSnapshot(snapshot)
            log(.success, "已切换到分支 \(branchName)（\(snapshot.count) 个文件）。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    @discardableResult
    func gitRenameBranch(from oldName: String, to newName: String) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        do {
            try git.renameBranch(
                projectID: loadedProjectID, from: oldName, to: newName
            )
            log(.info, "分支 \(oldName) 已重命名为 \(newName)。")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func gitDeleteBranch(name: String, force: Bool = false) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        do {
            try git.deleteBranch(
                projectID: loadedProjectID, name: name, force: force
            )
            log(.info, "已删除分支 \(name)。")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// 合并另一分支进当前分支并写回结果快照；冲突整体中止。
    @discardableResult
    func gitMerge(branchName: String) -> String? {
        guard let loadedProjectID else { return "还没有项目。" }
        saveAllDirty()
        do {
            let result = try git.merge(
                projectID: loadedProjectID, branchName: branchName,
                workingFiles: gitWorkingFiles
            )
            try applyGitSnapshot(result.snapshot)
            log(.success, "合并 \(branchName)：\(result.outcome.label)。")
            return nil
        } catch {
            log(.error, error.localizedDescription)
            return error.localizedDescription
        }
    }

    /// 丢弃单个文件的未提交改动：恢复成 HEAD 内容，
    /// HEAD 里没有的（新增文件）直接删除。
    @discardableResult
    func gitDiscardChange(path: String) -> String? {
        guard let repo = gitRepository else {
            return LocalGitError.repositoryNotFound.localizedDescription
        }
        if let headContent = repo.headSnapshot[path] {
            guard writeProjectFile(path: path, content: headContent) else {
                return lastError ?? "恢复 \(path) 失败"
            }
        } else {
            deleteProjectFiles(paths: [path])
        }
        log(.info, "已丢弃 \(path) 的未提交改动。")
        return nil
    }

    private func applyGitSnapshot(_ snapshot: [String: String]) throws {
        guard let loadedProjectID else {
            throw ProjectStoreError.projectNotFound
        }
        try projectStore.replaceAllFiles(
            projectID: loadedProjectID, snapshot: snapshot
        )
        reloadTree()
        // 整树替换后最近文件可能已不在新快照里，清失效条目。
        pruneRecentItems()
        currentLine = nil
    }

    /// 证书+描述文件都装好且未过期 → signingTools 槽位就绪。
    /// 材料只登记元数据（SigningManager），不落文件，所以该槽位
    /// 不做 verifyOnDisk，重启后由本方法重新同步。
    private func syncSigningSlot(slots: [SigningSlot]? = nil) {
        let current = ArchiveSlotCatalog.slot(.signingTools, in: archiveSlots)
        let ready = Self.isSigningReady(
            slots: slots ?? signingManager.slots,
            isPaidDeveloper: signingManager.loginState.isPaidDeveloper
        )
        guard (current?.isReady ?? false) != ready else { return }
        let slot = ArchiveSlot(
            kind: .signingTools,
            state: ready ? .ready : .empty,
            sourceFormat: current?.sourceFormat ?? .unknown,
            installedAt: ready ? Date() : nil,
            notes: ready
                ? "证书与描述文件已导入签名管理器"
                : "在「工具链」页签名区用 Apple ID 登录，或导入证书与描述文件"
        )
        archiveSlots = ArchiveSlotCatalog.applying(slot, to: archiveSlots)
        saveManifest()
    }

    // MARK: 槽位恢复 / manifest

    private static func restoredSlots(under root: URL) -> [ArchiveSlot] {
        var slots = ArchiveSlotCatalog.defaultSlots()
        if let manifest = try? ArchiveSlotManifest.read(
            from: root.appendingPathComponent("manifest.json")
        ) {
            slots = ArchiveSlotKind.allCases.map { kind in
                manifest.slots.first { $0.kind == kind } ?? .empty(kind)
            }
        } else {
            // manifest 丢了但提取文件还在：探测候选路径恢复登记。
            let probed = ArchiveSlotCatalog.probeInstalledPaths(under: root)
            for (kind, path) in probed where kind != .signingTools {
                let candidate = ArchiveSlot(
                    kind: kind, state: .ready, installedRelativePath: path,
                    notes: "由磁盘探测恢复（manifest 缺失）"
                )
                if candidate.verifyOnDisk(under: root) {
                    slots = ArchiveSlotCatalog.applying(candidate, to: slots)
                }
            }
        }
        // manifest 说 ready 但文件不在 → 降级，不继续冒充就绪。
        // signingTools 例外：材料在 SigningManager，init 后重新同步。
        return slots.map { slot in
            guard slot.isReady, slot.kind != .signingTools,
                  !slot.verifyOnDisk(under: root) else { return slot }
            var downgraded = slot
            downgraded.state = .stale(reason: "已提取的文件不在本机，请重新提取")
            return downgraded
        }
    }

    private func saveManifest() {
        let sdk = ArchiveSlotCatalog.slot(.sdk, in: archiveSlots)
        let manifest = ArchiveSlotManifest(
            xcodeVersion: sdk?.version,
            xcodeBuild: sdk?.build,
            slots: archiveSlots
        )
        do {
            try manifest.write(to: manifestURL)
        } catch {
            log(.warning, "工具链记录保存失败：\(error.localizedDescription)")
        }
    }

    private func updateSlot(_ slot: ArchiveSlot) {
        archiveSlots = ArchiveSlotCatalog.applying(slot, to: archiveSlots)
    }

    // MARK: 安装包导入（XcodeArchive.inspect 真解析）

    /// 选文件后调用：后台真解析文件头/TOC/segment 表（不看扩展名猜），
    /// 解析成功后自动开始提取 iPhoneOS.sdk；失败如实报错。
    func importArchive(url: URL) {
        guard !archiveState.isBusy else {
            lastError = "正在处理上一个安装包，请等它完成或先取消。"
            return
        }
        let ext = url.pathExtension.lowercased()
        guard ext == "aea" || ext == "xip" else {
            let message = "请选择 Xcode 的 .aea 或 .xip 安装包，当前文件是 .\(ext.isEmpty ? "（无扩展名）" : ext)。"
            archiveState = .failed(message: message)
            return
        }
        lastError = nil
        releaseArchiveAccess()
        archiveInfo = nil
        extractionPlan = nil
        archiveAccessGranted = url.startAccessingSecurityScopedResource()
        // LiveContainer 等环境下，文件选择器返回的地址可能直接读不到。
        // 读不到就复制一份到 App 临时目录再解析，不让用户“选了没反应”。
        var readableURL = url
        if (try? FileHandle(forReadingFrom: url)) == nil {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
                "mx-import-\(UUID().uuidString).\(ext)"
            )
            if (try? FileManager.default.copyItem(at: url, to: temp)) != nil {
                readableURL = temp
                archiveTemporaryURL = temp
                if archiveAccessGranted { url.stopAccessingSecurityScopedResource() }
                archiveAccessGranted = false
            } else {
                let message = "打不开「\(url.lastPathComponent)」："
                    + "文件选择器没有给读取权限，或临时空间不足。"
                archiveState = .failed(message: message)
                log(.error, message)
                releaseArchiveAccess()
                return
            }
        }
        archiveURL = readableURL
        archiveState = .inspecting(fileName: url.lastPathComponent)
        log(.info, "正在解析 \(url.lastPathComponent)（读文件头与目录，不解压 payload）…")
        let store = self
        let inspectURL = readableURL
        Task.detached(priority: .userInitiated) {
            let result: Result<XcodeArchiveInfo, ArchiveFailure>
            do {
                result = .success(try XcodeArchive.inspect(url: inspectURL))
            } catch {
                result = .failure(ArchiveFailure(message: error.localizedDescription))
            }
            await MainActor.run { store.finishInspect(result) }
        }
    }

    private func finishInspect(_ result: Result<XcodeArchiveInfo, ArchiveFailure>) {
        switch result {
        case .success(let info):
            archiveInfo = info
            extractionPlan = XcodeArchive.makeExtractionPlan(info: info)
            archiveState = .inspected
            log(.success, "解析完成：\(info.summary)")
            // 用户选中安装包就立即开始提取，不再多一步确认；
            // 提取可取消，进度与取消按钮在工具链页。
            extractArchive()
        case .failure(let failure):
            let message = failure.message
            archiveState = .failed(message: message)
            log(.error, "安装包解析失败：\(message)")
            releaseArchiveAccess()
            archiveURL = nil
        }
    }

    /// 移除当前安装包（释放安全作用域访问）；已提取的槽位不受影响。
    func clearArchive() {
        guard !archiveState.isBusy else { return }
        releaseArchiveAccess()
        archiveURL = nil
        archiveInfo = nil
        extractionPlan = nil
        archiveState = .idle
    }

    private func releaseArchiveAccess() {
        if archiveAccessGranted, let archiveURL {
            archiveURL.stopAccessingSecurityScopedResource()
        }
        archiveAccessGranted = false
        if let temporary = archiveTemporaryURL {
            try? FileManager.default.removeItem(at: temporary)
            archiveTemporaryURL = nil
        }
    }

    // MARK: 提取到槽位（XcodeArchive.extract 真提取）

    func extractArchive() {
        guard let url = archiveURL, let info = archiveInfo else {
            lastError = "先导入并解析一个 .aea / .xip 安装包再提取。"
            return
        }
        guard !archiveState.isBusy else { return }
        let flag = CancellationFlag()
        extractionCancellation = flag
        lastError = nil
        archiveState = .extracting(progress: ArchiveExtractionProgress(
            phase: .scanning,
            currentPath: "准备扫描内层条目…",
            fraction: 0
        ))
        slotsBeforeExtraction = archiveSlots
        for kind in [ArchiveSlotKind.sdk, .frameworks, .swiftStandardLibrary] {
            updateSlot(ArchiveSlot(
                kind: kind, state: .extracting(progress: 0),
                sourceArchiveName: info.fileName, sourceFormat: info.format
            ))
        }
        log(.info, "开始提取 \(info.fileName) 的 iPhoneOS.sdk（其余部分只计数不落盘）…")
        let root = toolchainRoot
        let reporter = ExtractionProgressReporter()
        let store = self
        Task.detached(priority: .userInitiated) {
            let result: Result<ArchiveExtractionReport, ArchiveFailure>
            do {
                let report = try XcodeArchive.extract(
                    url: url,
                    info: info,
                    to: root,
                    isCancelled: { flag.isCancelled },
                    progress: { progress in
                        guard reporter.shouldReport(progress) else { return }
                        DispatchQueue.main.async {
                            store.updateExtractionProgress(progress)
                        }
                    }
                )
                result = .success(report)
            } catch {
                result = .failure(ArchiveFailure(
                    message: error.localizedDescription,
                    isCancelled: (error as? XcodeArchiveError) == XcodeArchiveError.cancelled
                ))
            }
            await MainActor.run { store.finishExtract(result, info: info) }
        }
    }

    private func updateExtractionProgress(_ progress: ArchiveExtractionProgress) {
        guard case .extracting = archiveState else { return }
        archiveState = .extracting(progress: progress)
        for kind in [ArchiveSlotKind.sdk, .frameworks, .swiftStandardLibrary] {
            if var slot = ArchiveSlotCatalog.slot(kind, in: archiveSlots) {
                slot.state = .extracting(progress: progress.fraction)
                updateSlot(slot)
            }
        }
    }

    private func finishExtract(
        _ result: Result<ArchiveExtractionReport, ArchiveFailure>,
        info: XcodeArchiveInfo
    ) {
        extractionCancellation = nil
        let previousSlots = slotsBeforeExtraction
        slotsBeforeExtraction = nil
        switch result {
        case .success(let report):
            let probed = ArchiveSlotCatalog.probeInstalledPaths(under: toolchainRoot)
            let sdkVersion = XcodeArchive.readSDKVersion(
                sdkURL: toolchainRoot.appendingPathComponent("iPhoneOS.sdk")
            )
            for kind in report.slotsFilled {
                var slot = ArchiveSlot(
                    kind: kind,
                    state: .ready,
                    version: sdkVersion.version,
                    build: sdkVersion.build,
                    sourceArchiveName: info.fileName,
                    sourceFormat: info.format,
                    installedRelativePath: probed[kind],
                    installedAt: Date(),
                    byteCount: kind == .sdk ? report.extractedByteCount : 0,
                    fileCount: kind == .sdk ? report.extractedFileCount : 0,
                    notes: "提取自 \(info.fileName)"
                )
                if probed[kind] == nil || !slot.verifyOnDisk(under: toolchainRoot) {
                    slot.state = .failed(
                        reason: "提取完成但关键文件未找到，工具链不算就绪"
                    )
                }
                updateSlot(slot)
            }
            saveManifest()
            archiveState = .inspected
            log(.success, "提取完成：\(report.extractedFileCount) 个文件，"
                + "\(ByteCountFormatter.string(fromByteCount: Int64(report.extractedByteCount), countStyle: .file))，"
                + "跳过 \(report.skippedCount) 条。")
            for warning in report.warnings {
                log(.warning, warning)
            }
        case .failure(let failure):
            let message = failure.message
            if failure.isCancelled {
                archiveSlots = previousSlots ?? ArchiveSlotCatalog.defaultSlots()
                syncSigningSlot()
                saveManifest()
                archiveState = archiveInfo == nil ? .idle : .inspected
                log(.info, "提取已取消，已删除未完成的临时文件，并保留原有工具链状态。")
                return
            }
            let hadReadyToolchain = previousSlots?.contains { slot in
                slot.isReady && slot.kind != .signingTools
            } ?? false
            if let previousSlots, hadReadyToolchain {
                // 新包提取失败时原工具链文件没有被改动，保持原槽位可用。
                archiveSlots = previousSlots
                syncSigningSlot()
            } else {
                for kind in [ArchiveSlotKind.sdk, .frameworks, .swiftStandardLibrary] {
                    updateSlot(ArchiveSlot(
                        kind: kind,
                        state: .failed(reason: message),
                        sourceArchiveName: info.fileName,
                        sourceFormat: info.format
                    ))
                }
            }
            saveManifest()
            archiveState = .failed(message: message)
            log(.error, "提取失败：\(message)")
        }
    }

    func cancelExtraction() {
        extractionCancellation?.cancel()
        log(.info, "正在取消提取…")
    }

    /// 清空已提取的工具链文件与 manifest（签名材料登记不受影响）。
    func clearToolchain() {
        guard !archiveState.isBusy else { return }
        archiveState = .clearing
        let root = toolchainRoot
        let store = self
        Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            try? fileManager.removeItem(
                at: root.appendingPathComponent("iPhoneOS.sdk")
            )
            try? fileManager.removeItem(
                at: root.appendingPathComponent("manifest.json")
            )
            await MainActor.run { store.finishClearToolchain() }
        }
    }

    private func finishClearToolchain() {
        archiveSlots = ArchiveSlotCatalog.defaultSlots()
        syncSigningSlot()
        saveManifest()
        archiveState = archiveInfo == nil ? .idle : .inspected
        log(.info, "已清空提取的工具链文件。")
    }
}

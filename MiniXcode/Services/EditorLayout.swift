import Foundation

// MARK: - 分屏编辑布局（纯逻辑，UI 在 WorkspaceView）
//
// 主窗格的选中文件/标签/光标行仍由 WorkspaceStore 持有（检查器、
// 诊断跳转、调试暂停、保存按钮等既有流程都跟随主窗格，不动）；
// 这里只管副窗格与分屏本身的状态机。状态放在每个场景的
// WorkspaceView 里（@State），所以 iPad 多窗口时每个窗口可以
// 独立分屏、副窗格打开不同文件，互不抢状态；主窗格选中是
// 全局共享的（同一项目同一编辑缓冲），这一点在 README 明说。

/// 分屏方向：左右并排 / 上下堆叠。
enum EditorSplitAxis: String, Equatable, Codable {
    case sideBySide
    case stacked

    var label: String {
        switch self {
        case .sideBySide: return "左右分屏"
        case .stacked: return "上下分屏"
        }
    }

    var systemImage: String {
        switch self {
        case .sideBySide: return "rectangle.split.2x1"
        case .stacked: return "rectangle.split.1x2"
        }
    }
}

/// 窗格标识：主窗格（store 持有）/ 副窗格（本状态机持有）。
enum EditorPaneSide: String, Equatable, Codable {
    case primary
    case secondary

    var label: String {
        switch self {
        case .primary: return "主窗格"
        case .secondary: return "副窗格"
        }
    }
}

/// 副窗格的选中文件、标签与光标行。fileID 是 FileNode.id
/// （文件节点 id 等于 ProjectFile.id，重建文件树后仍稳定；
/// .xcassets 文件夹节点 id 会变，靠 prune 在重建后清理）。
struct EditorPaneState: Equatable, Codable {
    var fileID: UUID?
    var tabIDs: [UUID] = []
    /// 光标行（1 起），与主窗格的 currentLine 互不干扰：
    /// 同一文件在两个窗格打开时可以对照看两处。
    var currentLine: Int?

    mutating func select(fileID: UUID) {
        if self.fileID != fileID {
            self.fileID = fileID
            currentLine = nil
        }
        if !tabIDs.contains(fileID) {
            tabIDs.append(fileID)
        }
    }

    /// 关一个标签；关的是当前文件时选中最后一个剩余标签，
    /// 没有剩余则窗格变空（分屏不自动关，用户可再选文件）。
    mutating func closeTab(fileID: UUID) {
        tabIDs.removeAll { $0 == fileID }
        if self.fileID == fileID {
            self.fileID = tabIDs.last
            currentLine = nil
        }
    }

    /// 文件被删/项目切换/文件树重建后，把不存在的标签与选中清掉。
    mutating func prune(validFileIDs: Set<UUID>) {
        tabIDs.removeAll { !validFileIDs.contains($0) }
        if let fileID, !validFileIDs.contains(fileID) {
            self.fileID = tabIDs.last
            currentLine = nil
        }
    }
}

/// 分屏状态机。所有方法都是值语义变换，方便单测；
/// 与 store 的交互（交换窗格时把副窗格状态写回主窗格）
/// 由 WorkspaceView 拿返回值去调 store.applyPrimaryPane。
struct EditorLayoutState: Equatable, Codable {
    private(set) var isSplit = false
    private(set) var axis: EditorSplitAxis = .sideBySide
    /// 主窗格占分屏总尺寸的比例，钳制在 0.2–0.8，
    /// 拖分隔条时也不会把任一窗格拖没。
    private(set) var fraction: Double = 0.5
    /// 当前活动窗格：文件树点选文件打开到活动窗格。
    private(set) var activePane: EditorPaneSide = .primary
    private(set) var secondary = EditorPaneState()

    static let minFraction = 0.2
    static let maxFraction = 0.8

    // 显式 internal init：private(set) 存储属性会让 memberwise
    // init 的访问级别含糊，WorkspaceView/测试跨文件构造靠它。
    init() {}

    /// 打开分屏。fileID 为副窗格先打开的文件（通常传主窗格
    /// 当前文件，方便对照两处，或文件树「在分屏中打开」的文件）；
    /// 已在分屏时只切方向/换文件并聚焦副窗格，不重置标签。
    mutating func openSplit(fileID: UUID?, axis: EditorSplitAxis) {
        self.axis = axis
        isSplit = true
        if let fileID {
            secondary.select(fileID: fileID)
        }
        activePane = .secondary
    }

    /// 关闭分屏，保留主窗格内容；副窗格状态清掉，
    /// 下次打开分屏从传入文件重新开始，不残留旧标签。
    mutating func closeSplit() {
        isSplit = false
        activePane = .primary
        secondary = EditorPaneState()
    }

    /// 关闭分屏但保留副窗格内容：返回副窗格状态，
    /// 调用方把它写回主窗格（store.applyPrimaryPane）后再关。
    /// 未分屏时返回 nil，什么都不做。
    mutating func closeSplitKeepingSecondary() -> EditorPaneState? {
        guard isSplit else { return nil }
        let kept = secondary
        closeSplit()
        return kept
    }

    mutating func focus(_ side: EditorPaneSide) {
        // 未分屏时活动窗格只能是主窗格，避免文件树点选
        // 被路由进一个不存在的副窗格。
        activePane = isSplit ? side : .primary
    }

    mutating func setAxis(_ axis: EditorSplitAxis) {
        self.axis = axis
    }

    mutating func setFraction(_ value: Double) {
        fraction = min(max(value, Self.minFraction), Self.maxFraction)
    }

    /// 在副窗格打开文件并聚焦副窗格（文件树活动窗格路由 /
    /// 副窗格标签栏「+」菜单共用）。未分屏时先按当前方向开分屏。
    mutating func openInSecondary(fileID: UUID) {
        if !isSplit {
            openSplit(fileID: fileID, axis: axis)
        } else {
            secondary.select(fileID: fileID)
            activePane = .secondary
        }
    }

    mutating func selectSecondaryTab(fileID: UUID) {
        secondary.select(fileID: fileID)
        if isSplit { activePane = .secondary }
    }

    mutating func closeSecondaryTab(fileID: UUID) {
        secondary.closeTab(fileID: fileID)
    }

    mutating func setSecondaryCurrentLine(_ line: Int?) {
        secondary.currentLine = line
    }

    /// 交换主副窗格：传入主窗格当前状态，返回应写回主窗格的
    /// 新状态（原副窗格），副窗格则接手原主窗格状态。
    /// 活动窗格跟随内容走：原来聚焦哪边，交换后仍聚焦那份内容。
    /// 未分屏时返回 nil。
    mutating func swapPanes(
        primary: EditorPaneState
    ) -> EditorPaneState? {
        guard isSplit else { return nil }
        let newPrimary = secondary
        secondary = primary
        activePane = activePane == .primary ? .secondary : .primary
        return newPrimary
    }

    /// 文件增删/重建后清理副窗格里不存在的节点；
    /// 副窗格被清到空也保留分屏（显示选文件引导），
    /// 不擅自关掉用户开的分屏。
    mutating func prune(validFileIDs: Set<UUID>) {
        secondary.prune(validFileIDs: validFileIDs)
    }

    /// 切换项目时整体重置（旧项目的副窗格文件在新项目不存在）。
    mutating func reset() {
        self = EditorLayoutState()
    }
}

import SwiftUI

/// MiniXcode 入口。根视图就是工作区（Xcode 式三栏/两栏/单栏），
/// 项目管理、槽位、签名、调试、构建都在工作区内完成，不再有第二套
/// 项目列表/编辑器页面与工作区各维护一份状态。
///
/// 所有权：App 持有 ProjectStore / SigningManager / DebuggerEngine /
/// AppSettings 与桥接层 WorkspaceStore，WorkspaceView 只观察不创建，
/// 避免视图重建时把状态重置成示例数据。
/// 主题与语言在根视图统一应用（preferredColorScheme + Locale）。
///
/// 多窗口（iPad）：工作区场景可开多个（每个窗口独立分屏/
/// 副窗格/弹层，主窗格选中与编辑缓冲全局共享同一份）；
/// 文件场景一个窗口编辑一个文件（文件树长按「在新窗口打开」）。
/// iPhone 不支持多场景，相关入口按 supportsMultipleScenes 隐藏，
/// 分屏编辑在 iPhone 上仍可用（上下堆叠）。
@main
struct MiniXcodeApp: App {
    @StateObject private var projectStore: ProjectStore
    @StateObject private var signingManager: SigningManager
    @StateObject private var debugger: DebuggerEngine
    @StateObject private var workspace: WorkspaceStore
    @StateObject private var settings: AppSettings

    init() {
        let projectStore = ProjectStore()
        let signingManager = SigningManager()
        let debugger = DebuggerEngine()
        _projectStore = StateObject(wrappedValue: projectStore)
        _signingManager = StateObject(wrappedValue: signingManager)
        _debugger = StateObject(wrappedValue: debugger)
        _workspace = StateObject(wrappedValue: WorkspaceStore(
            projectStore: projectStore,
            signingManager: signingManager,
            debugger: debugger
        ))
        _settings = StateObject(wrappedValue: AppSettings())
    }

    var body: some Scene {
        WindowGroup(id: MiniXcodeSceneID.workspace) {
            workspaceRoot
        }
        WindowGroup(
            "文件", id: MiniXcodeSceneID.file, for: String.self
        ) { $path in
            Group {
                if let path {
                    FileWindowView(store: workspace, path: path)
                } else {
                    // 系统恢复出一个没有文件值的窗口时明说，
                    // 不给一个编辑空气的空编辑器。
                    MXEmptyState(
                        systemImage: "doc",
                        title: "这个窗口还没有打开文件",
                        message: "在工作区文件树里长按文件，"
                            + "选「在新窗口打开」。"
                    )
                }
            }
            .environmentObject(projectStore)
            .environmentObject(signingManager)
            .environmentObject(debugger)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
            .environment(\.locale, settings.locale)
        }
    }

    private var workspaceRoot: some View {
        WorkspaceView(store: workspace)
            .environmentObject(projectStore)
            .environmentObject(signingManager)
            .environmentObject(debugger)
            .environmentObject(settings)
            .preferredColorScheme(settings.appearance.colorScheme)
            .environment(\.locale, settings.locale)
    }
}

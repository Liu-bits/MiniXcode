import Combine
import Foundation

// MARK: - Models

public enum ProjectTemplateKind: String, Codable, CaseIterable, Equatable, Sendable {
    case swiftUIApp
    case swiftUIAppWithWidget
    case swiftUIAppWithLiveActivity
    case swiftUIAppWithShareExtension
    case swiftUIAppWithNotificationService
    case swiftUIAppWithAppClip
    case swiftUIAppWithWatchApp
    case swiftUIAppWithTVApp
    case swiftUIAppWithMacCatalyst
    case swiftUIAppWithVisionOS
    case swiftUIAppWithSwiftData
    case swiftUIAppWithCoreData
    case blank

    public var displayName: String {
        switch self {
        case .swiftUIApp: return "SwiftUI App"
        case .swiftUIAppWithWidget: return "SwiftUI App + Widget"
        case .swiftUIAppWithLiveActivity:
            return "SwiftUI App + Live Activity / 灵动岛"
        case .swiftUIAppWithShareExtension:
            return "SwiftUI App + 分享扩展"
        case .swiftUIAppWithNotificationService:
            return "SwiftUI App + 通知服务扩展"
        case .swiftUIAppWithAppClip:
            return "SwiftUI App + App Clip"
        case .swiftUIAppWithWatchApp:
            return "SwiftUI App + watchOS App"
        case .swiftUIAppWithTVApp:
            return "SwiftUI App + tvOS App"
        case .swiftUIAppWithMacCatalyst:
            return "SwiftUI App + macOS Catalyst 适配"
        case .swiftUIAppWithVisionOS:
            return "SwiftUI App + visionOS 适配"
        case .swiftUIAppWithSwiftData:
            return "SwiftUI App + SwiftData"
        case .swiftUIAppWithCoreData:
            return "SwiftUI App + Core Data"
        case .blank: return "空白项目"
        }
    }

    /// 新建项目页模板选择器下方的说明（诚实边界一并写清）。
    public var detail: String {
        switch self {
        case .swiftUIApp:
            return "iOS 16+ SwiftUI 入口、ContentView、Info.plist、"
                + "资源目录与本地化文案表。"
        case .swiftUIAppWithWidget:
            return "SwiftUI App 外加 WidgetKit 小组件 target"
                + "（时间线、主屏/锁屏尺寸、App Group 共享计数）。"
                + "扩展是独立 target，MiniXcode 单 target 后端"
                + "暂不把它编进 IPA，见项目 README。"
        case .swiftUIAppWithLiveActivity:
            return "SwiftUI App 外加 Live Activity target"
                + "（锁屏实时活动 + 灵动岛三态，宿主按钮"
                + "开始/更新/结束，iOS 16.1+）。"
                + "扩展是独立 target，MiniXcode 单 target 后端"
                + "暂不把它编进 IPA，见项目 README。"
        case .swiftUIAppWithShareExtension:
            return "SwiftUI App 外加分享扩展 target"
                + "（接收文本/链接存进 App Group）。"
                + "扩展是独立 target，MiniXcode 单 target 后端"
                + "暂不把它编进 IPA，见项目 README。"
        case .swiftUIAppWithNotificationService:
            return "SwiftUI App 外加通知服务扩展 target"
                + "（推送展示前改写内容）。"
                + "扩展是独立 target，MiniXcode 单 target 后端"
                + "暂不把它编进 IPA，见项目 README。"
        case .swiftUIAppWithAppClip:
            return "SwiftUI App 外加 App Clip target"
                + "（扫码/链接即开的轻量版，接收调用 URL，"
                + "双侧 entitlements 已配对）。"
                + "Clip 是独立 target，MiniXcode 单 target 后端"
                + "暂不把它嵌进 IPA，见项目 README。"
        case .swiftUIAppWithWatchApp:
            return "SwiftUI App 外加 watchOS 伴侣 App target"
                + "（单 target 手表界面，经 WatchConnectivity"
                + "与 iPhone 同步计数）。"
                + "手表 App 是独立 target 且须 watchOS SDK，"
                + "MiniXcode 单 target 后端暂不把它嵌进 IPA，"
                + "见项目 README。"
        case .swiftUIAppWithTVApp:
            return "SwiftUI App 外加 tvOS 电视 App target"
                + "（SwiftUI 焦点界面、遥控器操作，与 iOS"
                + " 版共用 Bundle ID 做通用购买）。"
                + "电视 App 是独立平台 target 且须 "
                + "AppleTVOS SDK，MiniXcode 本机只有 "
                + "iPhoneOS.sdk、本次 IPA 不含 tvOS 版，"
                + "须在 Mac 上用 Xcode 构建，见项目 README。"
        case .swiftUIAppWithMacCatalyst:
            return "SwiftUI App 外加 Mac Catalyst 适配源码"
                + "（平台判断/指针悬停）与 Xcode 开启说明。"
                + "Catalyst 不是独立 target、与 iOS 共用"
                + " Bundle ID；MiniXcode 只能构建 iOS 版"
                + " IPA、不含 Mac 版，Mac 版须在 Mac 上用"
                + " Xcode 开启 Mac 目的地构建，见项目 README。"
        case .swiftUIAppWithVisionOS:
            return "SwiftUI App 外加 visionOS 适配源码"
                + "（平台判断/注视悬停、沉浸空间场景）"
                + "与 Xcode 开启说明。原生 visionOS 不是"
                + "扩展、与 iOS 同一 target 共用 Bundle ID；"
                + "MiniXcode 只能构建 iOS 版 IPA、不含"
                + " visionOS 版，visionOS 版须在 Mac 上用"
                + " Xcode 添加 Apple Vision 目的地构建，"
                + "Designed for iPad 兼容模式不算适配，"
                + "见项目 README。"
        case .swiftUIAppWithSwiftData:
            return "SwiftUI App 外加 SwiftData 本机存储"
                + "（@Model 模型、共享 ModelContainer、"
                + "@Query 列表增删）。SwiftData 须 "
                + "iOS 17+，本模板最低系统定为 17.0；"
                + "未开 CloudKit 同步，@Model 是宏、"
                + "编译须工具链带 SwiftData 宏插件，"
                + "见项目 README。"
        case .swiftUIAppWithCoreData:
            return "SwiftUI App 外加 Core Data 本机存储"
                + "（NSManagedObject 子类、"
                + "Persistence 控制器、.xcdatamodeld "
                + "模型、@FetchRequest 列表增删，"
                + "iOS 16+）。MiniXcode 没接 momc，"
                + "模型不编译成 .momd 进 IPA，靠程序化"
                + "同构模型兜底真存数据；未开 CloudKit "
                + "同步，见项目 README。"
        case .blank:
            return "只有一个 README，文件自己加。"
        }
    }

    /// 该模板自带的扩展种类（无扩展为 nil）。
    public var extensionKind: AppExtensionKind? {
        switch self {
        case .swiftUIApp, .swiftUIAppWithMacCatalyst,
             .swiftUIAppWithVisionOS,
             .swiftUIAppWithSwiftData,
             .swiftUIAppWithCoreData, .blank:
            return nil
        case .swiftUIAppWithWidget: return .widget
        case .swiftUIAppWithLiveActivity: return .liveActivity
        case .swiftUIAppWithShareExtension: return .shareExtension
        case .swiftUIAppWithNotificationService:
            return .notificationService
        case .swiftUIAppWithAppClip: return .appClip
        case .swiftUIAppWithWatchApp: return .watchApp
        case .swiftUIAppWithTVApp: return .tvApp
        }
    }

    /// 该模板自带的数据存储种类（无存储为 nil）。
    /// SwiftData/Core Data 不是扩展也不是独立
    /// target，模型源码进宿主 target（见
    /// DataStoreTemplates）。
    public var dataStoreKind: MXDataStoreKind? {
        switch self {
        case .swiftUIAppWithSwiftData: return .swiftData
        case .swiftUIAppWithCoreData: return .coreData
        case .swiftUIApp, .swiftUIAppWithWidget,
             .swiftUIAppWithLiveActivity,
             .swiftUIAppWithShareExtension,
             .swiftUIAppWithNotificationService,
             .swiftUIAppWithAppClip, .swiftUIAppWithWatchApp,
             .swiftUIAppWithTVApp,
             .swiftUIAppWithMacCatalyst,
             .swiftUIAppWithVisionOS, .blank:
            return nil
        }
    }
}

public struct ProjectFile: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    /// Path relative to the project root, e.g. "ContentView.swift".
    public var relativePath: String
    public var content: String
    public var modifiedAt: Date

    public init(
        id: UUID = UUID(),
        relativePath: String,
        content: String,
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.relativePath = relativePath
        self.content = content
        self.modifiedAt = modifiedAt
    }

    public var fileName: String {
        (relativePath as NSString).lastPathComponent
    }

    public var language: String {
        switch (relativePath as NSString).pathExtension.lowercased() {
        case "swift": return "Swift"
        case "md": return "Markdown"
        case "json": return "JSON"
        case "plist": return "Property List"
        case "xcstrings": return "String Catalog"
        case "strings": return "Strings"
        case "yml", "yaml": return "YAML"
        case "txt": return "Text"
        default: return "Text"
        }
    }
}

public struct MiniXcodeProject: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var bundleIdentifier: String
    public var template: ProjectTemplateKind
    public var minimumOSVersion: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var files: [ProjectFile]
    /// 空文件夹/分组（仅保存没有文件的文件夹；有文件的文件夹
    /// 由文件路径的目录组件隐式生成）。相对项目根路径，如 "Views"。
    public var folders: [String]
    /// SPM 包依赖（包依赖页管理，见 PackageDependencies.swift）。
    public var packageDependencies: [SPMPackageDependency]
    /// Scheme 列表（Scheme 配置页管理，见 Schemes.swift）。
    /// 至少一个；老数据没有时解码为空，由 ensureDefaultScheme 补。
    public var schemes: [MiniXcodeScheme]
    public var selectedSchemeID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        bundleIdentifier: String,
        template: ProjectTemplateKind,
        minimumOSVersion: String = "16.0",
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        files: [ProjectFile],
        folders: [String] = [],
        packageDependencies: [SPMPackageDependency] = [],
        schemes: [MiniXcodeScheme]? = nil,
        selectedSchemeID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.template = template
        self.minimumOSVersion = minimumOSVersion
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.files = files
        self.folders = folders
        self.packageDependencies = packageDependencies
        // 未显式给 Scheme 时自动配一个与项目同名的默认 Scheme，
        // 与 Xcode 新建工程即有同名 Scheme 的行为一致。
        let resolvedSchemes = schemes
            ?? [MiniXcodeScheme.defaultScheme(projectName: name)]
        self.schemes = resolvedSchemes
        self.selectedSchemeID = selectedSchemeID
            ?? resolvedSchemes.first?.id
    }

    public func file(atPath relativePath: String) -> ProjectFile? {
        files.first { $0.relativePath == relativePath }
    }

    /// 当前选中的 Scheme；选中 id 对不上时回退第一个。
    public var selectedScheme: MiniXcodeScheme? {
        schemes.first { $0.id == selectedSchemeID } ?? schemes.first
    }

    // 老版本 projects.json 没有包依赖/Scheme 字段：解码时给默认值，
    // 不让旧项目因为加字段就打不开。
    private enum CodingKeys: String, CodingKey {
        case id, name, bundleIdentifier, template, minimumOSVersion
        case createdAt, modifiedAt, files
        case folders, packageDependencies, schemes, selectedSchemeID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        bundleIdentifier = try container.decode(
            String.self, forKey: .bundleIdentifier
        )
        template = try container.decode(
            ProjectTemplateKind.self, forKey: .template
        )
        minimumOSVersion = try container.decode(
            String.self, forKey: .minimumOSVersion
        )
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        files = try container.decode([ProjectFile].self, forKey: .files)
        folders = try container.decodeIfPresent(
            [String].self, forKey: .folders
        ) ?? []
        packageDependencies = try container.decodeIfPresent(
            [SPMPackageDependency].self, forKey: .packageDependencies
        ) ?? []
        schemes = try container.decodeIfPresent(
            [MiniXcodeScheme].self, forKey: .schemes
        ) ?? []
        selectedSchemeID = try container.decodeIfPresent(
            UUID.self, forKey: .selectedSchemeID
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(bundleIdentifier, forKey: .bundleIdentifier)
        try container.encode(template, forKey: .template)
        try container.encode(minimumOSVersion, forKey: .minimumOSVersion)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(modifiedAt, forKey: .modifiedAt)
        try container.encode(files, forKey: .files)
        try container.encode(folders, forKey: .folders)
        try container.encode(packageDependencies, forKey: .packageDependencies)
        try container.encode(schemes, forKey: .schemes)
        try container.encodeIfPresent(selectedSchemeID, forKey: .selectedSchemeID)
    }
}

// MARK: - Template generation

public enum ProjectTemplateFactory {
    /// "My Cool App" -> "MyCoolApp"; "123" -> "App123"; "" -> "MyApp".
    public static func sanitizedTypeName(from name: String) -> String {
        let segments = name.split { !$0.isLetter && !$0.isNumber }
        var result = segments.map { segment -> String in
            let text = String(segment)
            return text.prefix(1).uppercased() + text.dropFirst()
        }.joined()
        if result.isEmpty { result = "MyApp" }
        if let first = result.first, first.isNumber {
            result = "App" + result
        }
        return result
    }

    public static func defaultBundleIdentifier(for name: String) -> String {
        let cleaned = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return "com.minixcode.\(cleaned.isEmpty ? "myapp" : cleaned)"
    }

    static func escapedForSwiftString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    public static func makeProject(
        name: String,
        bundleIdentifier: String? = nil,
        template: ProjectTemplateKind = .swiftUIApp,
        now: Date = Date(),
        id: UUID = UUID()
    ) -> MiniXcodeProject {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectName = trimmed.isEmpty ? "Untitled" : trimmed
        let bundleID = bundleIdentifier ?? defaultBundleIdentifier(for: projectName)
        let typeName = sanitizedTypeName(from: projectName)
        let displayName = escapedForSwiftString(projectName)

        // 带扩展的模板：宿主 App 文件与 SwiftUI 模板相同，
        // 另加一整套扩展 target 文件（见 ExtensionTemplates）。
        // Catalyst 不是扩展：不生成新 target，只给宿主
        // target 加适配源码与开启说明（见 MacCatalystTemplate）。
        // 原生 visionOS 同理：同一 target 多一个 Apple
        // Vision 目的地，不生成新 target（见 VisionOSTemplate）。
        let catalystPlan = template == .swiftUIAppWithMacCatalyst
            ? MacCatalystTemplateFactory.makePlan(
                projectName: projectName,
                hostBundleIdentifier: bundleID
            ) : nil
        let visionOSPlan = template == .swiftUIAppWithVisionOS
            ? VisionOSTemplateFactory.makePlan(
                projectName: projectName,
                hostBundleIdentifier: bundleID
            ) : nil
        let extensionPlan = template.extensionKind.map { kind in
            ExtensionTemplateFactory.makePlan(
                kind: kind,
                projectName: projectName,
                hostBundleIdentifier: bundleID
            )
        }
        // SwiftData/Core Data 不是扩展：模型源码进宿主
        // target，入口与 ContentView 换成带存储接线的
        // 版本（见 DataStoreTemplates）。SwiftData 须
        // iOS 17+，最低系统随模板抬到 17.0（项目记录
        // 与 Info.plist 同步），不生成注定报可用性
        // 错误的工程。
        let dataStorePlan = template.dataStoreKind.map { kind in
            DataStoreTemplateFactory.makePlan(
                kind: kind, projectName: projectName
            )
        }
        let minimumOSVersion = template.dataStoreKind?
            .minimumOSVersion ?? "16.0"

        let files: [ProjectFile]
        switch template {
        case .swiftUIApp, .swiftUIAppWithWidget,
             .swiftUIAppWithLiveActivity,
             .swiftUIAppWithShareExtension,
             .swiftUIAppWithNotificationService,
             .swiftUIAppWithAppClip, .swiftUIAppWithWatchApp,
             .swiftUIAppWithTVApp,
             .swiftUIAppWithMacCatalyst,
             .swiftUIAppWithVisionOS,
             .swiftUIAppWithSwiftData,
             .swiftUIAppWithCoreData:
            files = [
                ProjectFile(
                    relativePath: "\(typeName)App.swift",
                    content: dataStorePlan.map { plan in
                        DataStoreTemplateFactory.appEntrySource(
                            kind: plan.kind, typeName: typeName
                        )
                    } ?? appEntrySource(
                        typeName: typeName,
                        isVisionOS:
                            template == .swiftUIAppWithVisionOS
                    ),
                    modifiedAt: now
                ),
                ProjectFile(
                    relativePath: "ContentView.swift",
                    content: dataStorePlan.map { plan in
                        DataStoreTemplateFactory
                            .contentViewSource(
                                kind: plan.kind,
                                displayName: displayName
                            )
                    } ?? contentViewSource(
                        displayName: displayName,
                        typeName: typeName,
                        extensionKind: template.extensionKind,
                        isMacCatalyst:
                            template == .swiftUIAppWithMacCatalyst,
                        isVisionOS:
                            template == .swiftUIAppWithVisionOS
                    ),
                    modifiedAt: now
                ),
                ProjectFile(
                    relativePath: "Info.plist",
                    content: hostInfoPlistSource(
                        projectName: projectName,
                        bundleIdentifier: bundleID,
                        extensionPlan: extensionPlan,
                        minimumOSVersion: minimumOSVersion
                    ),
                    modifiedAt: now
                ),
                ProjectFile(
                    relativePath: "Localizable.xcstrings",
                    content: LocalizationCatalog.template().serialized(),
                    modifiedAt: now
                ),
                ProjectFile(
                    relativePath: "README.md",
                    content: readmeSource(
                        projectName: projectName,
                        bundleIdentifier: bundleID,
                        extensionPlan: extensionPlan,
                        catalystPlan: catalystPlan,
                        visionOSPlan: visionOSPlan,
                        dataStorePlan: dataStorePlan
                    ),
                    modifiedAt: now
                ),
            ] + AssetCatalogService.defaultCatalogFiles().map { file in
                ProjectFile(
                    relativePath: file.path,
                    content: file.content,
                    modifiedAt: now
                )
            } + (extensionPlan?.projectFiles(now: now) ?? [])
            + (catalystPlan?.projectFiles(now: now) ?? [])
            + (visionOSPlan?.projectFiles(now: now) ?? [])
            + (dataStorePlan?.projectFiles(now: now) ?? [])
        case .blank:
            files = [
                ProjectFile(
                    relativePath: "README.md",
                    content: """
                    # \(projectName)

                    Blank project created with MiniXcode.

                    Bundle ID: \(bundleID)
                    """,
                    modifiedAt: now
                ),
            ]
        }

        return MiniXcodeProject(
            id: id,
            name: projectName,
            bundleIdentifier: bundleID,
            template: template,
            minimumOSVersion: minimumOSVersion,
            createdAt: now,
            modifiedAt: now,
            files: files
        )
    }

    /// 宿主 ContentView。Widget 模板的计数写进 App Group
    /// 并刷新小组件时间线，与 Widget 入口读的是同一份；
    /// 分享/通知模板显示 App Group 里收到的文本/计数。
    /// @main 入口。visionOS 模板另把沉浸空间场景加进
    /// body（#if os(visionOS) 隔开，iOS 切片不取）；
    /// 给现有项目添加适配时这行要手动加，见
    /// VisionOSTemplate 的 notes 与开启说明。
    private static func appEntrySource(
        typeName: String,
        isVisionOS: Bool = false
    ) -> String {
        if isVisionOS {
            return """
            import SwiftUI

            @main
            struct \(typeName)App: App {
                var body: some Scene {
                    WindowGroup {
                        ContentView()
                    }
                    #if os(visionOS)
                    VisionOSImmersiveScene()
                    #endif
                }
            }
            """
        }
        return """
        import SwiftUI

        @main
        struct \(typeName)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                }
            }
        }
        """
    }

    /// 宿主 Info.plist：模板 + 扩展计划要求写入的键
    /// （Live Activity 的 NSSupportsLiveActivities）。
    private static func hostInfoPlistSource(
        projectName: String,
        bundleIdentifier: String,
        extensionPlan: ExtensionTemplatePlan?,
        minimumOSVersion: String = "16.0"
    ) -> String {
        var document = InfoPlistDocument.template(
            projectName: projectName,
            bundleIdentifier: bundleIdentifier,
            minimumOSVersion: minimumOSVersion
        )
        if let extensionPlan {
            for (key, value) in extensionPlan.hostInfoPlistEntries {
                document.values[key] = value
            }
        }
        return document.serialized()
    }

    private static func contentViewSource(
        displayName: String,
        typeName: String,
        extensionKind: AppExtensionKind?,
        isMacCatalyst: Bool = false,
        isVisionOS: Bool = false
    ) -> String {
        if isVisionOS {
            return """
            import SwiftUI

            struct ContentView: View {
                @State private var count = 0
                #if os(visionOS)
                @Environment(\\.openImmersiveSpace)
                private var openImmersiveSpace
                @Environment(\\.dismissImmersiveSpace)
                private var dismissImmersiveSpace
                @State private var isImmersiveSpaceOpen = false
                #endif

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        // 同一份界面在 iOS 与 visionOS 两个
                        // 目的地运行，平台名按编译切片显示。
                        Text(VisionOSSupport.platformName)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                        }
                        .buttonStyle(.borderedProminent)
                        .visionOSHoverEffect()
                        #if os(visionOS)
                        // 沉浸空间只能从窗口里打开；状态是
                        // 本地记录，用户用数码表冠退出时
                        // 可能与真实状态不一致，正式项目
                        // 请按 openImmersiveSpace 的返回值
                        // 与场景阶段校准。
                        Button(
                            isImmersiveSpaceOpen
                                ? "关闭沉浸空间" : "打开沉浸空间"
                        ) {
                            Task {
                                if isImmersiveSpaceOpen {
                                    await dismissImmersiveSpace()
                                } else {
                                    _ = await openImmersiveSpace(
                                        id: VisionOSSupport
                                            .immersiveSpaceID
                                    )
                                }
                                isImmersiveSpaceOpen.toggle()
                            }
                        }
                        .buttonStyle(.bordered)
                        .visionOSHoverEffect()
                        #endif
                        Text("visionOS 版须在 Mac 上用 Xcode"
                            + " 添加 Apple Vision 目的地构建")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        }
        if isMacCatalyst {
            return """
            import SwiftUI

            struct ContentView: View {
                @State private var count = 0

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        // 同一份界面在 iOS 与 Mac Catalyst
                        // 两个目的地运行，平台名按编译切片显示。
                        Text(MacCatalystSupport.platformName)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                        }
                        .buttonStyle(.borderedProminent)
                        // Mac 上有键盘快捷键与指针悬停，
                        // iOS 上快捷键接外接键盘同样可用。
                        .keyboardShortcut("k", modifiers: .command)
                        .macCatalystPointerHover()
                        Text("⌘K 计数；Mac 版须在 Mac 上用 Xcode"
                            + " 开启 Mac 目的地构建")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        }
        switch extensionKind {
        case .widget:
            return """
            import SwiftUI
            import WidgetKit

            struct ContentView: View {
                @State private var count = AppGroup.counter

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                            AppGroup.counter = count
                            WidgetCenter.shared
                                .reloadAllTimelines()
                        }
                        .buttonStyle(.borderedProminent)
                        Text("计数经 App Group 与小组件共享")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        case .liveActivity:
            return """
            import SwiftUI

            struct ContentView: View {
                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        if #available(iOS 16.1, *) {
                            LiveActivityControls()
                        } else {
                            Text("Live Activity 需要 iOS 16.1+")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding()
                }
            }

            /// 开始/更新/结束实时活动；开始后切到锁屏看，
            /// 带灵动岛的 iPhone 上看灵动岛三态。
            @available(iOS 16.1, *)
            struct LiveActivityControls: View {
                @StateObject private var manager =
                    \(typeName)LiveActivityManager()

                var body: some View {
                    VStack(spacing: 12) {
                        ProgressView(value: manager.progress)
                        Text(manager.statusText)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        HStack(spacing: 12) {
                            Button("开始") { manager.start() }
                                .buttonStyle(.borderedProminent)
                                .disabled(manager.isRunning)
                            Button("更新") { manager.update() }
                                .buttonStyle(.bordered)
                                .disabled(!manager.isRunning)
                            Button("结束") { manager.end() }
                                .buttonStyle(.bordered)
                                .disabled(!manager.isRunning)
                        }
                        if !manager.areActivitiesEnabled {
                            Text("系统未允许实时活动，"
                                + "去设置里开启后再试")
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                    }
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        case .shareExtension, .notificationService:
            return """
            import SwiftUI

            struct ContentView: View {
                @State private var count = AppGroup.counter
                @State private var sharedText = ""

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                            AppGroup.counter = count
                        }
                        .buttonStyle(.borderedProminent)
                        if !sharedText.isEmpty {
                            Text(sharedText)
                                .font(.callout)
                        }
                    }
                    .padding()
                    .onAppear {
                        count = AppGroup.counter
                        sharedText = AppGroup.defaults?
                            .string(forKey: AppGroup.sharedTextKey)
                            ?? ""
                    }
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        case .appClip:
            return """
            import SwiftUI

            struct ContentView: View {
                @State private var count = 0
                @State private var invocationURL: URL?

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                        }
                        .buttonStyle(.borderedProminent)
                        Text("完整 App 已安装时，App Clip 的调用"
                            + "链接会直接打开这里")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        if let invocationURL {
                            Text(invocationURL.absoluteString)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding()
                    .onContinueUserActivity(
                        NSUserActivityTypeBrowsingWeb
                    ) { activity in
                        invocationURL = activity.webpageURL
                    }
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        case .watchApp:
            return """
            import SwiftUI

            struct ContentView: View {
                @StateObject private var connectivity =
                    WatchConnectivityManager()

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        Button("Count: \\(connectivity.counter)") {
                            connectivity.incrementAndSend()
                        }
                        .buttonStyle(.borderedProminent)
                        Text(connectivity.statusText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Text("计数经 WatchConnectivity 与手表同步；"
                            + "须手表已配对且已装配套 App")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        case .tvApp:
            return """
            import SwiftUI

            struct ContentView: View {
                @State private var count = 0

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                        }
                        .buttonStyle(.borderedProminent)
                        Text("tvOS 版是独立电视 target（同 "
                            + "Bundle ID 通用购买）；计数不与"
                            + "电视自动同步，要同步走 "
                            + "iCloud/服务器。电视版须在 Mac "
                            + "上用 Xcode 用 AppleTVOS SDK "
                            + "构建，本次 IPA 不含它")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        case nil:
            return """
            import SwiftUI

            struct ContentView: View {
                @State private var count = 0

                var body: some View {
                    VStack(spacing: 16) {
                        Text("\(displayName)")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                        Text("Hello from MiniXcode")
                            .foregroundColor(.secondary)
                        Button("Count: \\(count)") {
                            count += 1
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                }
            }
            """
        }
    }

    private static func readmeSource(
        projectName: String,
        bundleIdentifier: String,
        extensionPlan: ExtensionTemplatePlan?,
        catalystPlan: MacCatalystTemplatePlan? = nil,
        visionOSPlan: VisionOSTemplatePlan? = nil,
        dataStorePlan: DataStoreTemplatePlan? = nil
    ) -> String {
        var text = """
        # \(projectName)

        Created with MiniXcode (iOS \(dataStorePlan?.kind.minimumOSVersion ?? "16.0")+ SwiftUI template).

        Bundle ID: \(bundleIdentifier)
        """
        if let plan = extensionPlan {
            if plan.kind == .liveActivity {
                text += """

                ## \(plan.kind.displayName)（\(plan.targetName)）

                扩展是独立 WidgetKit target：入口源码与
                Info.plist 在 `\(plan.targetName)/`，Bundle ID
                `\(plan.bundleIdentifier)`。宿主 Info.plist 已写
                `NSSupportsLiveActivities=YES`（iOS 16.1+）；
                `Shared/` 下的 ActivityAttributes 两个 target
                都要勾选，宿主根目录的 LiveActivityManager
                只进主 App。点「开始」后切到锁屏看实时活动，
                带灵动岛的 iPhone 上看灵动岛展开/紧凑/最小三态。

                """
            } else if plan.kind == .appClip {
                text += """

                ## \(plan.kind.displayName)（\(plan.targetName)）

                App Clip 是独立 App target：入口与界面源码、
                Info.plist（NSAppClip 字典）、entitlements 在
                `\(plan.targetName)/`，Bundle ID
                `\(plan.bundleIdentifier)`（宿主 ID 加一段）；
                宿主根目录 entitlements 已写 associated-appclip
                标识与之配对。调用 URL 在 Clip 入口用
                onContinueUserActivity 接收，查询参数在界面里
                解析显示；完整 App 已安装时同一链接打开宿主。

                """
            } else if plan.kind == .watchApp {
                text += """

                ## \(plan.kind.displayName)（\(plan.targetName)）

                watchOS App 是独立手表 target（单 target
                SwiftUI）：入口与界面源码、Info.plist
                （WKApplication + WKCompanionAppBundleIdentifier
                指向本 App）在 `\(plan.targetName)/`，Bundle ID
                `\(plan.bundleIdentifier)`。与 iPhone 经
                WatchConnectivity 同步计数，共享管理器在
                `Shared/WatchConnectivityManager.swift`
                （Xcode 里两个 target 都要勾选）；App Group
                跨不了设备，所以没有 App Group / entitlements。

                """
            } else if plan.kind == .tvApp {
                text += """

                ## \(plan.kind.displayName)（\(plan.targetName)）

                tvOS App 是独立电视 target：入口与焦点界面
                源码、Info.plist（UIDeviceFamily=[3]）在
                `\(plan.targetName)/`，Bundle ID
                `\(plan.bundleIdentifier)`——与 iOS 版相同
                （通用购买），但两个平台是两份构建、两份
                描述文件。没有触摸，靠遥控器与焦点引擎
                操作；数据不与 iPhone 自动同步。

                """
            } else {
                text += """

                ## \(plan.kind.displayName)（\(plan.targetName)）

                扩展是独立 target：源码与 Info.plist 在
                `\(plan.targetName)/`，Bundle ID
                `\(plan.bundleIdentifier)`，与主 App 经 App Group
                `\(plan.appGroupIdentifier ?? "")` 共享数据
                （`Shared/AppGroup.swift` 两个 target 都要勾选）。

                """
            }
            text += plan.notes.dropFirst()
                .map { "- \($0)" }
                .joined(separator: "\n")
            text += "\n"
        }
        if let plan = catalystPlan {
            text += """

            ## macOS Catalyst 适配

            Catalyst 不是独立 target：与 iOS 版共用同一个
            target 与 Bundle ID。适配源码在
            `\(plan.mainSourcePath)`（参与 iOS 编译，
            Catalyst 分支在 iOS 编译时不取），在 Mac 上用
            Xcode 开启 Mac 目的地的步骤见
            `\(plan.setupGuidePath)`，沙盒示例见
            `\(plan.entitlementsExamplePath)`。

            """
            text += plan.notes.dropFirst()
                .map { "- \($0)" }
                .joined(separator: "\n")
            text += "\n"
        }
        if let plan = visionOSPlan {
            text += """

            ## visionOS 适配

            原生 visionOS 不是扩展、也不必另建 target：
            在 Xcode 给同一 target 添加 Apple Vision
            目的地后与 iOS 版共用源码与 Bundle ID。
            适配源码在 `\(plan.mainSourcePath)`、沉浸
            空间场景在 `\(plan.immersiveSpacePath)`
            （都参与 iOS 编译，visionOS 分支在 iOS
            编译时不取；@main 入口已带
            VisionOSImmersiveScene()），在 Mac 上用
            Xcode 添加目的地的步骤见
            `\(plan.setupGuidePath)`。

            """
            text += plan.notes.dropFirst()
                .map { "- \($0)" }
                .joined(separator: "\n")
            text += "\n"
        }
        if let plan = dataStorePlan {
            text += """

            ## \(plan.kind.displayName) 本机存储

            不是扩展、也不是独立 target：模型源码
            `\(plan.mainSourcePath)` 进宿主 target，
            @main 入口与 ContentView 已接好存储
            （列表真读、新增/删除真写），接线与迁移
            说明见 `\(plan.setupGuidePath)`。

            """
            text += plan.notes
                .map { "- \($0)" }
                .joined(separator: "\n")
            text += "\n"
        }
        return text
    }
}

// MARK: - Store

public enum ProjectStoreError: Error, Equatable, LocalizedError {
    case emptyName
    case projectNotFound
    case fileNotFound
    case duplicatePath(String)
    case persistenceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName: return "项目名不能为空"
        case .projectNotFound: return "找不到这个项目"
        case .fileNotFound: return "找不到这个文件"
        case .duplicatePath(let path): return "已存在同名文件：\(path)"
        case .persistenceFailed(let message): return "保存失败：\(message)"
        }
    }
}

/// Owns the project list and persists it as versioned JSON on disk.
/// Writes are transactional: the file is written first, in-memory state
/// only changes after the write succeeds.
public final class ProjectStore: ObservableObject {
    @Published public private(set) var projects: [MiniXcodeProject] = []
    @Published public var selectedProjectID: UUID?

    public let storageURL: URL

    private struct PersistedProjects: Codable {
        var version: Int
        var projects: [MiniXcodeProject]
    }

    public init(
        storageURL: URL = ProjectStore.defaultStorageURL(),
        loadImmediately: Bool = true
    ) {
        self.storageURL = storageURL
        if loadImmediately {
            try? load()
        }
    }

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("projects.json")
    }

    public var selectedProject: MiniXcodeProject? {
        guard let selectedProjectID else { return nil }
        return project(id: selectedProjectID)
    }

    public func project(id: UUID) -> MiniXcodeProject? {
        projects.first { $0.id == id }
    }

    // MARK: CRUD

    @discardableResult
    public func createProject(
        name: String,
        bundleIdentifier: String? = nil,
        template: ProjectTemplateKind = .swiftUIApp,
        now: Date = Date()
    ) throws -> MiniXcodeProject {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProjectStoreError.emptyName
        }
        let project = ProjectTemplateFactory.makeProject(
            name: name,
            bundleIdentifier: bundleIdentifier,
            template: template,
            now: now
        )
        var updated = projects
        updated.insert(project, at: 0)
        try persist(updated)
        projects = updated
        selectedProjectID = project.id
        return project
    }

    /// 插入一个现成项目（如 GitHub 导入），事务落盘后选中它。
    @discardableResult
    public func insertProject(_ project: MiniXcodeProject) throws -> MiniXcodeProject {
        var updated = projects
        updated.insert(project, at: 0)
        updated.sort { $0.modifiedAt > $1.modifiedAt }
        try persist(updated)
        projects = updated
        selectedProjectID = project.id
        return project
    }

    public func deleteProject(id: UUID) throws {
        guard projects.contains(where: { $0.id == id }) else {
            throw ProjectStoreError.projectNotFound
        }
        let updated = projects.filter { $0.id != id }
        try persist(updated)
        projects = updated
        if selectedProjectID == id {
            selectedProjectID = updated.first?.id
        }
    }

    public func renameProject(id: UUID, to newName: String, now: Date = Date()) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProjectStoreError.emptyName }
        try mutateProject(id: id, now: now) { $0.name = trimmed }
    }

    @discardableResult
    public func addFile(
        projectID: UUID,
        relativePath: String,
        content: String = "",
        now: Date = Date()
    ) throws -> ProjectFile {
        let path = Self.normalizedPath(relativePath)
        guard !path.isEmpty else { throw ProjectStoreError.duplicatePath(relativePath) }
        let file = ProjectFile(relativePath: path, content: content, modifiedAt: now)
        try mutateProject(id: projectID, now: now) { project in
            guard project.file(atPath: path) == nil else {
                throw ProjectStoreError.duplicatePath(path)
            }
            project.files.append(file)
        }
        return file
    }

    /// 批量新建文件（添加扩展模板整套文件用）：一次事务落盘，
    /// 任一路径与已有文件或批次内重名就整批报错，
    /// 不产生加了一半的项目。
    @discardableResult
    public func addFiles(
        projectID: UUID,
        files: [ExtensionTemplateFile],
        now: Date = Date()
    ) throws -> [ProjectFile] {
        let normalized = files.map {
            ExtensionTemplateFile(
                relativePath: Self.normalizedPath($0.relativePath),
                content: $0.content
            )
        }
        var seen: Set<String> = []
        for file in normalized {
            guard !file.relativePath.isEmpty,
                  seen.insert(file.relativePath).inserted else {
                throw ProjectStoreError.duplicatePath(
                    file.relativePath
                )
            }
        }
        let created = normalized.map {
            ProjectFile(
                relativePath: $0.relativePath,
                content: $0.content,
                modifiedAt: now
            )
        }
        try mutateProject(id: projectID, now: now) { project in
            for file in created
            where project.file(atPath: file.relativePath) != nil {
                throw ProjectStoreError.duplicatePath(
                    file.relativePath
                )
            }
            project.files.append(contentsOf: created)
        }
        return created
    }

    public func updateFileContent(
        projectID: UUID,
        fileID: UUID,
        content: String,
        now: Date = Date()
    ) throws {
        try mutateProject(id: projectID, now: now) { project in
            guard let index = project.files.firstIndex(where: { $0.id == fileID }) else {
                throw ProjectStoreError.fileNotFound
            }
            project.files[index].content = content
            project.files[index].modifiedAt = now
        }
    }

    public func removeFile(projectID: UUID, fileID: UUID, now: Date = Date()) throws {
        try mutateProject(id: projectID, now: now) { project in
            guard project.files.contains(where: { $0.id == fileID }) else {
                throw ProjectStoreError.fileNotFound
            }
            project.files.removeAll { $0.id == fileID }
        }
    }

    /// 按路径写入：已存在则更新内容（保留文件 id），不存在则新建。
    /// 资源目录/文案表这类「改一个 JSON 文件」的编辑走这里。
    @discardableResult
    public func upsertFile(
        projectID: UUID,
        relativePath: String,
        content: String,
        now: Date = Date()
    ) throws -> ProjectFile {
        let path = Self.normalizedPath(relativePath)
        guard !path.isEmpty else { throw ProjectStoreError.duplicatePath(relativePath) }
        var result: ProjectFile?
        try mutateProject(id: projectID, now: now) { project in
            if let index = project.files.firstIndex(where: { $0.relativePath == path }) {
                project.files[index].content = content
                project.files[index].modifiedAt = now
                result = project.files[index]
            } else {
                let file = ProjectFile(
                    relativePath: path, content: content, modifiedAt: now
                )
                project.files.append(file)
                result = file
            }
        }
        guard let result else { throw ProjectStoreError.fileNotFound }
        return result
    }

    /// 重命名/移动文件（保留 id 与内容）；目标路径已存在则报错。
    public func renameFile(
        projectID: UUID,
        fileID: UUID,
        toRelativePath newPath: String,
        now: Date = Date()
    ) throws {
        let path = Self.normalizedPath(newPath)
        guard !path.isEmpty else { throw ProjectStoreError.duplicatePath(newPath) }
        try mutateProject(id: projectID, now: now) { project in
            guard let index = project.files.firstIndex(where: { $0.id == fileID })
            else { throw ProjectStoreError.fileNotFound }
            if project.files.contains(where: {
                $0.relativePath == path && $0.id != fileID
            }) {
                throw ProjectStoreError.duplicatePath(path)
            }
            project.files[index].relativePath = path
            project.files[index].modifiedAt = now
        }
    }

    /// 新建空文件夹/分组（没有文件的文件夹）。重名或与已有文件路径冲突时报错。
    public func addFolder(
        projectID: UUID,
        relativePath: String,
        now: Date = Date()
    ) throws {
        let path = Self.normalizedPath(relativePath)
        guard !path.isEmpty else {
            throw ProjectStoreError.emptyName
        }
        try mutateProject(id: projectID, now: now) { project in
            if project.folders.contains(path) {
                throw ProjectStoreError.duplicatePath(path)
            }
            if project.files.contains(where: {
                $0.relativePath == path
            }) {
                throw ProjectStoreError.duplicatePath(path)
            }
            project.folders.append(path)
        }
    }

    /// 删除文件夹及其下所有文件与子文件夹。
    public func removeFolder(
        projectID: UUID,
        relativePath: String,
        now: Date = Date()
    ) throws {
        let path = Self.normalizedPath(relativePath)
        guard !path.isEmpty else { return }
        try mutateProject(id: projectID, now: now) { project in
            project.folders.removeAll {
                $0 == path || $0.hasPrefix(path + "/")
            }
            project.files.removeAll {
                $0.relativePath == path
                    || $0.relativePath.hasPrefix(path + "/")
            }
        }
    }

    /// 重命名/移动文件夹，其下文件与子文件夹路径一并更新。
    public func renameFolder(
        projectID: UUID,
        from oldPath: String,
        to newPath: String,
        now: Date = Date()
    ) throws {
        let old = Self.normalizedPath(oldPath)
        let new = Self.normalizedPath(newPath)
        guard !old.isEmpty, !new.isEmpty else {
            throw ProjectStoreError.emptyName
        }
        try mutateProject(id: projectID, now: now) { project in
            if project.folders.contains(new)
                || project.files.contains(where: {
                    $0.relativePath == new
                }) {
                throw ProjectStoreError.duplicatePath(new)
            }
            // 至少要有这个文件夹或其下文件才算存在。
            let hasFolder = project.folders.contains { $0 == old || $0.hasPrefix(old + "/") }
            let hasFiles = project.files.contains { $0.relativePath == old || $0.relativePath.hasPrefix(old + "/") }
            guard hasFolder || hasFiles else {
                throw ProjectStoreError.fileNotFound
            }
            var updatedFolders: [String] = []
            for folder in project.folders {
                if folder == old {
                    updatedFolders.append(new)
                } else if folder.hasPrefix(old + "/") {
                    updatedFolders.append(
                        new + String(folder.dropFirst(old.count))
                    )
                } else {
                    updatedFolders.append(folder)
                }
            }
            // 去重（重命名可能与已有空文件夹撞名）。
            var seen: Set<String> = []
            project.folders = updatedFolders.filter { seen.insert($0).inserted }
            for index in project.files.indices {
                let path = project.files[index].relativePath
                if path == old {
                    project.files[index].relativePath = new
                } else if path.hasPrefix(old + "/") {
                    project.files[index].relativePath =
                        new + String(path.dropFirst(old.count))
                }
            }
        }
    }

    /// 按路径批量删除（删资源集合/文件夹时用），不存在的路径忽略。
    public func removeFiles(
        projectID: UUID,
        relativePaths: [String],
        now: Date = Date()
    ) throws {
        let paths = Set(relativePaths)
        try mutateProject(id: projectID, now: now) { project in
            project.files.removeAll { paths.contains($0.relativePath) }
        }
    }

    /// 整树替换项目文件（本地 Git 切分支/合并后写回快照用）。
    /// 同路径文件保留原 id（标签页/断点按路径对回，不全丢），
    /// 快照里没有的文件删除，新文件新建。事务落盘。
    public func replaceAllFiles(
        projectID: UUID,
        snapshot: [String: String],
        now: Date = Date()
    ) throws {
        try mutateProject(id: projectID, now: now) { project in
            let existingByPath = Dictionary(
                project.files.map { ($0.relativePath, $0) },
                uniquingKeysWith: { _, last in last }
            )
            project.files = snapshot.keys.sorted().map { path in
                let content = snapshot[path] ?? ""
                if let existing = existingByPath[path] {
                    return ProjectFile(
                        id: existing.id,
                        relativePath: path,
                        content: content,
                        modifiedAt: existing.content == content
                            ? existing.modifiedAt : now
                    )
                }
                return ProjectFile(
                    relativePath: path, content: content, modifiedAt: now
                )
            }
        }
    }

    // MARK: SPM 包依赖

    /// 添加包依赖：先校验（地址/版本规则/product 名），
    /// 同一包（identity 相同）重复添加直接报错，不产生两条。
    @discardableResult
    public func addPackageDependency(
        projectID: UUID,
        dependency: SPMPackageDependency,
        now: Date = Date()
    ) throws -> SPMPackageDependency {
        let issues = dependency.validationIssues()
        guard issues.isEmpty else {
            throw PackageDependencyError.invalid(issues)
        }
        try mutateProject(id: projectID, now: now) { project in
            guard !project.packageDependencies.contains(where: {
                $0.identity == dependency.identity
            }) else {
                throw PackageDependencyError.duplicate(name: dependency.name)
            }
            project.packageDependencies.append(dependency)
        }
        return dependency
    }

    /// 编辑包依赖（版本规则/product/地址）；改成与已有包同 identity 报错。
    public func updatePackageDependency(
        projectID: UUID,
        dependency: SPMPackageDependency,
        now: Date = Date()
    ) throws {
        let issues = dependency.validationIssues()
        guard issues.isEmpty else {
            throw PackageDependencyError.invalid(issues)
        }
        try mutateProject(id: projectID, now: now) { project in
            guard let index = project.packageDependencies.firstIndex(
                where: { $0.id == dependency.id }
            ) else { throw PackageDependencyError.notFound }
            guard !project.packageDependencies.contains(where: {
                $0.id != dependency.id && $0.identity == dependency.identity
            }) else {
                throw PackageDependencyError.duplicate(name: dependency.name)
            }
            project.packageDependencies[index] = dependency
        }
    }

    public func removePackageDependency(
        projectID: UUID,
        dependencyID: UUID,
        now: Date = Date()
    ) throws {
        try mutateProject(id: projectID, now: now) { project in
            guard project.packageDependencies.contains(
                where: { $0.id == dependencyID }
            ) else { throw PackageDependencyError.notFound }
            project.packageDependencies.removeAll { $0.id == dependencyID }
        }
    }

    /// 批量导入（如从 Package.swift 解析）：已有的按 identity 跳过，
    /// 返回真正新增的条数。不合法的条目跳过不整批失败，
    /// 调用方按解析结果如实汇报跳过数。
    @discardableResult
    public func importPackageDependencies(
        projectID: UUID,
        dependencies: [SPMPackageDependency],
        now: Date = Date()
    ) throws -> Int {
        var added = 0
        try mutateProject(id: projectID, now: now) { project in
            var identities = Set(project.packageDependencies.map(\.identity))
            for dependency in dependencies where dependency.isValid {
                guard !identities.contains(dependency.identity) else {
                    continue
                }
                identities.insert(dependency.identity)
                project.packageDependencies.append(dependency)
                added += 1
            }
        }
        return added
    }

    // MARK: Scheme

    /// 老项目没有 Scheme 时补一个默认 Scheme 并选中；已有则只
    /// 修正对不上的 selectedSchemeID。返回当前选中 Scheme。
    @discardableResult
    public func ensureDefaultScheme(
        projectID: UUID,
        now: Date = Date()
    ) throws -> MiniXcodeScheme {
        guard let project = project(id: projectID) else {
            throw ProjectStoreError.projectNotFound
        }
        if let selected = project.selectedScheme,
           project.selectedSchemeID == selected.id {
            return selected
        }
        var result: MiniXcodeScheme?
        try mutateProject(id: projectID, now: now) { project in
            if project.schemes.isEmpty {
                project.schemes = [
                    MiniXcodeScheme.defaultScheme(projectName: project.name)
                ]
            }
            if !project.schemes.contains(where: {
                $0.id == project.selectedSchemeID
            }) {
                project.selectedSchemeID = project.schemes.first?.id
            }
            result = project.selectedScheme
        }
        guard let result else { throw SchemeError.notFound }
        return result
    }

    /// 新建 Scheme 并选中它；同名（不分大小写）报错。
    @discardableResult
    public func addScheme(
        projectID: UUID,
        scheme: MiniXcodeScheme,
        now: Date = Date()
    ) throws -> MiniXcodeScheme {
        let issues = scheme.validationIssues()
        guard issues.isEmpty else { throw SchemeError.invalid(issues) }
        try mutateProject(id: projectID, now: now) { project in
            guard !project.schemes.contains(where: {
                $0.name.caseInsensitiveCompare(scheme.name) == .orderedSame
            }) else { throw SchemeError.duplicateName(scheme.name) }
            project.schemes.append(scheme)
            project.selectedSchemeID = scheme.id
        }
        return scheme
    }

    /// 编辑 Scheme（改名/配置/参数/变量都走这里，整条替换）；
    /// 改成与别的 Scheme 同名报错。
    public func updateScheme(
        projectID: UUID,
        scheme: MiniXcodeScheme,
        now: Date = Date()
    ) throws {
        let issues = scheme.validationIssues()
        guard issues.isEmpty else { throw SchemeError.invalid(issues) }
        try mutateProject(id: projectID, now: now) { project in
            guard let index = project.schemes.firstIndex(
                where: { $0.id == scheme.id }
            ) else { throw SchemeError.notFound }
            guard !project.schemes.contains(where: {
                $0.id != scheme.id
                    && $0.name.caseInsensitiveCompare(scheme.name)
                        == .orderedSame
            }) else { throw SchemeError.duplicateName(scheme.name) }
            project.schemes[index] = scheme
        }
    }

    /// 删除 Scheme；最后一个不许删，删的是选中项时改选第一个。
    public func deleteScheme(
        projectID: UUID,
        schemeID: UUID,
        now: Date = Date()
    ) throws {
        try mutateProject(id: projectID, now: now) { project in
            guard project.schemes.contains(where: { $0.id == schemeID })
            else { throw SchemeError.notFound }
            guard project.schemes.count > 1 else {
                throw SchemeError.cannotDeleteLast
            }
            project.schemes.removeAll { $0.id == schemeID }
            if project.selectedSchemeID == schemeID {
                project.selectedSchemeID = project.schemes.first?.id
            }
        }
    }

    public func selectScheme(
        projectID: UUID,
        schemeID: UUID,
        now: Date = Date()
    ) throws {
        try mutateProject(id: projectID, now: now) { project in
            guard project.schemes.contains(where: { $0.id == schemeID })
            else { throw SchemeError.notFound }
            project.selectedSchemeID = schemeID
        }
    }

    /// 同步项目元数据（Info.plist 表单保存时把 Bundle ID / 最低系统
    /// 写回项目记录，构建与文件树页脚读的是同一份）。
    public func updateProjectMetadata(
        projectID: UUID,
        bundleIdentifier: String? = nil,
        minimumOSVersion: String? = nil,
        now: Date = Date()
    ) throws {
        try mutateProject(id: projectID, now: now) { project in
            if let bundleIdentifier, !bundleIdentifier.isEmpty {
                project.bundleIdentifier = bundleIdentifier
            }
            if let minimumOSVersion, !minimumOSVersion.isEmpty {
                project.minimumOSVersion = minimumOSVersion
            }
        }
    }

    private func mutateProject(
        id: UUID,
        now: Date,
        _ change: (inout MiniXcodeProject) throws -> Void
    ) throws {
        guard let index = projects.firstIndex(where: { $0.id == id }) else {
            throw ProjectStoreError.projectNotFound
        }
        var updated = projects
        try change(&updated[index])
        updated[index].modifiedAt = now
        updated.sort { $0.modifiedAt > $1.modifiedAt }
        try persist(updated)
        projects = updated
    }

    static func normalizedPath(_ path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix("/") { result.removeFirst() }
        return result
    }

    // MARK: Persistence

    public func load() throws {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            projects = []
            selectedProjectID = nil
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let persisted = try decoder.decode(PersistedProjects.self, from: data)
            projects = persisted.projects.sorted { $0.modifiedAt > $1.modifiedAt }
            if selectedProjectID == nil {
                selectedProjectID = projects.first?.id
            }
        } catch let error as ProjectStoreError {
            throw error
        } catch {
            throw ProjectStoreError.persistenceFailed(error.localizedDescription)
        }
    }

    public func save() throws {
        try persist(projects)
    }

    private func persist(_ projectsToSave: [MiniXcodeProject]) throws {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(
                PersistedProjects(version: 1, projects: projectsToSave)
            )
            try data.write(to: storageURL, options: [.atomic])
        } catch {
            throw ProjectStoreError.persistenceFailed(error.localizedDescription)
        }
    }
}

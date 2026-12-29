import Foundation

// MARK: - Widget / Live Activity / App Extension 模板
//
// 与 Xcode「File > New > Target」同形态：扩展是独立 target，
// 编译成 .appex 嵌进宿主 .app 的 PlugIns/，有自己的 Bundle ID
// （宿主 ID + 后缀）、自己的 Info.plist（NSExtension 字典声明
// 扩展点）和自己的 entitlements。模板一次生成整套文件：
//
//   <Target>/<Target>入口.swift      扩展入口源码
//   <Target>/Info.plist              NSExtension 声明（真 plist）
//   <Target>/<Target>.entitlements   App Groups 能力
//   <项目>.entitlements              宿主侧同一 App Group
//   Shared/AppGroup.swift            主 App 与扩展共享的标识/存储
//
// 诚实边界（界面日志、项目 README 与构建日志都明说）：
// - MiniXcode 的编译后端目前是单 target：构建时扩展目录下的
//   文件会被识别并排除出主 App 编译（见 BuildCoordinator），
//   不会把 Widget 的 @main 误编进主 App，但也还不会把扩展
//   编成 .appex 嵌进 PlugIns/。模板源码是可直接在 Xcode 里
//   建同名 target 使用的真代码，不是占位。
// - App Group 标识只是按宿主 Bundle ID 推导的约定值；真机
//   签名时须在 Apple Developer 后台注册该 App Group，并让
//   宿主与扩展的描述文件都包含它，否则共享容器不生效。
// - Shared/AppGroup.swift 在 Xcode 里要同时勾选主 App 与扩展
//   两个 target 的成员资格，扩展源码才能引用它。
//
// Live Activity 不是独立扩展点：它住在 WidgetKit 扩展里
// （ActivityConfiguration，与普通小组件同为
// com.apple.widgetkit-extension），锁屏/横幅与灵动岛
// （Dynamic Island，仅带灵动岛的 iPhone）由同一份
// ActivityAttributes.ContentState 驱动。数据经 ActivityKit
// 从宿主传给系统，不需要 App Group，所以它的模板不生成
// entitlements；取而代之的是宿主 Info.plist 必须写
// NSSupportsLiveActivities=YES（iOS 16.1+），且
// ActivityAttributes 类型要在宿主与扩展两个 target 共享。
// 已有 Widget 扩展的工程在 Xcode 里可把 ActivityConfiguration
// 并进同一个 WidgetBundle，不必再建第二个 .appex；模板仍按
// 独立 target 生成，与 Xcode 新建 Widget Extension 勾选
// Live Activity 时的文件形态对应，合并方法写在 notes 里。
//
// App Clip 也不是 App Extension：它是独立的轻量 App target
// （自己的 @main、APPL 包类型、Info.plist 里 NSAppClip 字典，
// 没有 NSExtension），编成 .app 嵌进宿主的 AppClips/ 而非
// PlugIns/，一个完整 App 只能带一个。Bundle ID 必须是宿主
// ID 加一段后缀（Xcode 惯例 .Clip）；Clip 侧 entitlements 写
// on-demand-install-capable + parent-application-identifiers
// （恰一项、指向宿主），宿主侧写 associated-appclip-app-
// identifiers（指向 Clip），两边配对系统才认。调用靠 URL
// （二维码/NFC/App Clip Code/链接）：域名侧要 appclips:
// 关联域名 + apple-app-site-association 的 appclips 段，
// 并在 App Store Connect 配 App Clip 体验。模板不生成
// App Group（Xcode 新建 App Clip 也不默认加）；与宿主共享
// 数据可自行给两边加同一 App Group。
//
// watchOS App 同样不是 App Extension：它是跑在 Apple Watch
// 上的独立 App target（自己的 @main、APPL 包类型、
// UIDeviceFamily=[4]），现代形态是单 target（watchOS 9 起
// Xcode 不再建 WatchKit App + Extension 双 target；旧工程的
// WKWatchKitApp 双 target 形态只做识别排除，不生成）。
// 伴侣型 watch App 的 Bundle ID 是宿主 ID + ".watchkitapp"
// （Xcode 惯例），Info.plist 写 WKApplication=YES +
// WKCompanionAppBundleIdentifier=宿主 ID；
// WKRunsIndependentlyOfCompanionApp=YES 表示也能从手表
// App Store 独立安装（不写 WKWatchOnly——那是没有 iPhone
// 伴侣的纯手表 App，形态不同，模板不生成）。打包时 watch
// App 编成 .app 嵌进宿主 .app 的 Watch/ 目录、单独签名，
// 随宿主 IPA 一起分发。与 iPhone 传数据走 WatchConnectivity
// （WCSession 两边都要激活）：App Group 共享容器是单设备
// 的，跨不了 iPhone 与手表，所以模板不生成 App Group /
// entitlements，计数经 updateApplicationContext（只留最新
// 一份、系统择机后台送达）+ sendMessage（对方可达时即时）
// 同步。表盘复杂功能（complication）是另一个 WidgetKit
// 扩展 target，模板不含，不假装已带。
//
// tvOS App 同样不是 App Extension，也不是嵌进 iOS IPA
// 的附件：它是跑在 Apple TV 上的独立平台 target（自己的
// @main、APPL 包类型、UIDeviceFamily=[3]），用
// AppleTVOS.sdk 单独编译、签名、归档，产出的是 tvOS 版
// 构建，不能装到 iPhone/iPad，iOS 版 IPA 也不能装到
// Apple TV。模板故意与 iOS 版共用同一个 Bundle ID
// （不加后缀）：这样在 App Store Connect 可共用一条记录、
// 做通用购买（universal purchase），但两个平台仍是两份
// 构建、两份描述文件，须分别上传/分发；想拆成两条记录
// 就在 Xcode 里给 tvOS target 改独立 Bundle ID 并另行
// 注册。交互没有触摸：靠 Siri Remote 的滑动/点按与焦点
// 引擎（focus engine）移动焦点，Menu/Back 返回、
// Play/Pause 播放暂停，界面必须可聚焦、焦点落点看得见。
// 数据不会因为同 Bundle ID 就与 iPhone 自动同步：
// App Group 容器在每台设备上各一份，跨设备要走
// iCloud/CloudKit 或自己的服务器；Apple TV 本地存储
// 也可能被系统清理，重要数据不要只存本机。tvOS 还没有
// WKWebView 等一部分 iOS 框架，共享源码要用
// #if os(tvOS) / 可用性判断隔开。Top Shelf 内容扩展
// 是另一个 target、品牌图标（分层图标 + Top Shelf 图）
// 是二进制资源，模板都不生成，须在 Xcode 里另建/另配。

/// 模板支持的扩展种类。
public enum AppExtensionKind: String, Codable, CaseIterable,
    Equatable, Sendable {
    case widget
    case liveActivity
    case shareExtension
    case notificationService
    case appClip
    case watchApp
    case tvApp

    public var displayName: String {
        switch self {
        case .widget: return "Widget 小组件"
        case .liveActivity: return "Live Activity / 灵动岛"
        case .shareExtension: return "分享扩展"
        case .notificationService: return "通知服务扩展"
        case .appClip: return "App Clip 轻应用"
        case .watchApp: return "watchOS App 手表"
        case .tvApp: return "tvOS App 电视"
        }
    }

    public var detail: String {
        switch self {
        case .widget:
            return "WidgetKit 时间线小组件（主屏/锁屏），"
                + "通过 App Group 与主 App 共享计数。"
        case .liveActivity:
            return "锁屏实时活动 + 灵动岛（展开/紧凑/最小三态），"
                + "宿主经 ActivityKit 开始/更新/结束，iOS 16.1+。"
        case .shareExtension:
            return "出现在系统分享面板，接收文本与网页链接，"
                + "存进 App Group 共享容器。"
        case .notificationService:
            return "推送到达时先改写通知内容"
                + "（解密/下载附件的挂载点）。"
        case .appClip:
            return "扫码/链接即开的轻量版 App（独立 target，"
                + "接收调用 URL），完整 App 只能带一个。"
        case .watchApp:
            return "Apple Watch 伴侣 App（单 target SwiftUI，"
                + "经 WatchConnectivity 与 iPhone 同步计数）。"
        case .tvApp:
            return "Apple TV 独立 target（SwiftUI 焦点界面，"
                + "遥控器滑动/点按操作，与 iOS 版共用"
                + " Bundle ID 做通用购买）。"
        }
    }

    public var systemImage: String {
        switch self {
        case .widget: return "square.grid.2x2"
        case .liveActivity: return "capsule"
        case .shareExtension: return "square.and.arrow.up"
        case .notificationService: return "bell.badge"
        case .appClip: return "bolt.circle.fill"
        case .watchApp: return "applewatch"
        case .tvApp: return "appletv"
        }
    }

    /// target 名后缀：Demo + Widget = DemoWidget。
    var targetSuffix: String {
        switch self {
        case .widget: return "Widget"
        case .liveActivity: return "LiveActivity"
        case .shareExtension: return "ShareExtension"
        case .notificationService: return "NotificationService"
        case .appClip: return "Clip"
        case .watchApp: return "Watch"
        case .tvApp: return "TV"
        }
    }

    /// 扩展 Bundle ID 后缀：宿主 ID + "." + 后缀。
    var bundleIDSuffix: String {
        switch self {
        case .widget: return "widget"
        case .liveActivity: return "live-activity"
        case .shareExtension: return "share"
        case .notificationService: return "notification-service"
        // Xcode 惯例大写 .Clip；规则是宿主 ID 后恰加一段。
        case .appClip: return "Clip"
        // Xcode 惯例：伴侣 watch App 是宿主 ID + .watchkitapp。
        case .watchApp: return "watchkitapp"
        // tvOS 故意不加后缀：与 iOS 版共用同一 Bundle ID
        // 做通用购买（makePlan 里特判，不拼这个空后缀）。
        case .tvApp: return ""
        }
    }

    /// Info.plist NSExtensionPointIdentifier 的真值。
    public var extensionPointIdentifier: String {
        switch self {
        // Live Activity 与小组件同住 WidgetKit 扩展，扩展点相同；
        // installedKinds 靠源码里的 ActivityConfiguration 区分。
        case .widget, .liveActivity:
            return "com.apple.widgetkit-extension"
        case .shareExtension: return "com.apple.share-services"
        case .notificationService:
            return "com.apple.usernotifications.service"
        case .appClip, .watchApp, .tvApp:
            // App Clip / watchOS / tvOS App 都不是扩展、
            // 没有扩展点，Info.plist 分别靠 NSAppClip
            // 字典 / WK* 键 / UIDeviceFamily=[3] 识别
            // （见 appClipRoots / watchAppRoots /
            // tvAppRoots）。
            return ""
        }
    }

    /// 入口类型名（Widget 是 Widget 结构体，另两种是类）。
    func entryTypeName(projectTypeName: String) -> String {
        projectTypeName + targetSuffix
    }

    /// NSExtensionPrincipalClass 的类名部分；Widget 走
    /// @main WidgetBundle，不写 principal class（与 Xcode
    /// 生成的 Widget Info.plist 一致）。
    func principalClassName(projectTypeName: String) -> String? {
        switch self {
        case .widget, .liveActivity, .appClip, .watchApp,
             .tvApp:
            return nil
        case .shareExtension:
            return entryTypeName(projectTypeName: projectTypeName)
                + "ViewController"
        case .notificationService:
            return entryTypeName(projectTypeName: projectTypeName)
        }
    }
}

/// 模板里的一份文件（项目相对路径 + 内容）。
public struct ExtensionTemplateFile: Equatable, Sendable {
    public var relativePath: String
    public var content: String

    public init(relativePath: String, content: String) {
        self.relativePath = relativePath
        self.content = content
    }
}

/// 一套扩展模板的完整计划：target/Bundle ID/App Group + 文件。
public struct ExtensionTemplatePlan: Equatable, Sendable {
    public var kind: AppExtensionKind
    /// target 名，也是扩展文件夹名，如 DemoWidget。
    public var targetName: String
    public var bundleIdentifier: String
    /// App Group 标识；Live Activity 经 ActivityKit 传数据、
    /// App Clip 不默认带 App Group、watchOS App 跨设备传数据
    /// 靠 WatchConnectivity（App Group 跨不了设备）、tvOS App
    /// 与 iPhone 是两台设备（App Group 同样跨不了），均为 nil。
    public var appGroupIdentifier: String?
    public var files: [ExtensionTemplateFile]
    /// 生成后打开给用户看的入口源码路径。
    public var mainSourcePath: String
    /// 宿主侧 entitlements 路径（根目录：与扩展同一 App Group，
    /// 或 App Clip 的 associated-appclip 标识）；
    /// Live Activity / watchOS / tvOS App 不生成
    /// entitlements，为 nil。
    public var hostEntitlementsPath: String?
    /// 宿主侧源码路径（Live Activity 的开始/更新/结束管理器，
    /// 只进主 App target）；其余种类为 nil。
    public var hostSourcePath: String? = nil
    /// 须写进宿主 Info.plist 的键（Live Activity 的
    /// NSSupportsLiveActivities）；其余种类为空。
    public var hostInfoPlistEntries: [String: PlistValue] = [:]
    /// 诚实边界说明（日志/README 用）。
    public var notes: [String]

    public func projectFiles(now: Date = Date()) -> [ProjectFile] {
        files.map {
            ProjectFile(
                relativePath: $0.relativePath,
                content: $0.content,
                modifiedAt: now
            )
        }
    }
}

public enum ExtensionTemplateFactory {
    /// 共享代码的固定路径（主 App 与扩展共同引用）。
    public static let sharedFilePath = "Shared/AppGroup.swift"

    /// watchOS 模板的共享连接管理器路径（iPhone 与手表两边
    /// 共同引用同一份，#if os(...) 分平台差异）。
    public static let sharedWatchConnectivityPath =
        "Shared/WatchConnectivityManager.swift"

    public static func appGroupIdentifier(
        hostBundleIdentifier: String
    ) -> String {
        "group." + hostBundleIdentifier
    }

    /// 生成一套扩展模板。项目名/Bundle ID 都会清洗：
    /// Bundle ID 不合法时回退到按项目名推导的默认值，
    /// 不生成注定签不了名的标识。
    public static func makePlan(
        kind: AppExtensionKind,
        projectName: String,
        hostBundleIdentifier: String,
        minimumOSVersion: String = "16.0"
    ) -> ExtensionTemplatePlan {
        let typeName = ProjectTemplateFactory.sanitizedTypeName(
            from: projectName
        )
        let trimmedHost = hostBundleIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hostBundleID = InfoPlistDocument.isValidBundleIdentifier(
            trimmedHost
        ) ? trimmedHost
            : ProjectTemplateFactory.defaultBundleIdentifier(
                for: projectName
            )
        let targetName = typeName + kind.targetSuffix
        let isLiveActivity = kind == .liveActivity
        let isAppClip = kind == .appClip
        let isWatchApp = kind == .watchApp
        let isTVApp = kind == .tvApp
        // tvOS 与 iOS 共用同一 Bundle ID（通用购买），
        // 其余种类是宿主 ID + 后缀。
        let bundleID = isTVApp
            ? hostBundleID
            : hostBundleID + "." + kind.bundleIDSuffix
        // Live Activity 数据经 ActivityKit 传，不需要 App Group，
        // 也不生成 entitlements（少一道后台注册）。App Clip
        // 同样不默认带 App Group，它的 entitlements 是与宿主
        // 配对的 parent/associated 标识（见下方分支）。
        // watchOS App 与 iPhone 是两台设备，App Group 共享
        // 容器跨不了设备，传数据靠 WatchConnectivity，
        // 同样不生成 App Group / entitlements。tvOS App
        // 与 iPhone 也是两台设备、同理不生成；同 Bundle ID
        // 不等于数据自动同步，跨设备走 iCloud/服务器。
        let appGroup = (isLiveActivity || isAppClip
            || isWatchApp || isTVApp)
            ? nil : appGroupIdentifier(
                hostBundleIdentifier: hostBundleID
            )
        let entryType = kind.entryTypeName(projectTypeName: typeName)
        // App Clip / watchOS / tvOS App 都是独立 App：
        // 入口是 <Target>App.swift（@main App），界面在
        // <Target>ContentView.swift，与 Xcode 新建对应
        // target 的文件形态一致（watch 入口即
        // <项目>WatchApp.swift，tvOS 入口即
        // <项目>TVApp.swift）。
        let mainSourcePath = (isAppClip || isWatchApp || isTVApp)
            ? "\(targetName)/\(entryType)App.swift"
            : "\(targetName)/\(entryType).swift"
        let hostEntitlementsPath = (isLiveActivity
            || isWatchApp || isTVApp)
            ? nil : "\(typeName).entitlements"
        let hostSourcePath = isLiveActivity
            ? "\(typeName)LiveActivityManager.swift" : nil
        let displayName = projectName
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var files = [
            ExtensionTemplateFile(
                relativePath: mainSourcePath,
                content: entrySource(
                    kind: kind,
                    typeName: typeName,
                    entryType: entryType,
                    bundleIdentifier: bundleID,
                    displayName: displayName
                )
            ),
            ExtensionTemplateFile(
                relativePath: "\(targetName)/Info.plist",
                content: infoPlist(
                    kind: kind,
                    typeName: typeName,
                    targetName: targetName,
                    bundleIdentifier: bundleID,
                    hostBundleIdentifier: hostBundleID,
                    displayName: displayName,
                    minimumOSVersion: minimumOSVersion
                )
            ),
        ]
        if isAppClip, let hostEntitlementsPath {
            files.append(contentsOf: [
                ExtensionTemplateFile(
                    relativePath:
                        "\(targetName)/\(entryType)ContentView.swift",
                    content: appClipContentSource(
                        entryType: entryType,
                        displayName: displayName.isEmpty
                            ? typeName : displayName
                    )
                ),
                ExtensionTemplateFile(
                    relativePath:
                        "\(targetName)/\(targetName).entitlements",
                    content: appClipEntitlements(
                        hostBundleIdentifier: hostBundleID
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: hostEntitlementsPath,
                    content: hostAppClipEntitlements(
                        clipBundleIdentifier: bundleID
                    )
                ),
            ])
        } else if isWatchApp {
            files.append(contentsOf: [
                ExtensionTemplateFile(
                    relativePath:
                        "\(targetName)/\(entryType)ContentView.swift",
                    content: watchContentSource(
                        entryType: entryType,
                        displayName: displayName.isEmpty
                            ? typeName : displayName
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: sharedWatchConnectivityPath,
                    content: watchConnectivityManagerSource()
                ),
            ])
        } else if isTVApp {
            files.append(ExtensionTemplateFile(
                relativePath:
                    "\(targetName)/\(entryType)ContentView.swift",
                content: tvContentSource(
                    entryType: entryType,
                    displayName: displayName.isEmpty
                        ? typeName : displayName
                )
            ))
        } else if isLiveActivity {
            files.append(ExtensionTemplateFile(
                relativePath: sharedAttributesPath(typeName: typeName),
                content: activityAttributesSource(
                    typeName: typeName, displayName: displayName
                )
            ))
            if let hostSourcePath {
                files.append(ExtensionTemplateFile(
                    relativePath: hostSourcePath,
                    content: liveActivityManagerSource(
                        typeName: typeName, displayName: displayName
                    )
                ))
            }
        } else if let appGroup, let hostEntitlementsPath {
            files.append(contentsOf: [
                ExtensionTemplateFile(
                    relativePath:
                        "\(targetName)/\(targetName).entitlements",
                    content: entitlements(
                        appGroupIdentifier: appGroup
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: hostEntitlementsPath,
                    content: entitlements(
                        appGroupIdentifier: appGroup
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: sharedFilePath,
                    content: sharedSource(
                        appGroupIdentifier: appGroup
                    )
                ),
            ])
        }

        let notes: [String]
        if isLiveActivity {
            notes = [
                "\(kind.displayName) 是独立 WidgetKit target"
                    + "（\(targetName)），Bundle ID \(bundleID)；"
                    + "宿主 Info.plist 已写入"
                    + " NSSupportsLiveActivities=YES，"
                    + "不需要 App Group / entitlements。",
                "MiniXcode 编译后端目前是单 target：扩展文件不会"
                    + "编进主 App，也还不会编成 .appex 嵌进"
                    + " PlugIns/；在 Xcode 里建同名 Widget"
                    + " Extension target 即可直接使用这套源码。"
                    + "已有 Widget 扩展时可把"
                    + " \(entryType) 并进同一个 WidgetBundle，"
                    + "不必再建第二个 .appex。",
                "\(sharedAttributesPath(typeName: typeName)) 在"
                    + " Xcode 里要同时勾选主 App 与扩展两个"
                    + " target；\(typeName)LiveActivityManager"
                    + " 只进主 App。Live Activity 需 iOS 16.1+，"
                    + "灵动岛只在带灵动岛的 iPhone 上出现，"
                    + "其余设备走锁屏/横幅。",
                "模板只做本机开始/更新/结束（pushType 为 nil）；"
                    + "远程推送更新须另接 APNs 并传 push token，"
                    + "频繁更新还须在宿主 Info.plist 开"
                    + " NSSupportsLiveActivitiesFrequentUpdates。",
            ]
        } else if isAppClip {
            notes = [
                "\(kind.displayName) 是独立 App target"
                    + "（\(targetName)），Bundle ID \(bundleID)"
                    + "（宿主 ID 加一段，规则如此）；一个完整 App"
                    + " 只能带一个 App Clip。Clip 侧 entitlements"
                    + " 已写 on-demand-install-capable 与"
                    + " parent-application-identifiers（指向宿主），"
                    + "宿主侧已写 associated-appclip-app-"
                    + "identifiers（指向 Clip），两边配对。",
                "MiniXcode 编译后端目前是单 target：Clip 文件不会"
                    + "编进主 App，也还不会编成 .app 嵌进宿主的"
                    + " AppClips/；在 Xcode 里建同名 App Clip"
                    + " target 即可直接使用这套源码。Clip 有自己"
                    + "的 App ID 与描述文件，单独签名。",
                "调用靠 URL：入口已用 onContinueUserActivity"
                    + " 接收并解析查询参数。真机调用还须域名侧"
                    + " appclips: 关联域名 + apple-app-site-"
                    + "association 的 appclips 段，并在 App Store"
                    + " Connect 配 App Clip 体验；没有域名时可用"
                    + " Connect 的默认/演示链接先测。",
                "体积有上限：最低 iOS 16 时未压缩 15 MB，"
                    + "iOS 17+ 纯数字调用可放宽（实体码/NFC 仍"
                    + "更严），发布前以 App Store Connect 当前"
                    + "规则与 App Thinning 报告为准。Clip 是"
                    + "临时体验：无后台长驻、数据可能被系统清理，"
                    + "Info.plist 里 NSAppClip 两个开关"
                    + "（临时通知/位置确认）默认关，需要再开。",
            ]
        } else if isWatchApp {
            notes = [
                "\(kind.displayName) 是独立 watchOS target"
                    + "（\(targetName)，单 target SwiftUI），"
                    + "Bundle ID \(bundleID)（宿主 ID +"
                    + " .watchkitapp，Xcode 惯例）；Info.plist"
                    + " 已写 WKApplication=YES 与"
                    + " WKCompanionAppBundleIdentifier="
                    + "\(hostBundleID)，"
                    + "WKRunsIndependentlyOfCompanionApp=YES"
                    + "（也可从手表 App Store 独立安装；这不是"
                    + "没有 iPhone 伴侣的 WKWatchOnly 纯手表"
                    + " App）。最低系统 watchOS "
                    + "\(watchMinimumOSVersion(fromHostMinimumOSVersion: minimumOSVersion))"
                    + "，与宿主 iOS 版本号不是同一套数字。",
                "MiniXcode 编译后端目前是单 target 且只有 iOS"
                    + " SDK 槽位：手表文件不会编进主 App，也还"
                    + "不会用 watchOS SDK 编成 .app 嵌进宿主的"
                    + " Watch/ 并单独签名，本次 IPA 不含手表"
                    + " App，也不能在 iPhone 上运行它；在 Xcode"
                    + " 里建同名 watchOS App target（选已有"
                    + " iOS App 的伴侣形态）即可直接使用这套"
                    + "源码，手表 App 有自己的 App ID 与描述"
                    + "文件。",
                "与 iPhone 传数据走 WatchConnectivity："
                    + "\(sharedWatchConnectivityPath) 在 Xcode"
                    + " 里要同时勾选 iPhone 与手表两个 target，"
                    + "两边都激活 WCSession 才会通（新建模板"
                    + "的宿主界面已接好管理器；给现有项目添加"
                    + "时宿主界面要自己持有"
                    + " WatchConnectivityManager 才会激活"
                    + " iPhone 侧会话）。App Group"
                    + " 共享容器是单设备的，跨不了 iPhone 与"
                    + "手表，所以模板不生成 App Group /"
                    + " entitlements。计数同步用"
                    + " updateApplicationContext（只留最新一份、"
                    + "系统择机后台送达）+ 对方可达时"
                    + " sendMessage 即时送；iPhone 发的即时"
                    + "消息唤不醒未运行的手表 App，靠后台"
                    + "上下文在手表 App 下次打开时对齐。真机"
                    + "同步须手表与 iPhone 已配对且手表上已"
                    + "安装配套 App，管理器里有 isPaired /"
                    + " isWatchAppInstalled 判断与状态提示。",
                "模板不含表盘复杂功能（complication 是另一个"
                    + " WidgetKit 扩展 target）、不含"
                    + " HealthKit/运动/后台刷新；需要时在 Xcode"
                    + " 里另建对应 target 并在手表 target 开"
                    + "相应能力与后台模式。手表图标要在手表"
                    + " target 的资源目录里单独配（1024 图标"
                    + "等），模板未生成图标资源。",
            ]
        } else if isTVApp {
            notes = [
                "\(kind.displayName) 是独立 tvOS target"
                    + "（\(targetName)），Bundle ID \(bundleID)"
                    + "——故意与 iOS 版相同、不加后缀："
                    + "App Store Connect 可共用一条记录做"
                    + "通用购买，但两个平台仍是两份构建、"
                    + "两份描述文件，须分别归档上传；想拆成"
                    + "两条记录就在 Xcode 里给 tvOS target"
                    + "改独立 Bundle ID 并另行注册。"
                    + "Info.plist 已写 UIDeviceFamily=[3]"
                    + "（Apple TV），最低系统 tvOS "
                    + "\(tvMinimumOSVersion(fromHostMinimumOSVersion: minimumOSVersion))"
                    + "（tvOS 与 iOS 同年同号，不像 watchOS"
                    + "要换算）。",
                "MiniXcode 编译后端目前是单 target 且槽位只有"
                    + " iPhoneOS.sdk：电视文件不会编进主 App，"
                    + "也还不会用 AppleTVOS.sdk 编 tvOS 版，"
                    + "本次 IPA 不含 tvOS App、不能装到"
                    + " Apple TV，也不能在本机运行/调试电视"
                    + "版（tvOS 模拟器是另一套"
                    + " AppleTVSimulator 切片，同样没有）；"
                    + "在 Mac 上用 Xcode 建同名 tvOS App "
                    + "target 即可直接使用这套源码，配对"
                    + " Apple TV 安装实测，或经 TestFlight /"
                    + " App Store 分发 tvOS 构建。tvOS 版"
                    + "也不能装到 iPhone/iPad，两个平台的包"
                    + "不能互装。",
                "电视上没有触摸：靠 Siri Remote 滑动/点按与"
                    + "焦点引擎移动焦点，模板界面已用 "
                    + "@FocusState 给按钮默认焦点，"
                    + "Play/Pause 键也能计数；Menu/Back 是"
                    + "系统返回，不要拦截成别的用途。"
                    + "界面要按十英尺距离设计：字够大、"
                    + "焦点落点看得见、可点元素都要能被"
                    + "焦点到达，iPhone 界面原样搬过来"
                    + "通常不能用。",
                "数据不会因为同 Bundle ID 就与 iPhone 自动"
                    + "同步：App Group 容器在每台设备上各"
                    + "一份、跨不了设备，所以模板不生成 "
                    + "App Group / entitlements；要同步走 "
                    + "iCloud/CloudKit 或自己的服务器。"
                    + "Apple TV 本地存储可能被系统清理，"
                    + "重要数据不要只存本机。tvOS 没有 "
                    + "WKWebView 等一部分 iOS 框架，共享"
                    + "源码用 #if os(tvOS) 与可用性判断"
                    + "隔开，并在 Xcode 里逐项核对。",
                "模板不含 Top Shelf 内容扩展（另一个 "
                    + "target）、不含品牌图标资源：tvOS "
                    + "要分层图标与 Top Shelf 图，须在 "
                    + "Xcode 的资源目录（App Icon & Top "
                    + "Shelf Image）里单独配，缺了审核"
                    + "过不了。游戏手柄、媒体播放"
                    + "（AVKit/TVML 等）也不在模板内，"
                    + "需要时在 tvOS target 里另接。",
            ]
        } else {
            notes = [
                "\(kind.displayName) 是独立 target（\(targetName)），"
                    + "Bundle ID \(bundleID)，"
                    + "App Group \(appGroup ?? "")。",
                "MiniXcode 编译后端目前是单 target：扩展文件不会"
                    + "编进主 App，也还不会编成 .appex 嵌进"
                    + " PlugIns/；在 Xcode 里建同名 target 即可"
                    + "直接使用这套源码。",
                "真机签名须在 Apple Developer 后台注册 App Group"
                    + " \(appGroup ?? "")，并让宿主与扩展的描述文件都"
                    + "包含它；Shared/AppGroup.swift 在 Xcode 里"
                    + "要同时勾选两个 target。",
            ]
        }

        return ExtensionTemplatePlan(
            kind: kind,
            targetName: targetName,
            bundleIdentifier: bundleID,
            appGroupIdentifier: appGroup,
            files: files,
            mainSourcePath: mainSourcePath,
            hostEntitlementsPath: hostEntitlementsPath,
            hostSourcePath: hostSourcePath,
            hostInfoPlistEntries: isLiveActivity
                ? ["NSSupportsLiveActivities": .bool(true)] : [:],
            notes: notes
        )
    }

    /// Live Activity 共享属性文件路径（宿主与扩展共同引用）。
    public static func sharedAttributesPath(
        typeName: String
    ) -> String {
        "Shared/\(typeName)ActivityAttributes.swift"
    }

    /// 把计划要求的键合并进宿主 Info.plist：已有同值不动，
    /// 缺失/为假则写入，其余键原样保留。没有宿主 Info.plist
    /// 时按模板新建一份再合并；解析失败不覆盖，返回 nil 与
    /// 说明，调用方如实汇报（Live Activity 没这个键起不来）。
    public static func mergedHostInfoPlist(
        plan: ExtensionTemplatePlan,
        existingContent: String?,
        projectName: String,
        hostBundleIdentifier: String,
        minimumOSVersion: String = "16.0"
    ) -> (content: String?, changed: Bool, note: String?) {
        guard !plan.hostInfoPlistEntries.isEmpty else {
            return (nil, false, nil)
        }
        var document: InfoPlistDocument
        if let existingContent {
            do {
                document = try InfoPlistDocument.parse(existingContent)
            } catch {
                return (
                    nil, false,
                    "宿主 Info.plist 解析失败，未写入 "
                        + plan.hostInfoPlistEntries.keys
                            .sorted().joined(separator: "、")
                        + "；修正后在 Info.plist 表单里开启"
                        + " Live Activity，否则活动起不来。"
                )
            }
        } else {
            document = InfoPlistDocument.template(
                projectName: projectName,
                bundleIdentifier: hostBundleIdentifier,
                minimumOSVersion: minimumOSVersion
            )
        }
        var changed = existingContent == nil
        for (key, value) in plan.hostInfoPlistEntries
        where document.values[key] != value {
            document.values[key] = value
            changed = true
        }
        guard changed else {
            return (
                nil, false,
                "宿主 Info.plist 已含 "
                    + plan.hostInfoPlistEntries.keys
                        .sorted().joined(separator: "、")
                    + "，未改动。"
            )
        }
        return (
            document.serialized(), true,
            existingContent == nil
                ? "已新建宿主 Info.plist 并写入 "
                    + "NSSupportsLiveActivities=YES。"
                : "已在宿主 Info.plist 写入 "
                    + "NSSupportsLiveActivities=YES"
                    + "（其余键原样保留）。"
        )
    }

    /// 给现有项目添加模板时的落盘计划：扩展文件夹里已有任一
    /// 文件视为已添加（不覆盖用户改动）；宿主 entitlements 与
    /// Shared/AppGroup.swift 已存在时跳过并说明，不整批失败。
    public static func filesToAdd(
        plan: ExtensionTemplatePlan,
        existingPaths: Set<String>
    ) -> (
        files: [ExtensionTemplateFile],
        skippedNotes: [String],
        alreadyExists: Bool
    ) {
        let extensionPrefix = plan.targetName + "/"
        if existingPaths.contains(where: {
            $0.hasPrefix(extensionPrefix)
        }) {
            return ([], [], true)
        }
        var files: [ExtensionTemplateFile] = []
        var skippedNotes: [String] = []
        let hasHostEntitlements = existingPaths.contains {
            !$0.contains("/")
                && $0.lowercased().hasSuffix(".entitlements")
        }
        for file in plan.files {
            if let hostEntitlementsPath = plan.hostEntitlementsPath,
               file.relativePath == hostEntitlementsPath,
               hasHostEntitlements {
                if plan.kind == .appClip {
                    skippedNotes.append(
                        "宿主 entitlements 已存在，未覆盖；请在其中"
                            + "加上 com.apple.developer."
                            + "associated-appclip-app-identifiers"
                            + " = [$(AppIdentifierPrefix)"
                            + "\(plan.bundleIdentifier)]，否则与"
                            + " Clip 的 parent 标识配不上对。"
                    )
                } else {
                    skippedNotes.append(
                        "宿主 entitlements 已存在，未覆盖；请确认其中"
                            + "包含 App Group "
                            + "\(plan.appGroupIdentifier ?? "")。"
                    )
                }
                continue
            }
            if existingPaths.contains(file.relativePath) {
                if plan.kind == .liveActivity {
                    skippedNotes.append(
                        "\(file.relativePath) 已存在，未覆盖；"
                            + "请确认其中 ActivityAttributes 类型"
                            + "与扩展入口引用的一致。"
                    )
                } else if plan.kind == .appClip {
                    skippedNotes.append(
                        "\(file.relativePath) 已存在，未覆盖；"
                            + "请确认其中 Bundle ID 与 "
                            + "\(plan.bundleIdentifier) 一致。"
                    )
                } else if plan.kind == .watchApp {
                    skippedNotes.append(
                        "\(file.relativePath) 已存在，未覆盖；"
                            + "请确认其中 WCSession 计数键与"
                            + "手表界面引用的一致，且该文件在"
                            + " Xcode 里同时勾选 iPhone 与手表"
                            + "两个 target。"
                    )
                } else if plan.kind == .tvApp {
                    skippedNotes.append(
                        "\(file.relativePath) 已存在，未覆盖；"
                            + "请确认其 Bundle ID 与 iOS 版"
                            + "一致（通用购买）或已在 Xcode "
                            + "里改成独立 ID 并另行注册。"
                    )
                } else {
                    skippedNotes.append(
                        "\(file.relativePath) 已存在，未覆盖；"
                            + "请确认其中 App Group 标识与 "
                            + "\(plan.appGroupIdentifier ?? "") 一致。"
                    )
                }
                continue
            }
            files.append(file)
        }
        return (files, skippedNotes, false)
    }

    // MARK: - 次级 target 目录识别（构建排除用）

    /// 项目里次级 target 的根目录集合：某目录下的 Info.plist
    /// 含 NSExtension 字典（扩展）、NSAppClip 字典
    /// （App Clip）、WK* 手表键（watchOS App），或
    /// UIDeviceFamily 含 3 且包类型 APPL（tvOS App），
    /// 该目录就是次级 target 根。按内容识别，导入的
    /// Xcode 工程（文件夹不叫 *Widget/*Watch/*TV）同样
    /// 认得出；根目录 Info.plist 即使误写这些键也不算
    /// （那是宿主自己的，构建照常解析）。
    /// 名字沿用 extensionRoots：调用方要的都是「整目录排除出
    /// 主 App 编译」的集合，App Clip / 手表 / 电视 App 的
    /// @main 同样不能混进来（手表/电视源码还要各自的
    /// watchOS / AppleTVOS SDK 才能编）。
    public static func extensionRoots(
        in files: [ProjectFile]
    ) -> Set<String> {
        secondaryTargetRoots(in: files, filter: .all)
    }

    /// 其中 App Clip target 的根目录（NSAppClip 识别），
    /// 构建日志据此区分「嵌 AppClips/」与「嵌 PlugIns/」。
    public static func appClipRoots(
        in files: [ProjectFile]
    ) -> Set<String> {
        secondaryTargetRoots(in: files, filter: .appClip)
    }

    /// 其中 watchOS App target 的根目录（WKApplication /
    /// WKWatchOnly / 旧双 target 的 WKWatchKitApp /
    /// WKCompanionAppBundleIdentifier 识别），构建日志
    /// 据此说明「嵌 Watch/、须 watchOS SDK 单独编」。
    public static func watchAppRoots(
        in files: [ProjectFile]
    ) -> Set<String> {
        secondaryTargetRoots(in: files, filter: .watchApp)
    }

    /// 其中 tvOS App target 的根目录（UIDeviceFamily 含 3
    /// = Apple TV、且包类型 APPL 识别；Top Shelf 等电视
    /// 扩展是 XPC! 包类型并带 NSExtension，不误认成电视
    /// App 本体），构建日志据此说明「独立 tvOS 构建、
    /// 须 AppleTVOS SDK、不进 iOS IPA」。
    public static func tvAppRoots(
        in files: [ProjectFile]
    ) -> Set<String> {
        secondaryTargetRoots(in: files, filter: .tvApp)
    }

    private enum SecondaryTargetFilter {
        case all, appClip, watchApp, tvApp
    }

    private static func secondaryTargetRoots(
        in files: [ProjectFile], filter: SecondaryTargetFilter
    ) -> Set<String> {
        var roots: Set<String> = []
        for file in files where file.fileName == "Info.plist" {
            let directory = (file.relativePath as NSString)
                .deletingLastPathComponent
            guard !directory.isEmpty else { continue }
            guard let document = try? InfoPlistDocument.parse(
                file.content
            ) else { continue }
            let isAppClip = document.values["NSAppClip"] != nil
            let isExtension = document.values["NSExtension"] != nil
            // WKApplication=YES 是单 target 手表 App；
            // WKWatchOnly=YES 是纯手表 App；WKWatchKitApp
            // 是旧双 target 的手表包；伴侣标识只出现在
            // 手表 Info.plist。写成 NO 的不算（那是关掉）。
            let isWatchApp =
                document.values["WKApplication"]?.boolValue == true
                || document.values["WKWatchOnly"]?.boolValue == true
                || document.values["WKWatchKitApp"]?.boolValue
                    == true
                || document.values["WKCompanionAppBundleIdentifier"]
                    != nil
            // UIDeviceFamily 3 = Apple TV。要求 APPL 且
            // 不是扩展/App Clip/手表：Top Shelf 扩展同样
            // 可能写设备族 3，但它是 XPC! + NSExtension，
            // 只能算扩展、不能算电视 App 本体。
            let isTVApp = !isExtension && !isAppClip
                && !isWatchApp
                && document.values["CFBundlePackageType"]?
                    .stringValue == "APPL"
                && (document.values["UIDeviceFamily"]?
                    .intArrayValue.contains(3) ?? false)
            let matches: Bool
            switch filter {
            case .all:
                matches = isAppClip || isExtension
                    || isWatchApp || isTVApp
            case .appClip:
                matches = isAppClip
            case .watchApp:
                matches = isWatchApp
            case .tvApp:
                matches = isTVApp
            }
            if matches {
                roots.insert(directory)
            }
        }
        return roots
    }

    /// 每个扩展根目录的扩展点标识（根目录 -> point）。
    private static func extensionPoints(
        in files: [ProjectFile]
    ) -> [String: String] {
        var points: [String: String] = [:]
        for file in files where file.fileName == "Info.plist" {
            let directory = (file.relativePath as NSString)
                .deletingLastPathComponent
            guard !directory.isEmpty,
                  let document = try? InfoPlistDocument.parse(
                      file.content
                  ),
                  case .dictionary(let extensionValues)? =
                      document.values["NSExtension"],
                  let point = extensionValues[
                      "NSExtensionPointIdentifier"
                  ]?.stringValue else { continue }
            points[directory] = point
        }
        return points
    }

    /// 扩展根目录下的 Swift 源码（遮罩注释/字符串后判标记，
    /// 注释里写 ActivityConfiguration 不算真有 Live Activity）。
    private static func maskedSources(
        root: String, in files: [ProjectFile]
    ) -> [(path: String, masked: String)] {
        files
            .filter {
                $0.relativePath.hasPrefix(root + "/")
                    && $0.relativePath.lowercased()
                        .hasSuffix(".swift")
            }
            .map {
                ($0.relativePath, SwiftSourceMask.mask($0.content))
            }
    }

    /// 项目里已存在的次级 target 种类（扩展按 Info.plist 的
    /// 扩展点、App Clip 按 NSAppClip 字典、watchOS App 按
    /// WK* 键、tvOS App 按 UIDeviceFamily=[3]+APPL 识别，
    /// 文件夹改名也认得出；不认识的扩展点不猜）。
    /// Widget 与 Live Activity 同扩展点，靠源码区分：
    /// 有 ActivityConfiguration 算 Live Activity，有
    /// Static/AppIntentConfiguration 算小组件，两者都有
    /// （Xcode 合并型 Widget 扩展）两个都算；只有扩展点、
    /// 源码里什么标记都没有时按小组件算（老工程形态）。
    public static func installedKinds(
        in files: [ProjectFile]
    ) -> Set<AppExtensionKind> {
        var kinds: Set<AppExtensionKind> = []
        for (root, point) in extensionPoints(in: files) {
            if point == AppExtensionKind.widget
                .extensionPointIdentifier {
                let sources = maskedSources(root: root, in: files)
                let hasLiveActivity = sources.contains {
                    $0.masked.contains("ActivityConfiguration")
                }
                let hasWidget = sources.contains {
                    $0.masked.contains("StaticConfiguration")
                        || $0.masked.contains("AppIntentConfiguration")
                }
                if hasLiveActivity { kinds.insert(.liveActivity) }
                if hasWidget || !hasLiveActivity {
                    kinds.insert(.widget)
                }
            } else if !point.isEmpty,
                      let kind = AppExtensionKind.allCases.first(
                        where: {
                            $0.extensionPointIdentifier == point
                        }
                      ) {
                kinds.insert(kind)
            }
        }
        if !appClipRoots(in: files).isEmpty {
            kinds.insert(.appClip)
        }
        if !watchAppRoots(in: files).isEmpty {
            kinds.insert(.watchApp)
        }
        if !tvAppRoots(in: files).isEmpty {
            kinds.insert(.tvApp)
        }
        return kinds
    }

    /// 已有该种类扩展时其入口源码路径（导入工程文件夹改名、
    /// Widget 与 Live Activity 合并在同一扩展时也能打开，
    /// 不再重复添加一套）。没有返回 nil。
    public static func existingEntryPath(
        kind: AppExtensionKind, in files: [ProjectFile]
    ) -> String? {
        if kind == .appClip || kind == .watchApp
            || kind == .tvApp {
            // 入口是带 @main 的 App 源码；找不到标记时
            // 打开该目录第一份 Swift 源码（旧双 target
            // 手表包可能没有 @main，同样能打开看）。
            let roots: Set<String>
            switch kind {
            case .appClip: roots = appClipRoots(in: files)
            case .watchApp: roots = watchAppRoots(in: files)
            default: roots = tvAppRoots(in: files)
            }
            for root in roots.sorted() {
                let sources = maskedSources(root: root, in: files)
                if let hit = sources.first(where: {
                    $0.masked.contains("@main")
                }) {
                    return hit.path
                }
                if let first = sources.first { return first.path }
            }
            return nil
        }
        for (root, point) in extensionPoints(in: files)
            .sorted(by: { $0.key < $1.key })
        where point == kind.extensionPointIdentifier {
            let sources = maskedSources(root: root, in: files)
            let markers: [String]
            switch kind {
            case .liveActivity:
                markers = ["ActivityConfiguration"]
            case .widget:
                markers = [
                    "StaticConfiguration", "AppIntentConfiguration",
                    "WidgetBundle",
                ]
            case .shareExtension, .notificationService,
                 .appClip, .watchApp, .tvApp:
                markers = []
            }
            if markers.isEmpty {
                if let first = sources.first { return first.path }
                continue
            }
            if let hit = sources.first(where: { source in
                markers.contains { source.masked.contains($0) }
            }) {
                return hit.path
            }
            // Widget 老工程源码里可能没有配置标记：扩展点对上
            // 且不是纯 Live Activity 扩展时，打开其第一份源码。
            if kind == .widget,
               !sources.contains(where: {
                   $0.masked.contains("ActivityConfiguration")
               }),
               let first = sources.first {
                return first.path
            }
        }
        return nil
    }

    /// 路径是否落在某个扩展根目录下（含根目录本身的文件）。
    public static func isExtensionPath(
        _ relativePath: String,
        roots: Set<String>
    ) -> Bool {
        roots.contains { relativePath.hasPrefix($0 + "/") }
    }

    // MARK: - 文件内容

    private static func entitlements(
        appGroupIdentifier: String
    ) -> String {
        EntitlementsDocument(values: [
            "com.apple.security.application-groups":
                .array([.string(appGroupIdentifier)]),
        ]).serialized()
    }

    /// Clip 侧 entitlements：on-demand-install-capable 标明
    /// 这是 App Clip，parent-application-identifiers 恰一项
    /// 指向宿主（带 $(AppIdentifierPrefix) 团队前缀占位，
    /// 签名时由 Xcode/描述文件展开，不要手写团队 ID）。
    private static func appClipEntitlements(
        hostBundleIdentifier: String
    ) -> String {
        EntitlementsDocument(values: [
            "com.apple.developer.on-demand-install-capable":
                .bool(true),
            "com.apple.developer.parent-application-identifiers":
                .array([.string(
                    "$(AppIdentifierPrefix)" + hostBundleIdentifier
                )]),
        ]).serialized()
    }

    /// 宿主侧 entitlements：associated-appclip-app-identifiers
    /// 指向 Clip，与 Clip 的 parent 标识配对，系统才认这对
    /// 宿主/Clip（钥匙串共享等也靠这对标识）。
    private static func hostAppClipEntitlements(
        clipBundleIdentifier: String
    ) -> String {
        EntitlementsDocument(values: [
            "com.apple.developer.associated-appclip-app-identifiers":
                .array([.string(
                    "$(AppIdentifierPrefix)" + clipBundleIdentifier
                )]),
        ]).serialized()
    }

    /// 版本号取较大者（"16.0" 与 "16.1" -> "16.1"）；
    /// 解析不了时回退 floor，不写注定不对的最低系统。
    static func raisedMinimumOSVersion(
        _ version: String, floor: String
    ) -> String {
        func parts(_ value: String) -> [Int]? {
            let pieces = value.split(separator: ".")
            let numbers = pieces.map { Int($0) }
            guard !pieces.isEmpty,
                  numbers.allSatisfy({ $0 != nil }) else {
                return nil
            }
            return numbers.compactMap { $0 }
        }
        guard let current = parts(version),
              let minimum = parts(floor) else { return floor }
        for index in 0..<max(current.count, minimum.count) {
            let left = index < current.count ? current[index] : 0
            let right = index < minimum.count ? minimum[index] : 0
            if left != right { return left > right ? version : floor }
        }
        return version
    }

    /// 宿主 iOS 最低版本 -> 伴侣 watchOS 最低版本。
    /// 两套版本号不是同一套数字：iOS 16/17/18 分别对应
    /// watchOS 9/10/11（同年发布），iOS 26 起两边同号。
    /// 直接把宿主的 "16.0" 写进手表 Info.plist 会变成
    /// 不存在的 watchOS 16。解析不了或低于 iOS 16 时
    /// 回退 watchOS 9.0（单 target 形态的稳妥下限）。
    public static func watchMinimumOSVersion(
        fromHostMinimumOSVersion version: String
    ) -> String {
        let major = version.split(separator: ".").first
            .flatMap { Int($0) }
        guard let major else { return "9.0" }
        if major >= 26 { return "\(major).0" }
        return "\(max(9, major - 7)).0"
    }

    /// 宿主 iOS 最低版本 -> tvOS 最低版本。tvOS 与 iOS
    /// 同年同号（iOS 16/17/18 对应 tvOS 16/17/18，
    /// iOS 26 起同样同号），不像 watchOS 要换算；
    /// 解析不了或低于 16 时回退 tvOS 16.0（与宿主
    /// iOS 16 下限对齐，不写不存在的低版本）。
    public static func tvMinimumOSVersion(
        fromHostMinimumOSVersion version: String
    ) -> String {
        let major = version.split(separator: ".").first
            .flatMap { Int($0) }
        guard let major, major >= 16 else { return "16.0" }
        return "\(major).0"
    }

    private static func infoPlist(
        kind: AppExtensionKind,
        typeName: String,
        targetName: String,
        bundleIdentifier: String,
        hostBundleIdentifier: String,
        displayName: String,
        minimumOSVersion: String
    ) -> String {
        if kind == .watchApp {
            // 单 target 手表 App 形态：APPL 包类型、
            // UIDeviceFamily=[4]（Apple Watch）、
            // WKApplication=YES 标明单 target，
            // WKCompanionAppBundleIdentifier 指向 iPhone
            // 宿主，WKRunsIndependentlyOfCompanionApp=YES
            // 允许从手表 App Store 独立安装。不写
            // WKWatchOnly（那是没有 iPhone 伴侣的纯手表
            // App），没有 NSExtension / NSAppClip，
            // 也不写 iPhone 的方向键。最低系统是 watchOS
            // 版本号，由宿主 iOS 版本映射（见上）。
            return InfoPlistDocument(values: [
                "CFBundleDisplayName": .string(
                    displayName.isEmpty ? typeName : displayName
                ),
                "CFBundleName": .string(targetName),
                "CFBundleIdentifier": .string(bundleIdentifier),
                "CFBundleShortVersionString": .string("1.0"),
                "CFBundleVersion": .string("1"),
                "CFBundleInfoDictionaryVersion": .string("6.0"),
                "CFBundlePackageType": .string("APPL"),
                "MinimumOSVersion": .string(
                    watchMinimumOSVersion(
                        fromHostMinimumOSVersion: minimumOSVersion
                    )
                ),
                "UIDeviceFamily": .array([.integer(4)]),
                "WKApplication": .bool(true),
                "WKCompanionAppBundleIdentifier":
                    .string(hostBundleIdentifier),
                "WKRunsIndependentlyOfCompanionApp": .bool(true),
            ]).serialized()
        }
        if kind == .tvApp {
            // 独立 tvOS App 形态：APPL 包类型、
            // UIDeviceFamily=[3]（Apple TV），Bundle ID
            // 与 iOS 版相同（通用购买，见 makePlan）。
            // 没有 NSExtension / NSAppClip / WK* 键，
            // 也不写 iPhone 的方向键（电视横屏固定）。
            // 最低系统是 tvOS 版本号，与 iOS 同号映射。
            return InfoPlistDocument(values: [
                "CFBundleDisplayName": .string(
                    displayName.isEmpty ? typeName : displayName
                ),
                "CFBundleName": .string(targetName),
                "CFBundleIdentifier": .string(bundleIdentifier),
                "CFBundleShortVersionString": .string("1.0"),
                "CFBundleVersion": .string("1"),
                "CFBundleInfoDictionaryVersion": .string("6.0"),
                "CFBundlePackageType": .string("APPL"),
                "MinimumOSVersion": .string(
                    tvMinimumOSVersion(
                        fromHostMinimumOSVersion: minimumOSVersion
                    )
                ),
                "UIDeviceFamily": .array([.integer(3)]),
            ]).serialized()
        }
        if kind == .appClip {
            // 独立 App 形态：APPL 包类型、NSAppClip 字典
            // （两个开关与 Xcode 模板一致默认关：临时通知
            // 8 小时、位置确认，需要再开），没有 NSExtension。
            // 显示名用项目名（Clip 卡片上给用户看的名字），
            // 不是 target 名。
            return InfoPlistDocument(values: [
                "CFBundleDisplayName": .string(
                    displayName.isEmpty ? typeName : displayName
                ),
                "CFBundleName": .string(targetName),
                "CFBundleIdentifier": .string(bundleIdentifier),
                "CFBundleShortVersionString": .string("1.0"),
                "CFBundleVersion": .string("1"),
                "CFBundleInfoDictionaryVersion": .string("6.0"),
                "CFBundlePackageType": .string("APPL"),
                "MinimumOSVersion": .string(minimumOSVersion),
                "UIDeviceFamily": .array([.integer(1), .integer(2)]),
                "UISupportedInterfaceOrientations": .array(
                    InfoPlistCatalog.orientations.map {
                        .string($0.value)
                    }
                ),
                "NSAppClip": .dictionary([
                    "NSAppClipRequestEphemeralUserNotification":
                        .bool(false),
                    "NSAppClipRequestLocationConfirmation":
                        .bool(false),
                ]),
            ]).serialized()
        }
        var extensionValues: [String: PlistValue] = [
            "NSExtensionPointIdentifier":
                .string(kind.extensionPointIdentifier),
        ]
        if let principal = kind.principalClassName(
            projectTypeName: typeName
        ) {
            extensionValues["NSExtensionPrincipalClass"] =
                .string("$(PRODUCT_MODULE_NAME).\(principal)")
        }
        if kind == .shareExtension {
            // 字典式激活规则：接收文本与至多一个网页链接，
            // 与入口源码实际处理的类型一致，不多声明。
            extensionValues["NSExtensionAttributes"] = .dictionary([
                "NSExtensionActivationSupportsText": .bool(true),
                "NSExtensionActivationSupportsWebURLWithMaxCount":
                    .integer(1),
            ])
        }
        return InfoPlistDocument(values: [
            "CFBundleDisplayName": .string(targetName),
            "CFBundleName": .string(targetName),
            "CFBundleIdentifier": .string(bundleIdentifier),
            "CFBundleShortVersionString": .string("1.0"),
            "CFBundleVersion": .string("1"),
            "CFBundleInfoDictionaryVersion": .string("6.0"),
            // 扩展的包类型是 XPC!（宿主 App 是 APPL）。
            "CFBundlePackageType": .string("XPC!"),
            // Live Activity 需 iOS 16.1+：扩展最低系统不低于
            // 16.1（宿主仍可 16.0，旧系统上活动不出现、
            // App 照常运行，管理器里有可用性判断）。
            "MinimumOSVersion": .string(
                kind == .liveActivity
                    ? Self.raisedMinimumOSVersion(
                        minimumOSVersion, floor: "16.1"
                    )
                    : minimumOSVersion
            ),
            "NSExtension": .dictionary(extensionValues),
        ]).serialized()
    }

    private static func sharedSource(
        appGroupIdentifier: String
    ) -> String {
        """
        import Foundation

        /// 主 App 与扩展共享的 App Group 标识与存储。
        /// 在 Xcode 里把本文件同时勾选主 App 与扩展两个 target；
        /// App Group 须在 Apple Developer 后台注册，并出现在
        /// 两个 target 的描述文件里，共享容器才会生效。
        enum AppGroup {
            static let identifier = "\(appGroupIdentifier)"
            static let counterKey = "sharedCounter"
            static let sharedTextKey = "sharedText"

            static var defaults: UserDefaults? {
                UserDefaults(suiteName: identifier)
            }

            static var counter: Int {
                get { defaults?.integer(forKey: counterKey) ?? 0 }
                set { defaults?.set(newValue, forKey: counterKey) }
            }
        }
        """
    }

    private static func entrySource(
        kind: AppExtensionKind,
        typeName: String,
        entryType: String,
        bundleIdentifier: String,
        displayName: String
    ) -> String {
        let escapedName = ProjectTemplateFactory
            .escapedForSwiftString(
                displayName.isEmpty ? typeName : displayName
            )
        switch kind {
        case .widget:
            return widgetSource(
                entryType: entryType,
                bundleIdentifier: bundleIdentifier,
                displayName: escapedName
            )
        case .liveActivity:
            return liveActivitySource(
                typeName: typeName,
                entryType: entryType,
                displayName: escapedName
            )
        case .shareExtension:
            return shareSource(entryType: entryType)
        case .notificationService:
            return notificationServiceSource(entryType: entryType)
        case .appClip:
            return appClipAppSource(entryType: entryType)
        case .watchApp:
            return watchAppSource(entryType: entryType)
        case .tvApp:
            return tvAppSource(entryType: entryType)
        }
    }

    /// tvOS 入口：独立 SwiftUI App，只在 Apple TV 上运行，
    /// 用 AppleTVOS.sdk 编译（iOS SDK 编不了、iOS IPA
    /// 里也没有它）。
    private static func tvAppSource(
        entryType: String
    ) -> String {
        """
        import SwiftUI

        @main
        struct \(entryType)App: App {
            var body: some Scene {
                WindowGroup {
                    \(entryType)ContentView()
                }
            }
        }
        """
    }

    /// 电视界面：没有触摸，靠 Siri Remote 滑动/点按与
    /// 焦点引擎操作。按钮用 @FocusState 给默认焦点，
    /// 焦点落点靠系统卡片样式看得见；Play/Pause 键也能
    /// 计数，Menu/Back 是系统返回、不要拦截。字号按
    /// 十英尺距离放大，iPhone 界面不要原样搬过来。
    /// 数据只存本机演示：同 Bundle ID 不等于与 iPhone
    /// 自动同步，要同步走 iCloud/CloudKit 或服务器，
    /// 且 Apple TV 本地存储可能被系统清理。
    private static func tvContentSource(
        entryType: String, displayName: String
    ) -> String {
        let escapedName = ProjectTemplateFactory
            .escapedForSwiftString(displayName)
        return """
        import SwiftUI

        struct \(entryType)ContentView: View {
            @State private var count = 0
            @FocusState private var focusedField: Field?

            private enum Field: Hashable {
                case increment
                case reset
            }

            var body: some View {
                VStack(spacing: 40) {
                    Text("\(escapedName)")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                    Text("tvOS App · 用遥控器滑动移动焦点、"
                        + "点按确认")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("Count: \\(count)")
                        .font(.system(size: 80, weight: .bold))
                    HStack(spacing: 40) {
                        Button("+1") { count += 1 }
                            .focused($focusedField, equals: .increment)
                        Button("清零") { count = 0 }
                            .focused($focusedField, equals: .reset)
                    }
                    .buttonStyle(.card)
                    Text("Play/Pause 键也能 +1；Menu/Back 返回。"
                        + "计数只在本机，不与 iPhone 自动同步")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(80)
                .onAppear { focusedField = .increment }
                .onPlayPauseCommand { count += 1 }
            }
        }
        """
    }

    /// watchOS 入口：单 target SwiftUI App（watchOS 9 起
    /// Xcode 不再建 WatchKit 双 target）。连接管理器在
    /// 界面里以 @StateObject 持有，初始化即激活 WCSession。
    private static func watchAppSource(
        entryType: String
    ) -> String {
        """
        import SwiftUI

        @main
        struct \(entryType)App: App {
            var body: some Scene {
                WindowGroup {
                    \(entryType)ContentView()
                }
            }
        }
        """
    }

    /// 手表界面：计数 + 同步状态。点按钮本地 +1 并经
    /// WatchConnectivity 发给 iPhone；iPhone 发来的计数
    /// 由共享管理器收到后刷新这里。手表上没有配对/未装
    /// 配套 App 时状态行如实提示，不假装已同步。
    private static func watchContentSource(
        entryType: String, displayName: String
    ) -> String {
        let escapedName = ProjectTemplateFactory
            .escapedForSwiftString(displayName)
        return """
        import SwiftUI

        struct \(entryType)ContentView: View {
            @StateObject private var connectivity =
                WatchConnectivityManager()

            var body: some View {
                VStack(spacing: 8) {
                    Text("\(escapedName)")
                        .font(.headline)
                    Text("Count: \\(connectivity.counter)")
                        .font(.title3)
                        .fontWeight(.bold)
                    Button("+1 并同步到 iPhone") {
                        connectivity.incrementAndSend()
                    }
                    Text(connectivity.statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            }
        }
        """
    }

    /// iPhone 与手表共享的 WatchConnectivity 管理器：
    /// 同一份源码在 Xcode 里同时勾选两个 target。
    /// 两边都要激活 WCSession 才会通；同步用
    /// updateApplicationContext（只留最新一份、系统择机
    /// 后台送达，对方 App 下次打开时对齐）打底，对方
    /// 可达（isReachable）时再 sendMessage 即时送。
    /// iPhone 侧发送前查 isPaired / isWatchAppInstalled，
    /// 且 iOS 侧两个 session 失效回调是协议必填（多块
    /// 手表切换时重新激活），手表侧没有这两个回调。
    private static func watchConnectivityManagerSource() -> String {
        """
        import Combine
        import Foundation
        import WatchConnectivity

        /// 与另一台设备同步计数的连接管理器。
        /// App Group 共享容器是单设备的，跨不了 iPhone
        /// 与手表，跨设备传数据只能走 WatchConnectivity。
        final class WatchConnectivityManager: NSObject,
            ObservableObject {
            @Published private(set) var counter = 0
            @Published private(set) var statusText = "尚未连接"

            private let counterKey = "counter"

            override init() {
                super.init()
                activate()
            }

            func activate() {
                guard WCSession.isSupported() else {
                    statusText = "此设备不支持 WatchConnectivity"
                    return
                }
                let session = WCSession.default
                session.delegate = self
                session.activate()
            }

            func incrementAndSend() {
                counter += 1
                sendCounter()
            }

            func sendCounter() {
                let session = WCSession.default
                guard session.activationState == .activated else {
                    statusText = "会话未激活，计数只保存在本机"
                    return
                }
        #if os(iOS)
                guard session.isPaired else {
                    statusText = "没有配对的 Apple Watch"
                    return
                }
                guard session.isWatchAppInstalled else {
                    statusText = "手表上未安装配套 App"
                    return
                }
        #endif
                let payload: [String: Any] = [counterKey: counter]
                do {
                    // 只留最新一份，系统择机后台送达；
                    // 对方 App 没在运行时下次打开对齐。
                    try session.updateApplicationContext(payload)
                    statusText = "已排队同步到另一台设备"
                } catch {
                    statusText =
                        "同步失败：\\(error.localizedDescription)"
                }
                if session.isReachable {
                    // 对方可达时即时送；iPhone 发的即时
                    // 消息唤不醒未运行的手表 App。
                    session.sendMessage(
                        payload, replyHandler: nil
                    ) { [weak self] error in
                        DispatchQueue.main.async {
                            self?.statusText = "即时发送失败："
                                + error.localizedDescription
                        }
                    }
                }
            }

            private func apply(_ payload: [String: Any]) {
                guard let value = payload[counterKey] as? Int
                else { return }
                DispatchQueue.main.async {
                    self.counter = value
                    self.statusText = "已收到另一台设备的计数"
                }
            }
        }

        extension WatchConnectivityManager: WCSessionDelegate {
            func session(
                _ session: WCSession,
                activationDidCompleteWith activationState:
                    WCSessionActivationState,
                error: Error?
            ) {
                DispatchQueue.main.async {
                    if let error {
                        self.statusText = "连接失败："
                            + error.localizedDescription
                    } else if activationState == .activated {
                        self.statusText = "已连接"
                    } else {
                        self.statusText = "连接中"
                    }
                }
                apply(session.receivedApplicationContext)
            }

            func session(
                _ session: WCSession,
                didReceiveMessage message: [String: Any]
            ) {
                apply(message)
            }

            func session(
                _ session: WCSession,
                didReceiveApplicationContext
                    applicationContext: [String: Any]
            ) {
                apply(applicationContext)
            }

        #if os(iOS)
            // iOS 侧必填：切换配对手表时会话会失效，
            // 失效后重新激活才能连上新表。
            func sessionDidBecomeInactive(_ session: WCSession) {}

            func sessionDidDeactivate(_ session: WCSession) {
                session.activate()
            }
        #endif
        }
        """
    }

    /// App Clip 入口：独立 @main App。调用 URL 经
    /// NSUserActivityTypeBrowsingWeb 的 user activity 送达
    /// （二维码/NFC/链接都走这条），冷启动与已运行时
    /// onContinueUserActivity 都会收到。
    private static func appClipAppSource(
        entryType: String
    ) -> String {
        """
        import SwiftUI

        @main
        struct \(entryType)App: App {
            @State private var invocationURL: URL?

            var body: some Scene {
                WindowGroup {
                    \(entryType)ContentView(
                        invocationURL: invocationURL
                    )
                    .onContinueUserActivity(
                        NSUserActivityTypeBrowsingWeb
                    ) { activity in
                        invocationURL = activity.webpageURL
                    }
                }
            }
        }
        """
    }

    /// App Clip 界面：显示调用 URL 与其查询参数（调用方把
    /// 商品/桌号等上下文放查询参数里），并给「获取完整 App」
    /// 的 SKOverlay 入口。Clip 是临时体验，不要在这里放
    /// 必须长期保存的数据；要与完整 App 共享数据，给两边
    /// entitlements 加同一 App Group 后走共享容器。
    private static func appClipContentSource(
        entryType: String, displayName: String
    ) -> String {
        let escapedName = ProjectTemplateFactory
            .escapedForSwiftString(displayName)
        return """
        import StoreKit
        import SwiftUI
        import UIKit

        struct \(entryType)ContentView: View {
            let invocationURL: URL?

            private var queryItems: [URLQueryItem] {
                guard let invocationURL,
                      let components = URLComponents(
                          url: invocationURL,
                          resolvingAgainstBaseURL: false
                      ) else { return [] }
                return components.queryItems ?? []
            }

            var body: some View {
                VStack(spacing: 16) {
                    Image(systemName: "bolt.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text("\(escapedName)")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                    Text("App Clip 轻应用")
                        .foregroundStyle(.secondary)
                    if let invocationURL {
                        Text(invocationURL.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        Text("从二维码 / NFC / 链接打开时，"
                            + "调用 URL 会显示在这里")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    ForEach(queryItems, id: \\.name) { item in
                        Text("\\(item.name): \\(item.value ?? "")")
                            .font(.callout)
                    }
                    Button("获取完整 App") {
                        presentFullAppOverlay()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }

            /// SKOverlay 是系统提供的「获取完整 App」卡片；
            /// 完整 App 未上架时点了不会有下载，属正常。
            private func presentFullAppOverlay() {
                guard let scene = UIApplication.shared
                    .connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first(where: {
                        $0.activationState == .foregroundActive
                    }) else { return }
                let configuration = SKOverlay.AppClipConfiguration(
                    position: .bottom
                )
                let overlay = SKOverlay(configuration: configuration)
                overlay.present(in: scene)
            }
        }
        """
    }

    private static func widgetSource(
        entryType: String,
        bundleIdentifier: String,
        displayName: String
    ) -> String {
        // containerBackground 是 iOS 17+ 的 WidgetKit 要求，
        // 模板最低 iOS 16，所以按可用性分支，旧系统走 background。
        """
        import SwiftUI
        import WidgetKit

        struct \(entryType)Entry: TimelineEntry {
            let date: Date
            let counter: Int
        }

        struct \(entryType)Provider: TimelineProvider {
            func placeholder(
                in context: Context
            ) -> \(entryType)Entry {
                \(entryType)Entry(date: Date(), counter: 0)
            }

            func getSnapshot(
                in context: Context,
                completion: @escaping (\(entryType)Entry) -> Void
            ) {
                completion(currentEntry())
            }

            func getTimeline(
                in context: Context,
                completion: @escaping (
                    Timeline<\(entryType)Entry>
                ) -> Void
            ) {
                // 计数由主 App 写入 App Group 后调用
                // WidgetCenter.reloadAllTimelines() 刷新；
                // 这里再给一个 30 分钟后的兜底刷新点。
                let next = Date().addingTimeInterval(30 * 60)
                completion(Timeline(
                    entries: [currentEntry()],
                    policy: .after(next)
                ))
            }

            private func currentEntry() -> \(entryType)Entry {
                \(entryType)Entry(
                    date: Date(), counter: AppGroup.counter
                )
            }
        }

        struct \(entryType)EntryView: View {
            var entry: \(entryType)Provider.Entry

            var body: some View {
                VStack(spacing: 4) {
                    Text("\(displayName)")
                        .font(.headline)
                    Text("Count: \\(entry.counter)")
                        .font(.title2)
                        .fontWeight(.bold)
                }
                .widgetBackground()
            }
        }

        private extension View {
            @ViewBuilder
            func widgetBackground() -> some View {
                if #available(iOS 17.0, *) {
                    containerBackground(.fill.tertiary, for: .widget)
                } else {
                    background(Color(.systemBackground))
                }
            }
        }

        struct \(entryType): Widget {
            // kind 须与主 App 刷新时用的标识一致，发布后不要改。
            let kind: String = "\(bundleIdentifier)"

            var body: some WidgetConfiguration {
                StaticConfiguration(
                    kind: kind, provider: \(entryType)Provider()
                ) { entry in
                    \(entryType)EntryView(entry: entry)
                }
                .configurationDisplayName("\(displayName)")
                .description("Shows the shared counter.")
                .supportedFamilies([
                    .systemSmall, .systemMedium, .systemLarge,
                    .accessoryRectangular, .accessoryCircular,
                ])
            }
        }

        @main
        struct \(entryType)Bundle: WidgetBundle {
            var body: some Widget {
                \(entryType)()
            }
        }
        """
    }

    private static func shareSource(entryType: String) -> String {
        """
        import UIKit
        import UniformTypeIdentifiers

        /// 分享扩展入口：接收文本/网页链接，确认后存进
        /// App Group 共享容器，主 App 下次打开时读取。
        /// Info.plist 的激活规则只声明了文本与链接，
        /// 这里也只处理这两种，不声明做不到的类型。
        final class \(entryType)ViewController: UIViewController {
            private let textView = UITextView()
            private var sharedText = ""

            override func viewDidLoad() {
                super.viewDidLoad()
                view.backgroundColor = .systemBackground
                title = "Share"
                navigationItem.leftBarButtonItem = UIBarButtonItem(
                    barButtonSystemItem: .cancel,
                    target: self,
                    action: #selector(cancel)
                )
                navigationItem.rightBarButtonItem = UIBarButtonItem(
                    barButtonSystemItem: .save,
                    target: self,
                    action: #selector(save)
                )
                textView.font = .preferredFont(forTextStyle: .body)
                textView.translatesAutoresizingMaskIntoConstraints =
                    false
                view.addSubview(textView)
                NSLayoutConstraint.activate([
                    textView.topAnchor.constraint(
                        equalTo: view.safeAreaLayoutGuide.topAnchor
                    ),
                    textView.leadingAnchor.constraint(
                        equalTo: view.leadingAnchor, constant: 16
                    ),
                    textView.trailingAnchor.constraint(
                        equalTo: view.trailingAnchor, constant: -16
                    ),
                    textView.bottomAnchor.constraint(
                        equalTo: view.safeAreaLayoutGuide.bottomAnchor
                    ),
                ])
                loadSharedContent()
            }

            private func loadSharedContent() {
                let providers = (extensionContext?.inputItems
                    as? [NSExtensionItem])?
                    .flatMap { $0.attachments ?? [] } ?? []
                for provider in providers {
                    if provider.hasItemConformingToTypeIdentifier(
                        UTType.url.identifier
                    ) {
                        provider.loadItem(
                            forTypeIdentifier: UTType.url.identifier
                        ) { [weak self] item, _ in
                            let text = (item as? URL)?.absoluteString
                                ?? ""
                            DispatchQueue.main.async {
                                self?.show(text)
                            }
                        }
                        return
                    }
                    if provider.hasItemConformingToTypeIdentifier(
                        UTType.text.identifier
                    ) {
                        provider.loadItem(
                            forTypeIdentifier: UTType.text.identifier
                        ) { [weak self] item, _ in
                            let text = item as? String ?? ""
                            DispatchQueue.main.async {
                                self?.show(text)
                            }
                        }
                        return
                    }
                }
            }

            private func show(_ text: String) {
                sharedText = text
                textView.text = text
            }

            @objc private func save() {
                let text = textView.text ?? sharedText
                AppGroup.defaults?.set(
                    text, forKey: AppGroup.sharedTextKey
                )
                extensionContext?.completeRequest(
                    returningItems: nil, completionHandler: nil
                )
            }

            @objc private func cancel() {
                extensionContext?.cancelRequest(
                    withError: NSError(
                        domain: NSCocoaErrorDomain,
                        code: NSUserCancelledError
                    )
                )
            }
        }
        """
    }

    private static func notificationServiceSource(
        entryType: String
    ) -> String {
        """
        import UserNotifications

        /// 通知服务扩展：推送在展示前先经过这里，可改标题/正文、
        /// 下载附件。改完必须调用 contentHandler；超时前系统会
        /// 调 serviceExtensionTimeWillExpire，给最后一次机会。
        /// 推送的 aps 里须带 "mutable-content": 1 才会触发。
        final class \(entryType): UNNotificationServiceExtension {
            private var contentHandler: (
                (UNNotificationContent) -> Void
            )?
            private var bestAttemptContent:
                UNMutableNotificationContent?

            override func didReceive(
                _ request: UNNotificationRequest,
                withContentHandler contentHandler:
                    @escaping (UNNotificationContent) -> Void
            ) {
                self.contentHandler = contentHandler
                bestAttemptContent = request.content
                    .mutableCopy()
                    as? UNMutableNotificationContent
                guard let bestAttemptContent else {
                    contentHandler(request.content)
                    return
                }
                // 示例：读 App Group 里主 App 存的计数，
                // 拼到通知正文后面。真实业务在这里解密或
                // 下载附件，完成后同样调用 contentHandler。
                let counter = AppGroup.counter
                if counter > 0 {
                    bestAttemptContent.body += " (Count: \\(counter))"
                }
                contentHandler(bestAttemptContent)
            }

            override func serviceExtensionTimeWillExpire() {
                if let contentHandler, let bestAttemptContent {
                    contentHandler(bestAttemptContent)
                }
            }
        }
        """
    }

    // MARK: - Live Activity 生成源码

    /// 共享属性：宿主与扩展必须用同一份类型定义，ContentState
    /// 的字段增删要两边一起更新（系统按 Codable 传状态）。
    private static func activityAttributesSource(
        typeName: String, displayName: String
    ) -> String {
        let escapedName = ProjectTemplateFactory
            .escapedForSwiftString(
                displayName.isEmpty ? typeName : displayName
            )
        return """
        import ActivityKit
        import Foundation

        /// Live Activity 的静态属性 + 动态状态。
        /// 本文件在 Xcode 里要同时勾选主 App 与
        /// \(typeName)LiveActivity 扩展两个 target；
        /// 宿主 Info.plist 须有 NSSupportsLiveActivities=YES。
        @available(iOS 16.1, *)
        struct \(typeName)ActivityAttributes: ActivityAttributes {
            /// 活动进行中会变的部分：宿主每次 update 传一份新的。
            struct ContentState: Codable, Hashable {
                /// 当前状态文案，如「进行中」「已完成」。
                var status: String
                /// 进度 0...1（显示端会钳制，越界不崩）。
                var progress: Double
                /// 补充说明，如剩余时间/下一步。
                var detail: String
                var updatedAt: Date
            }

            /// 活动开始后不变的部分。
            var title: String

            static var sampleState: ContentState {
                ContentState(
                    status: "进行中",
                    progress: 0.5,
                    detail: "\(escapedName)",
                    updatedAt: Date()
                )
            }
        }
        """
    }

    /// 扩展入口：锁屏/横幅视图 + 灵动岛展开/紧凑/最小三态，
    /// 读的都是同一份 context.state。
    private static func liveActivitySource(
        typeName: String, entryType: String, displayName: String
    ) -> String {
        """
        import ActivityKit
        import SwiftUI
        import WidgetKit

        /// Live Activity 界面：锁屏/横幅一份，灵动岛三态
        /// （展开/紧凑/最小）各一份。灵动岛只在带灵动岛的
        /// iPhone 上出现，其余设备只走锁屏/横幅。
        /// 点按活动默认打开主 App；要深链到具体页面，
        /// 在宿主注册 URL scheme 后给锁屏视图加 .widgetURL。
        @available(iOS 16.1, *)
        struct \(entryType): Widget {
            var body: some WidgetConfiguration {
                ActivityConfiguration(
                    for: \(typeName)ActivityAttributes.self
                ) { context in
                    // 锁屏 / 横幅
                    HStack(spacing: 12) {
                        Image(systemName: "timer")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(context.attributes.title)
                                .font(.headline)
                            Text(context.state.status)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            ProgressView(
                                value: clamped(context.state.progress)
                            )
                            .tint(.orange)
                        }
                        Text(percentText(context.state.progress))
                            .font(.headline)
                            .monospacedDigit()
                    }
                    .padding()
                } dynamicIsland: { context in
                    DynamicIsland {
                        DynamicIslandExpandedRegion(.leading) {
                            Label(
                                context.attributes.title,
                                systemImage: "timer"
                            )
                            .font(.headline)
                            .foregroundStyle(.orange)
                        }
                        DynamicIslandExpandedRegion(.trailing) {
                            Text(percentText(context.state.progress))
                                .font(.headline)
                                .monospacedDigit()
                        }
                        DynamicIslandExpandedRegion(.center) {
                            Text(context.state.status)
                                .font(.subheadline)
                        }
                        DynamicIslandExpandedRegion(.bottom) {
                            VStack(spacing: 4) {
                                ProgressView(
                                    value: clamped(
                                        context.state.progress
                                    )
                                )
                                .tint(.orange)
                                if !context.state.detail.isEmpty {
                                    Text(context.state.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } compactLeading: {
                        Image(systemName: "timer")
                            .foregroundStyle(.orange)
                    } compactTrailing: {
                        Text(percentText(context.state.progress))
                            .monospacedDigit()
                    } minimal: {
                        Image(systemName: "timer")
                            .foregroundStyle(.orange)
                    }
                    .keylineTint(.orange)
                }
            }

            private func clamped(_ progress: Double) -> Double {
                min(max(progress, 0), 1)
            }

            private func percentText(_ progress: Double) -> String {
                "\\(Int((clamped(progress) * 100).rounded()))%"
            }
        }

        @main
        struct \(entryType)Bundle: WidgetBundle {
            var body: some Widget {
                \(entryType)()
            }
        }
        """
    }

    /// 宿主管理器：只进主 App target。开始/更新/结束都走
    /// ActivityKit 本机 API（pushType 为 nil，不接 APNs）。
    private static func liveActivityManagerSource(
        typeName: String, displayName: String
    ) -> String {
        let escapedName = ProjectTemplateFactory
            .escapedForSwiftString(
                displayName.isEmpty ? typeName : displayName
            )
        return """
        import ActivityKit
        import Combine
        import Foundation

        /// 宿主侧 Live Activity 管理器（只勾选主 App target）。
        /// 前提：Info.plist 有 NSSupportsLiveActivities=YES，
        /// 且用户在系统设置里允许本 App 的实时活动。
        /// 远程推送更新不在此模板内：要接 APNs 时 start 传
        /// pushType: .token 并把 activity.pushToken 上传服务器。
        @available(iOS 16.1, *)
        @MainActor
        final class \(typeName)LiveActivityManager: ObservableObject {
            @Published private(set) var isRunning = false
            @Published private(set) var statusText = "未开始"
            @Published private(set) var progress = 0.0

            private var activity:
                Activity<\(typeName)ActivityAttributes>?

            var areActivitiesEnabled: Bool {
                ActivityAuthorizationInfo().areActivitiesEnabled
            }

            func start() {
                guard areActivitiesEnabled else {
                    statusText = "系统未允许实时活动"
                        + "（设置里开启后再试）"
                    return
                }
                // 已有活动就更新它，不叠开第二个。
                if activity != nil {
                    update()
                    return
                }
                progress = 0
                let attributes = \(typeName)ActivityAttributes(
                    title: "\(escapedName)"
                )
                do {
                    if #available(iOS 16.2, *) {
                        activity = try Activity.request(
                            attributes: attributes,
                            content: ActivityContent(
                                state: currentState(status: "进行中"),
                                staleDate: Date()
                                    .addingTimeInterval(60 * 60)
                            ),
                            pushType: nil
                        )
                    } else {
                        activity = try Activity.request(
                            attributes: attributes,
                            contentState: currentState(
                                status: "进行中"
                            ),
                            pushType: nil
                        )
                    }
                    isRunning = true
                    statusText = "进行中"
                } catch {
                    statusText = "开始失败：\\(error.localizedDescription)"
                }
            }

            /// 示例更新：进度每次 +25%。真实业务把这里换成
            /// 你的状态变化，并按需要调更新频率（系统会限流，
            /// 频繁更新须开 FrequentUpdates 键，见 README）。
            func update() {
                guard let activity else {
                    statusText = "还没有进行中的活动"
                    return
                }
                progress = min(progress + 0.25, 1)
                let state = currentState(
                    status: progress >= 1 ? "已完成" : "进行中"
                )
                statusText = state.status
                Task {
                    if #available(iOS 16.2, *) {
                        await activity.update(
                            ActivityContent(
                                state: state,
                                staleDate: Date()
                                    .addingTimeInterval(60 * 60)
                            )
                        )
                    } else {
                        await activity.update(using: state)
                    }
                }
            }

            func end() {
                guard let activity else { return }
                let state = currentState(status: "已结束")
                self.activity = nil
                isRunning = false
                statusText = "已结束"
                Task {
                    if #available(iOS 16.2, *) {
                        await activity.end(
                            ActivityContent(
                                state: state, staleDate: nil
                            ),
                            dismissalPolicy: .default
                        )
                    } else {
                        await activity.end(
                            using: state, dismissalPolicy: .default
                        )
                    }
                }
            }

            private func currentState(
                status: String
            ) -> \(typeName)ActivityAttributes.ContentState {
                \(typeName)ActivityAttributes.ContentState(
                    status: status,
                    progress: progress,
                    detail: "\(escapedName)",
                    updatedAt: Date()
                )
            }
        }
        """
    }
}

import Foundation

// MARK: - visionOS 适配模板
//
// 原生 visionOS App 不是 App Extension，也不需要像
// watchOS 那样必然另建 target：在 Xcode 里给同一个
// SwiftUI App target 的 Supported Destinations 添加
// Apple Vision（原生目的地，不是 Designed for iPad），
// 同一份源码就多编一个 visionOS 切片（XROS.sdk，
// arm64-apple-xros…），与 iOS 版共用同一个 Bundle ID
// （通用购买）。界面仍是 WindowGroup 窗口，另可加
// ImmersiveSpace 沉浸空间与 RealityKit 3D 内容；
// visionOS 专属 API 必须用 #if os(visionOS) 隔开，
// 否则 iOS 切片编译直接报错。也可以另建独立 visionOS
// target（界面与 iOS 分叉时），那时把 VisionOS/ 下
// 源码勾选进那个 target 即可，模板默认走同一 target。
//
// 所以模板不生成新 target 的 Info.plist / Bundle ID，
// 而是给宿主 target 加三份文件：
//
//   VisionOS/VisionOSSupport.swift
//       平台判断（#if os(visionOS)）+ 沉浸空间 id +
//       指针/注视悬停适配。它是宿主源码，参与
//       MiniXcode 的 iOS 编译，visionOS 分支在 iOS
//       编译时不取，不影响 iOS 版。
//   VisionOS/VisionOSImmersiveSpace.swift
//       整文件 #if os(visionOS)：ImmersiveSpace 场景
//       + RealityView 示例球体。iOS 编译时整文件为空；
//       在 Xcode 添加 Apple Vision 目的地后，把
//       VisionOSImmersiveScene() 加进 @main App 的
//       body（新建模板已加好，给现有项目添加时须手动
//       加这一行，说明与控制台都会明说）。
//   VisionOS/VisionOSSetup.md
//       在 Mac 上用 Xcode 添加 Apple Vision 目的地
//       的步骤、构建设置、模拟器/真机与分发说明。
//
// 诚实边界（界面日志、项目 README 与构建日志都明说）：
// - MiniXcode 在 iOS 沙盒里运行，槽位只有 iPhoneOS.sdk，
//   没有 XROS.sdk / XRSimulator.sdk、不能编 visionOS
//   切片、不能在本机运行或调试 visionOS 版（也没有
//   Vision Pro 模拟器）；它构建的 IPA 始终只有 iOS 版，
//   不含 visionOS 版。visionOS 版必须在 Mac 上用 Xcode
//   添加 Apple Vision 目的地后构建、签名，模拟器还须
//   Apple 芯片 Mac 并下载 visionOS 平台组件。
// - 「Designed for iPad」兼容模式是另一回事：未改动的
//   iOS 版原样在 Vision Pro 的窗口里运行，不经 visionOS
//   SDK 编译、拿不到沉浸空间/RealityKit/原生玻璃与
//   ornament，不等于已适配 visionOS；模板与说明里不把
//   两者混为一谈（兼容版在 App Store Connect 还可退出）。
// - 部分 iOS API 在 visionOS 下不可用或行为不同
//   （无屏幕方向/尺寸概念、摄像头与注视点数据拿不到、
//   手部追踪/ARKit 须用户授权、部分能力须 entitlement），
//   适配代码要用 #if os(visionOS) 或可用性判断隔开，
//   逐项在 visionOS 模拟器/真机实测，不能只靠 iOS 版
//   跑通就宣称 visionOS 版可用。visionOS 图标是分层
//   图标，MiniXcode 资源目录只有 iPhone/iPad 槽位，
//   须在 Xcode 里另行补齐。

/// 一套 visionOS 适配模板的完整计划：文件 + 诚实说明。
public struct VisionOSTemplatePlan: Equatable, Sendable {
    public var files: [ExtensionTemplateFile]
    /// 生成后打开给用户看的适配源码路径。
    public var mainSourcePath: String
    /// 沉浸空间场景源码路径（整文件 #if os(visionOS)）。
    public var immersiveSpacePath: String
    /// Xcode 添加目的地步骤说明路径。
    public var setupGuidePath: String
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

public enum VisionOSTemplateFactory {
    public static let supportSourcePath =
        "VisionOS/VisionOSSupport.swift"
    public static let immersiveSpacePath =
        "VisionOS/VisionOSImmersiveSpace.swift"
    public static let setupGuidePath =
        "VisionOS/VisionOSSetup.md"

    /// Xcode 里添加 Apple Vision 原生目的地后应有的
    /// 构建设置（说明文档与测试共用同一份，不各写一份
    /// 漂移）。模板源码只用 visionOS 1.0 的 API
    /// （WindowGroup / ImmersiveSpace / RealityView /
    /// hoverEffect），故最低版本写 1.0；Xcode 默认给的
    /// 更高时不要手写调低到用到的 API 以下。
    public static let xcodeBuildSettings: [(key: String, value: String)] = [
        // iOS 切片与 visionOS 切片同 target 共存；
        // xros/xrsimulator 是 visionOS SDK 的内部名。
        ("SUPPORTED_PLATFORMS",
         "iphoneos iphonesimulator xros xrsimulator"),
        // 1=iPhone、2=iPad、7=Apple Vision。
        ("TARGETED_DEVICE_FAMILY", "1,2,7"),
        ("XROS_DEPLOYMENT_TARGET", "1.0"),
        // 原生 visionOS 目的地与 Designed for iPad
        // 兼容模式二选一：加了原生目的地这里为 NO，
        // 只走兼容模式时才是 YES。
        ("SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD", "NO"),
    ]

    public static var buildSettingsSnippet: String {
        xcodeBuildSettings
            .map { "\($0.key) = \($0.value)" }
            .joined(separator: "\n")
    }

    public static func makePlan(
        projectName: String,
        hostBundleIdentifier: String
    ) -> VisionOSTemplatePlan {
        let displayName = projectName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHost = hostBundleIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hostBundleID = InfoPlistDocument.isValidBundleIdentifier(
            trimmedHost
        ) ? trimmedHost
            : ProjectTemplateFactory.defaultBundleIdentifier(
                for: projectName
            )
        return VisionOSTemplatePlan(
            files: [
                ExtensionTemplateFile(
                    relativePath: supportSourcePath,
                    content: supportSource()
                ),
                ExtensionTemplateFile(
                    relativePath: immersiveSpacePath,
                    content: immersiveSpaceSource()
                ),
                ExtensionTemplateFile(
                    relativePath: setupGuidePath,
                    content: setupGuide(
                        displayName: displayName.isEmpty
                            ? "App" : displayName,
                        hostBundleIdentifier: hostBundleID
                    )
                ),
            ],
            mainSourcePath: supportSourcePath,
            immersiveSpacePath: immersiveSpacePath,
            setupGuidePath: setupGuidePath,
            notes: [
                "原生 visionOS 不是扩展、也不必另建 target："
                    + "在 Xcode 给同一 target 添加 Apple Vision"
                    + " 目的地后，与 iOS 版共用同一份源码与"
                    + " Bundle ID（\(hostBundleID)）；"
                    + "\(supportSourcePath) 与"
                    + " \(immersiveSpacePath) 是宿主源码，"
                    + "参与 iOS 编译、visionOS 分支在 iOS"
                    + " 编译时不取。给现有项目添加后，还须把"
                    + " VisionOSImmersiveScene() 手动加进"
                    + " @main App 的 body，沉浸空间才存在。",
                "MiniXcode 只能构建 iOS 版 IPA：本机没有"
                    + " XROS.sdk、不能编 visionOS 切片，也"
                    + "不能在本机运行/调试 visionOS 版，IPA"
                    + " 里不含 visionOS 版。visionOS 版须在"
                    + " Mac 上用 Xcode 按 \(setupGuidePath)"
                    + " 添加 Apple Vision 目的地构建签名；"
                    + "模拟器须 Apple 芯片 Mac 并下载"
                    + " visionOS 平台组件。",
                "「Designed for iPad」是未改动的 iOS 版"
                    + "原样在 Vision Pro 窗口里运行的兼容"
                    + "模式，不是原生 visionOS，不等于已适配"
                    + "（无沉浸空间/RealityKit/原生玻璃）；"
                    + "原生目的地与兼容模式二选一"
                    + "（SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD"
                    + " 原生为 NO、兼容为 YES）。",
                "部分 iOS API 在 visionOS 下不可用或行为"
                    + "不同（无方向/屏幕尺寸、拿不到摄像头与"
                    + "注视点、手部追踪/ARKit 须授权），须用"
                    + " #if os(visionOS) 隔开并在模拟器/真机"
                    + "逐项实测；visionOS 分层图标 MiniXcode"
                    + " 资源目录没有，须在 Xcode 里补齐。",
            ]
        )
    }

    /// 项目里是否已有 visionOS 适配代码：模板的适配
    /// 源码在即算；否则任一 Swift 源码（遮罩注释/
    /// 字符串后）含 os(visionOS) 条件编译即算，导入的
    /// Xcode 工程同样认得出；注释/字符串里提一句不算。
    /// 优先返回适配源码本身——新建模板的 App/ContentView
    /// 也带 #if os(visionOS)，不能抢在它前面被打开。
    public static func existingSupportPath(
        in files: [ProjectFile]
    ) -> String? {
        if files.contains(where: {
            $0.relativePath == supportSourcePath
        }) {
            return supportSourcePath
        }
        return files
            .filter {
                $0.relativePath.lowercased().hasSuffix(".swift")
            }
            .sorted { $0.relativePath < $1.relativePath }
            .first {
                SwiftSourceMask.mask($0.content)
                    .contains("os(visionOS)")
            }?
            .relativePath
    }

    public static func isInstalled(in files: [ProjectFile]) -> Bool {
        existingSupportPath(in: files) != nil
    }

    /// 给现有项目添加时的落盘计划：已有任一同路径文件就
    /// 跳过该份并说明（不覆盖用户改动），其余照常添加。
    public static func filesToAdd(
        plan: VisionOSTemplatePlan,
        existingPaths: Set<String>
    ) -> (
        files: [ExtensionTemplateFile],
        skippedNotes: [String]
    ) {
        var files: [ExtensionTemplateFile] = []
        var skippedNotes: [String] = []
        for file in plan.files {
            if existingPaths.contains(file.relativePath) {
                skippedNotes.append(
                    "\(file.relativePath) 已存在，未覆盖。"
                )
                continue
            }
            files.append(file)
        }
        return (files, skippedNotes)
    }

    // MARK: - 文件内容

    private static func supportSource() -> String {
        """
        import Foundation
        import SwiftUI

        /// visionOS 平台判断与空间适配。
        ///
        /// 原生 visionOS 与 iOS 共用同一个 target：这份
        /// 文件在两个目的地都会编译，靠
        /// `#if os(visionOS)` 分开只在 visionOS 上
        /// 成立的代码（ImmersiveSpace、RealityKit、
        /// ornament、glassBackgroundEffect 等）。
        /// 不要用运行时判断代替编译期判断去调用
        /// visionOS 专属 API，iOS 编译时会直接报错。
        enum VisionOSSupport {
            /// 沉浸空间场景的 id，打开/关闭与场景声明
            /// 两边共用这一份，不要各写一个字符串。
            static let immersiveSpaceID = "VisionOSImmersiveSpace"

            /// 编译期判断：当前切片是不是 visionOS。
            static var isVisionOS: Bool {
                #if os(visionOS)
                return true
                #else
                return false
                #endif
            }

            static var platformName: String {
                isVisionOS
                    ? "visionOS (Apple Vision Pro)"
                    : "iOS / iPadOS"
            }
        }

        extension View {
            /// visionOS 上注视 + 捏合前的悬停高亮；
            /// iOS 上原样返回。触摸界面搬到空间里后，
            /// 按钮/行这类可点元素加上它才有注视反馈。
            func visionOSHoverEffect() -> some View {
                #if os(visionOS)
                return AnyView(hoverEffect(.highlight))
                #else
                return AnyView(self)
                #endif
            }
        }
        """
    }

    private static func immersiveSpaceSource() -> String {
        """
        // 整文件只在 visionOS 切片编译：iOS 编译时为空，
        // 不影响 iOS 版。在 Xcode 添加 Apple Vision
        // 目的地后，把 VisionOSImmersiveScene() 加进
        // @main App 的 body（与 WindowGroup 并列），
        // 再从窗口里用 openImmersiveSpace 打开它；
        // 不加这一行，沉浸空间不存在、打开会失败。
        #if os(visionOS)
        import RealityKit
        import SwiftUI

        struct VisionOSImmersiveScene: Scene {
            var body: some Scene {
                ImmersiveSpace(
                    id: VisionOSSupport.immersiveSpaceID
                ) {
                    VisionOSImmersiveView()
                }
                // mixed：透视保留，3D 内容叠在真实房间里；
                // progressive/full 会逐步/完全遮住环境，
                // 按体验需要再改，不要默认全沉浸。
                .immersionStyle(
                    selection: .constant(.mixed), in: .mixed
                )
            }
        }

        struct VisionOSImmersiveView: View {
            var body: some View {
                RealityView { content in
                    // 示例球体：用户前方 1.5 米、高 1.5 米。
                    // 换成自己的 RealityKit 实体/USDZ 模型；
                    // 要能被注视捏合选中，实体还须加
                    // CollisionComponent 与
                    // InputTargetComponent，光有模型不够。
                    let sphere = ModelEntity(
                        mesh: .generateSphere(radius: 0.15),
                        materials: [
                            SimpleMaterial(
                                color: .systemBlue,
                                isMetallic: false
                            )
                        ]
                    )
                    sphere.position = [0, 1.5, -1.5]
                    content.add(sphere)
                }
            }
        }
        #endif
        """
    }

    private static func setupGuide(
        displayName: String,
        hostBundleIdentifier: String
    ) -> String {
        """
        # \(displayName) 的 visionOS 开启说明

        原生 visionOS 不必另建 target：给同一个 SwiftUI
        App target 添加 Apple Vision 目的地，同一份源码
        多编一个 visionOS 切片，与 iOS 版共用 Bundle ID
        `\(hostBundleIdentifier)`（通用购买）。界面与
        iOS 分叉很大时也可以另建独立 visionOS target，
        把 `VisionOS/` 下源码勾选进那个 target。

        ## 在 Mac 上用 Xcode 开启

        1. 准备 Apple 芯片 Mac 与带 visionOS SDK 的
           Xcode；在 Xcode Settings → Components 下载
           visionOS 平台（模拟器运行时），Intel Mac
           跑不了 visionOS 模拟器。
        2. 把项目源码放进 Xcode 工程（与 MiniXcode 里
           同一份文件，`VisionOS/` 两份 Swift 勾选
           App target）。
        3. 选中 App target → General → Supported
           Destinations，点 + 添加 Apple Vision →
           Apple Vision（原生目的地；Designed for
           iPad 是兼容模式，见下）。Xcode 会写入构建
           设置，核对为：

        ```
        \(buildSettingsSnippet)
        ```

           `TARGETED_DEVICE_FAMILY` 的 7 是 Apple
           Vision；`XROS_DEPLOYMENT_TARGET` 模板源码
           只用 visionOS 1.0 API，Xcode 默认给的更高
           时按 Xcode 的值，不要手写调低到用到的 API
           以下。
        4. 把沉浸空间场景加进 @main App 的 body
           （新建模板已加好；给现有项目添加时手动加）：

        ```swift
        var body: some Scene {
            WindowGroup {
                ContentView()
            }
            #if os(visionOS)
            VisionOSImmersiveScene()
            #endif
        }
        ```

        5. 在资源目录里补 visionOS 分层 App 图标
           （MiniXcode 只有 iPhone/iPad 图标位，iOS 图标
           不能替代）；检查 Info.plist 里方向等 iOS
           专属键在 visionOS 下的取舍。
        6. 目的地选 Apple Vision Pro 模拟器（或已配对
           的 Vision Pro 真机）运行实测：窗口尺寸与
           玻璃背景、ornament、注视悬停与捏合、沉浸
           空间打开/关闭，以及 iOS 专属 API 在
           visionOS 下的可用性（用 `#if os(visionOS)`
           隔开）。模拟器测不了真实手部追踪与环境
           透视效果，相关功能须真机实测。

        ## 分发

        - 同一 Bundle ID 可与 iOS 版共用一条 App Store
          记录（通用购买）；发布原生 visionOS 版后，
          Vision Pro 上以原生版替代兼容版。
        - 只走兼容模式（不加原生目的地、
          `SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD = YES`）
          时 iOS 版会原样出现在 Vision Pro 商店，
          可在 App Store Connect 选择退出；兼容版没有
          沉浸空间、RealityKit 与原生玻璃，不等于
          已适配 visionOS。

        ## 诚实边界

        - MiniXcode 只能构建 iOS 版 IPA，不含 visionOS
          版，也不能在本机运行/调试 visionOS 版；
          visionOS 版的构建、签名与实测都在 Mac 上
          用 Xcode 完成。
        - 「Designed for iPad」是未改动的 iOS 版原样
          在 Vision Pro 窗口里运行，不是原生
          visionOS；两者在 Supported Destinations 里
          二选一，不要把兼容版宣传成已适配。
        - 部分 iOS API 在 visionOS 下不可用或行为不同
          （无方向/屏幕尺寸概念、拿不到摄像头画面与
          注视点、手部追踪/ARKit 须用户授权、部分
          能力须另行申请 entitlement），iOS 版跑通
          不代表 visionOS 版可用，须逐项实测。
        """
    }
}

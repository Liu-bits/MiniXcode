import Foundation

// MARK: - macOS Catalyst 适配模板
//
// Mac Catalyst 不是独立 target，也不是 App Extension：它是
// 同一个 iOS App target 多开一个 Mac 目的地
// （Xcode 里 target 的 General 页勾选 Mac，构建设置
// SUPPORTS_MACCATALYST=YES），同一份 UIKit/SwiftUI 源码
// 用 Mac Catalyst SDK 编成 macabi 切片
// （如 arm64-apple-ios16.0-macabi），在 macOS 上以原生
// Mac App 形态运行。默认与 iOS 版共用同一个 Bundle ID
// （DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER=YES 时
// 才派生 maccatalyst. 前缀的 ID）。
//
// 所以模板不生成新 target 的 Info.plist / Bundle ID，
// 而是给宿主 target 加三份文件：
//
//   MacCatalyst/MacCatalystSupport.swift
//       平台判断（#if targetEnvironment(macCatalyst) +
//       ProcessInfo.isMacCatalystApp）与指针悬停适配。
//       它是宿主源码，参与 MiniXcode 的 iOS 编译，
//       Catalyst 分支在 iOS 编译时不取，不影响 iOS 版。
//   MacCatalyst/MacCatalystSetup.md
//       在 Mac 上用 Xcode 开启 Mac 目的地的步骤、构建
//       设置、沙盒/签名/公证与不可用 API 说明。
//   MacCatalyst/Catalyst.entitlements.example
//       Mac 沙盒 entitlements 示例（app-sandbox）。
//       后缀 .example 是故意的：它不是当前 iOS target 的
//       entitlements，不会被 MiniXcode 当宿主能力嵌入
//       iOS 签名；在 Xcode 里合并进 target 的
//       entitlements 文件后才生效。
//
// 诚实边界（界面日志、项目 README 与构建日志都明说）：
// - MiniXcode 在 iOS 沙盒里运行，槽位只有 iPhoneOS.sdk，
//   没有 Mac Catalyst SDK、不能编 macabi 切片、不能在
//   本机运行或调试 Mac 版；它构建的 IPA 始终只有 iOS 版，
//   不含 Mac 版。Mac 版必须在 Mac 上用 Xcode 开启 Mac
//   目的地后构建、签名（Mac App Store 还须沙盒；
//   站外分发须 Developer ID 签名 + 公证）。
// - 「Mac（Designed for iPad）」是另一回事：Apple 芯片
//   Mac 原样运行 iPad 版，不经 Catalyst 编译、不等于
//   已适配 Mac；模板与说明里不把两者混为一谈。
// - 部分 iOS API 在 Catalyst 下不可用或行为不同
//   （如某些传感器、后台模式、文件访问走沙盒），
//   适配代码要用 #if targetEnvironment(macCatalyst)
//   或可用性判断隔开，逐项在 Mac 上实测，不能只靠
//   iOS 版跑通就宣称 Mac 版可用。

/// 一套 Catalyst 适配模板的完整计划：文件 + 诚实说明。
public struct MacCatalystTemplatePlan: Equatable, Sendable {
    public var files: [ExtensionTemplateFile]
    /// 生成后打开给用户看的适配源码路径。
    public var mainSourcePath: String
    /// Xcode 开启步骤说明路径。
    public var setupGuidePath: String
    /// 沙盒 entitlements 示例路径（.example，不直接生效）。
    public var entitlementsExamplePath: String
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

public enum MacCatalystTemplateFactory {
    public static let supportSourcePath =
        "MacCatalyst/MacCatalystSupport.swift"
    public static let setupGuidePath =
        "MacCatalyst/MacCatalystSetup.md"
    public static let entitlementsExamplePath =
        "MacCatalyst/Catalyst.entitlements.example"

    /// Xcode 里开启 Mac 目的地后应有的构建设置
    /// （说明文档与测试共用同一份，不各写一份漂移）。
    public static let xcodeBuildSettings: [(key: String, value: String)] = [
        ("SUPPORTS_MACCATALYST", "YES"),
        // iOS 16 部署目标对应的 Catalyst 最低 macOS。
        ("MACOSX_DEPLOYMENT_TARGET", "13.0"),
        // 与 iOS 版共用同一 Bundle ID；改 YES 则派生
        // maccatalyst. 前缀的独立 ID，须另行注册 App ID。
        ("DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER", "NO"),
    ]

    public static var buildSettingsSnippet: String {
        xcodeBuildSettings
            .map { "\($0.key) = \($0.value)" }
            .joined(separator: "\n")
    }

    public static func makePlan(
        projectName: String,
        hostBundleIdentifier: String
    ) -> MacCatalystTemplatePlan {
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
        return MacCatalystTemplatePlan(
            files: [
                ExtensionTemplateFile(
                    relativePath: supportSourcePath,
                    content: supportSource()
                ),
                ExtensionTemplateFile(
                    relativePath: setupGuidePath,
                    content: setupGuide(
                        displayName: displayName.isEmpty
                            ? "App" : displayName,
                        hostBundleIdentifier: hostBundleID
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: entitlementsExamplePath,
                    content: entitlementsExample()
                ),
            ],
            mainSourcePath: supportSourcePath,
            setupGuidePath: setupGuidePath,
            entitlementsExamplePath: entitlementsExamplePath,
            notes: [
                "Mac Catalyst 不是独立 target：它与 iOS 版"
                    + "共用同一个 target 与 Bundle ID"
                    + "（\(hostBundleID)），"
                    + "\(supportSourcePath) 是宿主源码，"
                    + "参与 iOS 编译、Catalyst 分支在 iOS"
                    + " 编译时不取。",
                "MiniXcode 只能构建 iOS 版 IPA：本机没有"
                    + " Mac Catalyst SDK、不能编 macabi 切片，"
                    + "也不能在本机运行/调试 Mac 版，IPA 里"
                    + "不含 Mac 版。Mac 版须在 Mac 上用 Xcode"
                    + " 按 \(setupGuidePath) 开启 Mac 目的地"
                    + "（SUPPORTS_MACCATALYST=YES）后构建签名。",
                "\(entitlementsExamplePath) 只是沙盒示例"
                    + "（.example 后缀，不嵌入 iOS 签名、"
                    + "不直接生效）；在 Xcode 里合并进 target"
                    + " 的 entitlements 后，Mac 版才带"
                    + " app-sandbox。Mac App Store 必须沙盒，"
                    + "站外分发还须 Developer ID 签名 + 公证。",
                "「Mac（Designed for iPad）」是 Apple 芯片"
                    + " Mac 原样运行 iPad 版，不是 Catalyst，"
                    + "不等于已适配 Mac；部分 iOS API 在"
                    + " Catalyst 下不可用，须用"
                    + " #if targetEnvironment(macCatalyst)"
                    + " 隔开并在 Mac 上逐项实测。",
            ]
        )
    }

    /// 项目里是否已有 Catalyst 适配代码：任一 Swift 源码
    /// （遮罩注释/字符串后）含 targetEnvironment(macCatalyst)
    /// 条件编译即算，导入的 Xcode 工程同样认得出；
    /// 注释/字符串里提一句不算。
    public static func existingSupportPath(
        in files: [ProjectFile]
    ) -> String? {
        files
            .filter {
                $0.relativePath.lowercased().hasSuffix(".swift")
            }
            .sorted { $0.relativePath < $1.relativePath }
            .first {
                SwiftSourceMask.mask($0.content)
                    .contains("targetEnvironment(macCatalyst)")
            }?
            .relativePath
    }

    public static func isInstalled(in files: [ProjectFile]) -> Bool {
        existingSupportPath(in: files) != nil
    }

    /// 给现有项目添加时的落盘计划：已有任一同路径文件就
    /// 跳过该份并说明（不覆盖用户改动），其余照常添加。
    public static func filesToAdd(
        plan: MacCatalystTemplatePlan,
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

        /// Mac Catalyst 平台判断与指针适配。
        ///
        /// Catalyst 与 iOS 共用同一个 target：这份文件在
        /// iOS 与 Mac 两个目的地都会编译，靠
        /// `#if targetEnvironment(macCatalyst)` 分开
        /// 只在 Mac 上成立的代码。不要用
        /// `UIDevice.current.userInterfaceIdiom == .mac`
        /// 代替编译期判断去调用 Catalyst 专属 API，
        /// iOS 编译时会直接报错。
        enum MacCatalystSupport {
            /// 编译期判断：当前切片是不是 Mac Catalyst。
            static var isMacCatalyst: Bool {
                #if targetEnvironment(macCatalyst)
                return true
                #else
                return false
                #endif
            }

            /// 运行时判断：进程是不是以 Catalyst App 运行。
            /// Apple 芯片 Mac 上「Designed for iPad」原样
            /// 运行 iPad 版时这里为 false——那不是 Catalyst。
            static var isRunningAsMacCatalystApp: Bool {
                ProcessInfo.processInfo.isMacCatalystApp
            }

            static var platformName: String {
                isMacCatalyst
                    ? "macOS (Mac Catalyst)" : "iOS / iPadOS"
            }
        }

        extension View {
            /// Mac 上指针悬停高亮；iOS 上原样返回。
            /// 触摸界面搬到 Mac 后，按钮/行这类可点元素
            /// 加上它才有鼠标反馈。
            func macCatalystPointerHover() -> some View {
                #if targetEnvironment(macCatalyst)
                return AnyView(hoverEffect(.highlight))
                #else
                return AnyView(self)
                #endif
            }
        }
        """
    }

    private static func entitlementsExample() -> String {
        // 只写沙盒本身，不预开文件/网络等权限：需要哪项
        // 在 Xcode 的 Signing & Capabilities 里逐项开，
        // 多开的权限审核时要逐项说明用途。
        EntitlementsDocument(values: [
            "com.apple.security.app-sandbox": .bool(true),
        ]).serialized()
    }

    private static func setupGuide(
        displayName: String,
        hostBundleIdentifier: String
    ) -> String {
        """
        # \(displayName) 的 Mac Catalyst 开启说明

        Mac Catalyst 不是独立 target：它给同一个 iOS App
        target 多开一个 Mac 目的地，同一份 SwiftUI/UIKit
        源码编成 Mac App。默认与 iOS 版共用 Bundle ID
        `\(hostBundleIdentifier)`。

        ## 在 Mac 上用 Xcode 开启

        1. 把项目源码放进 Xcode 工程（与 MiniXcode 里同一份
           文件，`MacCatalyst/MacCatalystSupport.swift`
           勾选 App target）。
        2. 选中 App target → General → Supported
           Destinations，点 + 添加 Mac（Mac Catalyst）。
           Xcode 会写入构建设置，核对为：

        ```
        \(buildSettingsSnippet)
        ```

           `MACOSX_DEPLOYMENT_TARGET` 与 iOS 16 部署目标
           对应（macOS 13）；项目最低 iOS 更高时按 Xcode
           给的值，不要手写更低。
        3. Signing & Capabilities 里开启 App Sandbox
           （或把 `Catalyst.entitlements.example` 的键合并
           进 target 的 .entitlements 文件；.example 本身
           不生效）。文件/网络等权限按需逐项开。
        4. 目的地选 My Mac (Mac Catalyst) 运行实测：
           窗口缩放、菜单栏、键盘快捷键、指针悬停、
           右键菜单、拖放，以及 iOS 专属 API 在 Catalyst
           下的可用性（用
           `#if targetEnvironment(macCatalyst)` 隔开）。

        ## 分发

        - Mac App Store：必须沙盒，同一 Bundle ID 可与
          iOS 版共用一条 App Store 记录（通用购买）。
        - 站外分发：Developer ID 签名 + 公证（notarization）
          后才能在别人 Mac 上正常打开。
        - 改 `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER`
          为 YES 会派生 `maccatalyst.` 前缀的独立 Bundle ID，
          须另行注册 App ID 与描述文件，一般不需要。

        ## 诚实边界

        - MiniXcode 只能构建 iOS 版 IPA，不含 Mac 版，
          也不能在本机运行/调试 Mac 版；Mac 版的构建、
          签名与实测都在 Mac 上用 Xcode 完成。
        - 「Mac（Designed for iPad）」是 Apple 芯片 Mac
          原样运行 iPad 版，不是 Catalyst，不等于已适配
          Mac（无菜单栏/窗口/指针适配）。
        - 部分 iOS API 在 Catalyst 下不可用或行为不同，
          iOS 版跑通不代表 Mac 版可用，须逐项实测。
        """
    }
}

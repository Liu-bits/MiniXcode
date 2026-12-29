import Combine
import Foundation
import SwiftUI

// MARK: - 外观主题

/// 外观主题：跟随系统 / 浅色 / 深色。
/// 应用方式是根视图 `preferredColorScheme`，编辑器与语法色都是动态色，
/// 会随之切换，不需要第二套配色表。
public enum MXAppearance: String, Codable, CaseIterable, Equatable, Sendable {
    case system
    case light
    case dark

    /// nil 表示跟随系统。
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - 界面语言

/// 界面语言：跟随系统 / 简体中文 / English。
///
/// 诚实边界：MiniXcode 现有页面文案大多是写死的中文，完整本地化还没做完。
/// 本设置真实生效的范围：
/// - 新页面（构建/诊断/日志/产物、设置）文案经 `MXStrings` 即时切换；
/// - `Locale` 环境（日期/数字格式）即时切换；
/// - `AppleLanguages` 写入 UserDefaults，重启后系统按
///   CFBundleLocalizations（en / zh-Hans）选语言包。
/// 不假装一键把全部旧页面变英文。
public enum MXLanguage: String, Codable, CaseIterable, Equatable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    /// 实际使用的语言标识；跟随系统时按系统首选语言落到 zh-Hans / en。
    public var resolvedIdentifier: String {
        switch self {
        case .simplifiedChinese: return "zh-Hans"
        case .english: return "en"
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.hasPrefix("zh") ? "zh-Hans" : "en"
        }
    }

    public var isChinese: Bool { resolvedIdentifier.hasPrefix("zh") }

    public var locale: Locale { Locale(identifier: resolvedIdentifier) }
}

/// 新页面的双语文案入口：`s.t("构建", "Build")`。
public struct MXStrings: Equatable, Sendable {
    public let language: MXLanguage

    public init(_ language: MXLanguage) {
        self.language = language
    }

    public func t(_ chinese: String, _ english: String) -> String {
        language.isChinese ? chinese : english
    }
}

// MARK: - 设置存储

/// 全局设置：主题 / 语言 / 编辑器字号 / 代码格式化选项 /
/// Lint 检查选项 / 首次引导完成版本。
/// UserDefaults 持久化，App 持有并经 environmentObject 注入，
/// 视图只观察。
public final class AppSettings: ObservableObject {
    public static let editorFontSizeRange: ClosedRange<Double> = 11...20
    public static let defaultEditorFontSize: Double = 13

    private enum Key {
        static let appearance = "mx.settings.appearance"
        static let language = "mx.settings.language"
        static let editorFontSize = "mx.settings.editorFontSize"
        static let onboardingCompletedVersion =
            "mx.settings.onboardingCompletedVersion"
        static let formatIndentStyle = "mx.settings.format.indentStyle"
        static let formatTrimTrailing =
            "mx.settings.format.trimTrailingWhitespace"
        static let formatCollapseBlankLines =
            "mx.settings.format.collapseBlankLines"
        static let formatEnsureFinalNewline =
            "mx.settings.format.ensureFinalNewline"
        static let lintDisabledRules =
            "mx.settings.lint.disabledRules"
        static let lintLineLength = "mx.settings.lint.lineLength"
    }

    /// 已完成的首次引导版本（0 = 从未完成）。与
    /// `MXOnboarding.currentVersion` 比较决定是否弹引导；
    /// 跳过与看完都算完成，不反复打扰。
    @Published public var onboardingCompletedVersion: Int {
        didSet {
            defaults.set(
                onboardingCompletedVersion,
                forKey: Key.onboardingCompletedVersion
            )
        }
    }

    private let defaults: UserDefaults

    @Published public var appearance: MXAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    @Published public var language: MXLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            applyAppleLanguages()
        }
    }

    /// 编辑器字号（pt）。写入时钳制到 11...20，行高随字号等比缩放。
    @Published public var editorFontSize: Double {
        didSet {
            let clamped = Self.clampEditorFontSize(editorFontSize)
            if clamped != editorFontSize {
                // didSet 内赋值不重复触发观察器，钳制后的值要手动落盘。
                editorFontSize = clamped
            }
            defaults.set(clamped, forKey: Key.editorFontSize)
        }
    }

    // MARK: 代码格式化选项（见 CodeFormatter）

    @Published public var formatIndentStyle: MXFormatIndentStyle {
        didSet {
            defaults.set(
                formatIndentStyle.rawValue, forKey: Key.formatIndentStyle
            )
        }
    }

    @Published public var formatTrimTrailingWhitespace: Bool {
        didSet {
            defaults.set(
                formatTrimTrailingWhitespace,
                forKey: Key.formatTrimTrailing
            )
        }
    }

    @Published public var formatCollapseBlankLines: Bool {
        didSet {
            defaults.set(
                formatCollapseBlankLines,
                forKey: Key.formatCollapseBlankLines
            )
        }
    }

    @Published public var formatEnsureFinalNewline: Bool {
        didSet {
            defaults.set(
                formatEnsureFinalNewline,
                forKey: Key.formatEnsureFinalNewline
            )
        }
    }

    // MARK: Lint 检查选项（见 CodeLint）

    /// 被用户关掉的 Lint 规则（设置页逐条开关）。
    /// 项目 .swiftlint.yml 的 disabled_rules 在此之上叠加，
    /// 不写回这里——换项目不污染全局设置。
    @Published public var lintDisabledRules: Set<MXLintRule> {
        didSet {
            defaults.set(
                lintDisabledRules.map(\.rawValue).sorted(),
                forKey: Key.lintDisabledRules
            )
        }
    }

    /// 行长警告阈值（字符）。错误阈值按警告的约 1.67 倍
    /// 在 lintConfiguration 里推导，设置页只调一个数。
    @Published public var lintLineLength: Int {
        didSet {
            defaults.set(lintLineLength, forKey: Key.lintLineLength)
        }
    }

    /// 当前 Lint 配置快照，编辑器/工作区执行检查时取。
    public var lintConfiguration: MXLintConfiguration {
        var config = MXLintConfiguration()
        config.disabledRules = lintDisabledRules
        config.lineLengthWarning = lintLineLength
        config.lineLengthError = lintLineLength * 5 / 3
        return config
    }

    /// 当前格式化选项快照，EditorView 执行格式化时取。
    public var codeFormatOptions: MXCodeFormatOptions {
        var options = MXCodeFormatOptions()
        options.indentStyle = formatIndentStyle
        options.trimTrailingWhitespace = formatTrimTrailingWhitespace
        options.collapseBlankLines = formatCollapseBlankLines
        options.ensureFinalNewline = formatEnsureFinalNewline
        return options
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.appearance = defaults.string(forKey: Key.appearance)
            .flatMap(MXAppearance.init(rawValue:)) ?? .system
        self.language = defaults.string(forKey: Key.language)
            .flatMap(MXLanguage.init(rawValue:)) ?? .system
        let storedSize = defaults.object(forKey: Key.editorFontSize) as? Double
        self.editorFontSize = Self.clampEditorFontSize(
            storedSize ?? Self.defaultEditorFontSize
        )
        self.onboardingCompletedVersion =
            defaults.integer(forKey: Key.onboardingCompletedVersion)
        self.formatIndentStyle = defaults.string(
            forKey: Key.formatIndentStyle
        ).flatMap(MXFormatIndentStyle.init(rawValue:)) ?? .infer
        // Bool 设置默认开：object 为 nil 表示从未设置，
        // 不能用 bool(forKey:) 把未设置读成关。
        self.formatTrimTrailingWhitespace =
            defaults.object(forKey: Key.formatTrimTrailing) as? Bool
            ?? true
        self.formatCollapseBlankLines =
            defaults.object(forKey: Key.formatCollapseBlankLines)
                as? Bool ?? true
        self.formatEnsureFinalNewline =
            defaults.object(forKey: Key.formatEnsureFinalNewline)
                as? Bool ?? true
        self.lintDisabledRules = Set(
            (defaults.array(forKey: Key.lintDisabledRules)
                as? [String] ?? [])
                .compactMap(MXLintRule.init(rawValue:))
        )
        let storedLineLength = defaults.object(
            forKey: Key.lintLineLength
        ) as? Int
        self.lintLineLength = storedLineLength ?? 120
    }

    /// 首次打开（或引导大改版后）是否该弹引导。
    public var needsOnboarding: Bool {
        MXOnboarding.shouldShow(
            completedVersion: onboardingCompletedVersion
        )
    }

    /// 引导看完/跳过/点直达动作后调用：记当前版本，
    /// 之后不再自动弹（设置里可手动重看，不清这个标记）。
    public func markOnboardingCompleted() {
        onboardingCompletedVersion = MXOnboarding.currentVersion
    }

    public static func clampEditorFontSize(_ value: Double) -> Double {
        min(max(value, editorFontSizeRange.lowerBound), editorFontSizeRange.upperBound)
    }

    /// 编辑器行高：13pt 字号时为 19（与原固定行高一致），等比缩放取整。
    public var editorLineHeight: Double {
        (editorFontSize * 19.0 / 13.0).rounded()
    }

    public var strings: MXStrings { MXStrings(language) }
    public var locale: Locale { language.locale }

    /// 只重置主题/语言/字号/格式化与 Lint 选项。首次引导完成标记不在此列：
    /// 恢复默认不该让引导重新弹出来打扰（重看走设置入口）。
    public func resetToDefaults() {
        appearance = .system
        language = .system
        // 属性观察器在同类内部赋值时可能不触发，显式落盘，
        // 确保 AppleLanguages 与语言设置被同步重置。
        defaults.set(MXLanguage.system.rawValue, forKey: Key.language)
        applyAppleLanguages()
        editorFontSize = Self.defaultEditorFontSize
        formatIndentStyle = .infer
        formatTrimTrailingWhitespace = true
        formatCollapseBlankLines = true
        formatEnsureFinalNewline = true
        lintDisabledRules = []
        lintLineLength = 120
    }

    /// 把语言选择写进 AppleLanguages：重启后系统语言包按此选择。
    /// 跟随系统则移除该键，回到系统首选语言。
    private func applyAppleLanguages() {
        switch language {
        case .system:
            defaults.removeObject(forKey: "AppleLanguages")
        case .simplifiedChinese, .english:
            defaults.set([language.rawValue], forKey: "AppleLanguages")
        }
    }
}

import SwiftUI
import UIKit

/// MiniXcode 主题：贴官方 Xcode 的配色与材质。
///
/// 液态玻璃自动检测：iOS 26+ 用真 `glassEffect`，iOS 16–25 自动退回
/// 系统 material 兼容层。所有玻璃表面都走这里，视图层不要自己判断系统版本。
enum MXTheme {

    /// 当前系统是否支持液态玻璃（iOS 26+）。
    static var isLiquidGlassAvailable: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    // MARK: - 基础色（全部动态色，自动跟随浅色/深色）

    /// Xcode 蓝（运行按钮、断点、选中态）。
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.0)
    /// 断点蓝，比 accent 略深，和 Xcode 断点标记一致。
    static let breakpoint = Color(red: 0.0, green: 0.44, blue: 0.89)

    static let editorBackground = Color(UIColor.systemBackground)
    static let sidebarBackground = Color(UIColor.secondarySystemBackground)
    static let gutterBackground = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.13, alpha: 1)
            : UIColor(white: 0.97, alpha: 1)
    })
    /// 当前行高亮（Xcode 浅黄 / 深色下暗黄）。
    static let currentLine = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.30, green: 0.27, blue: 0.12, alpha: 0.55)
            : UIColor(red: 1.0, green: 0.96, blue: 0.80, alpha: 1)
    })
    static let separator = Color(UIColor.separator)
    static let selection = accent.opacity(0.16)

    // MARK: - 语法高亮色（单一数据源：内置预置主题）

    /// 动态色版语法色：浅色取默认浅色预置、深色取默认深色预置，
    /// 与主题编辑器里的预置逐色一致，不再维护第二份色表。
    /// 编辑器本体走用户选中的主题（MXEditorThemeStore），
    /// 这里供还没接主题的零散区域按外观取默认色。
    enum Syntax {
        private static func dynamic(_ role: MXSyntaxRole) -> UIColor {
            UIColor { trait in
                MXEditorTheme.defaultTheme(
                    isDark: trait.userInterfaceStyle == .dark
                ).color(for: role).uiColor
            }
        }

        static let plain = dynamic(.plain)
        static let keyword = dynamic(.keyword)
        static let string = dynamic(.string)
        static let comment = dynamic(.comment)
        static let number = dynamic(.number)
        static let type = dynamic(.type)
        static let attribute = dynamic(.attribute)
        static let currentLineBackground = dynamic(.currentLine)
    }

    // MARK: - 字体

    static let editorFontSize: CGFloat = 13

    /// 代码字体（日志/控制台/差异等非编辑器区）：映射到系统文本样式，
    /// 随动态字体缩放。旧实现是固定 pt，系统字号调大后这些区域纹丝不动。
    /// 默认档位下与旧固定值一致：11→caption2、12→caption、13→footnote。
    static func codeFont(size: CGFloat = 12) -> Font {
        switch size {
        case ..<11.5: return .caption2.monospaced()
        case ..<12.5: return .caption.monospaced()
        case ..<14: return .footnote.monospaced()
        default: return .subheadline.monospaced()
        }
    }

    /// 动态字体缩放系数（以 body 17pt 为基准的系统档位比例）。
    static func dynamicTypeScale(for size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall: return 14.0 / 17.0
        case .small: return 15.0 / 17.0
        case .medium: return 16.0 / 17.0
        case .large: return 1
        case .xLarge: return 19.0 / 17.0
        case .xxLarge: return 21.0 / 17.0
        case .xxxLarge: return 23.0 / 17.0
        case .accessibility1: return 28.0 / 17.0
        case .accessibility2: return 33.0 / 17.0
        case .accessibility3: return 40.0 / 17.0
        case .accessibility4: return 47.0 / 17.0
        case .accessibility5: return 53.0 / 17.0
        @unknown default: return 1
        }
    }

    /// 编辑器实际字号 = 用户设置字号 × 动态字体系数。
    /// 系数封顶 2.2（约 accessibility3）：再大行号槽与横向滚动区
    /// 在手机上不可用；用户仍可把设置字号调到 20 叠加到 44pt。
    static func scaledEditorFontSize(
        base: Double, dynamicTypeSize: DynamicTypeSize
    ) -> Double {
        base * Double(min(dynamicTypeScale(for: dynamicTypeSize), 2.2))
    }
}

// MARK: - 无障碍辅助

extension View {
    /// 选中态不能只靠对勾/颜色/粗细传达：给 VoiceOver 补 isSelected。
    func mxAccessibilitySelected(_ isSelected: Bool) -> some View {
        accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 自绘开关 chip（Aa/全词等）：VoiceOver 要能读出开/关状态。
    func mxAccessibilityToggleValue(
        _ isOn: Bool, onText: String = "已开启", offText: String = "已关闭"
    ) -> some View {
        accessibilityValue(isOn ? onText : offText)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - 液态玻璃兼容层

extension View {

    /// 玻璃卡片：iOS 26+ 真玻璃，旧系统 material + 细描边。
    @ViewBuilder
    func mxGlassCard(cornerRadius: CGFloat = 14) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(MXTheme.separator.opacity(0.6), lineWidth: 0.5)
                )
        }
    }

    /// 玻璃工具栏/底栏背景（直角，贴边）。
    @ViewBuilder
    func mxGlassBar() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: Rectangle())
        } else {
            self.background(.bar)
        }
    }

    /// 玻璃胶囊按钮底（运行控制、方案选择器等）。
    @ViewBuilder
    func mxGlassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self
                .background(.thinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(MXTheme.separator.opacity(0.6), lineWidth: 0.5))
        }
    }
}

import SwiftUI

/// MiniXcode 品牌标记（与 App 图标 / 启动屏 LaunchMark 同一图形）：
/// 蓝色渐变圆角方块 + 白色 `</>` + 橙色斜杠。
/// 纯 SwiftUI 矢量绘制，任意尺寸清晰；App 图标与启动屏是
/// Assets.xcassets 里的位图版（系统在 App 启动前只能用位图），
/// 改图形时三处一起改：这里、AppIcon、LaunchMark。
struct MXBrandMark: View {
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.03, green: 0.18, blue: 0.48),
                            Color(red: 0.04, green: 0.43, blue: 0.94),
                            Color(red: 0.20, green: 0.68, blue: 0.90),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: x * w, y: y * h)
                }
                let chevron = StrokeStyle(
                    lineWidth: w * 0.085,
                    lineCap: .round,
                    lineJoin: .round
                )
                var left = Path()
                left.move(to: point(0.335, 0.315))
                left.addLine(to: point(0.165, 0.50))
                left.addLine(to: point(0.335, 0.685))
                context.stroke(left, with: .color(.white), style: chevron)
                var right = Path()
                right.move(to: point(0.665, 0.315))
                right.addLine(to: point(0.835, 0.50))
                right.addLine(to: point(0.665, 0.685))
                context.stroke(right, with: .color(.white), style: chevron)
                var slash = Path()
                slash.move(to: point(0.545, 0.30))
                slash.addLine(to: point(0.455, 0.70))
                context.stroke(
                    slash,
                    with: .color(Color(red: 1.0, green: 0.62, blue: 0.04)),
                    style: StrokeStyle(lineWidth: w * 0.075, lineCap: .round)
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 全 App 统一空状态：图标圆盘（或品牌标记）+ 标题 + 说明 + 可选操作。
///
/// 此前每个页面各写一套 `largeTitle + quaternary 图标 + 居中文案`，
/// 字号/间距/对齐各不相同（caption、subheadline、callout 混用，
/// 有的没标题、有的图标几乎看不见）。统一后：
/// - 图标在强调色淡底圆盘里，深浅色都看得清，不再是 quaternary 灰；
/// - 标题 headline、说明 subheadline secondary，最大宽 420，
///   iPad 大屏上文案不拉成一长行；
/// - `compact` 给控制台变量区这类窄窗格（小圆盘 + caption）；
/// - `showBrandMark` 给「还没有项目」这类第一印象位置，
///   与启动屏/App 图标呼应；
/// - 图标纯装饰对 VoiceOver 隐藏，标题说明照常朗读，
///   操作按钮不合并进无障碍元素（仍可单独点）。
struct MXEmptyState<Actions: View>: View {
    var systemImage: String? = nil
    var title: String? = nil
    var message: String? = nil
    var tint: Color = MXTheme.accent
    var compact: Bool = false
    var showBrandMark: Bool = false
    /// 默认撑满可用空间居中；放进 List 行 / ScrollView 内容时关掉，
    /// 否则 maxHeight: .infinity 会把行高/滚动内容撑爆。
    var fillsSpace: Bool = true
    @ViewBuilder var actions: () -> Actions

    @ScaledMetric(relativeTo: .headline) private var discSize: CGFloat = 56
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 24
    @ScaledMetric(relativeTo: .headline) private var brandSize: CGFloat = 72

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            if showBrandMark {
                MXBrandMark(size: compact ? brandSize * 0.75 : brandSize)
                    .padding(.bottom, 2)
            } else if let systemImage {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.12))
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? iconSize * 0.75 : iconSize,
                                      weight: .medium))
                        .foregroundStyle(tint)
                }
                .frame(
                    width: compact ? discSize * 0.75 : discSize,
                    height: compact ? discSize * 0.75 : discSize
                )
                .accessibilityHidden(true)
            }
            if let title {
                Text(title)
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .multilineTextAlignment(.center)
            }
            if let message {
                Text(message)
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions()
                .padding(.top, 2)
        }
        .frame(maxWidth: 420)
        .frame(
            maxWidth: .infinity,
            maxHeight: fillsSpace ? .infinity : nil
        )
        .padding(compact ? 12 : 24)
    }
}

extension MXEmptyState where Actions == EmptyView {
    init(
        systemImage: String? = nil,
        title: String? = nil,
        message: String? = nil,
        tint: Color = MXTheme.accent,
        compact: Bool = false,
        showBrandMark: Bool = false,
        fillsSpace: Bool = true
    ) {
        self.init(
            systemImage: systemImage,
            title: title,
            message: message,
            tint: tint,
            compact: compact,
            showBrandMark: showBrandMark,
            fillsSpace: fillsSpace,
            actions: { EmptyView() }
        )
    }
}

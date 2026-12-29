import SwiftUI

/// 首次引导：五步分页（欢迎→项目→编辑→工具链→帮助），
/// 内容来自 `MXOnboarding.steps`，与帮助文档同源引用。
///
/// 宿主（WorkspaceView）在 `settings.needsOnboarding` 时以
/// fullScreenCover 呈现；看完、跳过、点直达动作都回调
/// `onFinish(action)`，宿主先记完成版本再关盖、再执行动作，
/// 保证只自动弹一次。设置里「重看首次引导」走同一视图，
/// 完成标记不变。
///
/// 纯触摸可达：左右滑、上一步/下一步按钮、跳过、直达按钮，
/// 不依赖键盘；VoiceOver 读步骤序号与标题正文。
struct OnboardingView: View {
    /// 结束回调：nil = 只是关掉（看完/跳过），
    /// 非 nil = 关掉后宿主执行该直达动作。
    var onFinish: (MXOnboardingAction?) -> Void

    @EnvironmentObject private var settings: AppSettings
    @State private var page = 0

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }
    private var steps: [MXOnboardingStep] { MXOnboarding.steps }
    private var isLastPage: Bool { page >= steps.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            TabView(selection: $page) {
                ForEach(Array(steps.enumerated()), id: \.element.id) {
                    index, step in
                    stepPage(step, index: index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            bottomBar
        }
        .background(MXTheme.editorBackground)
    }

    // MARK: - 顶栏（跳过）

    private var topBar: some View {
        HStack {
            Spacer()
            if !isLastPage {
                Button(s.t("跳过", "Skip")) { onFinish(nil) }
                    .accessibilityHint(s.t(
                        "跳过引导，直接进入工作区；之后可在设置里重看",
                        "Skip onboarding and go to the workspace; replay it later from Settings"
                    ))
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 20)
    }

    // MARK: - 单步

    private func stepPage(
        _ step: MXOnboardingStep, index: Int
    ) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 12)
                if index == 0 {
                    MXBrandMark(size: 84)
                } else {
                    ZStack {
                        Circle()
                            .fill(MXTheme.accent.opacity(0.12))
                        Image(systemName: step.systemImage)
                            .font(.system(size: 36, weight: .medium))
                            .foregroundStyle(MXTheme.accent)
                    }
                    .frame(width: 84, height: 84)
                    .accessibilityHidden(true)
                }
                Text(step.title(chinese: chinese))
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(step.body(chinese: chinese))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = step.action,
                   let actionTitle = step.actionTitle(chinese: chinese) {
                    Button {
                        onFinish(action)
                    } label: {
                        Label(actionTitle, systemImage: step.systemImage)
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
                Spacer(minLength: 12)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(s.t(
            "第 \(index + 1) 步，共 \(steps.count) 步："
                + step.title(chinese: chinese),
            "Step \(index + 1) of \(steps.count): "
                + step.title(chinese: chinese)
        ))
    }

    // MARK: - 底栏（进度点 + 上一步/下一步/开始）

    private var bottomBar: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                ForEach(steps.indices, id: \.self) { index in
                    Circle()
                        .fill(index == page
                            ? MXTheme.accent
                            : MXTheme.separator)
                        .frame(
                            width: index == page ? 9 : 7,
                            height: index == page ? 9 : 7
                        )
                }
            }
            .accessibilityHidden(true)

            HStack(spacing: 12) {
                if page > 0 {
                    Button(s.t("上一步", "Back")) {
                        withAnimation { page -= 1 }
                    }
                    .buttonStyle(.bordered)
                }
                Button {
                    if isLastPage {
                        onFinish(nil)
                    } else {
                        withAnimation { page += 1 }
                    }
                } label: {
                    Text(isLastPage
                        ? s.t("开始使用", "Get Started")
                        : s.t("下一步", "Next"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: 520)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 28)
        .padding(.top, 8)
    }
}

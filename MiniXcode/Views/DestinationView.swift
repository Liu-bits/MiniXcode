import SwiftUI

/// 运行目标页：模拟器诚实占位 + 真机目标说明。
///
/// 入口：工具栏目标菜单的「模拟器（暂不支持）…」与
/// 「真机目标说明…」、构建页目标行、命令面板「运行目标」。
/// 模拟器在这里明说为什么没有、缺什么、替代路径是什么，
/// 不放假的设备列表/启动按钮；真机两项可直接选为构建目标
/// （写回 Scheme 并持久化，与工具栏菜单同一数据源）。
struct DestinationView: View {
    @ObservedObject var store: WorkspaceStore
    /// 打开构建页（宿主负责关本页再开，避免双 sheet 互吞）。
    var onOpenBuild: () -> Void = {}
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }
    private var current: RunDestination {
        RunDestination(storageValue: store.destination)
    }
    private var deploymentTarget: String {
        store.currentProject?.minimumOSVersion ?? "16.0"
    }

    var body: some View {
        NavigationStack {
            List {
                currentSection
                simulatorSection
                physicalSection
                guideSections(
                    title: s.t("真机目标说明", "Physical-device destinations"),
                    sections: RunDestinationGuide.physicalDeviceSections
                )
            }
            .navigationTitle(s.t("运行目标", "Destination"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    // MARK: - 当前目标

    private var currentSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: current.kind.systemImage)
                    .font(.title3)
                    .foregroundStyle(
                        current.isPhysicalDevice
                            ? MXTheme.accent : Color.orange
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(current.displayName(chinese: chinese))
                        .font(.headline)
                    Text(current.kind.statusText(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let triple = current.kind.targetTriple(
                    deploymentTarget: deploymentTarget
                ) {
                    Text(triple)
                        .font(MXTheme.codeFont(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if store.currentProject == nil {
                Text(s.t(
                    "还没有项目：先新建或打开项目，目标会记在它的 Scheme 里。",
                    "No project yet: create or open one; the destination "
                        + "is stored in its scheme."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if let scheme = store.selectedScheme {
                LabeledContent("Scheme", value: scheme.name)
                    .font(.subheadline)
                LabeledContent(
                    s.t("Run / Archive 配置", "Run / Archive"),
                    value: "\(scheme.runConfiguration.displayName)"
                        + " / \(scheme.archiveConfiguration.displayName)"
                )
                .font(.subheadline)
            }
            if let blocker = current.buildBlocker(chinese: chinese) {
                Label(blocker, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text(s.t("当前目标", "Current destination"))
        }
    }

    // MARK: - 模拟器占位

    private var simulatorSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "iphone.slash")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.t("模拟器", "Simulator"))
                        .font(.subheadline.weight(.semibold))
                    Text(RunDestinationKind.simulator
                        .statusText(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(s.t("暂不支持", "Unsupported"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.orange.opacity(0.15)))
                    .foregroundStyle(.orange)
            }
            ForEach(RunDestinationGuide.simulatorSections) { section in
                explanationRow(section)
            }
            Button {
                onOpenBuild()
            } label: {
                Label(
                    s.t("去构建页（真机 IPA / Archive）",
                        "Open Build (device IPA / Archive)"),
                    systemImage: "hammer"
                )
            }
        } header: {
            Text(s.t("模拟器（占位说明）", "Simulator (placeholder)"))
        } footer: {
            Text(s.t(
                "模拟器不能选为构建目标：选了也编不出能跑的包，"
                    + "所以这里只说明、不给假的启动按钮。",
                "The simulator cannot be selected as a build destination: "
                    + "it could not produce a runnable package, so this "
                    + "page explains instead of offering a fake Run button."
            ))
        }
    }

    // MARK: - 真机可选目标

    private var physicalSection: some View {
        Section {
            ForEach(
                RunDestination.selectableTargets,
                id: \.kind
            ) { target in
                Button {
                    store.destination = target.kind.storageValue
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: target.kind.systemImage)
                            .foregroundStyle(MXTheme.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.displayName(chinese: chinese))
                                .foregroundStyle(.primary)
                            Text("\(target.kind.sdkName ?? "") · "
                                + (target.kind.targetTriple(
                                    deploymentTarget: deploymentTarget
                                ) ?? ""))
                                .font(MXTheme.codeFont(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if current.kind == target.kind {
                            Image(systemName: "checkmark")
                                .foregroundStyle(MXTheme.accent)
                                .accessibilityLabel(
                                    s.t("当前目标", "Current destination")
                                )
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(store.currentProject == nil)
            }
        } header: {
            Text(s.t("真机构建目标", "Physical-device targets"))
        } footer: {
            Text(s.t(
                "点选即写回当前 Scheme 并保存，工具栏同步显示。",
                "Tapping writes back to the current scheme and saves; "
                    + "the toolbar updates too."
            ))
        }
    }

    // MARK: - 说明段落

    private func guideSections(
        title: String,
        sections: [DestinationExplanation]
    ) -> some View {
        Section(title) {
            ForEach(sections) { section in
                explanationRow(section)
            }
        }
    }

    private func explanationRow(
        _ section: DestinationExplanation
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: section.systemImage)
                .foregroundStyle(MXTheme.accent)
                .frame(width: 22)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(section.title(chinese: chinese))
                    .font(.subheadline.weight(.semibold))
                Text(section.body(chinese: chinese))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

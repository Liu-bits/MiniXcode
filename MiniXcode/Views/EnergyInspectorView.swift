import SwiftUI
import UIKit

/// 能耗检查器提示页（诊断页「能耗」段）。
///
/// 数据来自 MXEnergyInspector 对项目源码的静态扫描（编辑缓冲，
/// 未保存也算；plist 查 UIBackgroundModes）。诚实边界在界面
/// 明说：这不是 Xcode Energy Impact / Instruments Energy Log，
/// 没有真实耗电、唤醒次数与电量曲线；「从不停止/失效/释放」
/// 是全项目没找到对应调用，封装层或生命周期别处停的可能让
/// 提示不成立（标「有可能」）。真实耗电须真机复核。
struct EnergyInspectorPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var report: MXEnergyInspectorReport?
    @State private var searchText = ""
    @State private var severityFilter = 0 // 0 全部 / 1 警告 / 2 提示
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        Group {
            if store.currentProject == nil {
                MXEmptyState(
                    systemImage: "bolt",
                    title: s.t("还没有项目", "No project yet"),
                    message: s.t(
                        "先新建或打开一个项目，再扫描它的能耗形态。",
                        "Create or open a project first, then scan "
                            + "its energy shapes."
                    ),
                    tint: .orange
                ) { EmptyView() }
            } else if let report {
                content(report)
            } else {
                ProgressView(s.t("正在扫描源码…", "Scanning sources…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if report == nil { rescan() }
        }
    }

    private func rescan() {
        report = MXEnergyInspector.analyze(files: store.fileSnapshots)
        copied = false
    }

    private func jump(filePath: String, range: NSRange, line: Int) {
        if store.jumpToLocation(filePath: filePath, range: range, line: line) {
            onJumpedToFile()
        }
    }

    // MARK: 内容

    @ViewBuilder
    private func content(_ report: MXEnergyInspectorReport) -> some View {
        VStack(spacing: 0) {
            controlsBar(report)
            Divider()
            if report.sites.isEmpty && report.findings.isEmpty {
                MXEmptyState(
                    systemImage: "bolt",
                    title: s.t("没有能耗形态", "No energy sites"),
                    message: s.t(
                        "已扫描 \(report.scannedFileCount) 个 Swift 文件，"
                            + "没发现定时器/定位/传感器/后台/采集/蓝牙/"
                            + "动画等形态，也没有能耗问题提示。"
                            + "写了这类代码后重新扫描。",
                        "Scanned \(report.scannedFileCount) Swift files; "
                            + "no timer/location/motion/background/"
                            + "capture/bluetooth/animation sites and "
                            + "no energy findings."
                    ),
                    tint: .orange
                ) { EmptyView() }
            } else {
                List {
                    honestBannerSection
                    findingsSection(report)
                    sitesSection(report)
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private func controlsBar(_ report: MXEnergyInspectorReport) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    rescan()
                } label: {
                    Label(s.t("重新扫描", "Rescan"),
                          systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    UIPasteboard.general.string =
                        report.textReport(chinese: chinese)
                    copied = true
                } label: {
                    Label(
                        copied ? s.t("已复制", "Copied")
                            : s.t("复制报告", "Copy Report"),
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 0)

                if report.warningCount > 0 {
                    Label(
                        "\(report.warningCount) "
                            + s.t("条警告", "warnings"),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .accessibilityHidden(true)
                TextField(
                    s.t("搜索提示 / 形态 / 文件",
                        "Search findings / sites / files"),
                    text: $searchText
                )
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            }
            Picker(
                s.t("严重程度", "Severity"), selection: $severityFilter
            ) {
                Text(s.t("全部", "All")).tag(0)
                Text(s.t("警告", "Warnings")).tag(1)
                Text(s.t("提示", "Info")).tag(2)
            }
            .pickerStyle(.segmented)
            summaryChips(report)
        }
        .padding(12)
        .background(MXTheme.sidebarBackground.opacity(0.6))
    }

    private func summaryChips(_ report: MXEnergyInspectorReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    icon: "timer",
                    text: "\(report.siteCount(.timer)) "
                        + s.t("定时器", "timers")
                )
                chip(
                    icon: "display",
                    text: "\(report.siteCount(.display)) "
                        + s.t("显示", "display")
                )
                chip(
                    icon: "location",
                    text: "\(report.siteCount(.location)) "
                        + s.t("定位", "location")
                )
                chip(
                    icon: "gyroscope",
                    text: "\(report.siteCount(.motion)) "
                        + s.t("运动", "motion")
                )
                chip(
                    icon: "moon.zzz",
                    text: "\(report.siteCount(.background)) "
                        + s.t("后台", "background")
                )
                chip(
                    icon: "video",
                    text: "\(report.siteCount(.capture)) "
                        + s.t("采集", "capture")
                )
                chip(
                    icon: "antenna.radiowaves.left.and.right",
                    text: "\(report.siteCount(.bluetooth)) "
                        + s.t("蓝牙", "bluetooth")
                )
                chip(
                    icon: "play.circle",
                    text: "\(report.siteCount(.animation)) "
                        + s.t("动画", "animation")
                )
            }
        }
    }

    private func chip(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(MXTheme.sidebarBackground)
            )
            .overlay(
                Capsule().strokeBorder(Color.secondary.opacity(0.25))
            )
    }

    private var honestBannerSection: some View {
        Section {
            Label {
                Text(s.t(
                    "静态能耗检查，不是运行时耗电测量：从源码形态"
                        + "推断定时器/定位/传感器/后台持有，没有真实"
                        + "耗电、唤醒次数与电量曲线。变量算出的间隔"
                        + "看不到；「从不停止/失效/释放」是全项目没"
                        + "找到对应调用，封装层或生命周期别处停的"
                        + "可能让提示不成立，这类标「有可能」。"
                        + "真实耗电须在真机上用 Xcode Energy Impact / "
                        + "Instruments Energy Log / 电池用量复核。",
                    "Static energy check, not runtime measurement: "
                        + "timers/location/sensors/background holds "
                        + "are inferred from source, with no real "
                        + "drain, wakeup counts or battery curve. "
                        + "Computed intervals are invisible; \"never "
                        + "stopped/invalidated/ended\" means no such "
                        + "call exists in the project, so wrappers or "
                        + "lifecycle code elsewhere can make a hint "
                        + "moot (\"possible\"). Verify real drain on "
                        + "device with Xcode Energy Impact / "
                        + "Instruments Energy Log / battery usage."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: 提示

    private func visibleFindings(
        _ report: MXEnergyInspectorReport
    ) -> [MXEnergyFinding] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
            .lowercased()
        return report.findings.filter { finding in
            switch severityFilter {
            case 1 where finding.severity != .warning: return false
            case 2 where finding.severity != .info: return false
            default: break
            }
            guard !query.isEmpty else { return true }
            return finding.subject.lowercased().contains(query)
                || finding.title(chinese: chinese).lowercased()
                    .contains(query)
                || finding.filePath.lowercased().contains(query)
                || finding.kind.rawValue.lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func findingsSection(
        _ report: MXEnergyInspectorReport
    ) -> some View {
        let findings = visibleFindings(report)
        Section {
            if report.findings.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.t("未发现能耗问题形态",
                                 "No energy issues found"))
                            .font(.subheadline.weight(.medium))
                        Text(s.t(
                            "静态扫描没命中已知形态，不保证运行时"
                                + "不耗电：变量间隔、封装层里的定时器"
                                + "与传感器都看不到。",
                            "No known shapes matched; this does not "
                                + "prove runtime drain is low."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } else if findings.isEmpty {
                Text(s.t("没有匹配筛选的提示。", "No findings match."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(findings) { finding in
                    findingRow(finding)
                }
            }
        } header: {
            HStack {
                Text(s.t("能耗提示", "Energy Hints"))
                Spacer()
                Text("\(report.findings.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点提示跳到涉事代码行。警告在前，「很可能 / 有可能」"
                    + "是静态判断把握，不是运行时结论。",
                "Tap a finding to jump to the code. Confidence is a "
                    + "static judgment, not a runtime verdict."
            ))
        }
    }

    private func findingRow(_ finding: MXEnergyFinding) -> some View {
        Button {
            jump(
                filePath: finding.filePath,
                range: finding.nameRange, line: finding.line
            )
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: finding.kind.systemImage)
                    .foregroundStyle(
                        finding.severity == .warning
                            ? Color.orange : Color.blue
                    )
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(finding.title(chinese: chinese))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(finding.confidence.title(chinese: chinese))
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(
                                    (finding.severity == .warning
                                        ? Color.orange : Color.blue)
                                        .opacity(0.15)
                                )
                            )
                            .foregroundStyle(
                                finding.severity == .warning
                                    ? Color.orange : Color.blue
                            )
                    }
                    Text(finding.subject)
                        .font(.caption.monospaced())
                        .foregroundStyle(.primary)
                    Text(finding.detail(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(
                        s.t("建议：", "Fix: ")
                            + finding.suggestion(chinese: chinese)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Label(
                        finding.locationText,
                        systemImage: "doc.text"
                    )
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(finding.title(chinese: chinese))，\(finding.subject)，"
                + "\(finding.locationText)"
        )
    }

    // MARK: 能耗形态清单

    private func visibleSites(
        _ report: MXEnergyInspectorReport
    ) -> [MXEnergySite] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !query.isEmpty else { return report.sites }
        return report.sites.filter {
            $0.subject.lowercased().contains(query)
                || $0.kind.title(chinese: chinese).lowercased()
                    .contains(query)
                || $0.filePath.lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func sitesSection(
        _ report: MXEnergyInspectorReport
    ) -> some View {
        let sites = visibleSites(report)
        Section {
            if report.sites.isEmpty {
                Text(s.t(
                    "未发现定时器/定位/传感器/后台/采集/蓝牙/动画等能耗形态。",
                    "No timer/location/motion/background/capture/"
                        + "bluetooth/animation sites found."
                ))
                .foregroundStyle(.secondary)
            } else if sites.isEmpty {
                Text(s.t("没有匹配搜索的形态。", "No sites match."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sites) { site in
                    siteRow(site)
                }
            }
        } header: {
            HStack {
                Text(s.t("能耗形态清单", "Energy Sites"))
                Spacer()
                Text("\(report.sites.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点按形态跳源码。清单只登记形态，是否真耗电看"
                    + "运行时长与频率，须真机复核。",
                "Tap a site to jump. The list registers shapes; "
                    + "real cost depends on runtime duration and "
                    + "frequency — verify on device."
            ))
        }
    }

    private func siteRow(_ site: MXEnergySite) -> some View {
        Button {
            jump(
                filePath: site.filePath,
                range: site.nameRange, line: site.line
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: site.kind.systemImage)
                    .foregroundStyle(.orange)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(site.subject)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.primary)
                        Text(site.kind.title(chinese: chinese))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Label(
                        site.locationText,
                        systemImage: "doc.text"
                    )
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(site.subject)，\(site.locationText)"
        )
    }
}

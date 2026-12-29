import SwiftUI
import UIKit

/// 启动性能提示页（诊断页「启动」段）。
///
/// 数据来自 MXLaunchInspector 对项目源码的静态扫描（编辑缓冲，
/// 未保存也算；plist 查启动屏声明）。先认定启动路径
/// （@main / delegate 启动回调 / 根视图 / 一层辅助函数），
/// 只在启动路径里找同步 IO、阻塞、网络、数据库、解码、
/// SDK 初始化与授权弹框等拖慢首帧的形态；Task / 后台队列 /
/// .task 里延后执行的只登记「已延后」、不出提示。诚实边界
/// 在界面明说：这不是 Xcode App Launch / Instruments /
/// MetricKit 实测，没有冷启动与首帧耗时；辅助函数是否真
/// 执行、根视图是否认对靠推断（标「有可能」），真实启动
/// 耗时须真机复核。
struct LaunchInspectorPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var report: MXLaunchInspectorReport?
    @State private var searchText = ""
    @State private var severityFilter = 0 // 0 全部 / 1 警告 / 2 提示
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        Group {
            if store.currentProject == nil {
                MXEmptyState(
                    systemImage: "play.circle",
                    title: s.t("还没有项目", "No project yet"),
                    message: s.t(
                        "先新建或打开一个项目，再扫描它的启动形态。",
                        "Create or open a project first, then scan "
                            + "its launch shapes."
                    ),
                    tint: .indigo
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
        report = MXLaunchInspector.analyze(files: store.fileSnapshots)
        copied = false
    }

    private func jump(filePath: String, range: NSRange, line: Int) {
        if store.jumpToLocation(filePath: filePath, range: range, line: line) {
            onJumpedToFile()
        }
    }

    // MARK: 内容

    @ViewBuilder
    private func content(_ report: MXLaunchInspectorReport) -> some View {
        VStack(spacing: 0) {
            controlsBar(report)
            Divider()
            if report.entryCount == 0 && report.findings.isEmpty {
                MXEmptyState(
                    systemImage: "play.circle",
                    title: s.t("没找到启动入口", "No launch entry"),
                    message: s.t(
                        "已扫描 \(report.scannedFileCount) 个 Swift 文件，"
                            + "没找到 @main App / AppDelegate / "
                            + "SceneDelegate 启动入口，启动路径无从"
                            + "认定。普通函数里的重活不算启动问题，"
                            + "所以这里不报。",
                        "Scanned \(report.scannedFileCount) Swift files; "
                            + "no @main app / app-delegate / scene-"
                            + "delegate entry, so the launch path "
                            + "cannot be identified and nothing is "
                            + "reported."
                    ),
                    tint: .indigo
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

    private func controlsBar(_ report: MXLaunchInspectorReport) -> some View {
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

    private func summaryChips(_ report: MXLaunchInspectorReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    icon: "play.circle",
                    text: "\(report.entryCount) "
                        + s.t("入口", "entries")
                )
                chip(
                    icon: "square.stack.3d.up",
                    text: "\(report.siteCount(.eagerState)) "
                        + s.t("急切构造", "eager")
                )
                chip(
                    icon: "tray.and.arrow.down",
                    text: "\(report.siteCount(.synchronousIO)) "
                        + s.t("同步 IO", "sync IO")
                )
                chip(
                    icon: "internaldrive",
                    text: "\(report.siteCount(.database)) "
                        + s.t("数据库", "database")
                )
                chip(
                    icon: "network",
                    text: "\(report.siteCount(.network)) "
                        + s.t("网络", "network")
                )
                chip(
                    icon: "cpu",
                    text: "\(report.siteCount(.heavyWork)) "
                        + s.t("同步重活", "heavy")
                )
                chip(
                    icon: "puzzlepiece",
                    text: "\(report.siteCount(.sdk)) SDK"
                )
                chip(
                    icon: "hand.raised",
                    text: "\(report.siteCount(.authorization)) "
                        + s.t("授权", "auth")
                )
                chip(
                    icon: "clock.arrow.circlepath",
                    text: "\(report.siteCount(.deferred)) "
                        + s.t("已延后", "deferred")
                )
                chip(
                    icon: "gauge",
                    text: "\(report.siteCount(.metrics)) "
                        + s.t("度量", "metrics")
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
                    "静态启动路径检查，不是启动耗时实测：先认定"
                        + "@main / delegate 启动回调 / 根视图 / "
                        + "一层辅助函数为启动路径，只在里面找同步 "
                        + "IO、阻塞、网络、数据库、解码、SDK 与"
                        + "授权形态，没有冷启动、pre-main 与首帧"
                        + "耗时。Task / 后台队列 / .task 里延后的"
                        + "只登记「已延后」不出提示，主队列 async "
                        + "里的重活降为「有可能」；条件分支是否真"
                        + "执行、变量 URL 是本地还是远程、冷门 SDK "
                        + "都看不出。真实耗时须真机用 Xcode App "
                        + "Launch / Instruments / MetricKit 复核。",
                    "Static launch-path check, not measured launch "
                        + "time: the @main app, delegate launch "
                        + "callbacks, root view and one level of "
                        + "helpers form the launch path, scanned "
                        + "for sync IO, blocking, network, "
                        + "database, decode, SDK and authorization "
                        + "shapes — with no cold-launch, pre-main "
                        + "or first-frame timings. Work deferred "
                        + "via Task / background queues / .task is "
                        + "listed as deferred without findings; "
                        + "main-queue async heavy work is "
                        + "\"possible\". Branch reachability, "
                        + "local-vs-remote URLs and obscure SDKs "
                        + "are invisible. Verify on device with "
                        + "Xcode App Launch / Instruments / "
                        + "MetricKit."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.indigo)
            }
        }
    }

    // MARK: 提示

    private func visibleFindings(
        _ report: MXLaunchInspectorReport
    ) -> [MXLaunchFinding] {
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
                || finding.scope.lowercased().contains(query)
                || finding.kind.rawValue.lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func findingsSection(
        _ report: MXLaunchInspectorReport
    ) -> some View {
        let findings = visibleFindings(report)
        Section {
            if report.findings.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.t("未发现启动拖慢形态",
                                 "No launch-slowing shapes"))
                            .font(.subheadline.weight(.medium))
                        Text(s.t(
                            "静态扫描没命中已知形态，不保证冷启动"
                                + "就快：dyld/pre-main、二进制体积与"
                                + "封装层里的初始化都看不到。",
                            "No known shapes matched; this does not "
                                + "prove cold launch is fast — dyld/"
                                + "pre-main, binary size and wrapper "
                                + "setup are invisible here."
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
                Text(s.t("启动性能提示", "Launch Hints"))
                Spacer()
                Text("\(report.findings.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点提示跳到涉事代码行。警告在前，「很可能 / 有可能」"
                    + "是静态判断把握（辅助函数/根视图靠推断），"
                    + "不是耗时实测结论。",
                "Tap a finding to jump to the code. Confidence is a "
                    + "static judgment, not a measured verdict."
            ))
        }
    }

    private func findingRow(_ finding: MXLaunchFinding) -> some View {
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
                        "\(finding.scope) · \(finding.locationText)",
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

    // MARK: 启动形态清单

    private func visibleSites(
        _ report: MXLaunchInspectorReport
    ) -> [MXLaunchSite] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !query.isEmpty else { return report.sites }
        return report.sites.filter {
            $0.subject.lowercased().contains(query)
                || $0.kind.title(chinese: chinese).lowercased()
                    .contains(query)
                || $0.filePath.lowercased().contains(query)
                || $0.scope.lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func sitesSection(
        _ report: MXLaunchInspectorReport
    ) -> some View {
        let sites = visibleSites(report)
        Section {
            if report.sites.isEmpty {
                Text(s.t(
                    "未发现启动入口与启动路径形态。",
                    "No launch entries or launch-path sites found."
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
                Text(s.t("启动形态清单", "Launch Sites"))
                Spacer()
                Text("\(report.sites.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点按形态跳源码。清单只登记启动路径上的形态与"
                    + "所在作用域，是否真拖慢首帧须真机实测。",
                "Tap a site to jump. The list registers "
                    + "launch-path shapes and their scope; real "
                    + "first-frame cost needs device measurement."
            ))
        }
    }

    private func siteRow(_ site: MXLaunchSite) -> some View {
        Button {
            jump(
                filePath: site.filePath,
                range: site.nameRange, line: site.line
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: site.kind.systemImage)
                    .foregroundStyle(.indigo)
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
                        "\(site.scope) · \(site.locationText)",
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

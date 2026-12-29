import SwiftUI
import UIKit

/// 网络检查器提示页（诊断页「网络」段）。
///
/// 数据来自 MXNetworkInspector 对项目源码的静态扫描（编辑缓冲，
/// 未保存也算；plist 查 ATS）。诚实边界在界面明说：这不是
/// Xcode 运行时 Network 报告，没有请求瀑布、字节数与耗时；
/// 端点只展示 scheme://host、凭据脱敏，封装层已处理的状态码/
/// Content-Type、别处 resume 的任务可能让提示不成立（标
/// 「有可能」）。运行时复核靠 Xcode Network 报告 / 抓包。
struct NetworkInspectorPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var report: MXNetworkInspectorReport?
    @State private var searchText = ""
    @State private var severityFilter = 0 // 0 全部 / 1 警告 / 2 提示
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        Group {
            if store.currentProject == nil {
                MXEmptyState(
                    systemImage: "network",
                    title: s.t("还没有项目", "No project yet"),
                    message: s.t(
                        "先新建或打开一个项目，再扫描它的网络形态。",
                        "Create or open a project first, then scan "
                            + "its networking shapes."
                    ),
                    tint: .blue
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
        report = MXNetworkInspector.analyze(files: store.fileSnapshots)
        copied = false
    }

    private func jump(filePath: String, range: NSRange, line: Int) {
        if store.jumpToLocation(filePath: filePath, range: range, line: line) {
            onJumpedToFile()
        }
    }

    // MARK: 内容

    @ViewBuilder
    private func content(_ report: MXNetworkInspectorReport) -> some View {
        VStack(spacing: 0) {
            controlsBar(report)
            Divider()
            if report.sites.isEmpty && report.findings.isEmpty {
                MXEmptyState(
                    systemImage: "network",
                    title: s.t("没有网络形态", "No networking sites"),
                    message: s.t(
                        "已扫描 \(report.scannedFileCount) 个 Swift 文件，"
                            + "没发现 URLSession/URLRequest/任务/端点等形态，"
                            + "也没有网络问题提示。写了网络代码后重新扫描。",
                        "Scanned \(report.scannedFileCount) Swift files; "
                            + "no URLSession/URLRequest/task/endpoint sites "
                            + "and no networking findings."
                    ),
                    tint: .blue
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

    private func controlsBar(_ report: MXNetworkInspectorReport) -> some View {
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

    private func summaryChips(_ report: MXNetworkInspectorReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    icon: "network",
                    text: "URLSession \(report.siteCount(.session))"
                )
                chip(
                    icon: "paperplane",
                    text: "URLRequest \(report.siteCount(.request))"
                )
                chip(
                    icon: "arrow.up.arrow.down",
                    text: "\(report.siteCount(.task)) "
                        + s.t("任务", "tasks")
                )
                chip(
                    icon: "link",
                    text: "\(report.siteCount(.endpoint)) "
                        + s.t("端点", "endpoints")
                )
                chip(
                    icon: "list.bullet.rectangle",
                    text: "\(report.siteCount(.header)) "
                        + s.t("请求头", "headers")
                )
                chip(
                    icon: "wifi",
                    text: "\(report.siteCount(.reachability)) "
                        + s.t("可达性", "reachability")
                )
                chip(
                    icon: "lock.shield",
                    text: "\(report.siteCount(.authDelegate)) "
                        + s.t("认证 delegate", "auth delegates")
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
                    "静态网络检查，不是运行时抓包：从源码形态推断"
                        + "端点/会话/任务，没有请求瀑布、字节数、"
                        + "耗时与响应体。端点只显示 scheme://host，"
                        + "凭据一律脱敏；封装层已查状态码/已加 "
                        + "Content-Type、任务别处 resume 时提示可能"
                        + "不成立，这类标「有可能」。运行时真实流量"
                        + "须在 Mac 上用 Xcode Network 报告 / "
                        + "Instruments / 抓包代理复核。",
                    "Static network check, not runtime capture: "
                        + "endpoints/sessions/tasks are inferred from "
                        + "source, with no waterfall, byte counts, "
                        + "timings or bodies. Endpoints show "
                        + "scheme://host only and credentials are "
                        + "redacted; wrappers that already check "
                        + "status or add Content-Type, or tasks resumed "
                        + "elsewhere, can make a hint moot (\"possible\"). "
                        + "Verify real traffic with Xcode's Network "
                        + "report / Instruments / a proxy."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.blue)
            }
        }
    }

    // MARK: 提示

    private func visibleFindings(
        _ report: MXNetworkInspectorReport
    ) -> [MXNetworkFinding] {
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
        _ report: MXNetworkInspectorReport
    ) -> some View {
        let findings = visibleFindings(report)
        Section {
            if report.findings.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.t("未发现网络问题形态",
                                 "No networking issues found"))
                            .font(.subheadline.weight(.medium))
                        Text(s.t(
                            "静态扫描没命中已知形态，不保证运行时"
                                + "请求都对：变量拼的端点、封装层里的"
                                + "处理都看不到。",
                            "No known shapes matched; this does not "
                                + "prove runtime requests are correct."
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
                Text(s.t("网络提示", "Networking Hints"))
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

    private func findingRow(_ finding: MXNetworkFinding) -> some View {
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

    // MARK: 网络形态清单

    private func visibleSites(
        _ report: MXNetworkInspectorReport
    ) -> [MXNetworkSite] {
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
        _ report: MXNetworkInspectorReport
    ) -> some View {
        let sites = visibleSites(report)
        Section {
            if report.sites.isEmpty {
                Text(s.t(
                    "未发现 URLSession/URLRequest/任务/端点等网络形态。",
                    "No URLSession/URLRequest/task/endpoint sites found."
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
                Text(s.t("网络形态清单", "Networking Sites"))
                Spacer()
                Text("\(report.sites.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点按形态跳源码。端点只到 host（路径与查询串"
                    + "可能带 token，不展示）。",
                "Tap a site to jump. Endpoints stop at the host; "
                    + "paths/queries may carry tokens."
            ))
        }
    }

    private func siteRow(_ site: MXNetworkSite) -> some View {
        Button {
            jump(
                filePath: site.filePath,
                range: site.nameRange, line: site.line
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: site.kind.systemImage)
                    .foregroundStyle(.blue)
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

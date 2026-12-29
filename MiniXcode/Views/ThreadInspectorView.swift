import SwiftUI
import UIKit

/// 线程检查器提示页（诊断页「线程」段）。
///
/// 数据来自 MXThreadInspector 对项目源码的静态扫描（编辑缓冲，
/// 未保存也算）。诚实边界在界面明说：这不是 Xcode 运行时
/// Thread Inspector，没有真实线程列表与调用栈；上下文靠
/// @MainActor/actor/Task/队列形态推断，认不出的标未知且不报
/// UI 类提示。提示是静态线索，运行时复核靠 Thread Sanitizer。
struct ThreadInspectorPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var report: MXThreadInspectorReport?
    @State private var searchText = ""
    @State private var severityFilter = 0 // 0 全部 / 1 警告 / 2 提示
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        Group {
            if store.currentProject == nil {
                MXEmptyState(
                    systemImage: "arrow.triangle.branch",
                    title: s.t("还没有项目", "No project yet"),
                    message: s.t(
                        "先新建或打开一个项目，再扫描它的线程形态。",
                        "Create or open a project first, then scan "
                            + "its threading shapes."
                    ),
                    tint: .teal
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
        report = MXThreadInspector.analyze(files: store.fileSnapshots)
        copied = false
    }

    private func jump(filePath: String, range: NSRange, line: Int) {
        if store.jumpToLocation(filePath: filePath, range: range, line: line) {
            onJumpedToFile()
        }
    }

    // MARK: 内容

    @ViewBuilder
    private func content(_ report: MXThreadInspectorReport) -> some View {
        VStack(spacing: 0) {
            controlsBar(report)
            Divider()
            if report.sites.isEmpty && report.findings.isEmpty {
                MXEmptyState(
                    systemImage: "arrow.triangle.branch",
                    title: s.t("没有并发形态", "No concurrency sites"),
                    message: s.t(
                        "已扫描 \(report.scannedFileCount) 个 Swift 文件，"
                            + "没发现 @MainActor/actor/Task/队列/锁等形态，"
                            + "也没有线程问题提示。写了并发代码后重新扫描。",
                        "Scanned \(report.scannedFileCount) Swift files; "
                            + "no @MainActor/actor/Task/queue/lock sites "
                            + "and no threading findings."
                    ),
                    tint: .teal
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

    private func controlsBar(_ report: MXThreadInspectorReport) -> some View {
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

    private func summaryChips(_ report: MXThreadInspectorReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    icon: "house",
                    text: "@MainActor \(report.siteCount(.mainActor))"
                )
                chip(
                    icon: "shield",
                    text: "actor \(report.siteCount(.actor))"
                )
                chip(
                    icon: "arrow.triangle.branch",
                    text: "Task \(report.taskCount)"
                )
                chip(
                    icon: "arrow.triangle.branch",
                    text: "detached \(report.siteCount(.detachedTask))"
                )
                chip(
                    icon: "list.bullet.rectangle",
                    text: "\(report.queueCount) "
                        + s.t("队列", "queues")
                )
                chip(
                    icon: "lock",
                    text: "\(report.siteCount(.lock)) "
                        + s.t("锁", "locks")
                )
                chip(
                    icon: "hand.raised",
                    text: "\(report.siteCount(.semaphore)) "
                        + s.t("信号量", "semaphores")
                )
                chip(
                    icon: "megaphone",
                    text: "@Published \(report.siteCount(.published))"
                )
                chip(
                    icon: "megaphone",
                    text: "@State \(report.siteCount(.state))"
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
                    "静态线程检查，不是运行时线程检查器：从源码形态"
                        + "推断主线程/后台/actor 上下文，没有真实线程"
                        + "列表和调用栈。认不出的闭包标「未知」且不报"
                        + " UI 类提示；同名变量可能冒充 @Published，"
                        + "这类标「有可能」。运行时是否真有数据竞争，"
                        + "须在 Mac 上用 Thread Sanitizer / Xcode "
                        + "Thread Inspector 复核。",
                    "Static thread check, not a runtime thread "
                        + "inspector: contexts are inferred from source "
                        + "shapes, with no real thread list or stacks. "
                        + "Unrecognized closures are \"unknown\" and "
                        + "never raise UI findings; same-named locals "
                        + "may impersonate @Published, hence \"possible\". "
                        + "Verify real races with Thread Sanitizer / "
                        + "Xcode's Thread Inspector."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.teal)
            }
        }
    }

    // MARK: 提示

    private func visibleFindings(
        _ report: MXThreadInspectorReport
    ) -> [MXThreadFinding] {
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
                || finding.context.title(chinese: chinese)
                    .lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func findingsSection(
        _ report: MXThreadInspectorReport
    ) -> some View {
        let findings = visibleFindings(report)
        Section {
            if report.findings.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.t("未发现线程问题形态",
                                 "No threading issues found"))
                            .font(.subheadline.weight(.medium))
                        Text(s.t(
                            "静态扫描没命中已知形态，不保证运行时无"
                                + "数据竞争：跨函数调用链、系统回调的"
                                + "上下文推不出，一律按未知处理。",
                            "No known shapes matched; this does not "
                                + "prove the runtime race-free."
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
                Text(s.t("线程提示", "Threading Hints"))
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

    private func findingRow(_ finding: MXThreadFinding) -> some View {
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
                            ? Color.orange : Color.teal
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
                                        ? Color.orange : Color.teal)
                                        .opacity(0.15)
                                )
                            )
                            .foregroundStyle(
                                finding.severity == .warning
                                    ? Color.orange : Color.teal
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
                        "\(finding.context.title(chinese: chinese))"
                            + " · \(finding.locationText)",
                        systemImage: finding.context.systemImage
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

    // MARK: 并发形态清单

    private func visibleSites(
        _ report: MXThreadInspectorReport
    ) -> [MXThreadSite] {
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
        _ report: MXThreadInspectorReport
    ) -> some View {
        let sites = visibleSites(report)
        Section {
            if report.sites.isEmpty {
                Text(s.t(
                    "未发现 @MainActor/actor/Task/队列/锁等并发形态。",
                    "No @MainActor/actor/Task/queue/lock sites found."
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
                Text(s.t("并发形态清单", "Concurrency Sites"))
                Spacer()
                Text("\(report.sites.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "每处形态标了静态推断的上下文，点按跳源码。"
                    + "上下文未知表示调用方决定，扫描不猜。",
                "Each site shows its inferred context; tap to jump. "
                    + "Unknown means the caller decides — no guessing."
            ))
        }
    }

    private func siteRow(_ site: MXThreadSite) -> some View {
        Button {
            jump(
                filePath: site.filePath,
                range: site.nameRange, line: site.line
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: site.kind.systemImage)
                    .foregroundStyle(.teal)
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
                        "\(site.context.title(chinese: chinese))"
                            + " · \(site.locationText)",
                        systemImage: site.context.systemImage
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

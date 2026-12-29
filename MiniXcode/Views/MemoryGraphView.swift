import SwiftUI
import UIKit

/// 内存图 / 引用循环提示页（诊断页「内存」段）。
///
/// 数据来自 MXMemoryGraphAnalyzer 对项目源码的静态扫描
/// （编辑缓冲，未保存也算）。诚实边界在界面明说：这不是
/// Xcode 运行时 Memory Graph，没有堆对象与引用计数，
/// 提示是静态形态线索，运行时是否泄漏须真机复核。
struct MemoryGraphPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var report: MXMemoryGraphReport?
    @State private var searchText = ""
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        Group {
            if store.currentProject == nil {
                MXEmptyState(
                    systemImage: "memorychip",
                    title: s.t("还没有项目", "No project yet"),
                    message: s.t(
                        "先新建或打开一个项目，再扫描它的引用图。",
                        "Create or open a project first, then scan "
                            + "its reference graph."
                    ),
                    tint: .purple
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
        report = MXMemoryGraphAnalyzer.analyze(files: store.fileSnapshots)
        copied = false
    }

    private func jump(filePath: String, range: NSRange, line: Int) {
        if store.jumpToLocation(filePath: filePath, range: range, line: line) {
            onJumpedToFile()
        }
    }

    // MARK: 内容

    @ViewBuilder
    private func content(_ report: MXMemoryGraphReport) -> some View {
        VStack(spacing: 0) {
            controlsBar(report)
            Divider()
            if report.nodes.isEmpty {
                MXEmptyState(
                    systemImage: "memorychip",
                    title: s.t("没有可画的类型", "No types to graph"),
                    message: s.t(
                        "已扫描 \(report.scannedFileCount) 个 Swift 文件，"
                            + "没发现 class/struct/enum/协议/actor 声明。"
                            + "写几个类型后再重新扫描。",
                        "Scanned \(report.scannedFileCount) Swift files; "
                            + "no class/struct/enum/protocol/actor "
                            + "declarations found."
                    ),
                    tint: .purple
                ) { EmptyView() }
            } else {
                List {
                    honestBannerSection
                    findingsSection(report)
                    graphSection(report)
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private func controlsBar(_ report: MXMemoryGraphReport) -> some View {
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
                    s.t("搜索类型 / 提示", "Search types / findings"),
                    text: $searchText
                )
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            }
            summaryChips(report)
        }
        .padding(12)
        .background(MXTheme.sidebarBackground.opacity(0.6))
    }

    private func summaryChips(_ report: MXMemoryGraphReport) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    icon: "cube",
                    text: "\(report.nodes.count) " + s.t("类型", "types")
                )
                chip(
                    icon: "arrow.right",
                    text: "\(report.strongEdgeCount) "
                        + s.t("强边", "strong")
                )
                chip(
                    icon: "arrow.right.to.line.compact",
                    text: "\(report.nonOwningEdgeCount) "
                        + s.t("非拥有边", "non-owning")
                )
                chip(
                    icon: "pin",
                    text: "\(report.staticEdgeCount) "
                        + s.t("静态持有", "static")
                )
                chip(
                    icon: "curlybraces",
                    text: "\(report.closurePropertyCount) "
                        + s.t("存储闭包", "closures")
                )
                chip(
                    icon: "arrow.triangle.2.circlepath",
                    text: "\(report.cycles.count) "
                        + s.t("强引用环", "cycles")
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
                    "静态引用图，不是运行时内存图：从源码扫描类型与"
                        + "存储属性推断持有关系，没有堆对象和引用计数。"
                        + "提示表示「形态上可能成环」，运行时是否真泄漏"
                        + "取决于实际赋值，须在 Mac 上用 Xcode Memory "
                        + "Graph / Instruments 复核。系统类型不在图里；"
                        + "同名类型无法消歧的引用会跳过并计数。",
                    "Static reference graph, not a runtime memory "
                        + "graph: ownership is inferred from source, "
                        + "with no heap objects or retain counts. "
                        + "Findings mean \"shaped like a cycle\"; "
                        + "verify real leaks with Xcode Memory Graph "
                        + "/ Instruments. System types are not in the "
                        + "graph; ambiguous duplicate names are skipped "
                        + "and counted."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.purple)
            }
        }
    }

    // MARK: 提示

    private func visibleFindings(
        _ report: MXMemoryGraphReport
    ) -> [MXMemoryFinding] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !query.isEmpty else { return report.findings }
        return report.findings.filter {
            $0.subject.lowercased().contains(query)
                || $0.title(chinese: chinese).lowercased().contains(query)
                || ($0.propertyName ?? "").lowercased().contains(query)
                || $0.filePath.lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func findingsSection(_ report: MXMemoryGraphReport) -> some View {
        let findings = visibleFindings(report)
        Section {
            if report.findings.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.t("未发现引用循环形态",
                                 "No retain-cycle shapes found"))
                            .font(.subheadline.weight(.medium))
                        Text(s.t(
                            "静态扫描没命中已知形态，不保证运行时无泄漏："
                                + "工厂方法、系统类型、动态赋值都可能藏环。",
                            "No known shapes matched; this does not prove "
                                + "the runtime is leak-free."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } else if findings.isEmpty {
                Text(s.t("没有匹配搜索的提示。", "No findings match."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(findings) { finding in
                    findingRow(finding)
                }
            }
            if report.ambiguousReferenceCount > 0 {
                Label(
                    s.t(
                        "同名类型无法消歧，跳过 "
                            + "\(report.ambiguousReferenceCount) 处引用"
                            + "（图可能不完整）。",
                        "\(report.ambiguousReferenceCount) references "
                            + "skipped (ambiguous duplicate type names); "
                            + "the graph may be incomplete."
                    ),
                    systemImage: "questionmark.circle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        } header: {
            HStack {
                Text(s.t("引用循环提示", "Retain-Cycle Hints"))
                Spacer()
                Text("\(report.findings.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点提示跳到涉事属性/闭包所在行。警告在前，"
                    + "「很可能 / 有可能」是静态判断把握，不是泄漏结论。",
                "Tap a finding to jump to the property/closure. "
                    + "Confidence is a static judgment, not a leak verdict."
            ))
        }
    }

    private func findingRow(_ finding: MXMemoryFinding) -> some View {
        Button {
            jump(
                filePath: finding.filePath,
                range: finding.nameRange, line: finding.line
            )
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: finding.kind.systemImage)
                    .foregroundStyle(
                        finding.severity == .warning ? Color.orange : Color.blue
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
                    Text(finding.locationText)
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

    // MARK: 引用图

    private func visibleNodes(
        _ report: MXMemoryGraphReport
    ) -> [MXMemoryNode] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !query.isEmpty else { return report.nodes }
        return report.nodes.filter {
            $0.name.lowercased().contains(query)
                || $0.id.lowercased().contains(query)
                || $0.filePath.lowercased().contains(query)
        }
    }

    @ViewBuilder
    private func graphSection(_ report: MXMemoryGraphReport) -> some View {
        let nodes = visibleNodes(report)
        Section {
            if nodes.isEmpty {
                Text(s.t("没有匹配搜索的类型。", "No types match."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(nodes) { node in
                    NavigationLink {
                        MemoryNodeDetailView(
                            report: report, nodeID: node.id,
                            onJump: { filePath, range, line in
                                jump(
                                    filePath: filePath,
                                    range: range, line: line
                                )
                            }
                        )
                    } label: {
                        nodeRow(report: report, node: node)
                    }
                }
            }
        } header: {
            HStack {
                Text(s.t("引用图（类型）", "Reference Graph (Types)"))
                Spacer()
                Text("\(report.nodes.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "环上类型排最前并标橙。点类型看它强持有谁、被谁"
                    + "强持有；weak/unowned/Observed 边断环，"
                    + "static 是类型级根持有。",
                "Types on a cycle come first, marked orange. Tap a "
                    + "type to see what it owns and what owns it."
            ))
        }
    }

    private func nodeRow(
        report: MXMemoryGraphReport, node: MXMemoryNode
    ) -> some View {
        let strongTargets = report.outgoing(from: node.id)
            .filter { $0.strength == .strong }
            .map { $0.toName }
        return HStack(spacing: 10) {
            Image(systemName: node.kind.systemImage)
                .foregroundStyle(node.inCycle ? Color.orange : Color.purple)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.name)
                        .font(.subheadline.weight(.medium))
                    Text(node.kind.title(chinese: chinese))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if node.inCycle {
                        Label(
                            s.t("在环上", "in cycle"),
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                    }
                    if node.hasStaticInstance {
                        Label(
                            s.t("单例", "singleton"),
                            systemImage: "pin.fill"
                        )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    }
                }
                Text(
                    strongTargets.isEmpty
                        ? s.t("不强持有项目类型",
                              "Owns no project types")
                        : s.t("强持有 ", "Owns ")
                            + strongTargets.joined(separator: "、")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                Text(
                    "\(node.locationText) · "
                        + s.t(
                            "强出 \(node.outgoingStrongCount) · "
                                + "非拥有出 \(node.outgoingNonOwningCount) · "
                                + "强入 \(node.incomingStrongCount)",
                            "strong out \(node.outgoingStrongCount) · "
                                + "non-owning out "
                                + "\(node.outgoingNonOwningCount) · "
                                + "strong in \(node.incomingStrongCount)"
                        )
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 节点详情

private struct MemoryNodeDetailView: View {
    @EnvironmentObject private var settings: AppSettings
    var report: MXMemoryGraphReport
    var nodeID: String
    var onJump: (String, NSRange, Int) -> Void

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }
    private var node: MXMemoryNode? { report.node(id: nodeID) }

    var body: some View {
        List {
            if let node {
                Section {
                    Button {
                        onJump(node.filePath, node.nameRange, node.line)
                    } label: {
                        Label(
                            s.t("跳到类型声明", "Jump to Declaration")
                                + "（\(node.locationText)）",
                            systemImage: "arrow.up.forward.square"
                        )
                    }
                    if node.kind == .protocol {
                        Label(
                            node.isClassConstrained
                                ? s.t("AnyObject 约束：可被 weak 指向",
                                      "AnyObject-constrained: can be weak")
                                : s.t("无 AnyObject 约束：不能 weak，"
                                        + "做 delegate 前先加 : AnyObject",
                                      "No AnyObject constraint: cannot "
                                        + "be weak"),
                            systemImage: node.isClassConstrained
                                ? "checkmark.circle" : "exclamationmark.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(
                            node.isClassConstrained ? Color.green : Color.orange
                        )
                    }
                    if node.inCycle {
                        Label(
                            s.t("此类型落在强引用环上，见提示列表。",
                                  "This type is on a strong cycle; "
                                    + "see the findings list."),
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                } header: {
                    Text("\(node.name) · \(node.kind.title(chinese: chinese))")
                }
                edgeSection(
                    title: s.t("它持有（出边）", "It Owns (Outgoing)"),
                    edges: report.outgoing(from: node.id),
                    emptyText: s.t(
                        "没有指向项目类型的存储属性"
                            + "（系统类型与闭包不在图里）。",
                        "No stored properties referencing project types."
                    ),
                    showTarget: true
                )
                edgeSection(
                    title: s.t("谁持有它（入边）", "Owned By (Incoming)"),
                    edges: report.incoming(to: node.id),
                    emptyText: s.t(
                        "项目内没有类型持有它（可能由系统/入口持有）。",
                        "No project type holds it."
                    ),
                    showTarget: false
                )
            } else {
                Text(s.t("类型已不在扫描结果里，请重新扫描。",
                         "Type no longer in the scan; rescan."))
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(node?.name ?? s.t("类型", "Type"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func edgeSection(
        title: String, edges: [MXMemoryEdge],
        emptyText: String, showTarget: Bool
    ) -> some View {
        Section {
            if edges.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(edges) { edge in
                    Button {
                        onJump(edge.filePath, edge.nameRange, edge.line)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: edgeIcon(edge.strength))
                                .foregroundStyle(edgeColor(edge.strength))
                                .frame(width: 22)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(
                                    showTarget
                                        ? "\(edge.propertyName) → \(edge.toName)"
                                        : "\(edge.fromName).\(edge.propertyName)"
                                )
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.primary)
                                Text(
                                    edge.strength.title(chinese: chinese)
                                        + (edge.isCollection
                                            ? s.t(" · 集合持有",
                                                  " · collection")
                                            : "")
                                        + " · \(edge.typeText)"
                                        + " · \(edge.locationText)"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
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
                }
            }
        } header: {
            HStack {
                Text(title)
                Spacer()
                Text("\(edges.count)").foregroundStyle(.secondary)
            }
        }
    }

    private func edgeIcon(_ strength: MXMemoryEdgeStrength) -> String {
        switch strength {
        case .strong: return "arrow.right.circle.fill"
        case .weak, .unowned, .observed: return "arrow.right.circle"
        case .staticStrong: return "pin.circle.fill"
        }
    }

    private func edgeColor(_ strength: MXMemoryEdgeStrength) -> Color {
        switch strength {
        case .strong: return .orange
        case .weak, .unowned, .observed: return .green
        case .staticStrong: return .purple
        }
    }
}

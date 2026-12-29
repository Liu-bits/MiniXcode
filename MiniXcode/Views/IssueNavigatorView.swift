import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Issue Navigator 问题聚合页（独立页，后续统一接线）。
///
/// 只展示各检查器实际运行后喂入的结果：构建诊断 / Lint /
/// TODO 标记 / 静态检查 / 测试失败统一成一张问题表，可按
/// 严重度/来源/文件/分类分组，筛选、搜索、看计数徽章、
/// 导出 Markdown。没喂过数据的来源在顶部明说「未运行」，
/// 不把没跑过装成没问题；本页自己不触发任何扫描。
struct IssueNavigatorView: View {
    var initialAggregator: MXIssueAggregator
    /// 点问题行时回调（接线后跳编辑器对应行）；nil 时
    /// 点行打开详情。
    var onSelectIssue: ((MXIssue) -> Void)?

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    init(
        initialAggregator: MXIssueAggregator = MXIssueAggregator(),
        onSelectIssue: ((MXIssue) -> Void)? = nil
    ) {
        self.initialAggregator = initialAggregator
        self.onSelectIssue = onSelectIssue
    }

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            IssueNavigatorPane(
                initialAggregator: initialAggregator,
                onSelectIssue: onSelectIssue
            )
            .navigationTitle(
                s.t("问题", "Issues")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
        }
    }
}

/// 可嵌入的问题窗格（嵌入诊断页分段或独立弹层都行）。
/// 数据由外部喂入 initialAggregator；本窗格不自己扫描。
struct IssueNavigatorPane: View {
    @EnvironmentObject private var settings: AppSettings

    /// 聚合器由外部持有并喂入，父视图传入新值即刷新
    /// （不用 @State，免得新结果喂进来页面不更新）。
    private let aggregator: MXIssueAggregator
    @State private var searchText = ""
    @State private var severityFilter: Set<MXIssueSeverity> = []
    @State private var sourceFilter: Set<MXIssueSource> = []
    @State private var onlyWithLocation = false
    @State private var groupBy: MXIssueGroupBy = .severity
    @State private var sort: MXIssueSort = .severityFirst
    @State private var selectedIssue: MXIssue?
    @State private var showExporter = false
    @State private var exportDocument =
        MXIssueExportDocument(data: Data())
    @State private var message: String?

    private let onSelectIssue: ((MXIssue) -> Void)?

    init(
        initialAggregator: MXIssueAggregator = MXIssueAggregator(),
        onSelectIssue: ((MXIssue) -> Void)? = nil
    ) {
        self.aggregator = initialAggregator
        self.onSelectIssue = onSelectIssue
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var query: MXIssueQuery {
        var query = MXIssueQuery()
        query.searchText = searchText
        query.severities = severityFilter
        query.sources = sourceFilter
        query.onlyWithLocation = onlyWithLocation
        query.sort = sort
        query.groupBy = groupBy
        return query
    }

    private var groups: [MXIssueGroup] {
        aggregator.groups(query)
    }

    private var visibleCount: Int {
        groups.reduce(0) { $0 + $1.issues.count }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            content
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .plainText,
            defaultFilename: "issue-report"
        ) { result in
            if case .failure(let error) = result {
                message = error.localizedDescription
            }
        }
        .sheet(item: $selectedIssue) { issue in
            issueDetailSheet(issue)
        }
        .alert(
            s.t("问题", "Issues"),
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button(s.t("好", "OK"), role: .cancel) {
                message = nil
            }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 顶部：徽章计数 + 来源覆盖 + 筛选

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            badgeRow
            sourceCoverageRow
            searchRow
            filterRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .mxGlassBar()
    }

    /// 计数徽章行：点某档严重度即筛选该档，再点取消。
    private var badgeRow: some View {
        HStack(spacing: 8) {
            ForEach(MXIssueSeverity.allCases, id: \.self) { severity in
                severityChip(severity)
            }
            Spacer(minLength: 0)
            exportMenu
        }
    }

    private func severityChip(
        _ severity: MXIssueSeverity
    ) -> some View {
        let count = aggregator.counts[severity]
        let isOn = severityFilter.contains(severity)
        return Button {
            if isOn {
                severityFilter.remove(severity)
            } else {
                severityFilter.insert(severity)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: severity.systemImage)
                    .foregroundStyle(severityColor(severity))
                Text("\(count)")
                    .font(.subheadline.weight(.semibold))
                Text(severity.title(chinese: chinese))
                    .font(.caption)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                isOn
                    ? MXTheme.selection
                    : Color(UIColor.secondarySystemBackground),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isOn ? MXTheme.accent : MXTheme.separator,
                    lineWidth: isOn ? 1 : 0.5
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            severity.title(chinese: chinese) + " \(count)"
        )
        .mxAccessibilitySelected(isOn)
    }

    private var exportMenu: some View {
        Menu {
            Button {
                exportDocument = MXIssueExportDocument(
                    data: Data(markdownText.utf8)
                )
                showExporter = true
            } label: {
                Label(
                    s.t("导出 Markdown", "Export Markdown"),
                    systemImage: "square.and.arrow.up"
                )
            }
            Button {
                UIPasteboard.general.string = markdownText
                message = s.t(
                    "Markdown 报告已复制。",
                    "Markdown report copied."
                )
            } label: {
                Label(
                    s.t("复制 Markdown", "Copy Markdown"),
                    systemImage: "doc.on.doc"
                )
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
        }
        .accessibilityLabel(s.t("导出", "Export"))
    }

    private var markdownText: String {
        MXIssueMarkdownExporter.export(
            aggregator: aggregator,
            query: query,
            chinese: chinese,
            generatedAt: Date()
        )
    }

    /// 来源覆盖：每个来源喂没喂过一目了然。未运行的
    /// 明说未运行，不显示成 0 问题。
    private var sourceCoverageRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(coverageSources, id: \.self) { source in
                    sourceChip(source)
                }
            }
        }
    }

    private var coverageSources: [MXIssueSource] {
        MXIssueSource.allCases.filter {
            $0 != .other
                || aggregator.fedSources.contains(.other)
        }
    }

    private func sourceChip(_ source: MXIssueSource) -> some View {
        let fed = aggregator.fedSources.contains(source)
        let count = aggregator.counts(for: source).total
        let isOn = sourceFilter.contains(source)
        return Button {
            if isOn {
                sourceFilter.remove(source)
            } else {
                sourceFilter.insert(source)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: source.systemImage)
                    .font(.caption)
                Text(source.title(chinese: chinese))
                    .font(.caption)
                Text(fed
                    ? "\(count)"
                    : s.t("未运行", "not run"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(
                        fed ? Color.primary : Color.secondary
                    )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                isOn
                    ? MXTheme.selection
                    : Color(UIColor.secondarySystemBackground),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isOn ? MXTheme.accent : MXTheme.separator,
                    lineWidth: isOn ? 1 : 0.5
                )
            )
            .opacity(fed ? 1 : 0.65)
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(isOn)
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    s.t(
                        "搜索消息、文件、规则…",
                        "Search message, file, rule…"
                    ),
                    text: $searchText
                )
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(
                            systemName: "xmark.circle.fill"
                        )
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        s.t("清除搜索", "Clear search")
                    )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Color(UIColor.secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 10)
            )
            groupMenu
            sortMenu
        }
    }

    private var groupMenu: some View {
        Menu {
            ForEach(MXIssueGroupBy.allCases, id: \.self) { mode in
                Button {
                    groupBy = mode
                } label: {
                    if groupBy == mode {
                        Label(
                            mode.title(chinese: chinese),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(mode.title(chinese: chinese))
                    }
                }
            }
        } label: {
            Image(systemName: "list.bullet.indent")
                .font(.title3)
        }
        .accessibilityLabel(s.t("分组", "Grouping"))
    }

    private var sortMenu: some View {
        Menu {
            ForEach(MXIssueSort.allCases, id: \.self) { mode in
                Button {
                    sort = mode
                } label: {
                    if sort == mode {
                        Label(
                            mode.title(chinese: chinese),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(mode.title(chinese: chinese))
                    }
                }
            }
            Divider()
            Button {
                onlyWithLocation.toggle()
            } label: {
                if onlyWithLocation {
                    Label(
                        s.t(
                            "只看可跳转位置",
                            "Only with location"
                        ),
                        systemImage: "checkmark"
                    )
                } else {
                    Text(s.t(
                        "只看可跳转位置",
                        "Only with location"
                    ))
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.title3)
        }
        .accessibilityLabel(s.t("排序", "Sort"))
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            Text(summaryLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            if query.isFiltering {
                Button(s.t("清除筛选", "Clear Filters")) {
                    clearFilters()
                }
                .font(.caption.weight(.semibold))
            }
        }
    }

    private var summaryLine: String {
        if !aggregator.hasAnyData {
            return s.t(
                "尚无来源喂入数据：先运行构建 / Lint / 扫描 / 测试，"
                    + "结果会汇总到这里。本页不自己扫描。",
                "No source has fed data yet: run a build, lint, "
                    + "scan or tests first and results collect "
                    + "here. This page does not scan by itself."
            )
        }
        var text = s.t(
            "共 \(aggregator.issues.count) 条（去重后）",
            "\(aggregator.issues.count) issues (deduplicated)"
        )
        if query.isFiltering {
            text += s.t(
                "，筛选显示 \(visibleCount) 条",
                ", \(visibleCount) shown"
            )
        }
        let missing = aggregator.missingSources
        if !missing.isEmpty {
            let names = missing
                .map { $0.title(chinese: chinese) }
                .joined(separator: chinese ? "、" : ", ")
            text += s.t(
                "；未运行：\(names)",
                "; not run: \(names)"
            )
        }
        return text
    }

    private func clearFilters() {
        searchText = ""
        severityFilter = []
        sourceFilter = []
        onlyWithLocation = false
    }

    // MARK: 内容：分组列表 / 空状态

    @ViewBuilder
    private var content: some View {
        if groups.isEmpty {
            emptyState
        } else {
            issueList
        }
    }

    private var issueList: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.issues) { issue in
                        issueRow(issue)
                    }
                } header: {
                    groupHeader(group)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func groupHeader(_ group: MXIssueGroup) -> some View {
        HStack(spacing: 6) {
            Text(group.title(chinese: chinese))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let badge = group.counts.badgeText(
                includeInfoAndHint: true
            ) {
                Text(badge)
                    .font(.caption2.weight(.semibold))
            }
            Text("\(group.issues.count)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func issueRow(_ issue: MXIssue) -> some View {
        Button {
            if let onSelectIssue {
                onSelectIssue(issue)
            } else {
                selectedIssue = issue
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                severityIcon(issue.severity)
                issueRowText(issue)
                Spacer(minLength: 0)
                occurrenceBadge(issue)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func severityIcon(
        _ severity: MXIssueSeverity
    ) -> some View {
        VStack(spacing: 2) {
            Image(systemName: severity.systemImage)
                .foregroundStyle(severityColor(severity))
            Text(severity.title(chinese: chinese))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(width: 44)
    }

    private func issueRowText(_ issue: MXIssue) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(issue.message)
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
            issueRowMeta(issue)
        }
    }

    private func issueRowMeta(_ issue: MXIssue) -> some View {
        HStack(spacing: 6) {
            if let location = issue.locationText() {
                Label(location, systemImage: "doc.text")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(issue.sources
                .map { $0.title(chinese: chinese) }
                .joined(separator: " + "))
            if let rule = issue.ruleID {
                Text(rule)
                    .lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func occurrenceBadge(_ issue: MXIssue) -> some View {
        if issue.occurrences > 1 {
            Text("×\(issue.occurrences)")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Color(UIColor.secondarySystemBackground),
                    in: Capsule()
                )
                .accessibilityLabel(s.t(
                    "重复 \(issue.occurrences) 次，已合并",
                    "\(issue.occurrences) occurrences, merged"
                ))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: emptyStateIcon)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(emptyStateTitle)
                .font(.headline)
            Text(emptyStateBody)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if query.isFiltering {
                Button(s.t("清除筛选", "Clear Filters")) {
                    clearFilters()
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var emptyStateIcon: String {
        if !aggregator.hasAnyData {
            return "tray"
        }
        return query.isFiltering
            ? "magnifyingglass"
            : "checkmark.circle"
    }

    private var emptyStateTitle: String {
        if !aggregator.hasAnyData {
            return s.t("还没有数据", "No Data Yet")
        }
        if query.isFiltering {
            return s.t("筛选下无问题", "No Matching Issues")
        }
        return s.t("已喂入来源无问题", "No Issues in Fed Sources")
    }

    private var emptyStateBody: String {
        if !aggregator.hasAnyData {
            return s.t(
                "构建诊断、Lint、TODO 标记、静态检查与测试失败"
                    + "会在各自运行后汇总到这里；本页不自动全量扫描。",
                "Build diagnostics, lint, TODO markers, static "
                    + "analysis and test failures collect here "
                    + "after each checker runs; this page does "
                    + "not scan everything by itself."
            )
        }
        if query.isFiltering {
            return s.t(
                "换个关键词或清除筛选再看。",
                "Try another keyword or clear the filters."
            )
        }
        let missing = aggregator.missingSources
        if missing.isEmpty {
            return s.t(
                "全部来源都已喂入且无问题。",
                "Every source has fed data and reported "
                    + "no issues."
            )
        }
        let names = missing
            .map { $0.title(chinese: chinese) }
            .joined(separator: chinese ? "、" : ", ")
        return s.t(
            "但这些来源还没运行，不能算没问题：\(names)。",
            "But these sources have not run yet, so they "
                + "cannot count as clean: \(names)."
        )
    }

    // MARK: 详情

    private func issueDetailSheet(_ issue: MXIssue) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    detailHeader(issue)
                    detailFields(issue)
                    if let detail = issue.detail {
                        detailBody(detail)
                    }
                    detailActions(issue)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .navigationTitle(s.t("问题详情", "Issue Detail"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("完成", "Done")) {
                        selectedIssue = nil
                    }
                }
            }
        }
    }

    private func detailHeader(_ issue: MXIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: issue.severity.systemImage)
                    .foregroundStyle(
                        severityColor(issue.severity)
                    )
                Text(issue.severity.title(chinese: chinese))
                    .font(.subheadline.weight(.semibold))
                Text(issue.sources
                    .map { $0.title(chinese: chinese) }
                    .joined(separator: " + "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(issue.message)
                .font(.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private func detailFields(_ issue: MXIssue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let location = issue.locationText(fullPath: true) {
                detailField(
                    s.t("位置", "Location"), location
                )
            }
            if let rule = issue.ruleID {
                detailField(s.t("规则", "Rule"), rule)
            }
            if let category = issue.category {
                detailField(s.t("分类", "Category"), category)
            }
            if !issue.origins.isEmpty {
                detailField(
                    s.t("检查器", "Checker"),
                    issue.origins.joined(separator: ", ")
                )
            }
            if issue.occurrences > 1 {
                detailField(
                    s.t("重复次数", "Occurrences"),
                    "\(issue.occurrences)"
                )
            }
        }
    }

    private func detailField(
        _ label: String, _ value: String
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    private func detailBody(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(s.t("详情", "Detail"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(detail)
                .font(.footnote)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private func detailActions(_ issue: MXIssue) -> some View {
        HStack(spacing: 10) {
            if let location = issue.locationText(fullPath: true) {
                Button {
                    UIPasteboard.general.string = location
                    message = s.t(
                        "位置已复制。",
                        "Location copied."
                    )
                } label: {
                    Label(
                        s.t("复制位置", "Copy Location"),
                        systemImage: "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
            }
            Button {
                UIPasteboard.general.string = issue.message
                message = s.t(
                    "消息已复制。",
                    "Message copied."
                )
            } label: {
                Label(
                    s.t("复制消息", "Copy Message"),
                    systemImage: "text.quote"
                )
            }
            .buttonStyle(.bordered)
        }
    }

    private func severityColor(
        _ severity: MXIssueSeverity
    ) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info: return MXTheme.accent
        case .hint: return .secondary
        }
    }
}

/// fileExporter 用的 Markdown 导出文件包装。
struct MXIssueExportDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.plainText, .data]
    }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(
        configuration: WriteConfiguration
    ) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

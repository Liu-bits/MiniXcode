import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 代码覆盖率报告页（独立页，后续统一接线到诊断/命令面板）。
///
/// 数据只能来自用户导入的覆盖率 JSON（xccov / llvm-cov /
/// 通用 files 结构，见 CoverageReport 服务层）：iOS 沙盒读
/// 不到 Mac 上 Xcode 的 DerivedData / .xcresult，MiniXcode
/// 也没有本地测试后端能跑测试生成覆盖率，界面明说这两条，
/// 并给出在 Mac/CI 上导出文件的命令。导入后可汇总、按
/// 覆盖率/未覆盖行排序、搜文件与函数、只看低覆盖、展开
/// 函数级明细，并导出 Markdown / CSV（文件级与函数级）。
struct CoverageReportView: View {
    var initialReport: MXCoverageReport?

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            CoverageReportPane(initialReport: initialReport)
                .navigationTitle(
                    s.t("代码覆盖率", "Code Coverage")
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

/// 可嵌入的覆盖率窗格（不依赖项目与导航栈：导入文件即可看，
/// 嵌入诊断页分段或独立弹层都行）。
struct CoverageReportPane: View {
    @EnvironmentObject private var settings: AppSettings

    @State private var report: MXCoverageReport?
    @State private var showImporter = false
    @State private var showPasteSheet = false
    @State private var pasteText = ""
    @State private var pasteError: String?
    @State private var message: String?
    @State private var searchText = ""
    @State private var sort: MXCoverageFileSort = .coverageAscending
    @State private var onlyLowCoverage = false
    @State private var thresholdPercent = 80
    /// nil = 全部 target；空串 = 无名 target（LLVM 合成）。
    @State private var targetFilter: String?
    @State private var showExporter = false
    @State private var exportDocument =
        MXCoverageExportDocument(data: Data())
    @State private var exportFileName = "coverage-report"
    @State private var exportContentType: UTType = .plainText

    init(initialReport: MXCoverageReport? = nil) {
        _report = State(initialValue: initialReport)
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var query: MXCoverageFileQuery {
        var query = MXCoverageFileQuery()
        query.searchText = searchText
        query.targetName = targetFilter
        query.maximumCoverage = onlyLowCoverage
            ? Double(thresholdPercent) / 100
            : nil
        query.sort = sort
        return query
    }

    var body: some View {
        VStack(spacing: 0) {
            controlsBar
            Divider()
            content
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: Self.importableTypes,
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: exportContentType,
            defaultFilename: exportFileName
        ) { result in
            if case .failure(let error) = result {
                message = error.localizedDescription
            }
        }
        .sheet(isPresented: $showPasteSheet) {
            pasteSheet
        }
        .alert(
            s.t("代码覆盖率", "Code Coverage"),
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button(s.t("好", "OK"), role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: 导入 / 导出动作

    private static var importableTypes: [UTType] {
        var types: [UTType] = [.json, .plainText, .data]
        if let type = UTType(filenameExtension: "xcresult") {
            types.insert(type, at: 0)
        }
        return types
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                adopt(try MXCoverageParser.parse(url: url))
            } catch let error as MXCoverageError {
                message = error.message(chinese: chinese)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func adopt(_ parsed: MXCoverageReport) {
        report = parsed
        searchText = ""
        targetFilter = nil
        onlyLowCoverage = false
    }

    private enum ExportKind {
        case markdown
        case fileCSV
        case functionCSV
    }

    private func prepareExport(_ kind: ExportKind) {
        guard let report else { return }
        let text: String
        switch kind {
        case .markdown:
            text = report.markdownReport(
                chinese: chinese,
                lowThreshold: Double(thresholdPercent) / 100
            )
            exportFileName = "coverage-report"
            exportContentType = UTType(filenameExtension: "md")
                ?? .plainText
        case .fileCSV:
            text = report.csvReport(chinese: chinese)
            exportFileName = "coverage-files"
            exportContentType = UTType(filenameExtension: "csv")
                ?? .commaSeparatedText
        case .functionCSV:
            text = report.functionCSVReport(chinese: chinese)
            exportFileName = "coverage-functions"
            exportContentType = UTType(filenameExtension: "csv")
                ?? .commaSeparatedText
        }
        exportDocument = MXCoverageExportDocument(
            data: Data(text.utf8)
        )
        showExporter = true
    }

    // MARK: 控制栏

    private var controlsBar: some View {
        VStack(spacing: 8) {
            importExportRow
            if report != nil {
                searchRow
                filterRow
            }
        }
        .padding(12)
        .background(MXTheme.sidebarBackground.opacity(0.6))
    }

    private var importExportRow: some View {
        HStack(spacing: 10) {
            Button {
                showImporter = true
            } label: {
                Label(
                    s.t("导入 JSON", "Import JSON"),
                    systemImage: "square.and.arrow.down"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                pasteError = nil
                showPasteSheet = true
            } label: {
                Label(
                    s.t("粘贴 JSON", "Paste JSON"),
                    systemImage: "doc.on.clipboard"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            exportMenu

            Spacer(minLength: 0)

            if report != nil {
                Button(role: .destructive) {
                    report = nil
                    searchText = ""
                    targetFilter = nil
                } label: {
                    Label(
                        s.t("清除", "Clear"),
                        systemImage: "trash"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var exportMenu: some View {
        Menu {
            Button {
                prepareExport(.markdown)
            } label: {
                Label(
                    s.t("导出 Markdown 报告", "Export Markdown"),
                    systemImage: "doc.text"
                )
            }
            Button {
                prepareExport(.fileCSV)
            } label: {
                Label(
                    s.t("导出文件 CSV", "Export File CSV"),
                    systemImage: "tablecells"
                )
            }
            Button {
                prepareExport(.functionCSV)
            } label: {
                Label(
                    s.t("导出函数 CSV", "Export Function CSV"),
                    systemImage: "function"
                )
            }
            Divider()
            Button {
                guard let report else { return }
                UIPasteboard.general.string = report.markdownReport(
                    chinese: chinese,
                    lowThreshold: Double(thresholdPercent) / 100
                )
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
            Label(
                s.t("导出", "Export"),
                systemImage: "square.and.arrow.up"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(report == nil)
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.caption)
                .accessibilityHidden(true)
            TextField(
                s.t(
                    "搜索文件 / 路径 / 函数",
                    "Search files / paths / functions"
                ),
                text: $searchText
            )
            .font(.subheadline)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(s.t("清除搜索", "Clear search"))
            }
        }
    }

    private var filterRow: some View {
        HStack(spacing: 10) {
            sortMenu
            if let report, report.targets.count > 1 {
                targetMenu(report)
            }
            Toggle(
                s.t("只看低覆盖", "Low only"),
                isOn: $onlyLowCoverage
            )
            .font(.caption)
            .fixedSize()
            Picker(
                s.t("低覆盖阈值", "Low threshold"),
                selection: $thresholdPercent
            ) {
                Text("<50%").tag(50)
                Text("<80%").tag(80)
                Text("<90%").tag(90)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 170)
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(MXCoverageFileSort.allCases, id: \.self) { option in
                Button {
                    sort = option
                } label: {
                    if option == sort {
                        Label(
                            option.title(chinese: chinese),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(option.title(chinese: chinese))
                    }
                }
            }
        } label: {
            Label(
                sort.title(chinese: chinese),
                systemImage: "arrow.up.arrow.down"
            )
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func targetMenu(
        _ report: MXCoverageReport
    ) -> some View {
        Menu {
            Button {
                targetFilter = nil
            } label: {
                if targetFilter == nil {
                    Label(
                        s.t("全部 target", "All targets"),
                        systemImage: "checkmark"
                    )
                } else {
                    Text(s.t("全部 target", "All targets"))
                }
            }
            ForEach(report.targets) { target in
                Button {
                    targetFilter = target.name
                } label: {
                    if targetFilter == target.name {
                        Label(
                            target.displayName(chinese: chinese),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(target.displayName(chinese: chinese))
                    }
                }
            }
        } label: {
            Label(
                targetFilter.map {
                    $0.isEmpty
                        ? s.t("全部文件", "All Files") : $0
                } ?? s.t("全部 target", "All targets"),
                systemImage: "target"
            )
            .font(.caption)
            .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        if let report {
            reportList(report)
        } else {
            emptyContent
        }
    }

    private var emptyContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                MXEmptyState(
                    systemImage: "percent",
                    title: s.t(
                        "还没有覆盖率报告",
                        "No coverage report yet"
                    ),
                    message: s.t(
                        "导入 xccov 或 llvm-cov 导出的覆盖率 JSON，"
                            + "在这里看汇总、低覆盖文件与函数明细。",
                        "Import coverage JSON exported by xccov or "
                            + "llvm-cov to see totals, low-coverage "
                            + "files and function detail."
                    ),
                    tint: .green,
                    fillsSpace: false
                ) {
                    Button {
                        showImporter = true
                    } label: {
                        Label(
                            s.t("导入覆盖率 JSON", "Import Coverage JSON"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                }
                howToExportCard
                honestCard
            }
            .padding(16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    private var howToExportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                s.t(
                    "文件从哪来（在 Mac / CI 上导出）",
                    "Where the file comes from (export on Mac / CI)"
                ),
                systemImage: "terminal"
            )
            .font(.subheadline.weight(.semibold))
            commandText(
                title: "xccov",
                command: MXCoverageSourceKind.xccov.exportCommand
            )
            commandText(
                title: "llvm-cov",
                command: MXCoverageSourceKind.llvm.exportCommand
            )
            Text(s.t(
                "导出后经「文件」App、AirDrop 或 iCloud Drive "
                    + "把 coverage.json 弄到这台设备，再点上方导入。",
                "Then bring coverage.json to this device via Files, "
                    + "AirDrop or iCloud Drive and import it above."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private func commandText(
        title: String, command: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(command)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var honestCard: some View {
        Label {
            Text(honestText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.green)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private var honestText: String {
        s.t(
            "诚实边界：iOS 沙盒读不到 Mac 上 Xcode 的 "
                + "DerivedData / .xcresult，MiniXcode 也没有本地"
                + "测试后端，不能跑测试生成覆盖率——这里只解析"
                + "你导入的导出文件。数字以报告原值为准，缺字段"
                + "时推导并在「解析提示」里说明；LLVM 函数行数"
                + "由 regions 推导，是近似值。",
            "Honest limits: the iOS sandbox cannot read Xcode's "
                + "DerivedData / .xcresult on a Mac, and MiniXcode "
                + "has no local test backend to run tests and "
                + "generate coverage — this page only parses the "
                + "file you import. Numbers come from the report; "
                + "missing fields are derived and noted under "
                + "parse notes. LLVM function line counts are "
                + "approximated from regions."
        )
    }

    // MARK: 报告列表

    private func reportList(
        _ report: MXCoverageReport
    ) -> some View {
        List {
            honestSection
            summarySection(report)
            if report.targets.count > 1
                || !(report.targets.first?.name.isEmpty ?? true) {
                targetsSection(report)
            }
            filesSection(report)
            if !report.unassignedFunctions.isEmpty {
                unassignedSection(report)
            }
            if !report.warnings.isEmpty {
                warningsSection(report)
            }
        }
        .listStyle(.insetGrouped)
    }

    private var honestSection: some View {
        Section {
            Label {
                Text(honestText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.green)
            }
        }
    }

    private func summarySection(
        _ report: MXCoverageReport
    ) -> some View {
        Section {
            VStack(spacing: 10) {
                summaryHeadline(report)
                ProgressView(value: report.lineCoverage, total: 1)
                    .tint(bandColor(report.band))
                    .accessibilityHidden(true)
                summaryChips(report)
                if report.totalsDifferFromFileSum {
                    totalsDifferNote(report)
                }
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text(s.t("汇总", "Summary"))
                Spacer()
                Text(
                    report.sourceKind.title(chinese: chinese)
                        + (report.sourceFileName.map {
                            " · \($0)"
                        } ?? "")
                )
                .lineLimit(1)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func summaryHeadline(
        _ report: MXCoverageReport
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(report.percentText)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(bandColor(report.band))
            VStack(alignment: .leading, spacing: 2) {
                Label(
                    report.band.title(chinese: chinese),
                    systemImage: report.band.systemImage
                )
                .font(.subheadline.weight(.medium))
                Text(s.t(
                    "已覆盖 \(report.coveredLines) / "
                        + "可执行 \(report.executableLines) 行，"
                        + "未覆盖 \(report.uncoveredLines) 行",
                    "\(report.coveredLines) of "
                        + "\(report.executableLines) lines covered, "
                        + "\(report.uncoveredLines) uncovered"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func summaryChips(
        _ report: MXCoverageReport
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    icon: "doc.text",
                    text: "\(report.fileCount) "
                        + s.t("文件", "files")
                )
                chip(
                    icon: "function",
                    text: "\(report.functionCount) "
                        + s.t("函数", "functions")
                )
                chip(
                    icon: "xmark.circle",
                    text: "\(report.uncoveredFunctionCount) "
                        + s.t("未执行", "never run")
                )
                chip(
                    icon: "exclamationmark.triangle",
                    text: "\(report.lowCoverageFiles(threshold: Double(thresholdPercent) / 100).count) "
                        + s.t(
                            "个文件 <\(thresholdPercent)%",
                            "files <\(thresholdPercent)%"
                        )
                )
                if let average = report.averageFileCoverage {
                    chip(
                        icon: "percent",
                        text: s.t("文件平均 ", "Mean ")
                            + MXCoverageFormat.percentText(average)
                    )
                }
                chip(
                    icon: "checkmark.circle.fill",
                    text: "\(report.fileCount(in: .excellent)) "
                        + s.t("优 ≥90%", "excellent ≥90%")
                )
                chip(
                    icon: "xmark.circle.fill",
                    text: "\(report.fileCount(in: .zero)) "
                        + s.t("零覆盖", "zero")
                )
            }
        }
    }

    private func totalsDifferNote(
        _ report: MXCoverageReport
    ) -> some View {
        Label {
            Text(s.t(
                "头条总数与文件行数之和不一致（文件合计 "
                    + "\(report.summedFileCoveredLines)/"
                    + "\(report.summedFileExecutableLines)），"
                    + "头条可能含未列出的文件。",
                "Headline totals differ from the file sum "
                    + "(\(report.summedFileCoveredLines)/"
                    + "\(report.summedFileExecutableLines)); "
                    + "the headline may include unlisted files."
            ))
            .font(.caption)
            .foregroundStyle(.orange)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private func chip(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(MXTheme.sidebarBackground))
            .overlay(
                Capsule().strokeBorder(
                    Color.secondary.opacity(0.25)
                )
            )
    }

    // MARK: Target

    @ViewBuilder
    private func targetsSection(
        _ report: MXCoverageReport
    ) -> some View {
        Section {
            ForEach(report.targets) { target in
                targetRow(target)
            }
        } header: {
            HStack {
                Text("Target")
                Spacer()
                Text("\(report.targets.count)")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func targetRow(_ target: MXCoverageTarget) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "target")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(target.displayName(chinese: chinese))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                percentBadge(
                    text: target.percentText,
                    band: MXCoverageFormat.band(
                        coverage: target.lineCoverage,
                        executableLines: target.executableLines,
                        hasLineCounts: target.hasLineCounts
                    )
                )
            }
            ProgressView(value: target.lineCoverage, total: 1)
                .tint(bandColor(MXCoverageFormat.band(
                    coverage: target.lineCoverage,
                    executableLines: target.executableLines,
                    hasLineCounts: target.hasLineCounts
                )))
                .accessibilityHidden(true)
            Text(s.t(
                "\(target.coveredLines)/\(target.executableLines) 行"
                    + " · 未覆盖 \(target.uncoveredLines)"
                    + " · \(target.files.count) 个文件",
                "\(target.coveredLines)/\(target.executableLines) "
                    + "lines · \(target.uncoveredLines) uncovered"
                    + " · \(target.files.count) files"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 文件与函数

    @ViewBuilder
    private func filesSection(
        _ report: MXCoverageReport
    ) -> some View {
        let visible = report.files(matching: query)
        Section {
            if visible.isEmpty {
                Text(s.t(
                    "没有匹配筛选的文件。放宽搜索或关掉"
                        + "「只看低覆盖」再试。",
                    "No files match. Widen the search or turn "
                        + "off Low only."
                ))
                .foregroundStyle(.secondary)
            } else {
                ForEach(visible) { file in
                    fileDisclosure(file)
                }
            }
        } header: {
            HStack {
                Text(s.t("文件", "Files"))
                Spacer()
                Text("\(visible.count)/\(report.fileCount)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "点文件展开函数级明细（最差在前）。"
                    + "无可执行行的文件不算低覆盖。",
                "Tap a file for function detail, worst first. "
                    + "Files with no executable lines are not "
                    + "counted as low coverage."
            ))
        }
    }

    private func fileDisclosure(
        _ file: MXCoverageFile
    ) -> some View {
        DisclosureGroup {
            if file.functions.isEmpty {
                noFunctionDetail(file)
            } else {
                ForEach(file.functionsByCoverageAscending) {
                    function in
                    functionRow(function)
                }
            }
        } label: {
            fileLabel(file)
        }
    }

    private func noFunctionDetail(
        _ file: MXCoverageFile
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(s.t(
                "报告未包含这个文件的函数级明细。",
                "The report has no function detail for this file."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            if let summary = file.functionsSummary {
                Text(s.t(
                    "函数汇总：\(summary.covered)/\(summary.count)"
                        + "（\(MXCoverageFormat.percentText(summary.coverage))）",
                    "Functions: \(summary.covered)/\(summary.count) "
                        + "(\(MXCoverageFormat.percentText(summary.coverage)))"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let summary = file.regionsSummary {
                Text(s.t(
                    "区域汇总：\(summary.covered)/\(summary.count)"
                        + "（\(MXCoverageFormat.percentText(summary.coverage))）",
                    "Regions: \(summary.covered)/\(summary.count) "
                        + "(\(MXCoverageFormat.percentText(summary.coverage)))"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let summary = file.branchesSummary {
                Text(s.t(
                    "分支汇总：\(summary.covered)/\(summary.count)"
                        + "（\(MXCoverageFormat.percentText(summary.coverage))）",
                    "Branches: \(summary.covered)/\(summary.count) "
                        + "(\(MXCoverageFormat.percentText(summary.coverage)))"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func fileLabel(_ file: MXCoverageFile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(file.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if !file.targetName.isEmpty {
                    Text(file.targetName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                percentBadge(text: file.percentText, band: file.band)
            }
            Text(file.path)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            ProgressView(value: file.lineCoverage, total: 1)
                .tint(bandColor(file.band))
                .accessibilityHidden(true)
            fileCountsLine(file)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(file.name)，\(file.percentText)，"
                + file.band.title(chinese: chinese)
        )
    }

    private func fileCountsLine(
        _ file: MXCoverageFile
    ) -> some View {
        HStack(spacing: 8) {
            Text(s.t(
                "\(file.coveredLines)/\(file.executableLines) 行",
                "\(file.coveredLines)/\(file.executableLines) lines"
            ))
            Text(s.t(
                "未覆盖 \(file.uncoveredLines)",
                "\(file.uncoveredLines) uncovered"
            ))
            if let total = file.totalFunctionCount,
               let covered = file.coveredFunctionCount {
                Text(s.t(
                    "函数 \(covered)/\(total)",
                    "functions \(covered)/\(total)"
                ))
            }
            Spacer(minLength: 0)
            Text(file.band.title(chinese: chinese))
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func functionRow(
        _ function: MXCoverageFunction
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(
                    systemName: function.isUncovered
                        ? "xmark.circle.fill"
                        : "function"
                )
                .foregroundStyle(
                    function.isUncovered
                        ? Color.red : Color.secondary
                )
                .font(.caption)
                .accessibilityHidden(true)
                Text(function.name)
                    .font(.caption.monospaced())
                    .lineLimit(2)
                Spacer(minLength: 0)
                percentBadge(
                    text: function.percentText, band: function.band
                )
            }
            functionCountsLine(function)
        }
        .accessibilityElement(children: .combine)
    }

    private func functionCountsLine(
        _ function: MXCoverageFunction
    ) -> some View {
        HStack(spacing: 8) {
            if let line = function.lineNumber {
                Text(s.t("第 \(line) 行", "line \(line)"))
            }
            if let count = function.executionCount {
                Text(s.t(
                    "执行 \(count) 次",
                    "\(count) executions"
                ))
            }
            if function.hasLineCounts {
                Text(
                    "\(function.coveredLines)/"
                        + "\(function.executableLines) "
                        + s.t("行", "lines")
                )
            }
            if function.isUncovered {
                Text(s.t("从未执行", "never executed"))
                    .foregroundStyle(.red)
            }
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func unassignedSection(
        _ report: MXCoverageReport
    ) -> some View {
        Section {
            ForEach(
                report.unassignedFunctions.sorted(
                    by: MXCoverageFunction.lowCoverageFirst
                )
            ) { function in
                functionRow(function)
            }
        } header: {
            HStack {
                Text(s.t("未归属函数", "Unassigned Functions"))
                Spacer()
                Text("\(report.unassignedFunctions.count)")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(s.t(
                "这些函数的 filenames 对不上报告里的任何文件，"
                    + "单列出来不丢弃。",
                "These functions' filenames match no file in the "
                    + "report; listed separately, not dropped."
            ))
        }
    }

    @ViewBuilder
    private func warningsSection(
        _ report: MXCoverageReport
    ) -> some View {
        Section {
            ForEach(report.warnings, id: \.kind) { warning in
                Label {
                    Text(warning.message(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text(s.t("解析提示", "Parse Notes"))
        }
    }

    // MARK: 粘贴导入

    private var pasteSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text(s.t(
                    "把 xccov / llvm-cov 导出的覆盖率 JSON "
                        + "粘贴到这里。只在本机解析，不上传。",
                    "Paste coverage JSON exported by xccov or "
                        + "llvm-cov. Parsed on device only."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                TextEditor(text: $pasteText)
                    .font(.caption.monospaced())
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(
                                Color.secondary.opacity(0.3)
                            )
                    )
                if let pasteError {
                    Label(pasteError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(
                            maxWidth: .infinity, alignment: .leading
                        )
                }
            }
            .padding(16)
            .navigationTitle(s.t("粘贴覆盖率 JSON", "Paste Coverage JSON"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) {
                        showPasteSheet = false
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(s.t("导入", "Import")) {
                        importPasted()
                    }
                    .disabled(
                        pasteText.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                }
            }
        }
    }

    private func importPasted() {
        do {
            adopt(try MXCoverageParser.parse(text: pasteText))
            pasteText = ""
            pasteError = nil
            showPasteSheet = false
        } catch let error as MXCoverageError {
            pasteError = error.message(chinese: chinese)
        } catch {
            pasteError = error.localizedDescription
        }
    }

    // MARK: 小部件

    private func percentBadge(
        text: String, band: MXCoverageBand
    ) -> some View {
        Text(text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(bandColor(band).opacity(0.15))
            )
            .foregroundStyle(bandColor(band))
    }

    private func bandColor(_ band: MXCoverageBand) -> Color {
        switch band {
        case .noExecutableLines: return .secondary
        case .zero: return .red
        case .low: return .orange
        case .fair: return .yellow
        case .good: return .green.opacity(0.75)
        case .excellent: return .green
        }
    }
}

/// fileExporter 用的覆盖率导出文件包装（Markdown / CSV 共用）。
struct MXCoverageExportDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.plainText, .commaSeparatedText, .data]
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

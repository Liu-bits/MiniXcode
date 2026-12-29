import SwiftUI

/// Lint 检查结果页（当前文件 / 全项目共用）。
///
/// 纯逻辑在 CodeLint（MXCodeLinter）：这里只展示报告、
/// 按严重程度筛选、点条目跳到源码、可修复项一键修复
/// （单条或全部，修复后立刻重新检查并刷新列表）。
/// 宿主负责真正的跳转与落盘口径：
/// - 当前文件：修复只改编辑缓冲（与格式化一致，未保存
///   圆点会亮，用户自己决定何时保存）；
/// - 全项目：修复写回各文件并保存（与全项目替换一致），
///   点「修复全部」前有确认框明说。
struct LintView: View {
    var title: String
    var isProjectScope: Bool
    /// 点条目跳转（宿主打开文件并选中问题区间）。
    var onJump: (MXLintIssue) -> Void
    /// 修复单条，返回修复后重新检查的报告；
    /// 返回 nil 表示原文已变、修复被跳过。
    var onFix: (MXLintIssue, MXCancellationFlag) async -> MXLintReport?
    /// 修复全部可修复项，返回新报告与应用/跳过计数。
    var onFixAll: (MXCancellationFlag) async -> (
        report: MXLintReport, applied: Int, skipped: Int
    )
    /// 重新检查（不改任何文件）。
    var onRerun: (MXCancellationFlag) async -> MXLintReport

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var report: MXLintReport
    @State private var filter: Filter = .all
    @State private var message: String?
    @State private var showFixAllConfirm = false
    @State private var isBusy = false
    @State private var busyLabel = ""
    @State private var operationFlag: MXCancellationFlag?
    @State private var operationGeneration = 0

    init(
        title: String,
        initialReport: MXLintReport,
        isProjectScope: Bool,
        onJump: @escaping (MXLintIssue) -> Void,
        onFix: @escaping (MXLintIssue, MXCancellationFlag) async -> MXLintReport?,
        onFixAll: @escaping (MXCancellationFlag) async -> (
            report: MXLintReport, applied: Int, skipped: Int
        ),
        onRerun: @escaping (MXCancellationFlag) async -> MXLintReport
    ) {
        self.title = title
        self.isProjectScope = isProjectScope
        self.onJump = onJump
        self.onFix = onFix
        self.onFixAll = onFixAll
        self.onRerun = onRerun
        _report = State(initialValue: initialReport)
    }

    private enum Filter: String, CaseIterable {
        case all
        case error
        case warning
        case info
        case fixable

        func title(chinese: Bool) -> String {
            switch self {
            case .all: return chinese ? "全部" : "All"
            case .error: return chinese ? "错误" : "Errors"
            case .warning: return chinese ? "警告" : "Warnings"
            case .info: return chinese ? "提示" : "Info"
            case .fixable: return chinese ? "可修复" : "Fixable"
            }
        }

        func matches(_ issue: MXLintIssue) -> Bool {
            switch self {
            case .all: return true
            case .error: return issue.severity == .error
            case .warning: return issue.severity == .warning
            case .info: return issue.severity == .info
            case .fixable: return issue.isFixable
            }
        }
    }

    private var chinese: Bool { settings.language.isChinese }
    private var s: MXStrings { settings.strings }

    private var filteredIssues: [MXLintIssue] {
        report.issues.filter { filter.matches($0) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if report.isClean {
                    MXEmptyState(
                        systemImage: "checkmark.seal.fill",
                        title: s.t("没有发现问题", "No issues found"),
                        message: summaryText,
                        tint: .green
                    ) {
                        Button(s.t("重新检查", "Run again")) {
                            rerun()
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                    }
                } else {
                    List {
                        Section {
                            summaryRow
                            Picker(
                                s.t("筛选", "Filter"),
                                selection: $filter
                            ) {
                                ForEach(Filter.allCases, id: \.self) {
                                    item in
                                    Text(item.title(chinese: chinese))
                                        .tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            if let message {
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } footer: {
                            Text(footerText)
                        }
                        if filteredIssues.isEmpty {
                            Section {
                                MXEmptyState(
                                    systemImage: "line.3.horizontal.decrease.circle",
                                    title: s.t(
                                        "此筛选下没有问题",
                                        "Nothing under this filter"
                                    ),
                                    message: s.t(
                                        "换个筛选看看，或重新检查。",
                                        "Try another filter, or run again."
                                    ),
                                    fillsSpace: false
                                ) {}
                            }
                        } else if isProjectScope {
                            ForEach(
                                groupedFiltered
                            ) { group in
                                Section {
                                    ForEach(group.issues) { issue in
                                        issueRow(issue)
                                    }
                                } header: {
                                    Text(
                                        "\(group.filePath)"
                                            + "（\(group.issues.count)）"
                                    )
                                    .textCase(nil)
                                }
                            }
                        } else {
                            Section {
                                ForEach(filteredIssues) { issue in
                                    issueRow(issue)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        rerun()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isBusy)
                    .accessibilityLabel(
                        s.t("重新检查", "Run lint again")
                    )
                    Button {
                        showFixAllConfirm = true
                    } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .disabled(report.fixableCount == 0 || isBusy)
                    .accessibilityLabel(
                        s.t(
                            "修复全部可修复项（\(report.fixableCount) 处）",
                            "Fix all fixable issues (\(report.fixableCount))"
                        )
                    )
                }
            }
            .confirmationDialog(
                s.t(
                    "修复全部 \(report.fixableCount) 处可修复问题？",
                    "Fix all \(report.fixableCount) fixable issues?"
                ),
                isPresented: $showFixAllConfirm,
                titleVisibility: .visible
            ) {
                Button(s.t("修复全部", "Fix all")) {
                    fixAll()
                }
                Button(s.t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(
                    isProjectScope
                        ? s.t(
                            "将改动多个文件并保存落盘。原文在检查后被改过的位置会跳过并计数。",
                            "Changes are written to the files and saved. Spots changed since the check are skipped and counted."
                        )
                        : s.t(
                            "只改当前编辑缓冲，不自动保存。原文在检查后被改过的位置会跳过并计数。",
                            "Only the edit buffer changes; nothing is saved automatically. Spots changed since the check are skipped and counted."
                        )
                )
            }
        }
        .overlay {
            if isBusy {
                ZStack {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(busyLabel)
                            .font(.subheadline)
                        Button(s.t("取消", "Cancel")) {
                            cancelOperation()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(18)
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(
                            cornerRadius: 14, style: .continuous
                        )
                    )
                }
                .accessibilityElement(children: .contain)
            }
        }
        .onDisappear {
            cancelOperation(showMessage: false)
        }
        .presentationDetents([.medium, .large])
    }

    private var groupedFiltered: [MXLintFileGroup] {
        MXLintFileGroup.group(filteredIssues)
    }

    private var summaryText: String {
        var parts: [String] = []
        if chinese {
            parts.append(
                "已扫 \(report.scannedFileCount) 个 Swift 文件、"
                    + "\(report.scannedLineCount) 行"
            )
            if report.suppressedCount > 0 {
                parts.append(
                    "\(report.suppressedCount) 处被抑制注释挡下"
                )
            }
            if report.usedSwiftLintConfig {
                parts.append("已叠加 .swiftlint.yml 子集")
            }
        } else {
            parts.append(
                "Scanned \(report.scannedFileCount) Swift files, "
                    + "\(report.scannedLineCount) lines"
            )
            if report.suppressedCount > 0 {
                parts.append(
                    "\(report.suppressedCount) suppressed by comments"
                )
            }
            if report.usedSwiftLintConfig {
                parts.append(".swiftlint.yml subset applied")
            }
        }
        return parts.joined(separator: chinese ? "；" : "; ")
    }

    private var footerText: String {
        s.t(
            "本地静态检查（无类型推断），结果是建议、不阻止构建。规则开关与行长阈值在设置「Lint 检查」里调；代码里可用 // swiftlint:disable:next 规则名 抑制单行。\(summaryText)。",
            "On-device static checks without type inference; findings are advice and never block builds. Rule switches and the line-length limit live in Settings > Lint; suppress one line with // swiftlint:disable:next <rule>. \(summaryText)."
        )
    }

    private var summaryRow: some View {
        HStack(spacing: 14) {
            countChip(
                severity: .error, count: report.errorCount
            )
            countChip(
                severity: .warning, count: report.warningCount
            )
            countChip(
                severity: .info, count: report.infoCount
            )
            Spacer()
            if report.fixableCount > 0 {
                Label(
                    s.t(
                        "\(report.fixableCount) 处可修复",
                        "\(report.fixableCount) fixable"
                    ),
                    systemImage: "wand.and.stars"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(MXTheme.accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func countChip(
        severity: MXLintSeverity, count: Int
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: severity.systemImage)
                .foregroundStyle(color(for: severity))
            Text("\(count)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(severity.title(chinese: chinese))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .opacity(count == 0 ? 0.45 : 1)
    }

    private func color(for severity: MXLintSeverity) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info: return MXTheme.accent
        }
    }

    private func issueRow(_ issue: MXLintIssue) -> some View {
        // 跳转区与修复按钮是两个独立按钮：整行 onTapGesture
        // 会和行内修复按钮同时触发（修完又跳走），不能用。
        HStack(alignment: .top, spacing: 10) {
            Button {
                onJump(issue)
                dismiss()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: issue.severity.systemImage)
                        .foregroundStyle(color(for: issue.severity))
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(issue.rule.title(chinese: chinese))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(issue.rule.rawValue)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(issue.line):\(issue.column)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(issue.message(chinese: chinese))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(
                                horizontal: false, vertical: true
                            )
                        if !issue.snippet.isEmpty {
                            Text(issue.snippet)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(
                s.t("点按跳到源码", "Tap to jump to source")
            )
            if issue.isFixable {
                Button {
                    fix(issue)
                } label: {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isBusy)
                .accessibilityLabel(
                    s.t(
                        "修复第 \(issue.line) 行的\(issue.rule.title(chinese: true))",
                        "Fix \(issue.rule.title(chinese: false)) on line \(issue.line)"
                    )
                )
            }
        }
    }

    private func beginOperation(
        _ label: String,
        run: @escaping @MainActor (MXCancellationFlag) async -> Void
    ) {
        guard !isBusy else { return }
        operationFlag?.cancel()
        operationGeneration &+= 1
        let generation = operationGeneration
        let flag = MXCancellationFlag()
        operationFlag = flag
        isBusy = true
        busyLabel = label
        Task { @MainActor in
            await run(flag)
            guard generation == operationGeneration, !flag.isCancelled
            else { return }
            isBusy = false
            busyLabel = ""
        }
    }

    private func cancelOperation(showMessage: Bool = true) {
        operationGeneration &+= 1
        operationFlag?.cancel()
        operationFlag = nil
        isBusy = false
        busyLabel = ""
        if showMessage {
            message = s.t("已取消。", "Cancelled.")
        }
    }

    private func rerun() {
        beginOperation(s.t("正在重新检查…", "Re-checking…")) { flag in
            let newReport = await onRerun(flag)
            guard !flag.isCancelled else { return }
            report = newReport
            message = newReport.isClean
                ? nil
                : s.t(
                    "已重新检查，共 \(newReport.issues.count) 处问题。",
                    "Re-checked: \(newReport.issues.count) issues."
                )
        }
    }

    private func fix(_ issue: MXLintIssue) {
        beginOperation(
            s.t("正在修复并重新检查…", "Fixing and re-checking…")
        ) { flag in
            let result = await onFix(issue, flag)
            guard !flag.isCancelled else { return }
            guard let newReport = result else {
                message = s.t(
                    "这处原文在检查后被改过，已跳过；重新检查后再修。",
                    "This spot changed since the check and was skipped; run again, then fix."
                )
                return
            }
            report = newReport
            message = s.t(
                "已修复 1 处，剩余 \(newReport.issues.count) 处问题。",
                "Fixed 1 issue; \(newReport.issues.count) remaining."
            )
        }
    }

    private func fixAll() {
        beginOperation(
            s.t("正在修复全部并重新检查…", "Fixing all and re-checking…")
        ) { flag in
            let outcome = await onFixAll(flag)
            guard !flag.isCancelled else { return }
            report = outcome.report
            if outcome.skipped > 0 {
                message = s.t(
                    "已修复 \(outcome.applied) 处，\(outcome.skipped) 处因原文变化或重叠跳过，剩余 \(outcome.report.issues.count) 处。",
                    "Fixed \(outcome.applied); \(outcome.skipped) skipped (changed or overlapping); \(outcome.report.issues.count) remaining."
                )
            } else {
                message = s.t(
                    "已修复 \(outcome.applied) 处，剩余 \(outcome.report.issues.count) 处问题。",
                    "Fixed \(outcome.applied) issues; \(outcome.report.issues.count) remaining."
                )
            }
        }
    }
}

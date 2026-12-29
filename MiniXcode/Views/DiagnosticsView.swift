import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 诊断页：单元测试 / 性能日志 / 崩溃日志 / 内存图 / 线程 / 网络 / 能耗 / 启动八个页签。
/// 页签栏用横向滚动芯片而非分段控件：八段挤在 iPhone 宽度里
/// 图标+文字必截断，芯片各自定宽、整排可滚，选中项自动滚入可见区。
///
/// 诚实边界（界面里也明说）：
/// - 测试：用例从项目源码真扫描发现，结果来自真日志解析；
///   本机编译运行要等编译器内部库接入，点「运行」会报清卡点。
/// - 性能：采样的是 MiniXcode 自身进程（mach/getrusage 真读数）；
///   目标 App 性能要等真机调试后端。
/// - 崩溃：iOS 沙盒读不到系统崩溃目录，需从系统「分析数据」
///   导出 .ips 后导入，或粘贴文本导入；解析是真解析。
/// - 内存：源码静态引用图 + 引用循环提示（MemoryGraphView），
///   不是运行时堆快照，界面明说。
/// - 线程：源码静态并发形态清单 + 线程提示
///   （ThreadInspectorView），不是运行时线程检查器，界面明说。
/// - 网络：源码静态网络形态清单 + 网络提示
///   （NetworkInspectorView），不是运行时抓包，界面明说。
/// - 能耗：源码静态能耗形态清单 + 能耗提示
///   （EnergyInspectorView），不是运行时耗电测量，界面明说。
/// - 启动：源码静态启动路径形态清单 + 启动性能提示
///   （LaunchInspectorView），不是启动耗时实测，界面明说。
struct DiagnosticsView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int

    init(store: WorkspaceStore, initialTab: Int = 0) {
        _store = ObservedObject(wrappedValue: store)
        _tab = State(initialValue: initialTab)
    }

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabBar
                Divider()
                Group {
                    switch tab {
                    case 1:
                        PerformancePane(store: store)
                    case 2:
                        CrashLogPane(store: store)
                    case 3:
                        MemoryGraphPane(
                            store: store,
                            onJumpedToFile: { dismiss() }
                        )
                    case 4:
                        ThreadInspectorPane(
                            store: store,
                            onJumpedToFile: { dismiss() }
                        )
                    case 5:
                        NetworkInspectorPane(
                            store: store,
                            onJumpedToFile: { dismiss() }
                        )
                    case 6:
                        EnergyInspectorPane(
                            store: store,
                            onJumpedToFile: { dismiss() }
                        )
                    case 7:
                        LaunchInspectorPane(
                            store: store,
                            onJumpedToFile: { dismiss() }
                        )
                    default:
                        TestRunnerPane(store: store, onJumpedToFile: { dismiss() })
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(s.t("诊断", "Diagnostics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .onAppear {
                store.refreshTestDiscovery()
                store.performance.refreshLatest()
                store.crashLogs.reload()
            }
        }
    }

    // MARK: - 页签栏（横向滚动芯片）

    private struct DiagnosticTab: Identifiable {
        var id: Int
        var title: String
        var systemImage: String
    }

    /// id 与 body 里 switch 的 tab 值一一对应，不要重排。
    private var tabs: [DiagnosticTab] {
        [
            DiagnosticTab(id: 0, title: s.t("测试", "Tests"),
                          systemImage: "checkmark.circle"),
            DiagnosticTab(id: 1, title: s.t("性能", "Perf"),
                          systemImage: "speedometer"),
            DiagnosticTab(id: 2, title: s.t("崩溃", "Crash"),
                          systemImage: "exclamationmark.octagon"),
            DiagnosticTab(id: 3, title: s.t("内存", "Memory"),
                          systemImage: "memorychip"),
            DiagnosticTab(id: 4, title: s.t("线程", "Threads"),
                          systemImage: "arrow.triangle.branch"),
            DiagnosticTab(id: 5, title: s.t("网络", "Network"),
                          systemImage: "network"),
            DiagnosticTab(id: 6, title: s.t("能耗", "Energy"),
                          systemImage: "bolt"),
            DiagnosticTab(id: 7, title: s.t("启动", "Launch"),
                          systemImage: "play.circle"),
        ]
    }

    private var tabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tabs) { item in
                        tabChip(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            // 深链 initialTab 落在靠后页签（如启动）时，
            // iPhone 上它本在屏外：出现即滚到选中项，不带动画。
            .onAppear {
                proxy.scrollTo(tab, anchor: .center)
            }
            .onChange(of: tab) { newTab in
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(newTab, anchor: .center)
                }
            }
        }
    }

    private func tabChip(_ item: DiagnosticTab) -> some View {
        let isOn = tab == item.id
        return Button {
            guard !isOn else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                tab = item.id
            }
        } label: {
            Label(item.title, systemImage: item.systemImage)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                // 芯片按内容定宽、绝不压缩截断；
                // 放不下靠整排横向滚动（iPhone 防截断的关键）。
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(
                    Capsule().fill(
                        isOn
                            ? MXTheme.accent
                            : Color.secondary.opacity(0.12)
                    )
                )
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .mxAccessibilitySelected(isOn)
    }
}

// MARK: - 测试页签

private struct TestRunnerPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    var onJumpedToFile: () -> Void

    @State private var searchText = ""
    @State private var showPasteLog = false
    @State private var blockerMessage: String?

    private var s: MXStrings { settings.strings }
    private var runner: TestRunCoordinator { store.testRunner }

    private var visibleGroups: [(suite: String, tests: [DiscoveredTestCase])] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !query.isEmpty else { return runner.groupedBySuite }
        return runner.groupedBySuite.compactMap { group in
            let tests = group.tests.filter {
                $0.name.lowercased().contains(query)
                    || $0.suiteName.lowercased().contains(query)
                    || $0.filePath.lowercased().contains(query)
            }
            return tests.isEmpty ? nil : (group.suite, tests)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controlsBar
            if let blockerMessage {
                Label(blockerMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                Divider()
            }
            if runner.discovered.isEmpty {
                emptyState
            } else {
                testList
            }
        }
        .sheet(isPresented: $showPasteLog) {
            PasteImportView(
                store: store,
                title: s.t("导入测试日志", "Import Test Log"),
                hint: s.t(
                    "粘贴 Xcode / xcodebuild / GitHub Actions 的完整测试输出，"
                        + "含 Test Case ... passed/failed 行即可解析。",
                    "Paste full test output from Xcode / xcodebuild / GitHub Actions; "
                        + "lines like Test Case ... passed/failed are parsed."
                )
            ) { text in
                store.importTestLog(text)
            }
        }
    }

    private var controlsBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    blockerMessage = store.attemptRunTests()
                } label: {
                    Label(
                        "\(s.t("运行选中", "Run Selected"))"
                            + " (\(runner.selectedTests.count))",
                        systemImage: "play.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(store.currentProject == nil)

                Button {
                    store.refreshTestDiscovery()
                    blockerMessage = nil
                } label: {
                    Label(s.t("重新扫描", "Rescan"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    showPasteLog = true
                } label: {
                    Label(s.t("导入日志", "Import Log"),
                          systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .accessibilityHidden(true)
                TextField(
                    s.t("搜索用例 / 套件 / 文件", "Search tests / suites / files"),
                    text: $searchText
                )
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                if !runner.discovered.isEmpty {
                    Button(s.t("全选", "All")) { runner.selectAll() }
                        .font(.caption)
                    Button(s.t("全不选", "None")) { runner.deselectAll() }
                        .font(.caption)
                }
            }
            if let record = runner.lastRecord {
                recordSummary(record)
            }
        }
        .padding(12)
        .background(MXTheme.sidebarBackground.opacity(0.6))
    }

    private func recordSummary(_ record: TestRunRecord) -> some View {
        let summary = record.summary
        return HStack(spacing: 12) {
            summaryChip(
                icon: "checkmark.circle.fill", color: .green,
                text: "\(summary.passedCount) \(s.t("通过", "passed"))"
            )
            summaryChip(
                icon: "xmark.circle.fill", color: .red,
                text: "\(summary.failedCount) \(s.t("失败", "failed"))"
            )
            summaryChip(
                icon: "forward.circle.fill", color: .secondary,
                text: "\(summary.skippedCount) \(s.t("跳过", "skipped"))"
            )
            Text(String(
                format: s.t("总耗时 %.2f 秒", "%.2fs total"),
                summary.totalDurationSeconds
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(role: .destructive) {
                runner.clearRecord()
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .accessibilityLabel(s.t("清除测试结果", "Clear test results"))
        }
        .overlay(alignment: .bottomLeading) {
            Text("\(record.sourceDescription) · "
                + record.importedAt.formatted(
                    date: .abbreviated, time: .shortened
                ))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .offset(y: 14)
        }
        .padding(.bottom, 12)
    }

    private func summaryChip(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
        }
        .font(.caption.weight(.medium))
    }

    private var testList: some View {
        List {
            ForEach(visibleGroups, id: \.suite) { group in
                Section {
                    ForEach(group.tests) { testCase in
                        testRow(testCase)
                    }
                } header: {
                    HStack {
                        Text(group.suite)
                        Spacer()
                        Text("\(group.tests.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if visibleGroups.isEmpty {
                Text(s.t("没有匹配搜索的用例。", "No tests match the search."))
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func testRow(_ testCase: DiscoveredTestCase) -> some View {
        let result = runner.result(for: testCase)
        return HStack(alignment: .top, spacing: 10) {
            Button {
                runner.setSelected(
                    testCase, selected: !runner.isSelected(testCase)
                )
            } label: {
                Image(systemName: runner.isSelected(testCase)
                    ? "checkmark.square.fill" : "square")
                    .foregroundStyle(runner.isSelected(testCase)
                        ? MXTheme.accent : Color.secondary)
                    .font(.body)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.t(
                "勾选 \(testCase.name)", "Select \(testCase.name)"
            ))
            .mxAccessibilityToggleValue(
                runner.isSelected(testCase),
                onText: s.t("已勾选", "Selected"),
                offText: s.t("未勾选", "Not selected")
            )

            outcomeIcon(result?.outcome)

            Button {
                // 失败断言位置优先，其次用例定义位置。
                let jumped: Bool
                if let result, let file = result.failureFilePath {
                    jumped = store.openFile(
                        atPath: file, line: result.failureLine
                    )
                } else {
                    jumped = store.openFile(
                        atPath: testCase.filePath, line: testCase.line
                    )
                }
                if jumped { onJumpedToFile() }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(testCase.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(testCase.framework.displayName)
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(
                                Color.secondary.opacity(0.15)
                            ))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        if let duration = result?.durationSeconds {
                            Text(String(format: "%.3fs", duration))
                                .font(MXTheme.codeFont(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("\(testCase.filePath):\(testCase.line)")
                        .font(MXTheme.codeFont(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let message = result?.failureMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func outcomeIcon(_ outcome: TestOutcome?) -> some View {
        switch outcome {
        case .passed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel(s.t("已通过", "Passed"))
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityLabel(s.t("已失败", "Failed"))
        case .skipped:
            Image(systemName: "forward.circle.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(s.t("已跳过", "Skipped"))
        case nil:
            Image(systemName: "circle.dashed")
                .foregroundStyle(.tertiary)
                .accessibilityLabel(s.t("未运行", "Not run"))
        }
    }

    private var emptyState: some View {
        MXEmptyState(
            systemImage: "checkmark.circle",
            title: store.currentProject == nil
                ? s.t("还没有项目", "No project yet")
                : s.t("没有发现测试用例", "No tests found"),
            message: store.currentProject == nil
                ? s.t("先新建或打开一个项目。",
                      "Create or open a project first.")
                : s.t(
                    "新建一个测试文件，或在源码里写 XCTestCase 子类 / @Test 函数后重新扫描。",
                    "Create a test file, or add an XCTestCase subclass / @Test function and rescan."
                ),
            tint: .green
        ) {
            VStack(spacing: 10) {
                if store.currentProject != nil {
                    Button {
                        if store.createTestFile() {
                            blockerMessage = nil
                        }
                    } label: {
                        Label(s.t("新建测试文件", "New Test File"),
                              systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Text(s.t(
                    "当前版本暂不支持在本机编译运行测试；在此之前可导入"
                        + " Xcode / Actions 的测试日志查看真实结果。",
                    "Running tests on-device is not supported in this version yet; "
                        + "until then import Xcode / Actions test logs for real results."
                ))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

// MARK: - 性能页签

private struct PerformancePane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings

    @State private var sessionLabel = ""
    @State private var chartMetric: ChartMetric = .memory
    @State private var copiedSessionID: UUID?

    private var s: MXStrings { settings.strings }
    private var monitor: PerformanceMonitor { store.performance }

    private enum ChartMetric: String, CaseIterable {
        case memory, cpu
    }

    var body: some View {
        List {
            currentSection
            recordingSection
            historySection
        }
        .listStyle(.insetGrouped)
    }

    private var currentSection: some View {
        Section {
            if let sample = monitor.latestSample {
                LabeledContent(
                    s.t("常驻内存", "Resident memory"),
                    value: bytesText(sample.residentMemoryBytes)
                )
                LabeledContent(
                    "CPU",
                    value: sample.cpuPercent.map {
                        String(format: "%.1f%%", $0)
                    } ?? s.t("需第二次采样", "needs a second sample")
                )
                LabeledContent(
                    s.t("热状态", "Thermal state"),
                    value: thermalText(sample.thermalState)
                )
                LabeledContent(
                    s.t("低电量模式", "Low Power Mode"),
                    value: sample.isLowPowerMode
                        ? s.t("开", "On") : s.t("关", "Off")
                )
                LabeledContent(
                    s.t("设备可用空间", "Free space"),
                    value: bytesText(sample.freeDiskBytes)
                )
                LabeledContent(
                    s.t("采样时间", "Sampled at"),
                    value: sample.date.formatted(
                        date: .omitted, time: .standard
                    )
                )
            } else {
                Text(s.t("暂无读数。", "No reading yet."))
                    .foregroundStyle(.secondary)
            }
            Button {
                monitor.refreshLatest()
            } label: {
                Label(s.t("刷新读数", "Refresh"),
                      systemImage: "arrow.clockwise")
            }
        } header: {
            Text(s.t("当前读数（MiniXcode 自身）", "Current (MiniXcode itself)"))
        } footer: {
            Text(s.t(
                "采样对象是 MiniXcode 自身进程（内存与 CPU 为实时读数）。"
                    + "当前版本还不能采集目标 App 的性能数据。",
                "Sampling MiniXcode's own process (live memory and CPU readings). "
                    + "Target-app performance is not available in this version yet."
            ))
        }
    }

    private var recordingSection: some View {
        Section(s.t("记录", "Recording")) {
            if let session = monitor.currentSession {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.label)
                            .font(.subheadline.weight(.medium))
                        Text("\(session.samples.count) "
                            + s.t("个采样点 · 每秒一次", "samples · 1/sec")
                            + " · \(s.t("峰值内存", "peak")) "
                            + bytesText(session.peakMemoryBytes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        monitor.stopRecording()
                    } label: {
                        Label(s.t("停止", "Stop"), systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                chart(for: session)
            } else {
                TextField(
                    s.t("记录名称（可空）", "Session label (optional)"),
                    text: $sessionLabel
                )
                .autocorrectionDisabled()
                Button {
                    monitor.startRecording(label: sessionLabel)
                    sessionLabel = ""
                } label: {
                    Label(s.t("开始记录", "Start Recording"),
                          systemImage: "record.circle")
                }
            }
        }
    }

    @ViewBuilder
    private func chart(for session: PerformanceSession) -> some View {
        let values: [Double] = session.samples.compactMap { sample in
            switch chartMetric {
            case .memory:
                return sample.residentMemoryBytes.map(Double.init)
            case .cpu:
                return sample.cpuPercent
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Picker(s.t("指标", "Metric"), selection: $chartMetric) {
                Text(s.t("内存", "Memory")).tag(ChartMetric.memory)
                Text("CPU").tag(ChartMetric.cpu)
            }
            .pickerStyle(.segmented)
            if values.count >= 2 {
                PerformanceChart(values: values)
                    .frame(height: 120)
                Text(chartCaption(session: session, values: values))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(s.t("采样中，曲线会出现在这里。",
                         "Sampling… the chart will appear here."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func chartCaption(
        session: PerformanceSession, values: [Double]
    ) -> String {
        switch chartMetric {
        case .memory:
            return "\(s.t("峰值", "Peak")) \(bytesText(session.peakMemoryBytes))"
                + " · \(s.t("平均", "Avg")) \(bytesText(session.averageMemoryBytes))"
        case .cpu:
            let peak = session.peakCPUPercent.map {
                String(format: "%.1f%%", $0)
            } ?? "-"
            let average = session.averageCPUPercent.map {
                String(format: "%.1f%%", $0)
            } ?? "-"
            return "\(s.t("峰值", "Peak")) \(peak) · \(s.t("平均", "Avg")) \(average)"
        }
    }

    private var historySection: some View {
        Section {
            if monitor.sessions.isEmpty {
                Text(s.t("还没有性能记录。点「开始记录」采样一段，停止后保存在这里。",
                         "No sessions yet. Start recording; stopped sessions are kept here."))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            ForEach(monitor.sessions) { session in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(session.label)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Text(session.startedAt.formatted(
                            date: .abbreviated, time: .shortened
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(sessionSummary(session))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Button {
                            UIPasteboard.general.string =
                                PerformanceMonitor.plainTextReport(for: session)
                            copiedSessionID = session.id
                        } label: {
                            Label(
                                copiedSessionID == session.id
                                    ? s.t("已复制", "Copied")
                                    : s.t("复制报告", "Copy Report"),
                                systemImage: copiedSessionID == session.id
                                    ? "checkmark" : "doc.on.doc"
                            )
                        }
                        Button(role: .destructive) {
                            monitor.deleteSession(id: session.id)
                        } label: {
                            Label(s.t("删除", "Delete"), systemImage: "trash")
                        }
                        Spacer()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            .onDelete { offsets in
                for index in offsets
                where monitor.sessions.indices.contains(index) {
                    monitor.deleteSession(id: monitor.sessions[index].id)
                }
            }
            if !monitor.sessions.isEmpty {
                Button(role: .destructive) {
                    monitor.clearHistory()
                } label: {
                    Label(s.t("清空全部记录", "Clear All Sessions"),
                          systemImage: "trash")
                }
            }
        } header: {
            Text("\(s.t("历史记录", "History")) (\(monitor.sessions.count))")
        }
    }

    private func sessionSummary(_ session: PerformanceSession) -> String {
        let duration = String(format: "%.0f", session.durationSeconds)
        let cpu = session.averageCPUPercent.map {
            String(format: "%.1f%%", $0)
        } ?? "-"
        return "\(duration)s · \(session.samples.count) "
            + s.t("采样点", "samples")
            + " · \(s.t("峰值内存", "peak mem")) "
            + bytesText(session.peakMemoryBytes)
            + " · \(s.t("平均 CPU", "avg CPU")) \(cpu)"
            + " · \(s.t("最高热状态", "worst thermal")) "
            + thermalText(session.worstThermalState ?? "unknown")
    }

    private func bytesText(_ bytes: Int64?) -> String {
        bytes.map {
            ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory)
        } ?? s.t("不可用", "Unavailable")
    }

    private func thermalText(_ state: String) -> String {
        switch state {
        case "nominal": return s.t("正常", "Nominal")
        case "fair": return s.t("轻微发热", "Fair")
        case "serious": return s.t("明显发热", "Serious")
        case "critical": return s.t("过热", "Critical")
        default: return s.t("未知", "Unknown")
        }
    }
}

/// 极简折线图：真采样点连线 + 面积填充，不引 Charts 依赖。
private struct PerformanceChart: View {
    var values: [Double]

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let minValue = values.min() ?? 0
            let maxValue = values.max() ?? 1
            let span = max(maxValue - minValue, maxValue * 0.05, 1)
            let points: [CGPoint] = values.enumerated().map { index, value in
                let x = values.count > 1
                    ? width * CGFloat(index) / CGFloat(values.count - 1)
                    : width / 2
                let y = height
                    - CGFloat((value - minValue) / span) * (height - 8) - 4
                return CGPoint(x: x, y: y)
            }
            ZStack {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: CGPoint(x: first.x, y: height))
                    points.forEach { path.addLine(to: $0) }
                    if let last = points.last {
                        path.addLine(to: CGPoint(x: last.x, y: height))
                    }
                    path.closeSubpath()
                }
                .fill(MXTheme.accent.opacity(0.15))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(MXTheme.accent, lineWidth: 2)
            }
        }
    }
}

// MARK: - 崩溃页签

private struct CrashLogPane: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings

    @State private var showFileImporter = false
    @State private var showPasteImport = false
    @State private var importError: String?

    private var s: MXStrings { settings.strings }
    private var crashLogs: CrashLogStore { store.crashLogs }

    var body: some View {
        List {
            Section {
                Button {
                    showFileImporter = true
                } label: {
                    Label(s.t("从文件导入（.ips / .crash）",
                              "Import File (.ips / .crash)"),
                          systemImage: "folder")
                }
                Button {
                    showPasteImport = true
                } label: {
                    Label(s.t("粘贴文本导入", "Paste Log Text"),
                          systemImage: "doc.on.clipboard")
                }
                if let importError {
                    Label(importError,
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text(s.t("导入", "Import"))
            } footer: {
                Text(s.t(
                    "iOS 沙盒读不到系统崩溃目录。真机崩溃日志在「设置 → "
                        + "隐私与安全性 → 分析与改进 → 分析数据」里，"
                        + "选 App 名开头的 .ips 分享/存到文件后从这里导入；"
                        + "Xcode Organizer 导出的 .crash 也可以。",
                    "The sandbox cannot read system crash logs. On device, open "
                        + "Settings → Privacy & Security → Analytics & Improvements "
                        + "→ Analytics Data, save the app's .ips to Files, then "
                        + "import it here. Xcode Organizer .crash files also work."
                ))
            }

            Section {
                if crashLogs.reports.isEmpty {
                    MXEmptyState(
                        systemImage: "exclamationmark.octagon",
                        title: s.t("还没有崩溃日志", "No crash logs yet"),
                        message: s.t(
                            "导入一份 .ips 后，异常类型与崩溃线程帧会出现在这里。",
                            "Import an .ips and the exception and crashed-thread frames will appear here."
                        ),
                        compact: true,
                        fillsSpace: false
                    )
                    .listRowBackground(Color.clear)
                }
                ForEach(crashLogs.reports) { report in
                    NavigationLink {
                        CrashReportDetailView(store: store, report: report)
                    } label: {
                        crashRow(report)
                    }
                }
                .onDelete { offsets in
                    for index in offsets
                    where crashLogs.reports.indices.contains(index) {
                        do {
                            try crashLogs.delete(crashLogs.reports[index])
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                }
                if crashLogs.unparseableFileCount > 0 {
                    Text("\(crashLogs.unparseableFileCount) "
                        + s.t("个文件无法解析（不是崩溃日志格式）。",
                              "file(s) could not be parsed (not a crash log format)."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("\(s.t("崩溃日志", "Crash Logs")) (\(crashLogs.reports.count))")
            }
        }
        .listStyle(.insetGrouped)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: crashContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let report = try crashLogs.importReport(from: url)
                    importError = nil
                    store.log(.success, "已导入崩溃日志：\(report.summaryText)")
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showPasteImport) {
            PasteImportView(
                store: store,
                title: s.t("粘贴崩溃日志", "Paste Crash Log"),
                hint: s.t(
                    "粘贴 .ips 或旧版 .crash 的全文。",
                    "Paste the full text of an .ips or legacy .crash log."
                )
            ) { text in
                do {
                    let report = try crashLogs.importReport(
                        text: text, preferredFileName: "pasted-crash.ips"
                    )
                    importError = nil
                    store.log(.success, "已导入崩溃日志：\(report.summaryText)")
                    return true
                } catch {
                    store.lastError = error.localizedDescription
                    return false
                }
            }
        }
    }

    private var crashContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .data]
        for ext in ["ips", "crash"] {
            if let type = UTType(filenameExtension: ext) {
                types.insert(type, at: 0)
            }
        }
        return types
    }

    private func crashRow(_ report: CrashReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(report.processName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let exception = report.exceptionType {
                    Text(exception)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.red.opacity(0.15)))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text((report.crashedAt ?? report.importedAt).formatted(
                    date: .abbreviated, time: .shortened
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let symbol = report.appFrames.first?.symbol {
                Text(symbol)
                    .font(MXTheme.codeFont(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text("\(report.frames.count) \(s.t("帧", "frames"))"
                + " · \(report.appFrames.count) App \(s.t("帧", "frames"))"
                + (report.osVersion.map { " · \($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 崩溃详情

private struct CrashReportDetailView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    var report: CrashReport

    @State private var showRawText = false
    @State private var copiedSummary = false
    @State private var actionError: String?

    private var s: MXStrings { settings.strings }

    var body: some View {
        List {
            Section(s.t("摘要", "Summary")) {
                // ViewBuilder 单层最多 10 个子视图：12 行拆两个 Group
                // （Group 在 List 里透明展开，行样式/分隔线不变）。
                Group {
                LabeledContent(s.t("进程", "Process"), value: report.processName)
                if let bundleID = report.bundleIdentifier {
                    LabeledContent("Bundle ID", value: bundleID)
                }
                if let version = report.appVersion {
                    LabeledContent(s.t("版本", "Version"), value: version)
                }
                if let os = report.osVersion {
                    LabeledContent(s.t("系统", "OS"), value: os)
                }
                if let device = report.deviceModel {
                    LabeledContent(s.t("设备", "Device"), value: device)
                }
                if let crashedAt = report.crashedAt {
                    LabeledContent(
                        s.t("崩溃时间", "Crashed at"),
                        value: crashedAt.formatted(
                            date: .abbreviated, time: .standard
                        )
                    )
                }
                }
                Group {
                if let exception = report.exceptionType {
                    LabeledContent(s.t("异常", "Exception"), value: exception)
                }
                if let codes = report.exceptionCodes {
                    LabeledContent(s.t("异常码", "Codes"), value: codes)
                }
                if let reason = report.terminationReason {
                    LabeledContent(s.t("终止原因", "Termination"), value: reason)
                }
                if let thread = report.crashedThreadName {
                    LabeledContent(s.t("崩溃线程", "Crashed thread"),
                                   value: thread)
                }
                HStack(spacing: 14) {
                    Button {
                        UIPasteboard.general.string = report.plainTextSummary
                        copiedSummary = true
                    } label: {
                        Label(copiedSummary
                            ? s.t("已复制", "Copied")
                            : s.t("复制摘要", "Copy Summary"),
                              systemImage: copiedSummary
                                ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: store.crashLogs.fileURL(for: report)) {
                        Label(s.t("分享原文件", "Share File"),
                              systemImage: "square.and.arrow.up")
                    }
                    Spacer()
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                if let actionError {
                    Text(actionError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                }
            }

            Section {
                if report.frames.isEmpty {
                    Text(s.t("这份日志里没有解析到崩溃线程帧，看原文确认。",
                             "No crashed-thread frames parsed; check the raw text."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(report.frames) { frame in
                    frameRow(frame)
                }
            } header: {
                Text("\(s.t("崩溃线程帧", "Crashed Thread Frames"))"
                    + " (\(report.frames.count))")
            } footer: {
                Text(s.t("高亮的是 App 自身镜像的帧，先看这些；"
                         + "没有符号名的帧只显示镜像与偏移，不编造函数名。",
                         "Highlighted frames belong to the app itself; start there. "
                         + "Frames without symbols show image + offset only."))
            }

            Section {
                Toggle(s.t("显示原文", "Show Raw Text"), isOn: $showRawText)
                if showRawText {
                    Text(report.rawText)
                        .font(MXTheme.codeFont(size: 11))
                        .textSelection(.enabled)
                }
                Button(role: .destructive) {
                    do {
                        try store.crashLogs.delete(report)
                        dismiss()
                    } catch {
                        actionError = error.localizedDescription
                    }
                } label: {
                    Label(s.t("删除这份日志", "Delete This Log"),
                          systemImage: "trash")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(report.processName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func frameRow(_ frame: CrashFrame) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(frame.index)")
                .font(MXTheme.codeFont(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(frame.symbol ?? frame.imageName)
                    .font(MXTheme.codeFont(size: 12))
                    .foregroundStyle(frame.isAppFrame ? Color.primary : Color.secondary)
                    .fontWeight(frame.isAppFrame ? .semibold : .regular)
                Text("\(frame.imageName) · \(frame.address)"
                    + (frame.symbolOffset.map { " + \($0)" } ?? ""))
                    .font(MXTheme.codeFont(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if frame.isAppFrame {
                Text("App")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(MXTheme.accent.opacity(0.15)))
                    .foregroundStyle(MXTheme.accent)
            }
        }
        .padding(.vertical, 1)
    }
}

// MARK: - 粘贴导入（测试日志 / 崩溃日志共用）

private struct PasteImportView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var title: String
    var hint: String
    /// 返回 true 表示导入成功（关弹层）；false 时读 store.lastError 内联展示。
    var onImport: (String) -> Bool

    @State private var text = ""
    @State private var errorText: String?

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                if let errorText {
                    Label(errorText,
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
                TextEditor(text: $text)
                    .font(MXTheme.codeFont())
                    .padding(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(MXTheme.separator.opacity(0.6))
                    )
                    .padding(.horizontal, 12)
                HStack(spacing: 12) {
                    Button {
                        if let pasted = UIPasteboard.general.string {
                            text = pasted
                            errorText = nil
                        } else {
                            errorText = s.t("剪贴板里没有文本。",
                                            "No text on the clipboard.")
                        }
                    } label: {
                        Label(s.t("从剪贴板粘贴", "Paste from Clipboard"),
                              systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Text("\(text.count) \(s.t("字", "chars"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("导入", "Import")) {
                        if onImport(text) {
                            dismiss()
                        } else {
                            errorText = store.lastError
                                ?? s.t("导入失败。", "Import failed.")
                            store.lastError = nil
                        }
                    }
                    .disabled(text.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty)
                }
            }
        }
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 构建页：诊断 / 日志 / IPA 产物 / Archive 归档四段，
/// 接 BuildCoordinator。Archive 用 Scheme 的 Archive 配置
/// 构建并组装 .xcarchive，归档页签可再导出 IPA/ZIP/
/// ExportOptions.plist（不做分发重签、不上传）。
///
/// 诚实边界：编译器内部库未接入时，点构建会真跑流水线并在编译阶段
/// 如实失败（诊断为空、日志写明原因、没有假 IPA）。后端接入后
/// 同一页面直接展示真诊断与真产物，点诊断跳文件行。
struct BuildView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var tab = 0
    @State private var diagnosticFilter: DiagnosticFilter = .all
    @State private var logFilter: BuildLogFilter = .all
    @State private var logSearchText = ""
    @State private var exportDocument: IPAFileDocument?
    @State private var exportFileName = "App.ipa"
    @State private var exportContentType: UTType =
        UTType(filenameExtension: "ipa") ?? .data
    @State private var showExporter = false
    @State private var copiedLog = false
    @State private var showDestination = false
    @State private var archiveExportMethod: ArchiveExportMethod =
        .development
    @State private var actionError: String?

    private var build: BuildCoordinator { store.build }
    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private enum DiagnosticFilter: String, CaseIterable {
        case all, errors, warnings
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerCard
                Picker(s.t("构建", "Build"), selection: $tab) {
                    Text("\(s.t("诊断", "Issues")) \(build.diagnostics.count)").tag(0)
                    Text(s.t("日志", "Log")).tag(1)
                    Text("\(s.t("产物", "Artifacts")) \(build.artifacts.count)").tag(2)
                    Text("\(s.t("归档", "Archives")) \(build.archives.count)").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(12)
                Divider()
                Group {
                    switch tab {
                    case 1: logPane
                    case 2: artifactsPane
                    case 3: archivesPane
                    default: diagnosticsPane
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(s.t("构建", "Build"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFileName
            ) { result in
                if case .failure(let error) = result {
                    actionError = error.localizedDescription
                }
            }
            .sheet(isPresented: $showDestination) {
                DestinationView(store: store) {
                    // 已在构建页：关掉目标页即可，不再叠一层。
                    showDestination = false
                }
            }
            .alert(
                s.t("提示", "Notice"),
                isPresented: Binding(
                    get: { actionError != nil },
                    set: { if !$0 { actionError = nil } }
                )
            ) {
                Button(s.t("好", "OK"), role: .cancel) {}
            } message: {
                Text(actionError ?? "")
            }
            .onAppear {
                build.refreshArtifacts()
                build.refreshArchives()
            }
        }
    }

    // MARK: - 头部：状态 / 选项 / 构建按钮

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if build.isBuilding {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(s.t("构建中", "Building"))
                }
                Text(build.pipelineState.displayText)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer()
                if build.isBuilding {
                    Button(role: .destructive) {
                        build.cancelBuild()
                    } label: {
                        Label(s.t("取消", "Cancel"), systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        if store.archive() {
                            tab = 3
                        } else if let message = store.lastError {
                            actionError = message
                            store.lastError = nil
                        }
                    } label: {
                        Label("Archive", systemImage: "archivebox")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.currentProject == nil || store.debugger.state.isActive)
                    .accessibilityHint(s.t(
                        "用 Archive 配置构建并组装 .xcarchive",
                        "Build with the Archive configuration into an .xcarchive"
                    ))
                    Button {
                        if !store.run(), let message = store.lastError {
                            actionError = message
                            store.lastError = nil
                        }
                    } label: {
                        Label(s.t("构建", "Build"), systemImage: "hammer.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(store.currentProject == nil || store.debugger.state.isActive)
                }
            }

            if let progress = build.progress, build.isBuilding {
                if let fraction = progress.fraction {
                    ProgressView(value: fraction)
                        .accessibilityLabel(s.t("构建进度", "Build progress"))
                        .accessibilityValue("\(Int(fraction * 100))%")
                }
                Text(progress.stageDescription
                    + (progress.currentFile.map { " · \($0)" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Group {
                if let project = store.currentProject,
                   BuildCoordinator.containsCFamilySources(in: project) {
                    Label(
                        s.t(
                            "这个项目包含 C/C++ 文件：可以编辑，但当前版本不支持在设备上编译 C/C++。要生成 IPA，请在 Mac 上用 Xcode 构建。",
                            "This project contains C/C++ files: you can edit them, but on-device C/C++ compilation is not supported in this version. Build the IPA with Xcode on a Mac."
                        ),
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 2)
                }
                Text(build.capabilities.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let scheme = store.selectedScheme {
                Text("Scheme：\(scheme.name) · \(scheme.summaryText)"
                    + " · Archive \(scheme.archiveConfiguration.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                showDestination = true
            } label: {
                let destination = RunDestination(
                    storageValue: store.destination
                )
                HStack(spacing: 6) {
                    Image(systemName: destination.kind.systemImage)
                    Text(s.t("目标", "Destination")
                        + "：\(destination.displayName(chinese: settings.language.isChinese))"
                        + " · \(destination.kind.statusText(chinese: settings.language.isChinese))")
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                }
                .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityHint(s.t(
                "打开运行目标页：模拟器说明与真机目标说明",
                "Open destination page: simulator details and "
                    + "physical-device notes"
            ))
            Text(store.toolchainReady
                ? s.t("工具链：已就绪", "Toolchain: ready")
                : s.t("工具链：未就绪", "Toolchain: not ready"))
                .font(.caption)
                .foregroundStyle(store.toolchainReady ? Color.secondary : Color.orange)

            HStack(spacing: 16) {
                Picker(s.t("Run 优化", "Run optimization"), selection: optimizationBinding) {
                    Text("Debug (-Onone)").tag(CompilerOptimization.none)
                    Text("Release (-O)").tag(CompilerOptimization.speed)
                    Text(s.t("体积 (-Osize)", "Size (-Osize)")).tag(CompilerOptimization.size)
                }
                .pickerStyle(.menu)
                .font(.subheadline)
                .disabled(build.isBuilding)

                Toggle(s.t("允许未签名 IPA", "Allow unsigned IPA"),
                       isOn: allowUnsignedBinding)
                    .font(.subheadline)
                    .disabled(build.isBuilding)
            }
            if build.allowUnsignedIPA, store.signingIdentity == nil {
                Text(s.t(
                    "未签名 IPA 不能直接安装，需用侧载工具再签名。",
                    "An unsigned IPA cannot be installed directly; re-sign it with a sideloading tool."
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
            if store.currentProject == nil {
                Text(s.t("还没有项目，先新建或打开一个项目再构建。",
                         "No project yet. Create or open a project first."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mxGlassCard()
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    /// 优化等级的单一数据源是当前 Scheme：这里改等于改 Scheme
    /// 并持久化；无 Scheme（无项目）时退回构建协调器的临时值。
    private var optimizationBinding: Binding<CompilerOptimization> {
        Binding(
            get: { store.selectedScheme?.optimization ?? build.optimization },
            set: { value in
                build.optimization = value
                if var scheme = store.selectedScheme,
                   scheme.optimization != value {
                    scheme.optimization = value
                    _ = store.updateScheme(scheme)
                }
            }
        )
    }

    private var allowUnsignedBinding: Binding<Bool> {
        Binding(
            get: { build.allowUnsignedIPA },
            set: { build.allowUnsignedIPA = $0 }
        )
    }

    // MARK: - 诊断

    private var visibleDiagnostics: [CompilerDiagnostic] {
        switch diagnosticFilter {
        case .all:
            return build.sortedDiagnostics
        case .errors:
            return build.sortedDiagnostics.filter { $0.severity == .error }
        case .warnings:
            return build.sortedDiagnostics.filter { $0.severity == .warning }
        }
    }

    private var diagnosticsPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                summaryChip(
                    icon: "xmark.octagon.fill", color: .red,
                    text: "\(build.diagnosticSummary.errorCount) \(s.t("错误", "errors"))"
                )
                summaryChip(
                    icon: "exclamationmark.triangle.fill", color: .orange,
                    text: "\(build.diagnosticSummary.warningCount) \(s.t("警告", "warnings"))"
                )
                summaryChip(
                    icon: "info.circle.fill", color: .secondary,
                    text: "\(build.diagnosticSummary.noteCount) \(s.t("注记", "notes"))"
                )
                Spacer()
                Picker(s.t("筛选", "Filter"), selection: $diagnosticFilter) {
                    Text(s.t("全部", "All")).tag(DiagnosticFilter.all)
                    Text(s.t("错误", "Errors")).tag(DiagnosticFilter.errors)
                    Text(s.t("警告", "Warnings")).tag(DiagnosticFilter.warnings)
                }
                .pickerStyle(.menu)
                .font(.subheadline)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()

            if visibleDiagnostics.isEmpty {
                emptyState(
                    icon: "checkmark.seal",
                    text: emptyDiagnosticsText
                )
            } else {
                List {
                    ForEach(DiagnosticFileGroup.groupedByFile(visibleDiagnostics)) { group in
                        Section {
                            ForEach(group.diagnostics) { diagnostic in
                                diagnosticRowButton(diagnostic)
                            }
                        } header: {
                            diagnosticGroupHeader(group)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func diagnosticRowButton(
        _ diagnostic: CompilerDiagnostic
    ) -> some View {
        Group {
            if diagnostic.filePath != nil {
                Button {
                    if store.openDiagnostic(diagnostic) {
                        dismiss()
                    } else {
                        actionError = s.t(
                            "这个文件已不在项目中，无法跳转。",
                            "That file is no longer in the project, so it cannot be opened."
                        )
                    }
                } label: {
                    diagnosticRow(diagnostic)
                }
                .buttonStyle(.plain)
            } else {
                diagnosticRow(diagnostic)
            }
        }
    }

    private func diagnosticGroupHeader(
        _ group: DiagnosticFileGroup
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(group.fileName ?? s.t("其他", "Other"))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Text(diagnosticGroupCountText(group))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .textCase(nil)
    }

    private func diagnosticGroupCountText(
        _ group: DiagnosticFileGroup
    ) -> String {
        let counts = group.counts
        var parts: [String] = []
        if counts.errorCount > 0 {
            parts.append("\(counts.errorCount) \(s.t("错误", "errors"))")
        }
        if counts.warningCount > 0 {
            parts.append("\(counts.warningCount) \(s.t("警告", "warnings"))")
        }
        if counts.noteCount > 0 {
            parts.append("\(counts.noteCount) \(s.t("注记", "notes"))")
        }
        return parts.joined(separator: " · ")
    }

    private var emptyDiagnosticsText: String {
        if build.isBuilding {
            return s.t("构建中，诊断会出现在这里。", "Building… issues will appear here.")
        }
        if visibleDiagnostics.isEmpty, !build.diagnostics.isEmpty {
            return s.t("当前筛选下没有诊断。", "No diagnostics match this filter.")
        }
        if !build.hasBuilt {
            return s.t("还没有构建过。点右上角「构建」后，编译诊断会出现在这里。",
                       "No build yet. Tap Build and compiler issues will appear here.")
        }
        if build.diagnostics.isEmpty {
            return s.t("上次构建没有产生诊断（可能在编译前就失败了，看「日志」）。",
                       "The last build produced no diagnostics (it may have failed before compiling; see Log).")
        }
        return s.t("当前筛选下没有诊断。", "No diagnostics match this filter.")
    }

    private func summaryChip(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
        }
        .font(.caption.weight(.medium))
    }

    private func diagnosticRow(_ diagnostic: CompilerDiagnostic) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: severityIcon(diagnostic.severity))
                .foregroundStyle(severityColor(diagnostic.severity))
                .padding(.top, 1)
                .accessibilityLabel(severityLabel(diagnostic.severity))
            VStack(alignment: .leading, spacing: 2) {
                Text(diagnostic.message)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if let location = locationText(diagnostic) {
                        Text(location)
                            .font(MXTheme.codeFont(size: 11))
                    }
                    if let code = diagnostic.code {
                        Text(code)
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if diagnostic.filePath != nil {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private func locationText(_ diagnostic: CompilerDiagnostic) -> String? {
        guard let filePath = diagnostic.filePath else { return nil }
        var text = (filePath as NSString).lastPathComponent
        if let line = diagnostic.line { text += ":\(line)" }
        if let column = diagnostic.column { text += ":\(column)" }
        return text
    }

    private func severityIcon(_ severity: CompilerDiagnosticSeverity) -> String {
        switch severity {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .note, .remark: return "info.circle.fill"
        }
    }

    private func severityLabel(
        _ severity: CompilerDiagnosticSeverity
    ) -> String {
        switch severity {
        case .error: return s.t("错误", "Error")
        case .warning: return s.t("警告", "Warning")
        case .note, .remark: return s.t("提示", "Note")
        }
    }

    private func severityColor(_ severity: CompilerDiagnosticSeverity) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .note, .remark: return .secondary
        }
    }

    // MARK: - 日志

    private var filteredLogEntries: [BuildLogEntry] {
        BuildCoordinator.filteredLogEntries(
            build.logEntries,
            filter: logFilter,
            searchText: logSearchText
        )
    }

    private var logCountText: String {
        let total = build.logEntries.count
        if filteredLogEntries.count != total {
            return s.t(
                "显示 \(filteredLogEntries.count) / 共 \(total) 条",
                "\(filteredLogEntries.count) of \(total) entries"
            )
        }
        return s.t("\(total) 条", "\(total) entries")
    }

    private var logPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(BuildLogFilter.allCases, id: \.self) { option in
                        Button {
                            logFilter = option
                        } label: {
                            if logFilter == option {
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
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        Text(logFilter.title(chinese: chinese))
                    }
                    .font(.subheadline)
                }
                .accessibilityLabel(s.t("筛选日志", "Filter log"))
                Text(logCountText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button {
                        UIPasteboard.general.string = build.plainTextLog
                        copiedLog = true
                    } label: {
                        Label(
                            copiedLog
                                ? s.t("已复制", "Copied")
                                : s.t("复制日志", "Copy log"),
                            systemImage: copiedLog
                                ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .disabled(build.logEntries.isEmpty)
                    Button(role: .destructive) {
                        build.clearLog()
                        logSearchText = ""
                        logFilter = .all
                        copiedLog = false
                    } label: {
                        Label(s.t("清空", "Clear"), systemImage: "trash")
                    }
                    .disabled(build.logEntries.isEmpty || build.isBuilding)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .accessibilityLabel(s.t("更多", "More"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            if !build.logEntries.isEmpty {
                logSearchBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            Divider()

            if build.logEntries.isEmpty {
                emptyState(
                    icon: "terminal",
                    text: s.t("暂无构建日志。构建后每个阶段、进度与输出都会记在这里，并保存到下次打开。",
                              "No build log yet. Every stage, progress update and output will be recorded here and kept for next launch.")
                )
            } else if filteredLogEntries.isEmpty {
                emptyState(
                    icon: "magnifyingglass",
                    text: s.t(
                        "没有匹配的日志。换个关键词或筛选条件试试。",
                        "No matching log entries. Try another keyword or filter."
                    )
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(filteredLogEntries) { entry in
                                logRow(entry).id(entry.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .onChange(of: build.logEntries.count) { _ in
                        guard logFilter == .all,
                              logSearchText.trimmingCharacters(
                                  in: .whitespacesAndNewlines
                              ).isEmpty,
                              let last = build.logEntries.last else {
                            return
                        }
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private var logSearchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(s.t("搜索日志…", "Search log…"), text: $logSearchText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !logSearchText.isEmpty {
                Button {
                    logSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.t("清除搜索", "Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Color(UIColor.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private func logRow(_ entry: BuildLogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Self.timeFormatter.string(from: entry.date))
                .font(MXTheme.codeFont(size: 11))
                .foregroundStyle(.secondary)
            Text(entry.stage)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(logLevelColor(entry.level).opacity(0.15)))
                .foregroundStyle(logLevelColor(entry.level))
            Text(entry.message)
                .font(MXTheme.codeFont())
                .foregroundStyle(entry.level == .error ? Color.red : Color.primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func logLevelColor(_ level: BuildLogLevel) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    // MARK: - IPA 产物

    private var artifactsPane: some View {
        Group {
            if build.artifacts.isEmpty {
                emptyState(
                    icon: "shippingbox",
                    text: build.hasBuilt
                        ? s.t("还没有 IPA 产物。上次构建未产出 IPA，原因见「日志」。",
                              "No IPA yet. The last build produced none; see the log for details.")
                        : s.t("还没有 IPA 产物。构建成功后 IPA 会出现在这里，可分享或导出到「文件」。",
                              "No IPA yet. After a successful build the IPA appears here for sharing or exporting to Files.")
                )
            } else {
                List {
                    ForEach(build.artifacts) { artifact in
                        artifactRow(artifact)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func artifactRow(_ artifact: BuildArtifact) -> some View {
        let isLast = build.lastIPAURL?.standardizedFileURL.path
            == artifact.url.standardizedFileURL.path
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "app.badge")
                    .foregroundStyle(MXTheme.accent)
                Text(artifact.fileName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if isLast, let record = build.lastRecord {
                    Text(record.isSigned
                        ? s.t("已签名", "Signed")
                        : s.t("未签名", "Unsigned"))
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(
                            (record.isSigned ? Color.green : Color.orange).opacity(0.15)
                        ))
                        .foregroundStyle(record.isSigned ? Color.green : Color.orange)
                }
                Spacer()
            }
            Text("\(ByteCountFormatter.string(fromByteCount: artifact.byteCount, countStyle: .file))"
                + " · \(artifact.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ShareLink(item: artifact.url) {
                    Label(s.t("分享", "Share"), systemImage: "square.and.arrow.up")
                }
                Button {
                    exportIPA(artifact)
                } label: {
                    Label(s.t("导出到文件", "Export to Files"), systemImage: "folder")
                }
                Spacer()
                Button(role: .destructive) {
                    do {
                        try build.deleteArtifact(artifact)
                    } catch {
                        actionError = error.localizedDescription
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(s.t("删除产物", "Delete artifact"))
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func exportIPA(_ artifact: BuildArtifact) {
        do {
            exportDocument = try IPAFileDocument(url: artifact.url)
            exportFileName = artifact.fileName
            exportContentType =
                UTType(filenameExtension: "ipa") ?? .data
            showExporter = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    // MARK: - Archive 归档

    private var archivesPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker(
                    s.t("导出方式", "Export method"),
                    selection: $archiveExportMethod
                ) {
                    ForEach(ArchiveExportMethod.allCases, id: \.self) {
                        method in
                        Text(method.displayName(
                            chinese: settings.language.isChinese
                        )).tag(method)
                    }
                }
                .pickerStyle(.menu)
                .font(.subheadline)
                Spacer()
                Button {
                    if !store.archive(), let message = store.lastError {
                        actionError = message
                        store.lastError = nil
                    }
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
                .font(.subheadline)
                .disabled(build.isBuilding
                    || store.currentProject == nil
                    || store.debugger.state.isActive)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Text(archiveExportMethod.detail(
                chinese: settings.language.isChinese
            ) + " " + s.t(
                "导出不改变签名状态、不上传；ExportOptions.plist "
                    + "是给 Mac 上 xcodebuild -exportArchive 用的。",
                "Export keeps the signing state and uploads nothing; "
                    + "ExportOptions.plist is for xcodebuild "
                    + "-exportArchive on a Mac."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            Divider()

            if build.archives.isEmpty {
                emptyState(
                    icon: "archivebox",
                    text: build.hasBuilt
                        ? s.t("还没有归档。点 Archive 用 Archive 配置"
                                + "（默认 Release）构建并组装 .xcarchive，"
                                + "原因见「日志」。",
                              "No archives yet. Tap Archive to build with "
                                + "the Archive configuration (Release by "
                                + "default) into an .xcarchive; see the "
                                + "log for details.")
                        : s.t("还没有归档。Archive 成功后 .xcarchive 会出现"
                                + "在这里，可导出 IPA、ZIP 或 "
                                + "ExportOptions.plist。",
                              "No archives yet. After a successful Archive "
                                + "the .xcarchive appears here for IPA, ZIP "
                                + "or ExportOptions.plist export.")
                )
            } else {
                List {
                    ForEach(build.archives) { archive in
                        archiveRow(archive)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func archiveRow(
        _ archive: ProductArchiveArtifact
    ) -> some View {
        let isLast = build.lastArchiveURL?.standardizedFileURL.path
            == archive.url.standardizedFileURL.path
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "archivebox.fill")
                    .foregroundStyle(MXTheme.accent)
                Text(archive.fileName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if isLast {
                    Text(s.t("最近", "Latest"))
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(
                            MXTheme.accent.opacity(0.15)
                        ))
                        .foregroundStyle(MXTheme.accent)
                }
                if let isSigned = archive.isSigned {
                    Text(isSigned
                        ? s.t("已签名", "Signed")
                        : s.t("未签名", "Unsigned"))
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(
                            (isSigned ? Color.green : Color.orange)
                                .opacity(0.15)
                        ))
                        .foregroundStyle(
                            isSigned ? Color.green : Color.orange
                        )
                }
                Spacer()
            }
            Text(archiveDetailText(archive))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(s.t(
                "无 dSYM（本次构建未生成调试符号）；导出 IPA 保持当前签名状态。",
                "No dSYM (this build did not generate debug symbols); exported "
                    + "IPA keeps the current signing state."
            ))
            .font(.caption2)
            .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    exportArchiveIPA(archive)
                } label: {
                    Label(s.t("导出 IPA", "Export IPA"),
                          systemImage: "app.badge")
                }
                Button {
                    exportArchiveZip(archive)
                } label: {
                    Label(s.t("导出 ZIP", "Export ZIP"),
                          systemImage: "folder")
                }
                Button {
                    exportArchiveOptions(archive)
                } label: {
                    Label("ExportOptions",
                          systemImage: "list.bullet.rectangle")
                }
                Spacer()
                Button(role: .destructive) {
                    do {
                        try build.deleteArchive(archive)
                    } catch {
                        actionError = error.localizedDescription
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(s.t("删除归档", "Delete archive"))
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func archiveDetailText(
        _ archive: ProductArchiveArtifact
    ) -> String {
        var parts: [String] = [
            ByteCountFormatter.string(
                fromByteCount: archive.byteCount, countStyle: .file
            ),
            archive.createdAt.formatted(
                date: .abbreviated, time: .shortened
            ),
        ]
        if let bundleIdentifier = archive.bundleIdentifier,
           !bundleIdentifier.isEmpty {
            parts.append(bundleIdentifier)
        }
        if let version = archive.versionText {
            parts.append(s.t("版本 ", "Version ") + version)
        }
        return parts.joined(separator: " · ")
    }

    /// 导出动作共用：先真生成文件到临时目录，再读进
    /// fileExporter 文档让用户存到「文件」。失败如实报错，
    /// 不打开一个空的导出框冒充成功。
    private func presentExport(
        fileName: String,
        contentType: UTType,
        produce: (URL) throws -> URL
    ) {
        do {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "MiniXcodeExport-\(UUID().uuidString)",
                    isDirectory: true
                )
            let produced = try produce(directory)
            exportDocument = try IPAFileDocument(url: produced)
            exportFileName = fileName
            exportContentType = contentType
            showExporter = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func exportArchiveIPA(_ archive: ProductArchiveArtifact) {
        let appBaseName = (archive.appName ?? "App.app")
            .replacingOccurrences(of: ".app", with: "")
        presentExport(
            fileName: "\(appBaseName).ipa",
            contentType: UTType(filenameExtension: "ipa") ?? .data
        ) { directory in
            try build.exportArchiveIPA(archive, to: directory)
        }
    }

    private func exportArchiveZip(_ archive: ProductArchiveArtifact) {
        presentExport(
            fileName: "\(archive.fileName).zip",
            contentType: .zip
        ) { directory in
            try build.exportArchiveZip(archive, to: directory)
        }
    }

    private func exportArchiveOptions(
        _ archive: ProductArchiveArtifact
    ) {
        let profile = store.signingManager
            .slot(for: .provisioningProfile)
        let options = ArchiveExportOptions(
            method: archiveExportMethod,
            teamIdentifier: store.signingIdentity?.teamIdentifier,
            bundleIdentifier: archive.bundleIdentifier
                ?? store.currentProject?.bundleIdentifier ?? "",
            provisioningProfileName: profile.isInstalled
                && !profile.displayName.isEmpty
                ? profile.displayName : nil
        )
        presentExport(
            fileName: "ExportOptions.plist",
            contentType: UTType(filenameExtension: "plist") ?? .xml
        ) { directory in
            try ProductArchiveExporter.exportOptionsPlist(
                options, to: directory
            )
        }
    }

    // MARK: - 通用

    private func emptyState(icon: String, text: String) -> some View {
        MXEmptyState(systemImage: icon, message: text)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

// MARK: - IPA 导出文档

/// fileExporter 用的 IPA 文档包装：导出时才把文件读进内存写出。
struct IPAFileDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [UTType(filenameExtension: "ipa") ?? .data]
    }

    var data: Data

    init(url: URL) throws {
        data = try Data(contentsOf: url)
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

import SwiftUI

/// 全项目搜索/替换 + TODO 标记导航（Xcode Find / Issue Navigator 式）。
///
/// 入口：文件树导航头两个按钮、⌘⇧F（搜索页签）。两个页签共用
/// 一份编辑缓冲快照（未保存改动也算）；点结果跳主窗格并选中
/// 匹配/关键字（与诊断跳转同一口径，分屏副窗格不动）。
/// 全部替换先报真实处数/文件数确认，替换后逐文件保存落盘；
/// 结果展示有上限时明示截断，全部替换仍处理全部匹配。
struct ProjectSearchView: View {
    @ObservedObject var store: WorkspaceStore
    /// 跳转成功后回调（竖屏单栏切到编辑器）。
    var onJump: () -> Void = {}

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int
    // 搜索页签
    @State private var query = ""
    @State private var replacement = ""
    @State private var caseSensitive = false
    @State private var wholeWord = false
    @State private var useRegex = false
    @State private var includePattern = ""
    @State private var outcome = ProjectSearchOutcome()
    @State private var message: String?
    @State private var pendingReplace: (matches: Int, files: Int)?
    // 标记页签
    @State private var markers: [CodeMarker] = []
    @State private var markerKind: CodeMarkerKind?
    @State private var markerQuery = ""
    // 后台任务：取消标记 + 代数令牌，旧结果回来时直接丢弃。
    @State private var searchFlag: MXCancellationFlag?
    @State private var searchGeneration = 0
    @State private var isSearching = false
    @State private var markersFlag: MXCancellationFlag?
    @State private var markersGeneration = 0
    @State private var isScanningMarkers = false
    @State private var replaceCountFlag: MXCancellationFlag?
    @State private var replaceFlag: MXCancellationFlag?
    @State private var actionGeneration = 0
    @State private var isCountingReplace = false
    @State private var isReplacing = false

    init(
        store: WorkspaceStore,
        initialTab: Int = 0,
        onJump: @escaping () -> Void = {}
    ) {
        self.store = store
        self.onJump = onJump
        _tab = State(initialValue: initialTab)
    }

    private var s: MXStrings { settings.strings }

    private var options: ProjectSearchOptions {
        ProjectSearchOptions(
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex,
            includePattern: includePattern
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(s.t("查找", "Find"), selection: $tab) {
                    Label(
                        s.t("搜索替换", "Search & Replace"),
                        systemImage: "text.magnifyingglass"
                    ).tag(0)
                    Label(
                        s.t("标记", "Markers"),
                        systemImage: "checklist"
                    ).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(12)
                Divider()
                Group {
                    if tab == 1 {
                        markersPane
                    } else {
                        searchPane
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(s.t("查找", "Find"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .onAppear { refreshMarkers() }
        }
        .onDisappear { cancelPendingWork() }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 搜索替换页签

    private var searchPane: some View {
        VStack(spacing: 0) {
            searchControls
            Divider()
            searchResults
        }
        .task(id: searchKey) {
            // 输入防抖 250ms；文件被替换/编辑后指纹变化也会重搜。
            scheduleSearch(debounce: true)
        }
        .confirmationDialog(
            replaceConfirmTitle,
            isPresented: Binding(
                get: { pendingReplace != nil },
                set: { if !$0 { pendingReplace = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(
                s.t("全部替换并保存", "Replace All & Save"),
                role: .destructive
            ) {
                performReplaceAll()
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {
                pendingReplace = nil
            }
        } message: {
            Text("替换直接写回各文件并保存落盘，"
                + "没有撤销。建议先在 Git 页提交一版再批量替换。")
        }
    }

    private var replaceConfirmTitle: String {
        guard let pendingReplace else { return "" }
        return "在 \(pendingReplace.files) 个文件中替换 "
            + "\(pendingReplace.matches) 处「\(query)」"
            + "为「\(replacement)」？"
    }

    /// 搜索输入 + 文件版本指纹，任一变化触发防抖重搜。
    private var searchKey: String {
        let files = store.allFiles
            .map { "\($0.id.uuidString)|\($0.contentRevision)" }
            .joined(separator: ",")
        return [query, "\(caseSensitive)", "\(wholeWord)",
                "\(useRegex)", includePattern, files]
            .joined(separator: "\u{1}")
    }

    private var searchControls: some View {
        VStack(spacing: 8) {
            fieldRow(
                icon: "magnifyingglass",
                placeholder: s.t("在项目中查找", "Find in Project"),
                text: $query
            )
            fieldRow(
                icon: "arrow.2.squarepath",
                placeholder: useRegex
                    ? s.t("替换为（支持 $1 捕获组）",
                          "Replace (supports $1)")
                    : s.t("替换为", "Replace with"),
                text: $replacement
            )
            HStack(spacing: 6) {
                toggleChip("Aa", isOn: $caseSensitive)
                    .accessibilityLabel(s.t("区分大小写", "Case Sensitive"))
                toggleChip(s.t("全词", "Word"), isOn: $wholeWord)
                    .accessibilityLabel(s.t("全词匹配", "Whole Word"))
                toggleChip(s.t("正则", "Regex"), isOn: $useRegex)
                    .accessibilityLabel(s.t("正则表达式", "Regular Expression"))
                Spacer()
                Button {
                    requestReplaceAll()
                } label: {
                    HStack(spacing: 5) {
                        if isCountingReplace || isReplacing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.2.squarepath")
                        }
                        Text(
                            isReplacing
                                ? s.t("替换中…", "Replacing…")
                                : (isCountingReplace
                                    ? s.t("统计中…", "Counting…")
                                    : s.t("全部替换", "Replace All"))
                        )
                        .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(
                    query.isEmpty || outcome.errorMessage != nil
                        || isCountingReplace || isReplacing
                )
            }
            fieldRow(
                icon: "line.3.horizontal.decrease.circle",
                placeholder: s.t(
                    "只搜这些文件，如 *.swift, *.md（空 = 全部）",
                    "Include, e.g. *.swift, *.md (empty = all)"
                ),
                text: $includePattern
            )
            if isReplacing || isCountingReplace {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    statusLine(
                        isReplacing
                            ? s.t("正在替换并保存…", "Replacing and saving…")
                            : s.t("正在统计匹配…", "Counting matches…"),
                        color: .secondary
                    )
                    Button(s.t("取消", "Cancel")) {
                        cancelReplaceAction()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if isSearching {
                busyStatus("正在搜索…", "Searching…")
            } else if let error = outcome.errorMessage {
                statusLine(error, color: .red)
            } else if let message {
                statusLine(message, color: MXTheme.accent)
            } else if !query.isEmpty {
                statusLine(searchSummary, color: .secondary)
            }
        }
        .padding(10)
        .background(MXTheme.sidebarBackground.opacity(0.7))
    }

    private var searchSummary: String {
        var parts = [
            "\(outcome.shownMatchCount) 处匹配 · "
                + "\(outcome.results.count) 个文件"
                + "（搜了 \(outcome.searchedFileCount) 个文件）"
        ]
        if outcome.isTruncated {
            parts.append("结果超过 \(ProjectSearch.maxMatches) 处已截断展示，"
                + "全部替换仍处理全部匹配")
        }
        if outcome.filteredFileCount > 0 {
            parts.append("包含过滤跳过 \(outcome.filteredFileCount) 个")
        }
        if outcome.skippedBinaryCount > 0 {
            parts.append("二进制跳过 \(outcome.skippedBinaryCount) 个")
        }
        return parts.joined(separator: "；")
    }

    private func statusLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func busyStatus(_ zh: String, _ en: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            statusLine(s.t(zh, en), color: .secondary)
        }
    }

    private func fieldRow(
        icon: String, placeholder: String, text: Binding<String>
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .font(.caption)
                .accessibilityHidden(true)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.t("清除", "Clear"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .mxGlassCapsule()
    }

    private func toggleChip(
        _ title: String, isOn: Binding<Bool>
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isOn.wrappedValue
                        ? MXTheme.accent.opacity(0.18) : Color.clear,
                    in: Capsule()
                )
                .foregroundStyle(
                    isOn.wrappedValue ? MXTheme.accent : Color.secondary
                )
        }
        .buttonStyle(.plain)
        .mxAccessibilityToggleValue(
            isOn.wrappedValue,
            onText: s.t("已开启", "On"), offText: s.t("已关闭", "Off")
        )
    }

    @ViewBuilder
    private var searchResults: some View {
        if store.currentProject == nil {
            emptyState(
                icon: "folder",
                text: s.t(
                    "还没有项目。新建或打开一个项目后，"
                        + "这里能跨全部文件搜索替换。",
                    "No project yet. Create or open one to "
                        + "search across all its files."
                )
            )
        } else if query.isEmpty {
            emptyState(
                icon: "text.magnifyingglass",
                text: "输入要找的文字，跨项目全部文件搜索，"
                    + "未保存的编辑也算。点结果跳到该处并选中；"
                    + "每行右侧按钮只替换那一处。"
            )
        } else if outcome.errorMessage != nil {
            emptyState(
                icon: "exclamationmark.triangle",
                text: outcome.errorMessage ?? ""
            )
        } else if outcome.results.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                text: "没有匹配「\(query)」。"
                    + (outcome.filteredFileCount > 0
                        ? "包含过滤跳过了 \(outcome.filteredFileCount) 个文件，"
                            + "清空过滤再试。" : "")
            )
        } else {
            List {
                ForEach(outcome.results) { fileResult in
                    Section {
                        ForEach(fileResult.matches) { match in
                            matchRow(match)
                                .listRowInsets(EdgeInsets(
                                    top: 2, leading: 10,
                                    bottom: 2, trailing: 8
                                ))
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text")
                            Text(fileResult.filePath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text("\(fileResult.matches.count) 处")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func matchRow(_ match: ProjectSearchMatch) -> some View {
        HStack(spacing: 8) {
            Button {
                jump(filePath: match.filePath,
                     range: match.range, line: match.line)
            } label: {
                HStack(spacing: 8) {
                    Text("\(match.line):\(match.column)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(minWidth: 44, alignment: .trailing)
                    Text(highlightedLine(match))
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "\(match.locationText)，\(match.lineText)"
            )
            Button {
                replaceOne(match)
            } label: {
                Image(systemName: "arrow.right.circle")
                    .foregroundStyle(MXTheme.accent)
            }
            .buttonStyle(.plain)
            .disabled(isReplacing || isCountingReplace)
            .accessibilityLabel("只替换这一处")
        }
    }

    /// 行原文里把匹配段标出来（分段拼 AttributedString，
    /// 区间已由 ProjectSearch 换算到展示文本内）。
    private func highlightedLine(
        _ match: ProjectSearchMatch
    ) -> AttributedString {
        let ns = match.lineText as NSString
        let range = match.rangeInLineText
        guard range.location >= 0,
              range.location + range.length <= ns.length,
              range.length > 0 else {
            return AttributedString(match.lineText)
        }
        var result = AttributedString(
            ns.substring(to: range.location)
        )
        var highlighted = AttributedString(ns.substring(with: range))
        highlighted.backgroundColor = Color.yellow.opacity(0.45)
        highlighted.foregroundColor = .primary
        result += highlighted
        result += AttributedString(
            ns.substring(from: range.location + range.length)
        )
        return result
    }

    // MARK: 搜索动作

    /// 防抖或立即在后台重搜；新请求取消旧请求，旧结果按代数丢弃。
    private func scheduleSearch(debounce: Bool) {
        // 查询/选项/文件变了，旧的“全部替换”计数与确认框都作废。
        if isCountingReplace {
            replaceCountFlag?.cancel()
            replaceCountFlag = nil
            actionGeneration &+= 1
            isCountingReplace = false
        }
        pendingReplace = nil
        searchFlag?.cancel()
        searchGeneration &+= 1
        let generation = searchGeneration
        let query = self.query
        guard !query.isEmpty else {
            outcome = ProjectSearchOutcome()
            isSearching = false
            return
        }
        let files = store.fileSnapshots
        let options = self.options
        let flag = MXCancellationFlag()
        searchFlag = flag
        isSearching = true
        Task { @MainActor in
            if debounce {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard generation == searchGeneration,
                      !flag.isCancelled else { return }
            }
            let result = await Task.detached(priority: .userInitiated) {
                ProjectSearch.search(
                    files: files, query: query, options: options,
                    shouldCancel: { flag.isCancelled }
                )
            }.value
            guard generation == searchGeneration,
                  !flag.isCancelled else { return }
            outcome = result
            isSearching = false
        }
    }

    private func requestReplaceAll() {
        guard !isCountingReplace, !isReplacing else { return }
        replaceCountFlag?.cancel()
        replaceFlag?.cancel()
        actionGeneration &+= 1
        let generation = actionGeneration
        let files = store.fileSnapshots
        let query = self.query
        let options = self.options
        let flag = MXCancellationFlag()
        replaceCountFlag = flag
        isCountingReplace = true
        Task { @MainActor in
            let count = await Task.detached(priority: .userInitiated) {
                ProjectSearch.countMatches(
                    files: files, query: query, options: options,
                    shouldCancel: { flag.isCancelled }
                )
            }.value
            guard generation == actionGeneration,
                  !flag.isCancelled else { return }
            isCountingReplace = false
            if let error = count.errorMessage {
                message = error
                return
            }
            guard count.matches > 0 else {
                message = "没有可替换的匹配。"
                return
            }
            pendingReplace = (count.matches, count.files)
        }
    }

    private func performReplaceAll() {
        pendingReplace = nil
        guard !isReplacing else { return }
        replaceCountFlag?.cancel()
        replaceFlag?.cancel()
        actionGeneration &+= 1
        let generation = actionGeneration
        let files = store.fileSnapshots
        let query = self.query
        let replacement = self.replacement
        let options = self.options
        let flag = MXCancellationFlag()
        replaceFlag = flag
        isCountingReplace = false
        isReplacing = true
        Task { @MainActor in
            let planned = await Task.detached(priority: .userInitiated) {
                ProjectSearch.replaceAll(
                    files: files, query: query,
                    replacement: replacement, options: options,
                    shouldCancel: { flag.isCancelled }
                )
            }.value
            guard generation == actionGeneration,
                  !flag.isCancelled else { return }
            let result = store.applyProjectReplace(
                planned, query: query, replacement: replacement
            )
            isReplacing = false
            if let error = result.errorMessage {
                message = error
            } else {
                message = "已在 \(result.changedFileCount) 个文件中替换 "
                    + "\(result.totalReplacements) 处并保存。"
            }
            refreshMarkers()
        }
    }

    private func replaceOne(_ match: ProjectSearchMatch) {
        guard !isReplacing, !isCountingReplace else { return }
        if store.replaceProjectMatch(
            match, query: query,
            replacement: replacement, options: options
        ) {
            message = "已替换 \(match.locationText) 并保存。"
            // 内容版本变了，searchKey 变化会触发防抖重搜。
        } else {
            message = "\(match.locationText) 内容已变化，"
                + "没有替换，已重新搜索。"
            scheduleSearch(debounce: false)
        }
        refreshMarkers()
    }

    private func jump(filePath: String, range: NSRange, line: Int) {
        if store.jumpToLocation(
            filePath: filePath, range: range, line: line
        ) {
            onJump()
            dismiss()
        } else {
            message = "\(filePath) 已不在项目中，已重新搜索。"
            scheduleSearch(debounce: false)
            refreshMarkers()
        }
    }

    private func cancelReplaceAction() {
        actionGeneration &+= 1
        replaceCountFlag?.cancel()
        replaceCountFlag = nil
        replaceFlag?.cancel()
        replaceFlag = nil
        isCountingReplace = false
        isReplacing = false
        pendingReplace = nil
        message = s.t("已取消。", "Cancelled.")
    }

    private func cancelPendingWork() {
        searchFlag?.cancel()
        searchFlag = nil
        searchGeneration &+= 1
        isSearching = false
        markersFlag?.cancel()
        markersFlag = nil
        markersGeneration &+= 1
        isScanningMarkers = false
        replaceCountFlag?.cancel()
        replaceCountFlag = nil
        replaceFlag?.cancel()
        replaceFlag = nil
        actionGeneration &+= 1
        isCountingReplace = false
        isReplacing = false
    }

    // MARK: - 标记页签

    private var filteredMarkers: [CodeMarker] {
        TodoMarkers.filtered(markers, kind: markerKind, query: markerQuery)
    }

    private var markersPane: some View {
        VStack(spacing: 0) {
            markerControls
            Divider()
            markerList
        }
    }

    private var markerControls: some View {
        let counts = TodoMarkers.counts(markers)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                fieldRow(
                    icon: "magnifyingglass",
                    placeholder: s.t(
                        "筛选标记说明 / 文件", "Filter markers"
                    ),
                    text: $markerQuery
                )
                Button {
                    jumpToAdjacentMarker(forward: false)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(filteredMarkers.isEmpty)
                .accessibilityLabel(s.t("上一个标记", "Previous Marker"))
                Button {
                    jumpToAdjacentMarker(forward: true)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(filteredMarkers.isEmpty)
                .accessibilityLabel(s.t("下一个标记", "Next Marker"))
                if isScanningMarkers {
                    ProgressView().controlSize(.small)
                }
                Button {
                    if isScanningMarkers {
                        cancelMarkersScan()
                    } else {
                        refreshMarkers()
                    }
                } label: {
                    Image(systemName: isScanningMarkers
                        ? "xmark.circle" : "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(
                    isScanningMarkers
                        ? s.t("取消扫描标记", "Cancel Marker Scan")
                        : s.t("重新扫描标记", "Rescan Markers")
                )
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    kindChip(
                        title: s.t("全部", "All"),
                        count: markers.count,
                        isOn: markerKind == nil
                    ) { markerKind = nil }
                    ForEach(CodeMarkerKind.allCases, id: \.self) { kind in
                        kindChip(
                            title: kind.label,
                            count: counts[kind] ?? 0,
                            isOn: markerKind == kind
                        ) {
                            markerKind = markerKind == kind ? nil : kind
                        }
                    }
                }
            }
            statusLine(
                markers.isEmpty
                    ? "注释里写 // TODO: / // FIXME: / // MARK: "
                        + "就会出现在这里。"
                    : "共 \(markers.count) 个标记，"
                        + "当前显示 \(filteredMarkers.count) 个；"
                        + "点条目跳到标记处，上/下按钮按当前光标行循环跳。",
                color: .secondary
            )
        }
        .padding(10)
        .background(MXTheme.sidebarBackground.opacity(0.7))
    }

    private func kindChip(
        title: String, count: Int, isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.caption.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                isOn ? MXTheme.accent.opacity(0.18) : Color.clear,
                in: Capsule()
            )
            .foregroundStyle(isOn ? MXTheme.accent : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，\(count) 个")
    }

    @ViewBuilder
    private var markerList: some View {
        if store.currentProject == nil {
            emptyState(
                icon: "folder",
                text: s.t(
                    "还没有项目。新建或打开一个项目后，"
                        + "注释里的 TODO/FIXME/MARK 标记会出现在这里。",
                    "No project yet. TODO/FIXME/MARK markers "
                        + "will appear here once a project is open."
                )
            )
        } else if markers.isEmpty {
            emptyState(
                icon: "checklist",
                text: "项目里还没有标记。在注释里写 "
                    + "// TODO: 待办、// FIXME: 要修、"
                    + "// MARK: - 分组，就会收录到这里导航；"
                    + "字符串里的 TODO 不算。"
            )
        } else if filteredMarkers.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                text: "没有符合筛选的标记，换个种类或清空筛选词。"
            )
        } else {
            List {
                ForEach(TodoMarkers.grouped(filteredMarkers)) { group in
                    Section {
                        ForEach(group.markers) { marker in
                            markerRow(marker)
                                .listRowInsets(EdgeInsets(
                                    top: 2, leading: 10,
                                    bottom: 2, trailing: 8
                                ))
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text")
                            Text(group.filePath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text("\(group.markers.count) 个")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func markerRow(_ marker: CodeMarker) -> some View {
        Button {
            jump(filePath: marker.filePath,
                 range: marker.range, line: marker.line)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: marker.kind.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(kindColor(marker.kind))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(marker.kind.label)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(kindColor(marker.kind))
                        Text(marker.message.isEmpty
                            ? marker.lineText : marker.message)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Text(marker.lineText)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(marker.line)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(marker.kind.label) \(marker.message)，"
                + "\(marker.locationText)"
        )
    }

    private func kindColor(_ kind: CodeMarkerKind) -> Color {
        switch kind {
        case .todo: return .orange
        case .fixme, .xxx: return .red
        case .mark: return MXTheme.accent
        case .note: return .secondary
        case .hack: return .purple
        }
    }

    private func cancelMarkersScan() {
        markersFlag?.cancel()
        markersFlag = nil
        markersGeneration &+= 1
        isScanningMarkers = false
    }

    private func refreshMarkers() {
        markersFlag?.cancel()
        markersGeneration &+= 1
        let generation = markersGeneration
        let files = store.fileSnapshots
        let flag = MXCancellationFlag()
        markersFlag = flag
        isScanningMarkers = true
        Task { @MainActor in
            let scanned = await Task.detached(priority: .userInitiated) {
                TodoMarkers.scan(
                    files: files,
                    shouldCancel: { flag.isCancelled }
                )
            }.value
            guard generation == markersGeneration,
                  !flag.isCancelled else { return }
            markers = scanned
            isScanningMarkers = false
        }
    }

    /// 按主窗格当前文件/光标行跳上一个/下一个（筛选后）标记，循环。
    private func jumpToAdjacentMarker(forward: Bool) {
        guard let marker = TodoMarkers.adjacentMarker(
            in: filteredMarkers,
            afterFilePath: store.selectedFile?.relativePath,
            line: store.currentLine,
            forward: forward
        ) else { return }
        jump(filePath: marker.filePath,
             range: marker.range, line: marker.line)
    }

    // MARK: 共用

    private func emptyState(icon: String, text: String) -> some View {
        MXEmptyState(systemImage: icon, message: text)
    }
}

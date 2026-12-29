import SwiftUI

/// 快速打开文件（Xcode ⌘⇧O Open Quickly 式）+ 最近文件。
///
/// 入口：文件树导航头闪电按钮、⌘⇧O（iPad 外接键盘）、
/// 空编辑器页按钮。触摸优先：打开即聚焦搜索框，点行打开，
/// 回车打开第一个结果。空查询显示最近文件（跨项目，点开
/// 自动切项目）+ 当前项目文件；有查询走 QuickOpen 模糊排序
/// （文件名精确/前缀/子串/驼峰首字母/路径片段），命中字符
/// 高亮，最近/已打开有标记。最近条目可左滑单删、可整份清除
/// （只清记录，不删项目/文件本身）。
struct QuickOpenView: View {
    @ObservedObject var store: WorkspaceStore
    /// 打开成功后回调（竖屏单栏切到编辑器）。
    var onOpen: () -> Void = {}
    /// 当前项目文件的打开路由（宿主按活动窗格分发，
    /// 分屏副窗格活动时打开到副窗格）；不传则选主窗格。
    /// 跨项目最近文件不走这里（先切项目再选主窗格）。
    var onOpenCurrentFile: ((FileNode) -> Void)? = nil

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool

    @State private var query = ""
    @State private var message: String?
    @State private var showClearConfirm = false

    private var s: MXStrings { settings.strings }
    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                if let message {
                    Label(message, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                Divider()
                resultsList
            }
            .navigationTitle(s.t("快速打开", "Quick Open"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .confirmationDialog(
                s.t("清除最近记录？", "Clear recent items?"),
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button(
                    s.t("清除最近文件", "Clear Recent Files"),
                    role: .destructive
                ) {
                    store.recentItems.clearFiles()
                }
                Button(s.t("取消", "Cancel"), role: .cancel) { }
            } message: {
                Text(s.t(
                    "只清打开记录，不删项目和文件本身。",
                    "Only clears the open history; projects and files stay."
                ))
            }
            .onAppear {
                // 打开前清失效条目，列表里不出现点开是空的记录。
                store.pruneRecentItems()
                searchFocused = true
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.fill")
                .foregroundStyle(MXTheme.accent)
                .font(.caption)
            TextField(
                s.t(
                    "输入文件名或路径，如 cv、views/home",
                    "File name or path, e.g. cv, views/home"
                ),
                text: $query
            )
            .textFieldStyle(.plain)
            .font(.subheadline)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .focused($searchFocused)
            .submitLabel(.go)
            .onSubmit(openFirstResult)
            if !query.isEmpty {
                Button {
                    query = ""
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
        .mxGlassCapsule()
        .padding(12)
    }

    // MARK: - 列表

    @ViewBuilder
    private var resultsList: some View {
        if trimmedQuery.isEmpty {
            emptyQueryList
        } else {
            searchList
        }
    }

    private var emptyQueryList: some View {
        let recents = store.recentFiles
        let recentIDs = Set(recents.map(\.entry.id))
        let projectFiles = store.quickOpenCandidates
            .filter {
                $0.isCurrentProject && !recentIDs.contains($0.id)
            }
            .sorted {
                $0.relativePath.localizedCaseInsensitiveCompare(
                    $1.relativePath
                ) == .orderedAscending
            }
        return List {
            if store.currentProject == nil,
               !store.recentProjects.isEmpty {
                Section(s.t("最近项目", "Recent Projects")) {
                    ForEach(store.recentProjects) { item in
                        Button {
                            openProject(item.project.id)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(MXTheme.accent)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.project.name)
                                        .foregroundStyle(.primary)
                                    Text("\(item.project.files.count) "
                                        + s.t("个文件", "files")
                                        + " · "
                                        + RecentTimeText.text(
                                            for: item.entry.lastOpenedAt,
                                            chinese: settings.language
                                                .isChinese
                                        ))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section {
                if recents.isEmpty {
                    Text(s.t(
                        "还没有最近文件。打开过的文件会出现在这里，"
                            + "下次一点就回。",
                        "No recent files yet. Files you open will "
                            + "appear here."
                    ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                ForEach(recents) { item in
                    Button {
                        openRecent(item.entry)
                    } label: {
                        fileRow(
                            path: item.entry.relativePath,
                            matchedRanges: [],
                            badges: item.isCurrentProject
                                ? [] : [item.projectName],
                            trailing: RecentTimeText.text(
                                for: item.entry.lastOpenedAt,
                                chinese: settings.language.isChinese
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.recentItems.removeFile(
                                projectID: item.entry.projectID,
                                relativePath: item.entry.relativePath
                            )
                        } label: {
                            Label(
                                s.t("移除", "Remove"),
                                systemImage: "trash"
                            )
                        }
                    }
                }
            } header: {
                HStack {
                    Text(s.t("最近文件", "Recent Files"))
                    Spacer()
                    if !recents.isEmpty {
                        Button(s.t("清除", "Clear")) {
                            showClearConfirm = true
                        }
                        .font(.caption)
                        .textCase(nil)
                    }
                }
            }

            if store.currentProject != nil {
                Section {
                    if projectFiles.isEmpty, recents.isEmpty {
                        Text(s.t(
                            "当前项目还没有文件。",
                            "This project has no files yet."
                        ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    ForEach(
                        Array(projectFiles.prefix(100))
                    ) { candidate in
                        Button {
                            openCandidate(candidate)
                        } label: {
                            fileRow(
                                path: candidate.relativePath,
                                matchedRanges: [],
                                badges: candidate.isOpen
                                    ? [s.t("已打开", "Open")] : [],
                                trailing: nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(s.t("项目文件", "Project Files"))
                } footer: {
                    if projectFiles.count > 100 {
                        Text(s.t(
                            "共 \(projectFiles.count) 个文件，"
                                + "只列前 100 个，输入名字筛选。",
                            "\(projectFiles.count) files; showing "
                                + "first 100. Type to filter."
                        ))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var searchList: some View {
        let outcome = store.quickOpen(query: trimmedQuery)
        return List {
            if outcome.results.isEmpty {
                MXEmptyState(
                    systemImage: "doc.text.magnifyingglass",
                    title: s.t("没有匹配的文件", "No matching files"),
                    message: s.t(
                        "换个名字试试：可以只打首字母（如 cv），"
                            + "也可以打路径片段（如 views/home）。",
                        "Try initials (e.g. cv) or a path "
                            + "fragment (e.g. views/home)."
                    ),
                    compact: true,
                    fillsSpace: false
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            ForEach(outcome.results) { result in
                Button {
                    openResult(result)
                } label: {
                    fileRow(
                        path: result.candidate.relativePath,
                        matchedRanges: result.matchedRanges,
                        badges: badges(for: result),
                        trailing: recentTimeText(for: result)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.insetGrouped)
        .overlay(alignment: .bottom) {
            if outcome.isTruncated {
                Text(s.t(
                    "共 \(outcome.totalMatched) 个结果，"
                        + "只显示前 \(outcome.results.count) 个",
                    "\(outcome.totalMatched) results, showing "
                        + "first \(outcome.results.count)"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .mxGlassCapsule()
                .padding(.bottom, 10)
            }
        }
    }

    private func badges(for result: QuickOpenResult) -> [String] {
        var badges: [String] = []
        if result.isRecent {
            badges.append(s.t("最近", "Recent"))
        }
        if result.candidate.isOpen {
            badges.append(s.t("已打开", "Open"))
        }
        if !result.candidate.isCurrentProject {
            badges.append(result.candidate.projectName)
        }
        return badges
    }

    private func recentTimeText(for result: QuickOpenResult) -> String? {
        guard let entry = store.recentItems.files.first(where: {
            $0.projectID == result.candidate.projectID
                && $0.relativePath == result.candidate.relativePath
        }) else { return nil }
        return RecentTimeText.text(
            for: entry.lastOpenedAt,
            chinese: settings.language.isChinese
        )
    }

    // MARK: - 行

    private func fileRow(
        path: String,
        matchedRanges: [NSRange],
        badges: [String],
        trailing: String?
    ) -> some View {
        let fileName = (path as NSString).lastPathComponent
        let directory = (path as NSString).deletingLastPathComponent
        let nameOffset = (path as NSString).length
            - (fileName as NSString).length
        return HStack(spacing: 10) {
            Image(systemName: symbolName(forPath: path))
                .font(.subheadline)
                .foregroundStyle(iconColor(forPath: path))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                highlightedText(
                    fileName, ranges: matchedRanges,
                    offsetUTF16: nameOffset
                )
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                if !directory.isEmpty {
                    highlightedText(
                        directory, ranges: matchedRanges,
                        offsetUTF16: 0
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            ForEach(badges, id: \.self) { badge in
                Text(badge)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MXTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(MXTheme.accent.opacity(0.12))
                    )
                    .lineLimit(1)
            }
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            path + (badges.isEmpty
                ? "" : "，" + badges.joined(separator: "，"))
        )
    }

    /// 命中字符加粗 + 强调色。ranges 是整条路径的 UTF-16
    /// 区间，offsetUTF16 是本段文本在路径里的起点。
    private func highlightedText(
        _ text: String, ranges: [NSRange], offsetUTF16: Int
    ) -> Text {
        let nsText = text as NSString
        let local = ranges.compactMap { range -> NSRange? in
            let start = max(range.location, offsetUTF16)
            let end = min(
                range.location + range.length,
                offsetUTF16 + nsText.length
            )
            guard end > start else { return nil }
            return NSRange(
                location: start - offsetUTF16, length: end - start
            )
        }
        guard !local.isEmpty else { return Text(text) }
        // 分段拼 AttributedString（与 ProjectSearchView 同写法）。
        var result = AttributedString()
        var cursor = 0
        for range in local.sorted(by: { $0.location < $1.location })
        where range.location >= cursor {
            if range.location > cursor {
                result += AttributedString(nsText.substring(
                    with: NSRange(
                        location: cursor,
                        length: range.location - cursor
                    )
                ))
            }
            var highlighted = AttributedString(
                nsText.substring(with: range)
            )
            highlighted.font = .subheadline.weight(.bold)
            highlighted.foregroundColor = MXTheme.accent
            result += highlighted
            cursor = range.location + range.length
        }
        if cursor < nsText.length {
            result += AttributedString(nsText.substring(from: cursor))
        }
        return Text(result)
    }

    private func symbolName(forPath path: String) -> String {
        if path.lowercased().hasSuffix(".xcassets") {
            return "photo.on.rectangle.angled"
        }
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": return "swift"
        case "md": return "doc.plaintext"
        case "json": return "curlybraces"
        case "plist": return "list.bullet.rectangle"
        case "entitlements": return "lock.shield"
        case "xcstrings": return "globe"
        case "strings": return "text.quote"
        case "png", "jpg", "jpeg": return "photo"
        default: return "doc.text"
        }
    }

    private func iconColor(forPath path: String) -> Color {
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": return .orange
        case "json": return .yellow
        default: return .secondary
        }
    }

    // MARK: - 打开动作（失败留在弹层内说明，不假装成功）

    private func finishOpen(_ succeeded: Bool) {
        if succeeded {
            onOpen()
            dismiss()
        } else {
            message = store.lastError
                ?? s.t("打开失败。", "Could not open.")
            store.lastError = nil
        }
    }

    private func openRecent(_ entry: RecentFileEntry) {
        if entry.projectID == store.currentProject?.id,
           let onOpenCurrentFile,
           let node = store.node(atPath: entry.relativePath) {
            onOpenCurrentFile(node)
            store.noteFileOpened(node)
            finishOpen(true)
            return
        }
        finishOpen(store.openRecentFile(entry))
    }

    private func openProject(_ id: UUID) {
        finishOpen(store.openRecentProject(id: id))
    }

    private func openCandidate(_ candidate: QuickOpenCandidate) {
        openResult(QuickOpenResult(
            candidate: candidate, score: 0, matchedRanges: []
        ))
    }

    private func openResult(_ result: QuickOpenResult) {
        if result.candidate.isCurrentProject,
           let onOpenCurrentFile,
           let node = store.node(
               atPath: result.candidate.relativePath
           ) {
            onOpenCurrentFile(node)
            store.noteFileOpened(node)
            finishOpen(true)
            return
        }
        finishOpen(store.openQuickOpenResult(result))
    }

    /// 回车打开第一个：有查询开排序第一，没查询开最近第一。
    private func openFirstResult() {
        if trimmedQuery.isEmpty {
            if let first = store.recentFiles.first {
                openRecent(first.entry)
            }
        } else if let first = store.quickOpen(
            query: trimmedQuery
        ).results.first {
            openResult(first)
        }
    }
}

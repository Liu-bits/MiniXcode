import SwiftUI

/// 文件大纲（符号导航）：当前文件的类型/成员/MARK 分组树，
/// 搜索、种类筛选、折叠展开，点条目跳到声明处并选中名字。
/// 数据是 FileOutline 对打开时内容的一次扫描（弹层打开期间
/// 编辑器在后面改不了，所以不做实时刷新；关掉重开即最新）。
enum OutlineScope: String, CaseIterable, Equatable {
    case currentFile = "当前文件"
    case project = "全项目"

    var title: String { rawValue }
}

struct OutlineView: View {
    let filePath: String
    let content: String
    /// 光标行（高亮光标所在的符号链）。
    var currentLine: Int?
    /// 全项目范围用的文件快照；为空时全项目范围显示空状态。
    var projectFiles: [ProjectFileSnapshot] = []
    /// 点条目跳转（调用方决定跳到哪个窗格/窗口）。
    var onJump: (OutlineEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var outline: [OutlineNode] = []
    @State private var query = ""
    @State private var filter: OutlineFilter = .all
    @State private var collapsed: Set<String> = []
    @State private var isBuilding = false
    @State private var scope: OutlineScope = .currentFile

    init(
        filePath: String,
        content: String,
        currentLine: Int? = nil,
        projectFiles: [ProjectFileSnapshot] = [],
        onJump: @escaping (OutlineEntry) -> Void
    ) {
        self.filePath = filePath
        self.content = content
        self.currentLine = currentLine
        self.projectFiles = projectFiles
        self.onJump = onJump
    }

    private var isSwift: Bool { SymbolIndex.isSwiftPath(filePath) }

    private var rows: [OutlineRow] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            return FileOutline.visibleRows(
                FileOutline.filtered(outline, filter: filter),
                collapsed: collapsed
            )
        }
        return FileOutline.search(outline, query: query, filter: filter)
    }

    private var currentChainIDs: Set<String> {
        guard let currentLine else { return [] }
        return Set(FileOutline.symbolChain(
            outline, atLine: currentLine
        ).map(\.id))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                Divider()
                contentList
            }
            .task(id: "\(scope.rawValue)|\(filePath)|\(content.count)|\(content.hashValue)|\(projectFiles.count)") {
                isBuilding = true
                let snapshotFiles = projectFiles
                let currentScope = scope
                let built = await Task.detached(priority: .userInitiated) {
                    switch currentScope {
                    case .currentFile:
                        return FileOutline.build(
                            path: filePath, content: content
                        )
                    case .project:
                        return FileOutline.buildProject(files: snapshotFiles)
                    }
                }.value
                outline = built
                isBuilding = false
            }
            .navigationTitle("文件大纲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            collapsed = []
                        } label: {
                            Label("全部展开",
                                  systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        Button {
                            collapsed = Set(collectParentIDs(outline))
                        } label: {
                            Label("全部折叠",
                                  systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("大纲展开/折叠")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func collectParentIDs(_ nodes: [OutlineNode]) -> [String] {
        nodes.flatMap { node in
            (node.children.isEmpty ? [] : [node.id])
                + collectParentIDs(node.children)
        }
    }

    private var searchBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .accessibilityHidden(true)
                TextField("搜索符号", text: $query)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .mxGlassCapsule()

            Picker("范围", selection: $scope) {
                ForEach(OutlineScope.allCases, id: \.self) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Menu {
                    ForEach(OutlineFilter.allCases, id: \.self) { kind in
                        Button {
                            filter = kind
                        } label: {
                            if filter == kind {
                                Label(kind.label, systemImage: "checkmark")
                            } else {
                                Text(kind.label)
                            }
                        }
                    }
                } label: {
                    Label(filter.label, systemImage: "line.3.horizontal.decrease")
                }
                .accessibilityLabel("种类筛选")
                Text("\(FileOutline.symbolCount(outline)) 个符号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(10)
        .background(MXTheme.sidebarBackground.opacity(0.7))
    }

    @ViewBuilder
    private var contentList: some View {
        if scope == .project {
            if projectFiles.isEmpty {
                emptyState(
                    icon: "folder",
                    text: "项目里还没有 Swift 文件，没有可导航符号。"
                )
            } else if isBuilding {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在扫描符号…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if outline.isEmpty {
                emptyState(
                    icon: "list.bullet.indent",
                    text: "项目里还没有可导航的声明。"
                )
            } else if rows.isEmpty {
                emptyState(
                    icon: "magnifyingglass",
                    text: "没有匹配「\(query)」的符号。"
                )
            } else {
                List(rows) { row in
                    outlineRow(row)
                        .listRowInsets(EdgeInsets(
                            top: 1, leading: 6, bottom: 1, trailing: 8
                        ))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        } else if !isSwift {
            emptyState(
                icon: "list.bullet.indent",
                text: "只有 Swift 文件有符号大纲，这个文件不是 Swift 源码。"
            )
        } else if isBuilding {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在扫描符号…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if outline.isEmpty {
            emptyState(
                icon: "list.bullet.indent",
                text: "这个文件还没有可导航的声明。"
                    + "顶层与类型成员声明、// MARK: 分组会出现在这里，"
                    + "函数体内的局部变量不进大纲。"
            )
        } else if rows.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                text: "没有匹配「\(query)」的符号。"
            )
        } else {
            List(rows) { row in
                outlineRow(row)
                    .listRowInsets(EdgeInsets(
                        top: 1, leading: 6, bottom: 1, trailing: 8
                    ))
                    .listRowBackground(
                        currentChainIDs.contains(row.id)
                            ? MXTheme.selection : Color.clear
                    )
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func emptyState(icon: String, text: String) -> some View {
        MXEmptyState(systemImage: icon, message: text)
    }

    private func outlineRow(_ row: OutlineRow) -> some View {
        let entry = row.node.entry
        let isCurrent = currentChainIDs.contains(row.id)
        return HStack(spacing: 4) {
            // 折叠三角单独可点，不触发跳转。
            if row.hasChildren, query.isEmpty {
                Button {
                    if collapsed.contains(row.id) {
                        collapsed.remove(row.id)
                    } else {
                        collapsed.insert(row.id)
                    }
                } label: {
                    Image(systemName: row.isCollapsed
                        ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.isCollapsed ? "展开" : "折叠")
            } else {
                Spacer().frame(width: 20)
            }

            Button {
                if entry.isFileGroup {
                    if collapsed.contains(entry.id) {
                        collapsed.remove(entry.id)
                    } else {
                        collapsed.insert(entry.id)
                    }
                    return
                }
                onJump(entry)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: iconName(for: entry))
                        .font(.subheadline)
                        .foregroundStyle(entry.isMark
                            ? Color.secondary : MXTheme.accent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(entry.isMark
                                ? .subheadline.weight(.semibold)
                                : .body.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let subtitle = subtitle(for: entry) {
                            Text(subtitle)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if isCurrent {
                        Text("当前")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(MXTheme.accent)
                    }
                    Text("\(entry.line)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText(for: entry))
        }
        .padding(.leading, CGFloat(row.depth) * 16)
    }

    private func iconName(for entry: OutlineEntry) -> String {
        switch entry {
        case .mark: return "bookmark"
        case .file: return "doc.text"
        case .symbol(let symbol): return symbol.kind.systemImage
        }
    }

    private func subtitle(for entry: OutlineEntry) -> String? {
        guard let symbol = entry.symbol else { return nil }
        // 搜索结果拍平了，用容器链示意位置；树形时签名更有用。
        if !query.isEmpty, !symbol.containerPath.isEmpty {
            return symbol.containerPath.joined(separator: " › ")
                + " · \(symbol.kind.label)"
        }
        return symbol.detail.isEmpty ? symbol.kind.label : symbol.detail
    }

    private func accessibilityText(for entry: OutlineEntry) -> String {
        switch entry {
        case .file(let path):
            return "文件 \((path as NSString).lastPathComponent)"
        case .mark(let title, let line, _):
            return "分组 \(title)，第 \(line) 行"
        case .symbol(let symbol):
            let container = symbol.containerPath.isEmpty
                ? "" : "，在 \(symbol.containerPath.joined(separator: " ")) 里"
            return "\(symbol.kind.label) \(symbol.name)\(container)，第 \(symbol.line) 行"
        }
    }
}

// MARK: - 面包屑条（Xcode jump bar 式：路径 › 当前符号链）

/// 编辑器上方的一行：文件路径 + 光标所在符号链（点一段跳到
/// 该声明）+ 大纲按钮。大纲扫描防抖 200ms，打字时不每键重扫；
/// 非 Swift 文件只显示路径，大纲按钮仍可点（进去明说无大纲）。
struct EditorBreadcrumbBar: View {
    @ObservedObject var file: FileNode
    var currentLine: Int?
    var onJump: (OutlineEntry) -> Void = { _ in }
    var onOpenOutline: () -> Void = {}

    @State private var outline: [OutlineNode] = []
    @State private var builtFileID: UUID?

    private var chain: [OutlineNode] {
        guard let currentLine else { return [] }
        return FileOutline.symbolChain(outline, atLine: currentLine)
    }

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(
                        Array(file.relativePath
                            .split(separator: "/").map(String.init)
                            .enumerated()),
                        id: \.offset
                    ) { _, component in
                        Text(component)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if chain.isEmpty {
                        Text(SymbolIndex.isSwiftPath(file.relativePath)
                            ? "（不在符号内）" : "（无符号大纲）")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    } else {
                        ForEach(
                            Array(chain.enumerated()), id: \.offset
                        ) { index, node in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Button {
                                onJump(node.entry)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: node.entry.symbol?
                                        .kind.systemImage ?? "bookmark")
                                        .font(.caption2)
                                    Text(node.entry.title)
                                        .font(.caption.weight(
                                            index == chain.count - 1
                                                ? .semibold : .regular
                                        ))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(
                                    index == chain.count - 1
                                        ? MXTheme.accent : Color.secondary
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "跳到 \(node.entry.title) 声明"
                            )
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            Button {
                onOpenOutline()
            } label: {
                Image(systemName: "list.bullet.indent")
                    .font(.subheadline)
                    .frame(width: 30, height: 26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("文件大纲（符号导航）")
        }
        .frame(minHeight: 28)
        .background(MXTheme.sidebarBackground.opacity(0.5))
        .task(id: outlineKey) {
            // 首次/切文件立即建（面包屑不空等、不串旧文件符号），
            // 同一文件打字时防抖 200ms。
            if builtFileID == file.id {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
            }
            outline = FileOutline.build(
                path: file.relativePath, content: file.content
            )
            builtFileID = file.id
        }
    }

    private var outlineKey: String {
        "\(file.id.uuidString)|\(file.content.count)|\(file.content.hashValue)"
    }
}

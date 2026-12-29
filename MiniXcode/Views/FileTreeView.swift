import SwiftUI

/// 项目导航器（Xcode 左栏）：文件树、文件名搜索、全项目
/// 搜索替换/TODO 标记入口、选中高亮、未保存圆点。
struct FileTreeView: View {
    @ObservedObject var store: WorkspaceStore
    /// 竖屏单栏时，选中文件后由外层切到编辑器。
    var onSelectFile: ((FileNode) -> Void)? = nil
    /// 打开项目管理（新建/切换项目）。
    var onOpenProjects: (() -> Void)? = nil
    /// 点选文件路由（分屏时打开到活动窗格）。不传则走
    /// store.select 打开到主窗格（旧行为）。
    var onOpenFile: ((FileNode) -> Void)? = nil
    /// 长按菜单「在分屏中打开」；不传则不显示该项。
    var onOpenInSplit: ((FileNode) -> Void)? = nil
    /// 长按菜单「在新窗口打开」（iPad 多窗口）；
    /// 不支持多场景时调用方不传，菜单不显示该项。
    var onOpenInNewWindow: ((FileNode) -> Void)? = nil
    /// 副窗格当前文件 id（行尾显示分屏标记，与主窗格
    /// 选中高亮区分）。
    var secondaryFileID: UUID? = nil
    /// 打开全项目搜索/标记弹层（参数是页签：0 搜索替换，
    /// 1 TODO 标记）；不传则导航头不显示这两个入口。
    var onOpenProjectSearch: ((Int) -> Void)? = nil
    /// 打开快速打开弹层（最近文件 + 模糊找文件）；
    /// 不传则导航头不显示闪电按钮。
    var onOpenQuickOpen: (() -> Void)? = nil
    @State private var query = ""
    @State private var showNewFile = false
    @State private var newFilePath = "NewFile.swift"
    @State private var showNewFolder = false
    @State private var newFolderName = "NewFolder"
    @State private var newFolderPath = "NewFolder"
    @State private var nodeToRename: FileNode?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var nodeToDelete: FileNode?
    @State private var showDeleteConfirm = false
    /// 文件模板库弹层（+ 菜单新建 / 文件长按存为模板）。
    @State private var showFileTemplates = false
    /// 「存为文件模板」预填草稿（普通打开模板库为 nil）。
    @State private var templateDraft: MXFileTemplateDraft?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.rootNodes.isEmpty {
                emptyState
            } else if store.allFiles.isEmpty
                && (store.rootNodes.first?.children.isEmpty ?? true) {
                emptyProjectState
            } else if query.isEmpty {
                treeList
            } else {
                searchResults
            }
            Divider()
            footer
        }
        .background(MXTheme.sidebarBackground)
        .alert("新建文件", isPresented: $showNewFile) {
            TextField("路径，如 Views/HomeView.swift", text: $newFilePath)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("创建") {
                store.addFile(path: newFilePath)
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("路径含文件夹时会自动建文件夹，如 Views/HomeView.swift。")
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名", text: $newFolderName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("创建") {
                // 用 newFolderPath 作为完整路径；若用户改了文件夹名，
                // 从 newFolderPath 的父目录 + 新名称重新拼。
                let parent = (newFolderPath as NSString).deletingLastPathComponent
                let path = (parent == "." || parent.isEmpty)
                    ? newFolderName : "\(parent)/\(newFolderName)"
                _ = store.addFolder(path: path)
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("在当前选中的文件夹下创建空文件夹。")
        }
        .alert("重命名", isPresented: $showRename) {
            TextField("名称", text: $renameText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("确定") {
                if let node = nodeToRename {
                    _ = store.renameNode(node, to: renameText)
                }
            }
            Button("取消", role: .cancel) { }
        }
        .alert("删除确认", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                if let node = nodeToDelete { store.deleteNode(node) }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将删除「\(nodeToDelete?.name ?? "")」"
                + "\(nodeToDelete?.isFolder == true ? "及其内容" : "")，此操作不可撤销。")
        }
        .sheet(isPresented: $showFileTemplates, onDismiss: {
            templateDraft = nil
        }) {
            FileTemplateLibraryView(
                projectName: store.currentProject?.name ?? "",
                canCreate: store.currentProject != nil,
                existingPaths: Set(
                    store.allFiles.map(\.relativePath)
                ),
                initialDraft: templateDraft
            ) { path, content, template in
                let created = store.addFile(
                    path: path,
                    content: content,
                    templateTitle: template.title(chinese: true)
                )
                if created, let node = store.selectedFile {
                    onSelectFile?(node)
                }
                return created
            }
        }
    }

    private var emptyState: some View {
        MXEmptyState(
            title: "还没有项目",
            message: "新建一个 SwiftUI 模板项目后，文件会出现在这里。",
            showBrandMark: true
        ) {
            Button("新建 / 打开项目") {
                onOpenProjects?()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var emptyProjectState: some View {
        MXEmptyState(
            title: "项目里还没有文件",
            message: "用 + 菜单新建文件或文件夹，或从模板新建。"
        ) {
            Button("新建文件") {
                newFilePath = "NewFile.swift"
                showNewFile = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - 头/尾

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                MXBrandMark(size: 20)
                Text(store.projectName)
                    .font(.headline)
                Spacer()
                if let onOpenQuickOpen {
                    Button {
                        onOpenQuickOpen()
                    } label: {
                        Image(systemName: "bolt")
                    }
                    .accessibilityLabel("快速打开文件（最近文件）")
                }
                if let onOpenProjectSearch {
                    Button {
                        onOpenProjectSearch(0)
                    } label: {
                        Image(systemName: "text.magnifyingglass")
                    }
                    .disabled(store.currentProject == nil)
                    .accessibilityLabel("全项目搜索替换")
                    Button {
                        onOpenProjectSearch(1)
                    } label: {
                        Image(systemName: "checklist")
                    }
                    .disabled(store.currentProject == nil)
                    .accessibilityLabel("TODO 标记导航")
                }
                Menu {
                    Button {
                        templateDraft = nil
                        showFileTemplates = true
                    } label: {
                        Label(
                            "新建文件（模板）…",
                            systemImage: "doc.badge.gearshape"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        newFilePath = "NewFile.swift"
                        showNewFile = true
                    } label: {
                        Label(
                            "新建空白文件",
                            systemImage: "doc.badge.plus"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        if let folder = targetFolderNode(),
                           !folder.relativePath.isEmpty {
                            newFolderPath =
                                "\(folder.relativePath)/NewFolder"
                            newFolderName = "NewFolder"
                        } else {
                            newFolderPath = "NewFolder"
                            newFolderName = "NewFolder"
                        }
                        showNewFolder = true
                    } label: {
                        Label(
                            "新建文件夹",
                            systemImage: "folder.badge.plus"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Divider()
                    Button {
                        store.createAssetCatalog()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasAssetCatalog
                                ? "打开资源目录 Assets.xcassets"
                                : "新建资源目录 Assets.xcassets",
                            systemImage: "photo.on.rectangle.angled"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        store.createInfoPlist()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasInfoPlist
                                ? "打开 Info.plist（表单）"
                                : "新建 Info.plist",
                            systemImage: "list.bullet.rectangle"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        store.createLocalizationCatalog()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasLocalizationCatalog
                                ? "打开本地化文案表"
                                : "新建本地化文案表",
                            systemImage: "globe"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        store.createEntitlements()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasEntitlements
                                ? "打开 Entitlements（能力）"
                                : "新建 Entitlements（能力）",
                            systemImage: "lock.shield"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Menu {
                        ForEach(
                            AppExtensionKind.allCases, id: \.self
                        ) { kind in
                            Button {
                                store.addExtensionTemplate(kind)
                                if let node = store.selectedFile {
                                    onSelectFile?(node)
                                }
                            } label: {
                                Label(
                                    store.installedExtensionKinds
                                        .contains(kind)
                                        ? "打开\(kind.displayName)"
                                        : "添加\(kind.displayName)",
                                    systemImage: kind.systemImage
                                )
                            }
                        }
                    } label: {
                        Label(
                            "扩展模板（Widget / 灵动岛 / 分享 / 通知 / App Clip / watchOS / tvOS）",
                            systemImage: "puzzlepiece"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    // ViewBuilder 上限 10 个子项：本菜单共 13 项，
                    // 末尾六项收进 Group（菜单里透明展开，不改外观）。
                    Group {
                    Button {
                        store.addMacCatalystTemplate()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasMacCatalystTemplate
                                ? "打开 macOS Catalyst 适配"
                                : "添加 macOS Catalyst 适配"
                                    + "（Mac 版须 Xcode 构建）",
                            systemImage: "laptopcomputer"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        store.addVisionOSTemplate()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasVisionOSTemplate
                                ? "打开 visionOS 适配"
                                : "添加 visionOS 适配"
                                    + "（visionOS 版须 Xcode 构建）",
                            systemImage: "eyeglasses"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        store.addSwiftDataTemplate()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasSwiftDataTemplate
                                ? "打开 SwiftData 模型"
                                : "添加 SwiftData 存储"
                                    + "（须 iOS 17+）",
                            systemImage: "cylinder.split.1x2"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Button {
                        store.addCoreDataTemplate()
                        if let node = store.selectedFile {
                            onSelectFile?(node)
                        }
                    } label: {
                        Label(
                            store.hasCoreDataTemplate
                                ? "打开 Core Data 模型"
                                : "添加 Core Data 存储"
                                    + "（iOS 16+）",
                            systemImage: "cylinder"
                        )
                    }
                    .disabled(store.currentProject == nil)
                    Divider()
                    Button {
                        onOpenProjects?()
                    } label: {
                        Label("项目管理", systemImage: "folder")
                    }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加文件")
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("搜索文件", text: $query)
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
        }
        .padding(10)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let project = store.currentProject {
                Text(project.bundleIdentifier)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text("\(store.allFiles.count) 个文件")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    // MARK: - 文件树

    private var treeList: some View {
        List {
            OutlineGroup(store.rootNodes, children: \.childrenIfFolder) { node in
                row(for: node)
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 6))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private var searchResults: some View {
        let matches = store.allFiles.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
        return List {
            if matches.isEmpty {
                Text("没有匹配「\(query)」的文件")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(matches) { node in
                row(for: node)
                    .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 6))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 行

    /// 点选打开：有路由回调走活动窗格，否则主窗格（旧行为）。
    private func targetFolderNode() -> FileNode? {
        if let node = store.selectedFile, node.isFolder {
            return node
        }
        if let node = store.selectedFile {
            let parentPath = (node.relativePath as NSString)
                .deletingLastPathComponent
            if parentPath == "." || parentPath.isEmpty {
                return store.rootNodes.first
            }
            return store.node(atPath: parentPath)
        }
        return store.rootNodes.first
    }

    private func beginNewFile(in folder: FileNode?) {
        if let folder, !folder.relativePath.isEmpty {
            newFilePath = "\(folder.relativePath)/NewFile.swift"
        } else {
            newFilePath = "NewFile.swift"
        }
        showNewFile = true
    }

    private func beginNewFolder(in folder: FileNode?) {
        if let folder, !folder.relativePath.isEmpty {
            newFolderPath = "\(folder.relativePath)/NewFolder"
        } else {
            newFolderPath = "NewFolder"
        }
        newFolderName = "NewFolder"
        showNewFolder = true
    }

    private func open(_ node: FileNode) {
        if let onOpenFile {
            onOpenFile(node)
        } else {
            store.select(node)
        }
        // 资源目录是文件夹，但有专用编辑器，竖屏也要切过去。
        if !node.isFolder
            || node.name.lowercased().hasSuffix(".xcassets") {
            onSelectFile?(node)
        }
    }

    private func row(for node: FileNode) -> some View {
        let isSelected = store.selectedFileID == node.id
        let isSecondary = secondaryFileID == node.id
        return Button {
            open(node)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbolName(for: node))
                    .font(.subheadline)
                    .foregroundStyle(iconColor(for: node))
                    .frame(width: 20)
                Text(node.name)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if node.isFolder && node.children.isEmpty {
                    Text("空")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if node.isDirty {
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel("未保存")
                }
                if store.hasBreakpoints(node) {
                    Image(systemName: "bookmark.fill")
                        .font(.caption2)
                        .foregroundStyle(MXTheme.breakpoint)
                        .accessibilityLabel("有断点")
                }
                if isSecondary {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.caption2)
                        .foregroundStyle(MXTheme.accent)
                        .accessibilityLabel("在副窗格打开")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? MXTheme.selection : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(isSelected)
        .contextMenu {
            if !node.isFolder
                || node.name.lowercased().hasSuffix(".xcassets") {
                Button {
                    open(node)
                } label: {
                    Label("打开", systemImage: "doc.text")
                }
                if let onOpenInSplit {
                    Button {
                        onOpenInSplit(node)
                        onSelectFile?(node)
                    } label: {
                        Label("在分屏中打开",
                              systemImage: "rectangle.split.2x1")
                    }
                }
                if let onOpenInNewWindow, !node.isFolder {
                    Button {
                        onOpenInNewWindow(node)
                    } label: {
                        Label("在新窗口打开",
                              systemImage: "rectangle.on.rectangle")
                    }
                }
            }
            if node.isFolder {
                Button {
                    beginNewFile(in: node)
                } label: {
                    Label("新建文件", systemImage: "doc.badge.plus")
                }
                Button {
                    beginNewFolder(in: node)
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                Divider()
            } else {
                Button {
                    templateDraft = MXFileTemplateFactory.draft(
                        fromFileName: node.name,
                        content: node.content
                    )
                    showFileTemplates = true
                } label: {
                    Label(
                        "存为文件模板",
                        systemImage: "doc.badge.gearshape"
                    )
                }
                if store.hasBreakpoints(node) {
                    Button(role: .destructive) {
                        store.clearBreakpoints(node)
                    } label: {
                        Label("清除全部断点", systemImage: "bookmark")
                    }
                }
            }
            Divider()
            Button {
                nodeToRename = node
                renameText = node.name
                showRename = true
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button(role: .destructive) {
                nodeToDelete = node
                showDeleteConfirm = true
            } label: {
                Label(
                    node.isFolder ? "删除文件夹" : "删除文件",
                    systemImage: "trash"
                )
            }
        }
    }

    private func symbolName(for node: FileNode) -> String {
        if node.isFolder {
            if node.name.hasSuffix(".xcassets") {
                return "photo.on.rectangle.angled"
            }
            if let kind = AssetSetKind.fromFolderName(node.name) {
                return kind.symbolName
            }
            if node.name.hasSuffix(".lproj") { return "globe" }
            return "folder.fill"
        }
        switch node.fileExtension {
        case "swift": return "swift"
        case "md": return "doc.plaintext"
        case "json": return "curlybraces"
        case "plist": return "list.bullet.rectangle"
        case "entitlements": return "lock.shield"
        case "xcstrings": return "globe"
        case "strings": return "text.quote"
        case "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx", "m", "mm":
            return "curlybraces"
        case "metal": return "gearshape"
        case "png", "jpg", "jpeg": return "photo"
        default: return "doc.text"
        }
    }

    private func iconColor(for node: FileNode) -> Color {
        if node.isFolder { return MXTheme.accent }
        switch node.fileExtension {
        case "swift": return .orange
        case "md": return .secondary
        case "json": return .yellow
        case "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx", "m", "mm":
            return .blue
        case "metal": return .purple
        case "plist", "entitlements": return .blue
        case "xcstrings", "strings": return .teal
        default: return .secondary
        }
    }
}

import SwiftUI
import UIKit

/// 本地 Git 页：改动（勾选提交 / 逐文件差异 / 丢弃）、历史
/// （提交详情差异 / 从提交建分支）、分支（切换 / 合并 / 重命名 /
/// 删除 / 与当前比较）。
///
/// 诚实边界：这是 MiniXcode 本地版本库（LocalGitStore），语义对齐
/// git 但格式不是 .git、不能 push；推送走 PocketCommit。界面明说。
struct GitView: View {
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var tab = 0
    @State private var commitMessage = ""
    /// 未勾选的改动路径；新出现的改动默认勾选。
    @State private var deselectedPaths: Set<String> = []
    @State private var newBranchName = ""
    @State private var authorName = ""
    @State private var authorEmail = ""
    @State private var renameText = ""
    @State private var branchFromCommitName = ""
    @State private var activeAlert: GitAlert?
    @State private var diffPresentation: DiffPresentation?

    private var s: MXStrings { settings.strings }
    private var repo: GitRepository? { store.gitRepository }
    private var changes: [GitFileChange] { store.gitStatus }
    private var selectedPaths: Set<String> {
        Set(changes.map(\.path)).subtracting(deselectedPaths)
    }

    private enum GitAlert: Identifiable {
        case error(String)
        case discard(path: String)
        case forceCheckout(name: String, dirtyCount: Int)
        case merge(name: String)
        case deleteBranch(name: String, force: Bool)
        case rename(name: String)
        case branchFromCommit(commitID: UUID, summary: String)

        var id: String {
            switch self {
            case .error(let message): return "error-\(message)"
            case .discard(let path): return "discard-\(path)"
            case .forceCheckout(let name, _): return "checkout-\(name)"
            case .merge(let name): return "merge-\(name)"
            case .deleteBranch(let name, _): return "delete-\(name)"
            case .rename(let name): return "rename-\(name)"
            case .branchFromCommit(let id, _): return "branch-\(id)"
            }
        }
    }

    private struct DiffPresentation: Identifiable {
        var id = UUID()
        var title: String
        var diffs: [FileDiff]
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.currentProject == nil {
                    emptyState(
                        icon: "folder",
                        text: s.t("还没有项目，先新建一个项目。",
                                  "No project yet. Create one first.")
                    )
                } else if repo == nil {
                    initializePane
                } else {
                    repositoryPane
                }
            }
            .navigationTitle(s.t("本地 Git", "Local Git"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .alert(
                Text(alertTitle),
                isPresented: Binding(
                    get: { activeAlert != nil },
                    set: { if !$0 { activeAlert = nil } }
                ),
                presenting: activeAlert
            ) { alert in
                alertActions(alert)
            } message: { alert in
                Text(alertMessage(alert))
            }
            .sheet(item: $diffPresentation) { presentation in
                DiffListView(
                    title: presentation.title, diffs: presentation.diffs
                )
                .environmentObject(settings)
            }
            .onAppear {
                if let repo {
                    authorName = repo.author.name
                    authorEmail = repo.author.email
                }
            }
        }
    }

    // MARK: - 未初始化

    private var initializePane: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.largeTitle)
                        .foregroundStyle(MXTheme.accent)
                    Text(s.t("为「\(store.projectName)」初始化本地 Git 仓库",
                             "Initialize a local Git repository for \(store.projectName)"))
                        .font(.headline)
                    Text(s.t(
                        "提交历史、差异查看、分支切换与合并都在本机完成。存储格式不是 .git，不能直接推送到 GitHub——推送请用 PocketCommit。",
                        "Commits, diffs, branches and merges stay on this device. The storage format is not .git and cannot push to GitHub — use PocketCommit for that."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            Section(s.t("作者（写进每次提交）", "Author (recorded in each commit)")) {
                TextField(s.t("名字", "Name"), text: $authorName)
                TextField(s.t("邮箱（可空）", "Email (optional)"),
                          text: $authorEmail)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                Button {
                    run(store.gitInitialize(author: GitAuthor(
                        name: authorName.trimmingCharacters(in: .whitespaces),
                        email: authorEmail.trimmingCharacters(in: .whitespaces)
                    )))
                } label: {
                    Label(s.t("初始化仓库（分支 main）",
                              "Initialize repository (branch main)"),
                          systemImage: "plus.circle.fill")
                }
                .disabled(authorName
                    .trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: - 仓库主体

    private var repositoryPane: some View {
        VStack(spacing: 0) {
            headerCard
            Picker(s.t("本地 Git", "Local Git"), selection: $tab) {
                Text("\(s.t("改动", "Changes")) \(changes.count)").tag(0)
                Text(s.t("历史", "History")).tag(1)
                Text("\(s.t("分支", "Branches")) \(repo?.branches.count ?? 0)")
                    .tag(2)
            }
            .pickerStyle(.segmented)
            .padding(12)
            Divider()
            Group {
                switch tab {
                case 1: historyPane
                case 2: branchesPane
                default: changesPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var headerCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(repo?.currentBranchName ?? "main")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if changes.isEmpty {
                Label(s.t("干净", "Clean"), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                Label(
                    s.t("\(changes.count) 处未提交", "\(changes.count) uncommitted"),
                    systemImage: "pencil.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(MXTheme.sidebarBackground.opacity(0.6))
    }

    private var headerSubtitle: String {
        guard let repo else { return "" }
        if let head = repo.headCommit {
            return "\(head.shortHash) · \(head.summary)"
        }
        return s.t("还没有提交", "No commits yet")
    }

    // MARK: - 改动 / 提交

    private var changesPane: some View {
        // 增删统计整页算一次，别每行重算全部文件的 diff。
        let diffsByPath = Dictionary(
            workingDiffs().map { ($0.path, $0) },
            uniquingKeysWith: { _, last in last }
        )
        return VStack(spacing: 0) {
            List {
                Section(s.t("提交说明", "Commit message")) {
                    TextField(
                        s.t("这次改了什么…", "What changed…"),
                        text: $commitMessage, axis: .vertical
                    )
                    .lineLimit(1...4)
                    Button {
                        let error = store.gitCommit(
                            message: commitMessage,
                            selectedPaths: selectedPaths
                        )
                        if error == nil {
                            commitMessage = ""
                            deselectedPaths = []
                        }
                        run(error)
                    } label: {
                        Label(
                            s.t("提交勾选的 \(selectedPaths.count) 个文件",
                                "Commit \(selectedPaths.count) selected file(s)"),
                            systemImage: "checkmark.circle.fill"
                        )
                    }
                    .disabled(selectedPaths.isEmpty || commitMessage
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty)
                }
                Section {
                    if changes.isEmpty {
                        Text(s.t("工作区干净，没有未提交的改动。",
                                 "Working tree clean. Nothing to commit."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(changes) { change in
                        changeRow(change, diff: diffsByPath[change.path])
                    }
                } header: {
                    HStack {
                        Text(s.t("未提交改动", "Uncommitted changes"))
                        Spacer()
                        if !changes.isEmpty {
                            Button(s.t("全选", "All")) {
                                deselectedPaths = []
                            }
                            .font(.caption)
                            Button(s.t("全不选", "None")) {
                                deselectedPaths = Set(changes.map(\.path))
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        }
    }

    private func changeRow(
        _ change: GitFileChange, diff: FileDiff?
    ) -> some View {
        HStack(spacing: 10) {
            Button {
                if deselectedPaths.contains(change.path) {
                    deselectedPaths.remove(change.path)
                } else {
                    deselectedPaths.insert(change.path)
                }
            } label: {
                Image(systemName: deselectedPaths.contains(change.path)
                    ? "square" : "checkmark.square.fill")
                    .foregroundStyle(deselectedPaths.contains(change.path)
                        ? Color.secondary : MXTheme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.t("勾选 \(change.path)",
                                    "Select \(change.path)"))
            .mxAccessibilityToggleValue(
                !deselectedPaths.contains(change.path),
                onText: s.t("已勾选", "Selected"),
                offText: s.t("未勾选", "Not selected")
            )

            Image(systemName: change.kind.symbolName)
                .foregroundStyle(changeColor(change.kind))
                .font(.caption)

            Button {
                showWorkingDiff(path: change.path)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(change.path)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(change.kind.label) "
                        + (diff.map { "+\($0.additions) −\($0.deletions)" }
                            ?? ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            Button {
                showWorkingDiff(path: change.path)
            } label: {
                Label(s.t("查看差异", "View diff"),
                      systemImage: "plusminus.circle")
            }
            Button(role: .destructive) {
                activeAlert = .discard(path: change.path)
            } label: {
                Label(s.t("丢弃改动", "Discard changes"),
                      systemImage: "arrow.uturn.backward")
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                activeAlert = .discard(path: change.path)
            } label: {
                Label(s.t("丢弃", "Discard"),
                      systemImage: "arrow.uturn.backward")
            }
        }
    }

    private func changeColor(_ kind: GitChangeKind) -> Color {
        switch kind {
        case .added: return .green
        case .modified: return .orange
        case .deleted: return .red
        }
    }

    private func workingDiffs() -> [FileDiff] {
        guard let projectID = store.currentProject?.id else { return [] }
        return store.git.workingDiff(
            projectID: projectID, workingFiles: store.gitWorkingFiles
        )
    }

    private func showWorkingDiff(path: String) {
        let diffs = workingDiffs().filter { $0.path == path }
        diffPresentation = DiffPresentation(
            title: path, diffs: diffs
        )
    }

    // MARK: - 历史

    private var historyPane: some View {
        let commits = store.currentProject.map {
            store.git.log(projectID: $0.id)
        } ?? []
        return List {
            if commits.isEmpty {
                Text(s.t("还没有提交。在「改动」页提交第一次。",
                         "No commits yet. Make the first one in Changes."))
                    .foregroundStyle(.secondary)
            }
            ForEach(commits) { commit in
                Button {
                    guard let projectID = store.currentProject?.id else {
                        return
                    }
                    diffPresentation = DiffPresentation(
                        title: "\(commit.shortHash) \(commit.summary)",
                        diffs: store.git.commitDiff(
                            projectID: projectID, commitID: commit.id
                        )
                    )
                } label: {
                    commitRow(commit)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        branchFromCommitName = ""
                        activeAlert = .branchFromCommit(
                            commitID: commit.id, summary: commit.summary
                        )
                    } label: {
                        Label(s.t("从此提交建分支", "Branch from here"),
                              systemImage: "arrow.triangle.branch")
                    }
                }
            }
        }
    }

    private func commitRow(_ commit: GitCommit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(commit.summary)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if commit.isMerge {
                    Text(s.t("合并", "merge"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(MXTheme.selection)
                        .clipShape(Capsule())
                }
                Spacer()
                Text(commit.shortHash)
                    .font(MXTheme.codeFont(size: 11))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(commit.author.displayText)
                Text("·")
                Text(commit.date.formatted(
                    date: .abbreviated, time: .shortened
                ))
                ForEach(branchNames(at: commit.id), id: \.self) { name in
                    Label(name, systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(
                            name == repo?.currentBranchName
                                ? MXTheme.accent : Color.secondary
                        )
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func branchNames(at commitID: UUID) -> [String] {
        repo?.branches
            .filter { $0.headCommitID == commitID }
            .map(\.name) ?? []
    }

    // MARK: - 分支

    private var branchesPane: some View {
        List {
            Section(s.t("新建分支（在当前提交处）",
                        "New branch (at current commit)")) {
                HStack {
                    TextField(
                        s.t("分支名，如 feature/login", "Branch name, e.g. feature/login"),
                        text: $newBranchName
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    Button(s.t("创建", "Create")) {
                        let error = store.gitCreateBranch(name: newBranchName)
                        if error == nil { newBranchName = "" }
                        run(error)
                    }
                    .disabled(newBranchName
                        .trimmingCharacters(in: .whitespaces).isEmpty
                        || repo?.headCommit == nil)
                }
                if repo?.headCommit == nil {
                    Text(s.t("先提交一次才能建分支。",
                             "Make a commit before creating branches."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(s.t("分支", "Branches")) {
                ForEach(repo?.branches ?? []) { branch in
                    branchRow(branch)
                }
            }

            Section(s.t("作者", "Author")) {
                TextField(s.t("名字", "Name"), text: $authorName)
                TextField(s.t("邮箱（可空）", "Email (optional)"),
                          text: $authorEmail)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(s.t("保存作者", "Save author")) {
                    run(store.gitSetAuthor(GitAuthor(
                        name: authorName.trimmingCharacters(in: .whitespaces),
                        email: authorEmail.trimmingCharacters(in: .whitespaces)
                    )))
                }
                .disabled(authorName
                    .trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Section {
                Text(s.t(
                    "本地仓库格式不是 .git，不能直接推送；与 GitHub 同步请用 PocketCommit。合并冲突时整体中止，不会改动任何文件。",
                    "This local format is not .git and cannot push; use PocketCommit to sync with GitHub. Merge conflicts abort without touching any file."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func branchRow(_ branch: GitBranch) -> some View {
        let isCurrent = branch.name == repo?.currentBranchName
        let tip = branch.headCommitID.flatMap { repo?.commit(id: $0) }
        return HStack(spacing: 10) {
            Image(systemName: isCurrent
                ? "checkmark.circle.fill" : "arrow.triangle.branch")
                .foregroundStyle(isCurrent ? MXTheme.accent : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(branch.name)
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                Text(tip.map { "\($0.shortHash) · \($0.summary)" }
                    ?? s.t("无提交", "No commits"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if !isCurrent {
                if let repo, repo.isMergedIntoCurrent(branch) {
                    Text(s.t("已合并", "merged"))
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Button(s.t("切换", "Switch")) {
                    checkout(branch.name)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Text(s.t("当前", "current"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MXTheme.accent)
            }
        }
        .contextMenu {
            if !isCurrent {
                Button {
                    checkout(branch.name)
                } label: {
                    Label(s.t("切换到此分支", "Switch to branch"),
                          systemImage: "arrow.triangle.branch")
                }
                Button {
                    activeAlert = .merge(name: branch.name)
                } label: {
                    Label(s.t("合并进当前分支", "Merge into current"),
                          systemImage: "arrow.triangle.merge")
                }
                Button {
                    showBranchDiff(branch.name)
                } label: {
                    Label(s.t("与当前分支比较", "Compare with current"),
                          systemImage: "plusminus.circle")
                }
            }
            Button {
                renameText = branch.name
                activeAlert = .rename(name: branch.name)
            } label: {
                Label(s.t("重命名", "Rename"), systemImage: "pencil")
            }
            if !isCurrent {
                Button(role: .destructive) {
                    let merged = repo?.isMergedIntoCurrent(branch) ?? true
                    activeAlert = .deleteBranch(
                        name: branch.name, force: !merged
                    )
                } label: {
                    Label(s.t("删除分支", "Delete branch"),
                          systemImage: "trash")
                }
            }
        }
    }

    private func checkout(_ name: String) {
        if changes.isEmpty {
            run(store.gitCheckout(branchName: name))
        } else {
            activeAlert = .forceCheckout(
                name: name, dirtyCount: changes.count
            )
        }
    }

    private func showBranchDiff(_ name: String) {
        guard let projectID = store.currentProject?.id,
              let current = repo?.currentBranchName else { return }
        diffPresentation = DiffPresentation(
            title: "\(current) → \(name)",
            diffs: store.git.branchDiff(
                projectID: projectID, base: current, other: name
            )
        )
    }

    // MARK: - 提示框

    private var alertTitle: String {
        switch activeAlert {
        case .error: return s.t("出错", "Error")
        case .discard: return s.t("丢弃改动？", "Discard changes?")
        case .forceCheckout: return s.t("工作区有未提交改动", "Uncommitted changes")
        case .merge: return s.t("合并分支？", "Merge branch?")
        case .deleteBranch: return s.t("删除分支？", "Delete branch?")
        case .rename: return s.t("重命名分支", "Rename branch")
        case .branchFromCommit: return s.t("从此提交建分支", "Branch from commit")
        case nil: return ""
        }
    }

    private func alertMessage(_ alert: GitAlert) -> String {
        switch alert {
        case .error(let message):
            return message
        case .discard(let path):
            return s.t(
                "\(path) 将恢复为当前分支的版本，未提交的改动会丢失。",
                "\(path) will be restored to the current branch version; uncommitted changes will be lost."
            )
        case .forceCheckout(let name, let count):
            return s.t(
                "有 \(count) 个文件未提交。先提交再切换，或强制切换并丢弃这些改动。",
                "\(count) file(s) are uncommitted. Commit first, or force-switch and discard them."
            ) + " (\(name))"
        case .merge(let name):
            return s.t(
                "把 \(name) 合并进 \(repo?.currentBranchName ?? "main")。冲突时整体中止，不改任何文件。",
                "Merge \(name) into \(repo?.currentBranchName ?? "main"). Conflicts abort without touching any file."
            )
        case .deleteBranch(let name, let force):
            return force
                ? s.t(
                    "\(name) 还有未合并的提交，删除后这些提交会一并回收，无法恢复。",
                    "\(name) has unmerged commits; deleting it discards them permanently."
                )
                : s.t("删除分支 \(name)？提交已合并进当前分支，不会丢。",
                      "Delete branch \(name)? Its commits are merged and will be kept.")
        case .rename(let name):
            return name
        case .branchFromCommit(_, let summary):
            return summary
        }
    }

    @ViewBuilder
    private func alertActions(_ alert: GitAlert) -> some View {
        switch alert {
        case .error:
            Button(s.t("好", "OK"), role: .cancel) {}
        case .discard(let path):
            Button(s.t("丢弃", "Discard"), role: .destructive) {
                run(store.gitDiscardChange(path: path))
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        case .forceCheckout(let name, _):
            Button(s.t("强制切换并丢弃改动", "Force switch and discard"),
                   role: .destructive) {
                run(store.gitCheckout(branchName: name, force: true))
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        case .merge(let name):
            Button(s.t("合并", "Merge")) {
                run(store.gitMerge(branchName: name))
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        case .deleteBranch(let name, let force):
            Button(s.t("删除", "Delete"), role: .destructive) {
                run(store.gitDeleteBranch(name: name, force: force))
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        case .rename(let name):
            TextField(s.t("新分支名", "New branch name"), text: $renameText)
            Button(s.t("重命名", "Rename")) {
                run(store.gitRenameBranch(from: name, to: renameText))
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        case .branchFromCommit(let commitID, _):
            TextField(s.t("分支名", "Branch name"),
                      text: $branchFromCommitName)
            Button(s.t("创建", "Create")) {
                run(store.gitCreateBranch(
                    name: branchFromCommitName, fromCommitID: commitID
                ))
            }
            Button(s.t("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func run(_ error: String?) {
        guard let error else { return }
        // run 多在 alert 按钮动作里调用：当前 alert 还在关闭动画中，
        // 同步换成新 alert 会被 SwiftUI 吞掉，延到下一轮主循环再呈现。
        DispatchQueue.main.async {
            activeAlert = .error(error)
        }
    }

    private func emptyState(icon: String, text: String) -> some View {
        MXEmptyState(systemImage: icon, message: text)
    }
}

// MARK: - 差异查看

/// 文件差异列表：每文件增删统计，点开看行级 hunk，可复制统一格式。
struct DiffListView: View {
    var title: String
    var diffs: [FileDiff]
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var copiedPath: String?

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            Group {
                if diffs.isEmpty {
                    MXEmptyState(
                        systemImage: "checkmark.circle",
                        title: s.t("没有差异", "No differences"),
                        tint: .green
                    )
                } else if diffs.count == 1, let only = diffs.first {
                    FileDiffView(diff: only)
                } else {
                    List(diffs) { diff in
                        NavigationLink {
                            FileDiffView(diff: diff)
                                .navigationTitle(diff.path)
                                .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: diff.kind.symbolName)
                                    .font(.caption)
                                    .foregroundStyle(diffColor(diff.kind))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(diff.path)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    Text("\(diff.kind.label) · "
                                        + "+\(diff.additions) −\(diff.deletions)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string =
                                    unifiedText(diff)
                                copiedPath = diff.path
                            } label: {
                                Label(s.t("复制统一格式差异",
                                          "Copy unified diff"),
                                      systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
                if !diffs.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            UIPasteboard.general.string = diffs
                                .map(unifiedText)
                                .joined(separator: "\n")
                            copiedPath = "*"
                        } label: {
                            Image(systemName: copiedPath == nil
                                ? "doc.on.doc" : "checkmark")
                        }
                        .accessibilityLabel(
                            s.t("复制全部统一格式差异", "Copy all unified diffs")
                        )
                    }
                }
            }
        }
    }

    private func diffColor(_ kind: GitChangeKind) -> Color {
        switch kind {
        case .added: return .green
        case .modified: return .orange
        case .deleted: return .red
        }
    }

    private func unifiedText(_ diff: FileDiff) -> String {
        var lines = [
            "--- \(diff.kind == .added ? "/dev/null" : "a/\(diff.path)")",
            "+++ \(diff.kind == .deleted ? "/dev/null" : "b/\(diff.path)")",
        ]
        for hunk in diff.hunks {
            lines.append(hunk.header)
            for line in hunk.lines {
                lines.append(line.kind.prefix + line.text)
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// 单文件行级差异：旧/新行号 + 增删底色，横向可滚看长行。
struct FileDiffView: View {
    var diff: FileDiff

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(diff.path)
                        .font(.subheadline.weight(.semibold))
                    Text("\(diff.kind.label) · "
                        + "+\(diff.additions) −\(diff.deletions)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                ForEach(diff.hunks) { hunk in
                    Text(hunk.header)
                        .font(MXTheme.codeFont(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MXTheme.sidebarBackground.opacity(0.7))
                    ForEach(hunk.lines) { line in
                        diffLineRow(line)
                    }
                }
                if diff.hunks.isEmpty {
                    Text("—")
                        .foregroundStyle(.secondary)
                        .padding(12)
                }
            }
            .frame(minWidth: 360, alignment: .leading)
        }
        .background(MXTheme.editorBackground)
    }

    private func diffLineRow(_ line: DiffLine) -> some View {
        HStack(alignment: .top, spacing: 0) {
            lineNumber(line.oldLineNumber)
            lineNumber(line.newLineNumber)
            Text(line.kind.prefix)
                .font(MXTheme.codeFont(size: 11))
                .frame(width: 14)
            Text(line.text.isEmpty ? " " : line.text)
                .font(MXTheme.codeFont(size: 11))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 12)
        }
        .padding(.vertical, 1)
        .background(rowBackground(line.kind))
    }

    private func lineNumber(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .font(MXTheme.codeFont(size: 10))
            .foregroundStyle(.tertiary)
            .frame(width: 36, alignment: .trailing)
            .padding(.trailing, 4)
    }

    private func rowBackground(_ kind: DiffLineKind) -> Color {
        switch kind {
        case .addition: return Color.green.opacity(0.14)
        case .deletion: return Color.red.opacity(0.14)
        case .context: return Color.clear
        }
    }
}

import Combine
import CryptoKit
import Foundation

// MARK: - 本地 Git（提交 / 差异 / 分支）
//
// 诚实边界：iOS 沙盒里没有 git 二进制，这里是 MiniXcode 自己的本地
// 版本库，语义对齐 git（init / status / commit / log / branch /
// checkout / merge / diff），但存储格式不是 .git，不能直接 push 到
// GitHub——推送仍走 PocketCommit。这里管的是「在手机上改代码时有
// 提交历史、能看差异、能开分支试错、能切回去」。
//
// 存储模型（和 git 一样内容寻址）：
// - blob：文件内容按 SHA256 去重存一份，`blobs[hash] = content`；
// - commit：tree 是 path -> blobHash 的快照 + 父提交（合并提交两个）；
// - branch：指向某个 commit 的指针，当前分支即 HEAD。
// 每个项目一个仓库，全部仓库存一个 JSON，事务落盘（先写文件，
// 成功才改内存），和 ProjectStore 同一纪律。

// MARK: Models

public struct GitAuthor: Codable, Equatable {
    public var name: String
    public var email: String

    public init(name: String, email: String = "") {
        self.name = name
        self.email = email
    }

    public var displayText: String {
        email.isEmpty ? name : "\(name) <\(email)>"
    }
}

public struct GitCommit: Identifiable, Codable, Equatable {
    public var id: UUID
    /// 内容哈希（父提交 + tree + 作者 + 时间 + 说明的 SHA256）。
    public var hash: String
    public var parentIDs: [UUID]
    public var message: String
    public var author: GitAuthor
    public var date: Date
    /// path -> blobHash 的完整快照。
    public var tree: [String: String]

    public init(
        id: UUID = UUID(),
        hash: String,
        parentIDs: [UUID],
        message: String,
        author: GitAuthor,
        date: Date,
        tree: [String: String]
    ) {
        self.id = id
        self.hash = hash
        self.parentIDs = parentIDs
        self.message = message
        self.author = author
        self.date = date
        self.tree = tree
    }

    public var shortHash: String { String(hash.prefix(7)) }
    public var summary: String {
        message.split(separator: "\n", maxSplits: 1).first.map(String.init)
            ?? message
    }
    public var isMerge: Bool { parentIDs.count > 1 }
}

public struct GitBranch: Identifiable, Codable, Equatable {
    public var name: String
    /// nil 表示还没有任何提交（刚 init 的 main）。
    public var headCommitID: UUID?

    public var id: String { name }

    public init(name: String, headCommitID: UUID? = nil) {
        self.name = name
        self.headCommitID = headCommitID
    }
}

public struct GitRepository: Codable, Equatable {
    public var projectID: UUID
    public var currentBranchName: String
    public var branches: [GitBranch]
    public var commits: [GitCommit]
    /// blobHash -> 文件内容（内容寻址去重）。
    public var blobs: [String: String]
    public var author: GitAuthor
    public var createdAt: Date

    public init(
        projectID: UUID,
        currentBranchName: String = "main",
        branches: [GitBranch] = [GitBranch(name: "main")],
        commits: [GitCommit] = [],
        blobs: [String: String] = [:],
        author: GitAuthor = GitAuthor(name: "MiniXcode"),
        createdAt: Date = Date()
    ) {
        self.projectID = projectID
        self.currentBranchName = currentBranchName
        self.branches = branches
        self.commits = commits
        self.blobs = blobs
        self.author = author
        self.createdAt = createdAt
    }

    public func branch(named name: String) -> GitBranch? {
        branches.first { $0.name == name }
    }

    public var currentBranch: GitBranch? { branch(named: currentBranchName) }

    public func commit(id: UUID) -> GitCommit? {
        commits.first { $0.id == id }
    }

    public var headCommit: GitCommit? {
        currentBranch?.headCommitID.flatMap { commit(id: $0) }
    }

    /// 把某个提交的 tree 还原成 path -> content。
    public func snapshot(of commit: GitCommit) -> [String: String] {
        var result: [String: String] = [:]
        for (path, hash) in commit.tree {
            result[path] = blobs[hash] ?? ""
        }
        return result
    }

    public var headSnapshot: [String: String] {
        headCommit.map { snapshot(of: $0) } ?? [:]
    }

    /// 分支尖端是否已被当前分支包含（可安全删除的判断）。
    public func isMergedIntoCurrent(_ branch: GitBranch) -> Bool {
        guard let tip = branch.headCommitID,
              let head = currentBranch?.headCommitID else { return true }
        return LocalGitStore.ancestorIDs(of: head, in: self).contains(tip)
    }
}

public enum GitChangeKind: String, Equatable {
    case added
    case modified
    case deleted

    public var label: String {
        switch self {
        case .added: return "新增"
        case .modified: return "修改"
        case .deleted: return "删除"
        }
    }

    public var letter: String {
        switch self {
        case .added: return "A"
        case .modified: return "M"
        case .deleted: return "D"
        }
    }

    public var symbolName: String {
        switch self {
        case .added: return "plus.circle.fill"
        case .modified: return "pencil.circle.fill"
        case .deleted: return "minus.circle.fill"
        }
    }
}

public struct GitFileChange: Identifiable, Equatable {
    public var path: String
    public var kind: GitChangeKind

    public var id: String { path }

    public init(path: String, kind: GitChangeKind) {
        self.path = path
        self.kind = kind
    }
}

public enum GitMergeOutcome: Equatable {
    case alreadyUpToDate
    case fastForwarded(commitID: UUID)
    case merged(commitID: UUID)

    public var label: String {
        switch self {
        case .alreadyUpToDate: return "已是最新，无需合并"
        case .fastForwarded: return "快进合并完成"
        case .merged: return "合并完成（已生成合并提交）"
        }
    }
}

public enum LocalGitError: Error, Equatable, LocalizedError {
    case repositoryNotFound
    case alreadyInitialized
    case emptyMessage
    case emptyAuthorName
    case nothingToCommit
    case invalidBranchName(String)
    case branchAlreadyExists(String)
    case branchNotFound(String)
    case alreadyOnBranch(String)
    case cannotDeleteCurrentBranch(String)
    case branchNotMerged(String)
    case noCommitsYet
    case commitNotFound
    /// 工作区有未提交改动，切换/合并会覆盖它们；带上改动路径清单。
    case dirtyWorkingTree([String])
    /// 三方合并冲突的文件清单；合并已中止，没有任何文件被改动。
    case mergeConflicts([String])
    case persistenceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .repositoryNotFound:
            return "这个项目还没有初始化本地 Git 仓库"
        case .alreadyInitialized:
            return "这个项目已经有本地 Git 仓库了"
        case .emptyMessage:
            return "提交说明不能为空"
        case .emptyAuthorName:
            return "作者名字不能为空"
        case .nothingToCommit:
            return "没有可提交的改动（工作区与当前分支一致，或未勾选任何文件）"
        case .invalidBranchName(let name):
            return "「\(name)」不是合法的分支名（不能含空格、~ ^ : ? * [ \\，不能以 / 或 . 开头结尾，不能有 .. 或 //）"
        case .branchAlreadyExists(let name):
            return "分支「\(name)」已存在"
        case .branchNotFound(let name):
            return "找不到分支「\(name)」"
        case .alreadyOnBranch(let name):
            return "已经在分支「\(name)」上了"
        case .cannotDeleteCurrentBranch(let name):
            return "不能删除当前分支「\(name)」，先切换到别的分支"
        case .branchNotMerged(let name):
            return "分支「\(name)」还有未合并进当前分支的提交，强删会丢掉它们"
        case .noCommitsYet:
            return "还没有任何提交，先提交一次再建分支"
        case .commitNotFound:
            return "找不到这个提交"
        case .dirtyWorkingTree(let paths):
            return "工作区有未提交的改动（\(paths.joined(separator: "、"))），先提交或丢弃再切换/合并，否则会被覆盖"
        case .mergeConflicts(let paths):
            return "合并冲突：\(paths.joined(separator: "、")) 在两个分支都被改过。合并已中止，没有文件被改动；请先在一边改成想要的样子再合并"
        case .persistenceFailed(let message):
            return "本地 Git 仓库保存失败：\(message)"
        }
    }
}

// MARK: - 行级差异（LCS）

public enum DiffLineKind: Equatable {
    case context
    case addition
    case deletion

    public var prefix: String {
        switch self {
        case .context: return " "
        case .addition: return "+"
        case .deletion: return "-"
        }
    }
}

public struct DiffLine: Identifiable, Equatable {
    public var kind: DiffLineKind
    public var text: String
    /// 1 起；新增行为 nil。
    public var oldLineNumber: Int?
    /// 1 起；删除行为 nil。
    public var newLineNumber: Int?
    /// 在所属 hunk 内的序号，作 Identifiable 用。
    public var index: Int

    public var id: Int { index }

    public init(
        kind: DiffLineKind,
        text: String,
        oldLineNumber: Int?,
        newLineNumber: Int?,
        index: Int
    ) {
        self.kind = kind
        self.text = text
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.index = index
    }
}

public struct DiffHunk: Identifiable, Equatable {
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    public var lines: [DiffLine]

    public var id: String { "\(oldStart)-\(newStart)" }

    public var header: String {
        "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@"
    }

    public init(
        oldStart: Int, oldCount: Int,
        newStart: Int, newCount: Int,
        lines: [DiffLine]
    ) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.lines = lines
    }
}

public struct FileDiff: Identifiable, Equatable {
    public var path: String
    public var kind: GitChangeKind
    public var hunks: [DiffHunk]

    public var id: String { path }

    public var additions: Int {
        hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .addition }.count }
    }
    public var deletions: Int {
        hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .deletion }.count }
    }

    public init(path: String, kind: GitChangeKind, hunks: [DiffHunk]) {
        self.path = path
        self.kind = kind
        self.hunks = hunks
    }
}

/// 行级 diff：公共前后缀先裁掉，中间段跑 LCS 动态规划；
/// 中间段过大（行数乘积超限）时退化为整段删+整段加，
/// 增删行数仍然真实，只是粒度变粗，不假装精确。
public enum LineDiff {

    public static func splitLines(_ content: String) -> [String] {
        guard !content.isEmpty else { return [] }
        var lines = content.components(separatedBy: "\n")
        if content.hasSuffix("\n"), lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    private struct Edit {
        var kind: DiffLineKind
        var oldIndex: Int?
        var newIndex: Int?
    }

    public static func diff(
        old: String, new: String, context: Int = 3
    ) -> [DiffHunk] {
        let oldLines = splitLines(old)
        let newLines = splitLines(new)
        if oldLines == newLines {
            // 只差尾部换行：行数组相同但内容不同，给一对删/加标出来。
            guard old != new, let last = oldLines.last else { return [] }
            let line = oldLines.count
            return [DiffHunk(
                oldStart: line, oldCount: 1, newStart: line, newCount: 1,
                lines: [
                    DiffLine(kind: .deletion, text: last,
                             oldLineNumber: line, newLineNumber: nil, index: 0),
                    DiffLine(kind: .addition, text: last,
                             oldLineNumber: nil, newLineNumber: line, index: 1),
                ]
            )]
        }
        let edits = editScript(old: oldLines, new: newLines)
        return hunks(from: edits, oldLines: oldLines, newLines: newLines,
                     context: max(0, context))
    }

    public static func fileDiff(
        path: String, old: String?, new: String?
    ) -> FileDiff {
        let kind: GitChangeKind
        switch (old, new) {
        case (nil, _?): kind = .added
        case (_?, nil): kind = .deleted
        default: kind = .modified
        }
        return FileDiff(
            path: path, kind: kind,
            hunks: diff(old: old ?? "", new: new ?? "")
        )
    }

    /// 统一格式文本（可复制粘贴到别处看）。
    public static func unifiedDiff(
        path: String, old: String?, new: String?
    ) -> String {
        let file = fileDiff(path: path, old: old, new: new)
        var lines = [
            "--- \(old == nil ? "/dev/null" : "a/\(path)")",
            "+++ \(new == nil ? "/dev/null" : "b/\(path)")",
        ]
        for hunk in file.hunks {
            lines.append(hunk.header)
            for line in hunk.lines {
                lines.append(line.kind.prefix + line.text)
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: 编辑脚本

    private static func editScript(old: [String], new: [String]) -> [Edit] {
        var prefix = 0
        while prefix < old.count, prefix < new.count,
              old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        var edits: [Edit] = (0..<prefix).map {
            Edit(kind: .context, oldIndex: $0, newIndex: $0)
        }
        let oldMid = Array(old[prefix..<(old.count - suffix)])
        let newMid = Array(new[prefix..<(new.count - suffix)])
        edits += middleEdits(old: oldMid, new: newMid, offset: prefix)
        for i in 0..<suffix {
            edits.append(Edit(
                kind: .context,
                oldIndex: old.count - suffix + i,
                newIndex: new.count - suffix + i
            ))
        }
        return edits
    }

    private static func middleEdits(
        old: [String], new: [String], offset: Int
    ) -> [Edit] {
        if old.isEmpty {
            return new.indices.map {
                Edit(kind: .addition, oldIndex: nil, newIndex: offset + $0)
            }
        }
        if new.isEmpty {
            return old.indices.map {
                Edit(kind: .deletion, oldIndex: offset + $0, newIndex: nil)
            }
        }
        // DP 表过大就整段替换，避免大文件（文案表等）吃爆内存。
        guard old.count * new.count <= 2_000_000 else {
            return old.indices.map {
                Edit(kind: .deletion, oldIndex: offset + $0, newIndex: nil)
            } + new.indices.map {
                Edit(kind: .addition, oldIndex: nil, newIndex: offset + $0)
            }
        }
        // lengths[i][j] = old[i...] 与 new[j...] 的 LCS 长度。
        var lengths = [[Int]](
            repeating: [Int](repeating: 0, count: new.count + 1),
            count: old.count + 1
        )
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                lengths[i][j] = old[i] == new[j]
                    ? lengths[i + 1][j + 1] + 1
                    : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var edits: [Edit] = []
        var i = 0
        var j = 0
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                edits.append(Edit(kind: .context,
                                  oldIndex: offset + i, newIndex: offset + j))
                i += 1
                j += 1
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                edits.append(Edit(kind: .deletion,
                                  oldIndex: offset + i, newIndex: nil))
                i += 1
            } else {
                edits.append(Edit(kind: .addition,
                                  oldIndex: nil, newIndex: offset + j))
                j += 1
            }
        }
        while i < old.count {
            edits.append(Edit(kind: .deletion,
                              oldIndex: offset + i, newIndex: nil))
            i += 1
        }
        while j < new.count {
            edits.append(Edit(kind: .addition,
                              oldIndex: nil, newIndex: offset + j))
            j += 1
        }
        return edits
    }

    // MARK: Hunk 分组

    private static func hunks(
        from edits: [Edit], oldLines: [String], newLines: [String],
        context: Int
    ) -> [DiffHunk] {
        let changeIndices = edits.indices.filter { edits[$0].kind != .context }
        guard let first = changeIndices.first else { return [] }
        var ranges: [(start: Int, end: Int)] = []
        var start = max(0, first - context)
        var end = min(edits.count - 1, first + context)
        for index in changeIndices.dropFirst() {
            if index - context <= end + 1 {
                end = min(edits.count - 1, index + context)
            } else {
                ranges.append((start, end))
                start = max(0, index - context)
                end = min(edits.count - 1, index + context)
            }
        }
        ranges.append((start, end))

        return ranges.map { range in
            let slice = Array(edits[range.start...range.end])
            let oldIndices = slice.compactMap(\.oldIndex)
            let newIndices = slice.compactMap(\.newIndex)
            // 纯新增 hunk 的 oldStart 按 git 惯例是插入点前一行。
            let oldStart = oldIndices.first.map { $0 + 1 }
                ?? (slice.first?.newIndex ?? 0)
            let newStart = newIndices.first.map { $0 + 1 }
                ?? (slice.first?.oldIndex ?? 0)
            let lines = slice.enumerated().map { position, edit in
                DiffLine(
                    kind: edit.kind,
                    text: edit.oldIndex.map { oldLines[$0] }
                        ?? edit.newIndex.map { newLines[$0] } ?? "",
                    oldLineNumber: edit.oldIndex.map { $0 + 1 },
                    newLineNumber: edit.newIndex.map { $0 + 1 },
                    index: position
                )
            }
            return DiffHunk(
                oldStart: oldStart, oldCount: oldIndices.count,
                newStart: newStart, newCount: newIndices.count,
                lines: lines
            )
        }
    }
}

// MARK: - 仓库存储与操作

public final class LocalGitStore: ObservableObject {
    @Published public private(set) var repositories: [UUID: GitRepository] = [:] {
        didSet { revision += 1 }
    }

    /// 仓库集合每变更一次 +1（初始化/提交/切分支/合并/删除/
    /// 重新加载都算）。WorkspaceStore 的 gitStatus 缓存靠它
    /// 判断 HEAD 是否可能变了，不必逐项比较仓库内容。
    private(set) var revision = 0

    public let storageURL: URL

    private struct PersistedRepositories: Codable {
        var version: Int
        var repositories: [GitRepository]
    }

    public init(
        storageURL: URL = LocalGitStore.defaultStorageURL(),
        loadImmediately: Bool = true
    ) {
        self.storageURL = storageURL
        if loadImmediately {
            try? load()
        }
    }

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("git-repositories.json")
    }

    public func repository(for projectID: UUID) -> GitRepository? {
        repositories[projectID]
    }

    public func hasRepository(for projectID: UUID) -> Bool {
        repositories[projectID] != nil
    }

    // MARK: 哈希

    public static func blobHash(of content: String) -> String {
        sha256Hex(content)
    }

    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func commitHash(
        parentHashes: [String], tree: [String: String],
        author: GitAuthor, date: Date, message: String
    ) -> String {
        let formatter = ISO8601DateFormatter()
        var canonical = "parents:\(parentHashes.joined(separator: ","))\n"
        canonical += "author:\(author.displayText)\n"
        canonical += "date:\(formatter.string(from: date))\n"
        canonical += "message:\(message)\n"
        for path in tree.keys.sorted() {
            canonical += "\(path)\u{0}\(tree[path] ?? "")\n"
        }
        return sha256Hex(canonical)
    }

    // MARK: 初始化 / 作者 / 删除仓库

    @discardableResult
    public func initializeRepository(
        projectID: UUID,
        author: GitAuthor = GitAuthor(name: "MiniXcode"),
        now: Date = Date()
    ) throws -> GitRepository {
        guard repositories[projectID] == nil else {
            throw LocalGitError.alreadyInitialized
        }
        guard !author.name.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw LocalGitError.emptyAuthorName
        }
        let repo = GitRepository(
            projectID: projectID, author: author, createdAt: now
        )
        var updated = repositories
        updated[projectID] = repo
        try persist(updated)
        repositories = updated
        return repo
    }

    public func removeRepository(projectID: UUID) throws {
        guard repositories[projectID] != nil else { return }
        var updated = repositories
        updated.removeValue(forKey: projectID)
        try persist(updated)
        repositories = updated
    }

    public func setAuthor(projectID: UUID, author: GitAuthor) throws {
        guard !author.name.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw LocalGitError.emptyAuthorName
        }
        try mutate(projectID: projectID) { $0.author = author }
    }

    // MARK: 状态 / 差异（查询，不抛错；无仓库返回空）

    /// 工作区相对当前分支 HEAD 的改动，按路径排序。
    public func status(
        projectID: UUID, workingFiles: [ProjectFile]
    ) -> [GitFileChange] {
        status(
            projectID: projectID, workingFiles: workingFiles,
            knownHashes: [:]
        )
    }

    /// 同上，但调用方已算好部分文件的 blob 哈希（path -> hash，
    /// 必须与对应文件当前内容一致）时直接用，不再重复 SHA256。
    /// WorkspaceStore 按文件版本缓存哈希、按键只重算被编辑文件，
    /// 走的就是这个入口；其余调用方用上面的无缓存版本。
    func status(
        projectID: UUID, workingFiles: [ProjectFile],
        knownHashes: [String: String]
    ) -> [GitFileChange] {
        guard let repo = repositories[projectID] else { return [] }
        return Self.changes(
            from: repo.headCommit?.tree ?? [:], to: workingFiles,
            knownHashes: knownHashes
        )
    }

    static func changes(
        from tree: [String: String], to workingFiles: [ProjectFile],
        knownHashes: [String: String] = [:]
    ) -> [GitFileChange] {
        var result: [GitFileChange] = []
        let workingPaths = Set(workingFiles.map(\.relativePath))
        for file in workingFiles {
            if let headHash = tree[file.relativePath] {
                let hash = knownHashes[file.relativePath]
                    ?? blobHash(of: file.content)
                if headHash != hash {
                    result.append(GitFileChange(
                        path: file.relativePath, kind: .modified
                    ))
                }
            } else {
                result.append(GitFileChange(
                    path: file.relativePath, kind: .added
                ))
            }
        }
        for path in tree.keys where !workingPaths.contains(path) {
            result.append(GitFileChange(path: path, kind: .deleted))
        }
        return result.sorted { $0.path < $1.path }
    }

    /// 工作区改动的逐文件行级差异。
    public func workingDiff(
        projectID: UUID, workingFiles: [ProjectFile]
    ) -> [FileDiff] {
        guard let repo = repositories[projectID] else { return [] }
        let head = repo.headSnapshot
        let working = Dictionary(
            workingFiles.map { ($0.relativePath, $0.content) },
            uniquingKeysWith: { _, last in last }
        )
        return status(projectID: projectID, workingFiles: workingFiles).map {
            LineDiff.fileDiff(
                path: $0.path, old: head[$0.path], new: working[$0.path]
            )
        }
    }

    /// 某提交相对其第一父提交（根提交相对空）的差异。
    public func commitDiff(projectID: UUID, commitID: UUID) -> [FileDiff] {
        guard let repo = repositories[projectID],
              let commit = repo.commit(id: commitID) else { return [] }
        let parent = commit.parentIDs.first.flatMap { repo.commit(id: $0) }
        return Self.treeDiff(
            repo: repo, from: parent?.tree ?? [:], to: commit.tree
        )
    }

    /// 两个分支尖端之间的差异（base -> other）。
    public func branchDiff(
        projectID: UUID, base: String, other: String
    ) -> [FileDiff] {
        guard let repo = repositories[projectID],
              let baseBranch = repo.branch(named: base),
              let otherBranch = repo.branch(named: other) else { return [] }
        let baseTree = baseBranch.headCommitID
            .flatMap { repo.commit(id: $0) }?.tree ?? [:]
        let otherTree = otherBranch.headCommitID
            .flatMap { repo.commit(id: $0) }?.tree ?? [:]
        return Self.treeDiff(repo: repo, from: baseTree, to: otherTree)
    }

    private static func treeDiff(
        repo: GitRepository,
        from oldTree: [String: String], to newTree: [String: String]
    ) -> [FileDiff] {
        let paths = Set(oldTree.keys).union(newTree.keys)
            .filter { oldTree[$0] != newTree[$0] }
            .sorted()
        return paths.map { path in
            LineDiff.fileDiff(
                path: path,
                old: oldTree[path].flatMap { repo.blobs[$0] },
                new: newTree[path].flatMap { repo.blobs[$0] }
            )
        }
    }

    // MARK: 提交

    /// 提交工作区改动。selectedPaths 为 nil 时全提交；给了集合只提交
    /// 勾选的路径（相当于 git add 后 commit），其余改动留在工作区。
    @discardableResult
    public func commit(
        projectID: UUID,
        message: String,
        workingFiles: [ProjectFile],
        selectedPaths: Set<String>? = nil,
        now: Date = Date()
    ) throws -> GitCommit {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalGitError.emptyMessage }
        guard let repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        let headTree = repo.headCommit?.tree ?? [:]
        let allChanges = Self.changes(from: headTree, to: workingFiles)
        let chosen = selectedPaths.map { selected in
            allChanges.filter { selected.contains($0.path) }
        } ?? allChanges
        guard !chosen.isEmpty else { throw LocalGitError.nothingToCommit }

        let workingByPath = Dictionary(
            workingFiles.map { ($0.relativePath, $0.content) },
            uniquingKeysWith: { _, last in last }
        )
        var newCommit: GitCommit?
        try mutate(projectID: projectID) { repo in
            var tree = repo.headCommit?.tree ?? [:]
            for change in chosen {
                if change.kind == .deleted {
                    tree.removeValue(forKey: change.path)
                } else if let content = workingByPath[change.path] {
                    let hash = Self.blobHash(of: content)
                    repo.blobs[hash] = content
                    tree[change.path] = hash
                }
            }
            let parent = repo.headCommit
            let commit = GitCommit(
                hash: Self.commitHash(
                    parentHashes: parent.map { [$0.hash] } ?? [],
                    tree: tree, author: repo.author,
                    date: now, message: trimmed
                ),
                parentIDs: parent.map { [$0.id] } ?? [],
                message: trimmed, author: repo.author,
                date: now, tree: tree
            )
            repo.commits.append(commit)
            if let index = repo.branches.firstIndex(where: {
                $0.name == repo.currentBranchName
            }) {
                repo.branches[index].headCommitID = commit.id
            }
            newCommit = commit
        }
        guard let newCommit else { throw LocalGitError.nothingToCommit }
        return newCommit
    }

    /// 从某分支尖端可达的提交历史，新到旧（按日期，合并的双亲都走）。
    public func log(
        projectID: UUID, branchName: String? = nil
    ) -> [GitCommit] {
        guard let repo = repositories[projectID] else { return [] }
        let branch = branchName.flatMap { repo.branch(named: $0) }
            ?? repo.currentBranch
        guard let tip = branch?.headCommitID else { return [] }
        let reachable = Self.ancestorIDs(of: tip, in: repo)
        return repo.commits
            .filter { reachable.contains($0.id) }
            .sorted { $0.date > $1.date }
    }

    static func ancestorIDs(
        of commitID: UUID, in repo: GitRepository
    ) -> Set<UUID> {
        var seen: Set<UUID> = []
        var queue = [commitID]
        while let id = queue.popLast() {
            guard seen.insert(id).inserted,
                  let commit = repo.commit(id: id) else { continue }
            queue.append(contentsOf: commit.parentIDs)
        }
        return seen
    }

    // MARK: 分支管理

    /// git check-ref-format 的常用子集。
    public static func isValidBranchName(_ name: String) -> Bool {
        guard !name.isEmpty, name != "@", name != "HEAD" else { return false }
        let forbidden: Set<Character> = [" ", "~", "^", ":", "?", "*", "[", "\\"]
        guard !name.contains(where: { forbidden.contains($0) }) else {
            return false
        }
        guard !name.contains(".."), !name.contains("//"),
              !name.contains("@{"), !name.hasSuffix(".lock"),
              !name.hasPrefix("/"), !name.hasSuffix("/"),
              !name.hasPrefix("."), !name.hasSuffix(".") else { return false }
        // 每一段不能以 . 开头、不能以 .lock 结尾。
        for component in name.split(separator: "/") {
            if component.hasPrefix(".") || component.hasSuffix(".lock") {
                return false
            }
        }
        return name.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0)
        }
    }

    /// 在当前 HEAD（或指定提交）处建分支，不切换。
    @discardableResult
    public func createBranch(
        projectID: UUID, name: String, fromCommitID: UUID? = nil
    ) throws -> GitBranch {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard Self.isValidBranchName(trimmed) else {
            throw LocalGitError.invalidBranchName(name)
        }
        guard let repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        guard repo.branch(named: trimmed) == nil else {
            throw LocalGitError.branchAlreadyExists(trimmed)
        }
        let baseID = fromCommitID ?? repo.currentBranch?.headCommitID
        guard let baseID else { throw LocalGitError.noCommitsYet }
        guard repo.commit(id: baseID) != nil else {
            throw LocalGitError.commitNotFound
        }
        let branch = GitBranch(name: trimmed, headCommitID: baseID)
        try mutate(projectID: projectID) { $0.branches.append(branch) }
        return branch
    }

    /// 切换分支，返回目标分支的完整快照（调用方负责写回项目文件）。
    /// 工作区脏且未 force 时抛错，绝不悄悄覆盖未提交改动。
    @discardableResult
    public func checkout(
        projectID: UUID, branchName: String,
        workingFiles: [ProjectFile], force: Bool = false
    ) throws -> [String: String] {
        guard let repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        guard let target = repo.branch(named: branchName) else {
            throw LocalGitError.branchNotFound(branchName)
        }
        guard branchName != repo.currentBranchName else {
            throw LocalGitError.alreadyOnBranch(branchName)
        }
        if !force {
            let dirty = status(projectID: projectID, workingFiles: workingFiles)
            guard dirty.isEmpty else {
                throw LocalGitError.dirtyWorkingTree(dirty.map(\.path))
            }
        }
        let snapshot = target.headCommitID
            .flatMap { repo.commit(id: $0) }
            .map { repo.snapshot(of: $0) } ?? [:]
        try mutate(projectID: projectID) {
            $0.currentBranchName = branchName
        }
        return snapshot
    }

    public func renameBranch(
        projectID: UUID, from oldName: String, to newName: String
    ) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        guard Self.isValidBranchName(trimmed) else {
            throw LocalGitError.invalidBranchName(newName)
        }
        guard let repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        guard repo.branch(named: oldName) != nil else {
            throw LocalGitError.branchNotFound(oldName)
        }
        guard trimmed == oldName || repo.branch(named: trimmed) == nil else {
            throw LocalGitError.branchAlreadyExists(trimmed)
        }
        try mutate(projectID: projectID) { repo in
            if let index = repo.branches.firstIndex(where: {
                $0.name == oldName
            }) {
                repo.branches[index].name = trimmed
            }
            if repo.currentBranchName == oldName {
                repo.currentBranchName = trimmed
            }
        }
    }

    /// 删除分支。未合并进当前分支的提交默认拒绝删，force 才丢；
    /// 删完回收只被它引用的提交与 blob。
    public func deleteBranch(
        projectID: UUID, name: String, force: Bool = false
    ) throws {
        guard let repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        guard let branch = repo.branch(named: name) else {
            throw LocalGitError.branchNotFound(name)
        }
        guard name != repo.currentBranchName else {
            throw LocalGitError.cannotDeleteCurrentBranch(name)
        }
        if !force, !repo.isMergedIntoCurrent(branch) {
            throw LocalGitError.branchNotMerged(name)
        }
        try mutate(projectID: projectID) { repo in
            repo.branches.removeAll { $0.name == name }
            var reachable: Set<UUID> = []
            for remaining in repo.branches {
                if let tip = remaining.headCommitID {
                    reachable.formUnion(
                        Self.ancestorIDs(of: tip, in: repo)
                    )
                }
            }
            repo.commits.removeAll { !reachable.contains($0.id) }
            let usedBlobs = Set(repo.commits.flatMap { $0.tree.values })
            repo.blobs = repo.blobs.filter { usedBlobs.contains($0.key) }
        }
    }

    // MARK: 合并

    /// 把另一分支合并进当前分支，返回结果与合并后的完整快照。
    /// 快进直接挪指针；分叉走文件级三方合并，冲突则整体中止
    /// （不落盘、不改工作区），冲突清单在错误里。
    @discardableResult
    public func merge(
        projectID: UUID, branchName: String,
        workingFiles: [ProjectFile], now: Date = Date()
    ) throws -> (outcome: GitMergeOutcome, snapshot: [String: String]) {
        guard let repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        guard let other = repo.branch(named: branchName) else {
            throw LocalGitError.branchNotFound(branchName)
        }
        guard branchName != repo.currentBranchName else {
            throw LocalGitError.alreadyOnBranch(branchName)
        }
        guard let otherTip = other.headCommitID,
              let otherCommit = repo.commit(id: otherTip) else {
            throw LocalGitError.noCommitsYet
        }
        guard let head = repo.headCommit else {
            throw LocalGitError.noCommitsYet
        }
        let dirty = status(projectID: projectID, workingFiles: workingFiles)
        guard dirty.isEmpty else {
            throw LocalGitError.dirtyWorkingTree(dirty.map(\.path))
        }
        if Self.ancestorIDs(of: head.id, in: repo).contains(otherTip) {
            return (.alreadyUpToDate, repo.snapshot(of: head))
        }
        if Self.ancestorIDs(of: otherTip, in: repo).contains(head.id) {
            try mutate(projectID: projectID) { repo in
                if let index = repo.branches.firstIndex(where: {
                    $0.name == repo.currentBranchName
                }) {
                    repo.branches[index].headCommitID = otherTip
                }
            }
            return (.fastForwarded(commitID: otherTip),
                    repo.snapshot(of: otherCommit))
        }
        // 三方合并：找最近公共祖先作 base，逐文件比较 blob 哈希。
        let base = Self.mergeBase(head.id, otherTip, in: repo)
        let baseTree = base?.tree ?? [:]
        var mergedTree: [String: String] = [:]
        var conflicts: [String] = []
        let paths = Set(baseTree.keys)
            .union(head.tree.keys).union(otherCommit.tree.keys)
        for path in paths {
            let baseHash = baseTree[path]
            let ourHash = head.tree[path]
            let theirHash = otherCommit.tree[path]
            if ourHash == theirHash {
                if let ourHash { mergedTree[path] = ourHash }
            } else if ourHash == baseHash {
                if let theirHash { mergedTree[path] = theirHash }
            } else if theirHash == baseHash {
                if let ourHash { mergedTree[path] = ourHash }
            } else {
                conflicts.append(path)
            }
        }
        guard conflicts.isEmpty else {
            throw LocalGitError.mergeConflicts(conflicts.sorted())
        }
        let message = "Merge branch '\(branchName)' into "
            + repo.currentBranchName
        var mergeCommit: GitCommit?
        try mutate(projectID: projectID) { repo in
            let commit = GitCommit(
                hash: Self.commitHash(
                    parentHashes: [head.hash, otherCommit.hash],
                    tree: mergedTree, author: repo.author,
                    date: now, message: message
                ),
                parentIDs: [head.id, otherTip],
                message: message, author: repo.author,
                date: now, tree: mergedTree
            )
            repo.commits.append(commit)
            if let index = repo.branches.firstIndex(where: {
                $0.name == repo.currentBranchName
            }) {
                repo.branches[index].headCommitID = commit.id
            }
            mergeCommit = commit
        }
        guard let mergeCommit,
              let updated = repositories[projectID] else {
            throw LocalGitError.persistenceFailed("合并提交未落盘")
        }
        return (.merged(commitID: mergeCommit.id),
                updated.snapshot(of: mergeCommit))
    }

    /// 最近公共祖先：双方祖先交集里，离两边距离和最小的那个。
    private static func mergeBase(
        _ a: UUID, _ b: UUID, in repo: GitRepository
    ) -> GitCommit? {
        func distances(from start: UUID) -> [UUID: Int] {
            var result: [UUID: Int] = [start: 0]
            var queue = [start]
            while !queue.isEmpty {
                let id = queue.removeFirst()
                guard let commit = repo.commit(id: id) else { continue }
                for parent in commit.parentIDs where result[parent] == nil {
                    result[parent] = (result[id] ?? 0) + 1
                    queue.append(parent)
                }
            }
            return result
        }
        let fromA = distances(from: a)
        let fromB = distances(from: b)
        let common = Set(fromA.keys).intersection(fromB.keys)
        guard let best = common.min(by: {
            (fromA[$0] ?? 0) + (fromB[$0] ?? 0)
                < (fromA[$1] ?? 0) + (fromB[$1] ?? 0)
        }) else { return nil }
        return repo.commit(id: best)
    }

    // MARK: 持久化（事务：先写文件，成功才改内存）

    private func mutate(
        projectID: UUID, _ change: (inout GitRepository) -> Void
    ) throws {
        guard var repo = repositories[projectID] else {
            throw LocalGitError.repositoryNotFound
        }
        change(&repo)
        var updated = repositories
        updated[projectID] = repo
        try persist(updated)
        repositories = updated
    }

    public func load() throws {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            repositories = [:]
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let persisted = try decoder.decode(
                PersistedRepositories.self, from: data
            )
            repositories = Dictionary(
                persisted.repositories.map { ($0.projectID, $0) },
                uniquingKeysWith: { _, last in last }
            )
        } catch {
            throw LocalGitError.persistenceFailed(error.localizedDescription)
        }
    }

    private func persist(_ repos: [UUID: GitRepository]) throws {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(PersistedRepositories(
                version: 1,
                repositories: repos.values.sorted {
                    $0.projectID.uuidString < $1.projectID.uuidString
                }
            ))
            try data.write(to: storageURL, options: [.atomic])
        } catch let error as LocalGitError {
            throw error
        } catch {
            throw LocalGitError.persistenceFailed(error.localizedDescription)
        }
    }
}

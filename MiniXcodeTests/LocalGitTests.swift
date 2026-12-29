import XCTest
@testable import MiniXcode

/// Necessary functional tests: line diff, local Git commit/status/log,
/// branch create/checkout/rename/delete, fast-forward + three-way merge
/// (incl. conflict abort), persistence, and WorkspaceStore integration.
final class LocalGitTests: XCTestCase {

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeStore() throws -> (LocalGitStore, URL) {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("git.json")
        return (LocalGitStore(storageURL: url), url)
    }

    private func files(_ pairs: [(String, String)]) -> [ProjectFile] {
        pairs.map { ProjectFile(relativePath: $0.0, content: $0.1) }
    }

    private let t0 = Date(timeIntervalSince1970: 1_767_000_000)
    private func t(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    // MARK: - 行级差异

    func testDiffModifiedLineHunkNumbersAndContext() {
        let old = (1...10).map { "line \($0)" }.joined(separator: "\n")
        var newLines = (1...10).map { "line \($0)" }
        newLines[4] = "line five"
        let hunks = LineDiff.diff(old: old, new: newLines.joined(separator: "\n"))
        XCTAssertEqual(hunks.count, 1)
        let hunk = hunks[0]
        XCTAssertEqual(hunk.header, "@@ -2,7 +2,7 @@")
        XCTAssertEqual(hunk.lines.filter { $0.kind == .deletion }.map(\.text),
                       ["line 5"])
        XCTAssertEqual(hunk.lines.filter { $0.kind == .addition }.map(\.text),
                       ["line five"])
        let deletion = hunk.lines.first { $0.kind == .deletion }
        XCTAssertEqual(deletion?.oldLineNumber, 5)
        XCTAssertNil(deletion?.newLineNumber)
        let addition = hunk.lines.first { $0.kind == .addition }
        XCTAssertEqual(addition?.newLineNumber, 5)
        XCTAssertNil(addition?.oldLineNumber)
    }

    func testDiffIdenticalAndAddedDeletedFiles() {
        XCTAssertTrue(LineDiff.diff(old: "a\nb", new: "a\nb").isEmpty)
        let added = LineDiff.fileDiff(path: "A.swift", old: nil, new: "x\ny\n")
        XCTAssertEqual(added.kind, .added)
        XCTAssertEqual(added.additions, 2)
        XCTAssertEqual(added.deletions, 0)
        let deleted = LineDiff.fileDiff(path: "A.swift", old: "x\ny", new: nil)
        XCTAssertEqual(deleted.kind, .deleted)
        XCTAssertEqual(deleted.deletions, 2)
        // 只差尾部换行也要标出差异，不能报「无差异」。
        XCTAssertFalse(LineDiff.diff(old: "a", new: "a\n").isEmpty)
    }

    func testDiffTwoFarApartChangesMakeTwoHunks() {
        let oldLines = (1...30).map { "l\($0)" }
        var newLines = oldLines
        newLines[1] = "changed-2"
        newLines[28] = "changed-29"
        let hunks = LineDiff.diff(
            old: oldLines.joined(separator: "\n"),
            new: newLines.joined(separator: "\n")
        )
        XCTAssertEqual(hunks.count, 2)
        XCTAssertEqual(hunks[0].oldStart, 1)
        XCTAssertEqual(hunks[1].lines.filter { $0.kind == .addition }
            .map(\.text), ["changed-29"])
    }

    func testUnifiedDiffFormat() {
        let text = LineDiff.unifiedDiff(
            path: "A.swift", old: "one\ntwo\n", new: "one\nTWO\n"
        )
        XCTAssertTrue(text.hasPrefix("--- a/A.swift\n+++ b/A.swift\n"))
        XCTAssertTrue(text.contains("@@ -1,2 +1,2 @@"))
        XCTAssertTrue(text.contains("\n-two"))
        XCTAssertTrue(text.contains("\n+TWO"))
        let added = LineDiff.unifiedDiff(path: "B.swift", old: nil, new: "x")
        XCTAssertTrue(added.hasPrefix("--- /dev/null\n+++ b/B.swift"))
    }

    // MARK: - 初始化 / 状态 / 提交

    func testInitStatusCommitLogAndPersistence() throws {
        let (store, url) = try makeStore()
        let projectID = UUID()
        XCTAssertFalse(store.hasRepository(for: projectID))
        _ = try store.initializeRepository(
            projectID: projectID,
            author: GitAuthor(name: "Mike", email: "m@example.com"),
            now: t(0)
        )
        XCTAssertThrowsError(try store.initializeRepository(projectID: projectID)) {
            XCTAssertEqual($0 as? LocalGitError, .alreadyInitialized)
        }

        let working = files([("A.swift", "let a = 1\n"), ("B.md", "# hi\n")])
        XCTAssertEqual(
            store.status(projectID: projectID, workingFiles: working)
                .map { "\($0.kind.letter) \($0.path)" },
            ["A A.swift", "A B.md"]
        )
        XCTAssertThrowsError(try store.commit(
            projectID: projectID, message: "  ", workingFiles: working, now: t(1)
        )) { XCTAssertEqual($0 as? LocalGitError, .emptyMessage) }

        let first = try store.commit(
            projectID: projectID, message: "initial\n\nbody",
            workingFiles: working, now: t(2)
        )
        XCTAssertEqual(first.summary, "initial")
        XCTAssertEqual(first.author.name, "Mike")
        XCTAssertEqual(first.shortHash.count, 7)
        XCTAssertTrue(store.status(projectID: projectID, workingFiles: working).isEmpty)
        XCTAssertThrowsError(try store.commit(
            projectID: projectID, message: "again",
            workingFiles: working, now: t(3)
        )) { XCTAssertEqual($0 as? LocalGitError, .nothingToCommit) }

        let edited = files([("A.swift", "let a = 2\n")])
        XCTAssertEqual(
            store.status(projectID: projectID, workingFiles: edited)
                .map { "\($0.kind.letter) \($0.path)" },
            ["M A.swift", "D B.md"]
        )
        let second = try store.commit(
            projectID: projectID, message: "edit a, drop b",
            workingFiles: edited, now: t(4)
        )
        XCTAssertEqual(second.parentIDs, [first.id])
        XCTAssertEqual(
            store.log(projectID: projectID).map(\.summary),
            ["edit a, drop b", "initial"]
        )
        let diff = store.commitDiff(projectID: projectID, commitID: second.id)
        XCTAssertEqual(diff.map(\.path), ["A.swift", "B.md"])
        XCTAssertEqual(diff.first { $0.path == "B.md" }?.kind, .deleted)

        // 重启恢复：新 store 读同一文件，HEAD 与历史都在。
        let reloaded = LocalGitStore(storageURL: url)
        XCTAssertEqual(
            reloaded.repository(for: projectID)?.headCommit?.hash, second.hash
        )
        XCTAssertEqual(reloaded.log(projectID: projectID).count, 2)
    }

    func testPartialCommitLeavesRestUncommitted() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        let working = files([("A.swift", "a"), ("B.swift", "b")])
        _ = try store.commit(
            projectID: projectID, message: "only a",
            workingFiles: working, selectedPaths: ["A.swift"], now: t(1)
        )
        XCTAssertEqual(
            store.repository(for: projectID)?.headSnapshot, ["A.swift": "a"]
        )
        XCTAssertEqual(
            store.status(projectID: projectID, workingFiles: working)
                .map(\.path),
            ["B.swift"]
        )
        XCTAssertThrowsError(try store.commit(
            projectID: projectID, message: "none selected",
            workingFiles: working, selectedPaths: [], now: t(2)
        )) { XCTAssertEqual($0 as? LocalGitError, .nothingToCommit) }
    }

    func testBlobDeduplication() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        _ = try store.commit(
            projectID: projectID, message: "same content twice",
            workingFiles: files([("A.txt", "same"), ("B.txt", "same")]),
            now: t(1)
        )
        XCTAssertEqual(store.repository(for: projectID)?.blobs.count, 1)
        _ = try store.commit(
            projectID: projectID, message: "change one",
            workingFiles: files([("A.txt", "changed"), ("B.txt", "same")]),
            now: t(2)
        )
        XCTAssertEqual(store.repository(for: projectID)?.blobs.count, 2)
    }

    func testWorkingDiffAndAuthorValidation() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        _ = try store.commit(
            projectID: projectID, message: "base",
            workingFiles: files([("A.swift", "one\ntwo\n")]), now: t(1)
        )
        let diffs = store.workingDiff(
            projectID: projectID,
            workingFiles: files([("A.swift", "one\nTWO\nthree\n")])
        )
        XCTAssertEqual(diffs.count, 1)
        XCTAssertEqual(diffs[0].additions, 2)
        XCTAssertEqual(diffs[0].deletions, 1)
        XCTAssertThrowsError(try store.setAuthor(
            projectID: projectID, author: GitAuthor(name: " ")
        )) { XCTAssertEqual($0 as? LocalGitError, .emptyAuthorName) }
    }

    // MARK: - 分支

    func testBranchNameValidation() {
        for valid in ["main", "feature/login", "fix-1.2", "release_2026"] {
            XCTAssertTrue(LocalGitStore.isValidBranchName(valid), valid)
        }
        for invalid in ["", "has space", "a..b", "a//b", "/lead", "trail/",
                        ".hidden", "a/.hidden", "x.lock", "a~b", "a:b",
                        "HEAD", "@", "a@{b}", "trail."] {
            XCTAssertFalse(LocalGitStore.isValidBranchName(invalid), invalid)
        }
    }

    func testBranchLifecycleAndCheckout() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        XCTAssertThrowsError(try store.createBranch(
            projectID: projectID, name: "feature"
        )) { XCTAssertEqual($0 as? LocalGitError, .noCommitsYet) }

        let v1 = files([("A.swift", "v1")])
        _ = try store.commit(
            projectID: projectID, message: "v1", workingFiles: v1, now: t(1)
        )
        _ = try store.createBranch(projectID: projectID, name: "feature")
        XCTAssertThrowsError(try store.createBranch(
            projectID: projectID, name: "feature"
        )) {
            XCTAssertEqual($0 as? LocalGitError, .branchAlreadyExists("feature"))
        }
        XCTAssertThrowsError(try store.checkout(
            projectID: projectID, branchName: "main", workingFiles: v1
        )) { XCTAssertEqual($0 as? LocalGitError, .alreadyOnBranch("main")) }
        XCTAssertThrowsError(try store.deleteBranch(
            projectID: projectID, name: "main"
        )) {
            XCTAssertEqual(
                $0 as? LocalGitError, .cannotDeleteCurrentBranch("main")
            )
        }

        // 切到 feature 提交 v2，再切回 main 快照应是 v1。
        _ = try store.checkout(
            projectID: projectID, branchName: "feature", workingFiles: v1
        )
        let v2 = files([("A.swift", "v2"), ("New.swift", "new")])
        _ = try store.commit(
            projectID: projectID, message: "v2", workingFiles: v2, now: t(2)
        )
        let backOnMain = try store.checkout(
            projectID: projectID, branchName: "main", workingFiles: v2
        )
        XCTAssertEqual(backOnMain, ["A.swift": "v1"])

        // 脏工作区切分支被拦；force 才覆盖。
        let dirty = files([("A.swift", "dirty")])
        XCTAssertThrowsError(try store.checkout(
            projectID: projectID, branchName: "feature", workingFiles: dirty
        )) {
            XCTAssertEqual(
                $0 as? LocalGitError, .dirtyWorkingTree(["A.swift"])
            )
        }
        let forced = try store.checkout(
            projectID: projectID, branchName: "feature",
            workingFiles: dirty, force: true
        )
        XCTAssertEqual(forced["A.swift"], "v2")
        XCTAssertEqual(
            store.repository(for: projectID)?.currentBranchName, "feature"
        )

        // 重命名当前分支，HEAD 跟着走；重名被拒。
        try store.renameBranch(projectID: projectID, from: "feature", to: "feat/x")
        XCTAssertEqual(
            store.repository(for: projectID)?.currentBranchName, "feat/x"
        )
        XCTAssertThrowsError(try store.renameBranch(
            projectID: projectID, from: "feat/x", to: "main"
        )) {
            XCTAssertEqual($0 as? LocalGitError, .branchAlreadyExists("main"))
        }
        // 分支间差异：main -> feat/x 多了 New.swift 且 A 改了。
        let branchDiff = store.branchDiff(
            projectID: projectID, base: "main", other: "feat/x"
        )
        XCTAssertEqual(branchDiff.map(\.path), ["A.swift", "New.swift"])
    }

    func testDeleteUnmergedBranchNeedsForceAndPrunes() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        let base = files([("A.txt", "base")])
        _ = try store.commit(
            projectID: projectID, message: "base", workingFiles: base, now: t(1)
        )
        _ = try store.createBranch(projectID: projectID, name: "experiment")
        _ = try store.checkout(
            projectID: projectID, branchName: "experiment", workingFiles: base
        )
        _ = try store.commit(
            projectID: projectID, message: "experiment only",
            workingFiles: files([("A.txt", "unique-content")]), now: t(2)
        )
        _ = try store.checkout(
            projectID: projectID, branchName: "main",
            workingFiles: files([("A.txt", "unique-content")])
        )
        XCTAssertThrowsError(try store.deleteBranch(
            projectID: projectID, name: "experiment"
        )) {
            XCTAssertEqual(
                $0 as? LocalGitError, .branchNotMerged("experiment")
            )
        }
        try store.deleteBranch(
            projectID: projectID, name: "experiment", force: true
        )
        let repo = try XCTUnwrap(store.repository(for: projectID))
        XCTAssertEqual(repo.branches.map(\.name), ["main"])
        XCTAssertEqual(repo.commits.map(\.summary), ["base"])
        XCTAssertFalse(repo.blobs.values.contains("unique-content"))
    }

    func testBranchFromOlderCommit() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        let first = try store.commit(
            projectID: projectID, message: "one",
            workingFiles: files([("A.txt", "1")]), now: t(1)
        )
        _ = try store.commit(
            projectID: projectID, message: "two",
            workingFiles: files([("A.txt", "2")]), now: t(2)
        )
        _ = try store.createBranch(
            projectID: projectID, name: "from-one", fromCommitID: first.id
        )
        XCTAssertEqual(
            store.log(projectID: projectID, branchName: "from-one")
                .map(\.summary),
            ["one"]
        )
    }

    // MARK: - 合并

    func testFastForwardAndAlreadyUpToDateMerge() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        let base = files([("A.txt", "base")])
        _ = try store.commit(
            projectID: projectID, message: "base", workingFiles: base, now: t(1)
        )
        _ = try store.createBranch(projectID: projectID, name: "feature")
        _ = try store.checkout(
            projectID: projectID, branchName: "feature", workingFiles: base
        )
        let ahead = files([("A.txt", "ahead")])
        let featureCommit = try store.commit(
            projectID: projectID, message: "ahead",
            workingFiles: ahead, now: t(2)
        )
        _ = try store.checkout(
            projectID: projectID, branchName: "main", workingFiles: ahead
        )
        let result = try store.merge(
            projectID: projectID, branchName: "feature",
            workingFiles: base, now: t(3)
        )
        XCTAssertEqual(
            result.outcome, .fastForwarded(commitID: featureCommit.id)
        )
        XCTAssertEqual(result.snapshot, ["A.txt": "ahead"])
        XCTAssertEqual(store.log(projectID: projectID).count, 2)

        let again = try store.merge(
            projectID: projectID, branchName: "feature",
            workingFiles: ahead, now: t(4)
        )
        XCTAssertEqual(again.outcome, .alreadyUpToDate)
        // 已合并的分支可直接删。
        try store.deleteBranch(projectID: projectID, name: "feature")
        XCTAssertEqual(
            store.repository(for: projectID)?.branches.map(\.name), ["main"]
        )
    }

    func testThreeWayMergeCleanAndConflictAbort() throws {
        let (store, _) = try makeStore()
        let projectID = UUID()
        _ = try store.initializeRepository(projectID: projectID, now: t(0))
        let base = files([("A.txt", "a0"), ("B.txt", "b0")])
        _ = try store.commit(
            projectID: projectID, message: "base", workingFiles: base, now: t(1)
        )
        _ = try store.createBranch(projectID: projectID, name: "feature")
        _ = try store.checkout(
            projectID: projectID, branchName: "feature", workingFiles: base
        )
        let featureFiles = files([("A.txt", "a-feature"), ("B.txt", "b0")])
        _ = try store.commit(
            projectID: projectID, message: "feature edits A",
            workingFiles: featureFiles, now: t(2)
        )
        _ = try store.checkout(
            projectID: projectID, branchName: "main",
            workingFiles: featureFiles
        )
        let mainFiles = files([("A.txt", "a0"), ("B.txt", "b-main")])
        _ = try store.commit(
            projectID: projectID, message: "main edits B",
            workingFiles: mainFiles, now: t(3)
        )

        // 脏工作区不许合并。
        XCTAssertThrowsError(try store.merge(
            projectID: projectID, branchName: "feature",
            workingFiles: files([("A.txt", "dirty"), ("B.txt", "b-main")]),
            now: t(4)
        )) {
            XCTAssertEqual($0 as? LocalGitError, .dirtyWorkingTree(["A.txt"]))
        }

        let result = try store.merge(
            projectID: projectID, branchName: "feature",
            workingFiles: mainFiles, now: t(5)
        )
        guard case .merged = result.outcome else {
            return XCTFail("expected merge commit, got \(result.outcome)")
        }
        XCTAssertEqual(
            result.snapshot, ["A.txt": "a-feature", "B.txt": "b-main"]
        )
        let head = try XCTUnwrap(store.repository(for: projectID)?.headCommit)
        XCTAssertTrue(head.isMerge)
        XCTAssertEqual(head.parentIDs.count, 2)
        XCTAssertEqual(store.log(projectID: projectID).count, 4)

        // 冲突：两边同改 A.txt，合并整体中止，HEAD 与提交数不变。
        _ = try store.createBranch(projectID: projectID, name: "clash")
        _ = try store.checkout(
            projectID: projectID, branchName: "clash",
            workingFiles: files([("A.txt", "a-feature"), ("B.txt", "b-main")])
        )
        let clashFiles = files([("A.txt", "a-clash"), ("B.txt", "b-main")])
        _ = try store.commit(
            projectID: projectID, message: "clash edits A",
            workingFiles: clashFiles, now: t(6)
        )
        _ = try store.checkout(
            projectID: projectID, branchName: "main", workingFiles: clashFiles
        )
        let mainAgain = files([("A.txt", "a-main-again"), ("B.txt", "b-main")])
        let mainHead = try store.commit(
            projectID: projectID, message: "main edits A again",
            workingFiles: mainAgain, now: t(7)
        )
        let commitCount = store.repository(for: projectID)?.commits.count
        XCTAssertThrowsError(try store.merge(
            projectID: projectID, branchName: "clash",
            workingFiles: mainAgain, now: t(8)
        )) {
            XCTAssertEqual($0 as? LocalGitError, .mergeConflicts(["A.txt"]))
        }
        XCTAssertEqual(
            store.repository(for: projectID)?.headCommit?.id, mainHead.id
        )
        XCTAssertEqual(
            store.repository(for: projectID)?.commits.count, commitCount
        )
    }

    // MARK: - Workspace 集成

    func testWorkspaceGitCommitBranchCheckoutDiscard() throws {
        let directory = try temporaryDirectory()
        let workspace = WorkspaceStore(
            projectStore: ProjectStore(
                storageURL: directory.appendingPathComponent("projects.json")
            ),
            signingManager: SigningManager(),
            debugger: DebuggerEngine(),
            toolchainRoot: directory.appendingPathComponent(
                "Toolchain", isDirectory: true
            )
        )
        XCTAssertTrue(workspace.createProject(name: "Demo", template: .swiftUIApp))
        let project = try XCTUnwrap(workspace.currentProject)
        XCTAssertNil(workspace.gitRepository)

        XCTAssertNil(workspace.gitInitialize(author: GitAuthor(name: "Mike")))
        XCTAssertEqual(workspace.gitRepository?.currentBranchName, "main")
        XCTAssertFalse(workspace.gitStatus.isEmpty)
        XCTAssertNil(workspace.gitCommit(message: "initial", selectedPaths: nil))
        XCTAssertTrue(workspace.gitStatus.isEmpty)

        XCTAssertNil(workspace.gitCreateBranch(name: "feature"))
        XCTAssertNil(workspace.gitCheckout(branchName: "feature"))
        let contentNode = try XCTUnwrap(
            workspace.allFiles.first { $0.relativePath == "ContentView.swift" }
        )
        let original = contentNode.content
        contentNode.content = original + "\n// feature change\n"
        workspace.save(contentNode)
        XCTAssertEqual(workspace.gitStatus.map(\.path), ["ContentView.swift"])
        XCTAssertNil(workspace.gitCommit(message: "feature", selectedPaths: nil))

        // 切回 main：文件树与 ProjectStore 都恢复原内容。
        XCTAssertNil(workspace.gitCheckout(branchName: "main"))
        XCTAssertEqual(
            workspace.allFiles.first { $0.relativePath == "ContentView.swift" }?
                .content,
            original
        )
        XCTAssertEqual(
            workspace.currentProject?.file(atPath: "ContentView.swift")?.content,
            original
        )
        // 切回 feature：改动回来。
        XCTAssertNil(workspace.gitCheckout(branchName: "feature"))
        XCTAssertTrue(
            workspace.allFiles.first { $0.relativePath == "ContentView.swift" }?
                .content.contains("feature change") == true
        )

        // 丢弃未提交改动恢复 HEAD 内容。
        let node = try XCTUnwrap(
            workspace.allFiles.first { $0.relativePath == "ContentView.swift" }
        )
        node.content = "garbage"
        workspace.save(node)
        XCTAssertNil(workspace.gitDiscardChange(path: "ContentView.swift"))
        XCTAssertTrue(
            workspace.allFiles.first { $0.relativePath == "ContentView.swift" }?
                .content.contains("feature change") == true
        )
        XCTAssertTrue(workspace.gitStatus.isEmpty)

        // 删项目连仓库一起清。
        workspace.deleteProject(id: project.id)
        XCTAssertNil(workspace.git.repository(for: project.id))
    }

    /// gitStatus / fileSnapshots 有缓存后仍须随编辑、还原、
    /// 新增文件（文件树重建）即时失效，不能读到旧结果。
    func testGitStatusAndSnapshotsCacheInvalidation() throws {
        let directory = try temporaryDirectory()
        let workspace = WorkspaceStore(
            projectStore: ProjectStore(
                storageURL: directory.appendingPathComponent("projects.json")
            ),
            signingManager: SigningManager(),
            debugger: DebuggerEngine(),
            toolchainRoot: directory.appendingPathComponent(
                "Toolchain", isDirectory: true
            )
        )
        XCTAssertTrue(workspace.createProject(name: "Demo", template: .swiftUIApp))
        XCTAssertNil(workspace.gitInitialize(author: GitAuthor(name: "Mike")))
        XCTAssertNil(workspace.gitCommit(message: "initial", selectedPaths: nil))
        XCTAssertTrue(workspace.gitStatus.isEmpty)
        // 重复读走缓存，结果不变。
        XCTAssertTrue(workspace.gitStatus.isEmpty)

        // 未保存的编辑缓冲也要反映在状态与快照里。
        let node = try XCTUnwrap(
            workspace.allFiles.first { $0.relativePath == "ContentView.swift" }
        )
        let original = node.content
        node.content = original + "\n// unsaved edit\n"
        XCTAssertEqual(workspace.gitStatus.map(\.path), ["ContentView.swift"])
        XCTAssertEqual(workspace.gitStatus.first?.kind, .modified)
        XCTAssertTrue(
            workspace.fileSnapshots
                .first { $0.path == "ContentView.swift" }?
                .content.contains("unsaved edit") == true
        )

        // 改回原内容：状态回到干净，快照同步还原。
        node.content = original
        XCTAssertTrue(workspace.gitStatus.isEmpty)
        XCTAssertEqual(
            workspace.fileSnapshots
                .first { $0.path == "ContentView.swift" }?.content,
            original
        )

        // 新增文件触发文件树重建（全部新节点）：新文件应出现在
        // 快照与状态里，且其余文件不误报改动。
        workspace.addFile(path: "Extra.swift")
        XCTAssertTrue(
            workspace.fileSnapshots.contains { $0.path == "Extra.swift" }
        )
        XCTAssertEqual(workspace.gitStatus.map(\.path), ["Extra.swift"])
        XCTAssertEqual(workspace.gitStatus.first?.kind, .added)
    }
}

import XCTest
@testable import MiniXcode

/// 全项目搜索/替换与 TODO 标记导航的功能测试。
/// 纯逻辑直接喂快照；store 集成用临时目录真建项目、
/// 真替换落盘、真跳转，不碰用户数据。
final class ProjectSearchTodoTests: XCTestCase {

    private func snapshot(
        _ path: String, _ content: String
    ) -> ProjectFileSnapshot {
        ProjectFileSnapshot(path: path, content: content)
    }

    // MARK: - 全项目搜索

    func testSearchGroupsByFileWithLineAndColumn() {
        let files = [
            snapshot("B.swift", "let foo = 1\nlet bar = foo + foo\n"),
            snapshot("Views/A.swift", "struct Foo {}\n// foo here\n"),
            snapshot("README.md", "nothing\n"),
        ]
        let outcome = ProjectSearch.search(
            files: files, query: "foo", options: ProjectSearchOptions()
        )
        XCTAssertNil(outcome.errorMessage)
        XCTAssertEqual(outcome.searchedFileCount, 3)
        XCTAssertEqual(outcome.shownMatchCount, 5)
        XCTAssertFalse(outcome.isTruncated)
        // 按路径排序分组：B.swift 在 Views/A.swift 前。
        XCTAssertEqual(outcome.results.map(\.filePath),
                       ["B.swift", "Views/A.swift"])
        let b = outcome.results[0].matches
        XCTAssertEqual(b.map(\.line), [1, 2, 2])
        XCTAssertEqual(b.map(\.column), [5, 11, 17])
        XCTAssertEqual(b[0].lineText, "let foo = 1")
        XCTAssertEqual(
            (b[0].lineText as NSString).substring(with: b[0].rangeInLineText),
            "foo"
        )
        // 不区分大小写时 Foo 也命中，matchedText 保留原文。
        let a = outcome.results[1].matches
        XCTAssertEqual(a.map(\.matchedText), ["Foo", "foo"])
        XCTAssertEqual(a[1].lineText, "// foo here")
    }

    func testSearchCaseSensitiveAndWholeWord() {
        let files = [snapshot(
            "A.swift", "Foo foo foobar afoo foo.\n"
        )]
        var options = ProjectSearchOptions()
        options.caseSensitive = true
        XCTAssertEqual(
            ProjectSearch.search(
                files: files, query: "foo", options: options
            ).shownMatchCount,
            4 // foo、foobar 里的、afoo 里的、foo.
        )
        options.wholeWord = true
        let whole = ProjectSearch.search(
            files: files, query: "foo", options: options
        )
        XCTAssertEqual(whole.shownMatchCount, 2)
        XCTAssertEqual(whole.results[0].matches.map(\.column), [5, 21])
    }

    func testSearchRegexAndInvalidRegex() {
        let files = [snapshot(
            "A.swift", "let a1 = 1\nlet b22 = 2\nlet c = 3\n"
        )]
        var options = ProjectSearchOptions()
        options.useRegex = true
        let outcome = ProjectSearch.search(
            files: files, query: "[a-z]+[0-9]+", options: options
        )
        XCTAssertEqual(outcome.results[0].matches.map(\.matchedText),
                       ["a1", "b22"])
        // ^ 按行匹配（anchorsMatchLines）。
        let anchored = ProjectSearch.search(
            files: files, query: "^let b", options: options
        )
        XCTAssertEqual(anchored.shownMatchCount, 1)
        XCTAssertEqual(anchored.results[0].matches[0].line, 2)
        // 不合法正则报错、不出结果；空 query 不是错误。
        let invalid = ProjectSearch.search(
            files: files, query: "([", options: options
        )
        XCTAssertNotNil(invalid.errorMessage)
        XCTAssertTrue(invalid.results.isEmpty)
        let empty = ProjectSearch.search(
            files: files, query: "", options: options
        )
        XCTAssertNil(empty.errorMessage)
        XCTAssertTrue(empty.results.isEmpty)
        // 零宽匹配忽略：a* 在无 a 的文本里不报一排空匹配。
        let zeroWidth = ProjectSearch.search(
            files: [snapshot("B.swift", "bbb\n")],
            query: "a*", options: options
        )
        XCTAssertEqual(zeroWidth.shownMatchCount, 0)
    }

    func testSearchIncludePatternAndBinarySkip() {
        let files = [
            snapshot("A.swift", "foo\n"),
            snapshot("Views/B.swift", "foo\n"),
            snapshot("README.md", "foo\n"),
            snapshot("data.bin", "foo\0foo\n"),
        ]
        var options = ProjectSearchOptions()
        options.includePattern = "*.swift"
        let swiftOnly = ProjectSearch.search(
            files: files, query: "foo", options: options
        )
        XCTAssertEqual(swiftOnly.results.map(\.filePath),
                       ["A.swift", "Views/B.swift"])
        XCTAssertEqual(swiftOnly.filteredFileCount, 2)
        XCTAssertEqual(swiftOnly.skippedBinaryCount, 0)

        options.includePattern = ""
        let all = ProjectSearch.search(
            files: files, query: "foo", options: options
        )
        XCTAssertEqual(all.shownMatchCount, 3)
        XCTAssertEqual(all.skippedBinaryCount, 1)
        XCTAssertEqual(all.searchedFileCount, 3)

        // 包含规则：扩展名简写、路径子串、多模式任一命中。
        XCTAssertTrue(ProjectSearch.pathMatchesInclude(
            "Views/B.swift", pattern: ".swift"))
        XCTAssertTrue(ProjectSearch.pathMatchesInclude(
            "Views/B.swift", pattern: "Views"))
        XCTAssertTrue(ProjectSearch.pathMatchesInclude(
            "README.md", pattern: "*.swift, *.md"))
        XCTAssertFalse(ProjectSearch.pathMatchesInclude(
            "README.md", pattern: "*.swift"))
        XCTAssertTrue(ProjectSearch.pathMatchesInclude(
            "anything.txt", pattern: ""))
    }

    func testSearchTruncationIsReportedButCountIsReal() {
        let content = String(repeating: "foo ", count: 2500)
        let files = [snapshot("Big.swift", content)]
        let outcome = ProjectSearch.search(
            files: files, query: "foo", options: ProjectSearchOptions()
        )
        XCTAssertTrue(outcome.isTruncated)
        XCTAssertEqual(outcome.shownMatchCount, ProjectSearch.maxMatches)
        let count = ProjectSearch.countMatches(
            files: files, query: "foo", options: ProjectSearchOptions()
        )
        XCTAssertEqual(count.matches, 2500)
        XCTAssertEqual(count.files, 1)
        XCTAssertNil(count.errorMessage)
    }

    func testSearchLongLineWindowKeepsHighlightRange() {
        let prefix = String(repeating: "x", count: 300)
        let suffix = String(repeating: "y", count: 300)
        let files = [snapshot("A.swift", "    \(prefix) needle \(suffix)\n")]
        let outcome = ProjectSearch.search(
            files: files, query: "needle", options: ProjectSearchOptions()
        )
        let match = outcome.results[0].matches[0]
        XCTAssertTrue(match.lineText.hasPrefix("…"))
        XCTAssertTrue(match.lineText.hasSuffix("…"))
        XCTAssertLessThan(match.lineText.count, 240)
        XCTAssertEqual(
            (match.lineText as NSString)
                .substring(with: match.rangeInLineText),
            "needle"
        )
        XCTAssertEqual(match.column, 306)
    }

    // MARK: - 全项目替换

    func testReplaceAllLiteralRegexAndInclude() {
        let files = [
            snapshot("A.swift", "foo Foo foo\n"),
            snapshot("B.md", "foo\n"),
        ]
        var options = ProjectSearchOptions()
        options.includePattern = "*.swift"
        let literal = ProjectSearch.replaceAll(
            files: files, query: "foo", replacement: "$1bar",
            options: options
        )
        XCTAssertNil(literal.errorMessage)
        XCTAssertEqual(literal.changes.count, 1)
        // 字面量模式 $1 不展开；不区分大小写 Foo 也被换。
        XCTAssertEqual(literal.changes[0].newContent, "$1bar $1bar $1bar\n")
        XCTAssertEqual(literal.totalReplacements, 3)

        options = ProjectSearchOptions()
        options.useRegex = true
        let regex = ProjectSearch.replaceAll(
            files: [snapshot("A.swift", "let a1 = 1\nlet b22 = 2\n")],
            query: "([a-z]+)([0-9]+)", replacement: "$2$1",
            options: options
        )
        XCTAssertEqual(regex.changes[0].newContent,
                       "let 1a = 1\nlet 22b = 2\n")
        XCTAssertEqual(regex.totalReplacements, 2)

        // 无匹配不产生改动；不合法正则报错且无改动。
        let none = ProjectSearch.replaceAll(
            files: files, query: "zzz", replacement: "x",
            options: ProjectSearchOptions()
        )
        XCTAssertTrue(none.changes.isEmpty)
        var badOptions = ProjectSearchOptions()
        badOptions.useRegex = true
        let bad = ProjectSearch.replaceAll(
            files: files, query: "([", replacement: "x",
            options: badOptions
        )
        XCTAssertNotNil(bad.errorMessage)
        XCTAssertTrue(bad.changes.isEmpty)
    }

    func testReplaceSingleMatchValidatesStaleRange() {
        let content = "foo bar foo\n"
        let outcome = ProjectSearch.search(
            files: [snapshot("A.swift", content)],
            query: "foo", options: ProjectSearchOptions()
        )
        let second = outcome.results[0].matches[1]
        XCTAssertEqual(
            ProjectSearch.replaceMatch(
                in: content, match: second, query: "foo",
                replacement: "baz", options: ProjectSearchOptions()
            ),
            "foo bar baz\n"
        )
        // 搜索后内容变了、该区间已不是匹配：拒绝，不误替换。
        XCTAssertNil(ProjectSearch.replaceMatch(
            in: "foo bar qux\n", match: second, query: "foo",
            replacement: "baz", options: ProjectSearchOptions()
        ))
        // 正则单处替换同样展开捕获组。
        var options = ProjectSearchOptions()
        options.useRegex = true
        let regexOutcome = ProjectSearch.search(
            files: [snapshot("A.swift", "a1 b2\n")],
            query: "([a-z])([0-9])", options: options
        )
        XCTAssertEqual(
            ProjectSearch.replaceMatch(
                in: "a1 b2\n",
                match: regexOutcome.results[0].matches[1],
                query: "([a-z])([0-9])", replacement: "$2$1",
                options: options
            ),
            "a1 2b\n"
        )
    }

    // MARK: - TODO 标记扫描

    func testMarkerScanSwiftCommentsOnly() {
        let content = """
        // TODO: 接编译器
        // FIXME 修崩溃
        // MARK: - 布局
        struct Demo {
            let text = "TODO: 字符串里的不算"
            let url = "https://example.com" // NOTE: 链接说明
            /* TODO: 块注释里的 */
            // note that this is prose, not a marker
            // TODOS: 复数不算
            func work() {
                // todo: 小写也算
            }
        }
        """
        let markers = TodoMarkers.scan(path: "Demo.swift", content: content)
        XCTAssertEqual(markers.map(\.kind),
                       [.todo, .fixme, .mark, .note, .todo, .todo])
        XCTAssertEqual(markers.map(\.line), [1, 2, 3, 6, 7, 11])
        XCTAssertEqual(markers[0].message, "接编译器")
        XCTAssertEqual(markers[1].message, "修崩溃")
        XCTAssertEqual(markers[2].message, "布局")
        XCTAssertEqual(markers[3].message, "链接说明")
        XCTAssertEqual(markers[4].message, "块注释里的")
        // 跳转区间选中的正是关键字。
        let ns = content as NSString
        XCTAssertEqual(ns.substring(with: markers[0].range), "TODO")
        XCTAssertEqual(ns.substring(with: markers[5].range), "todo")
    }

    func testMarkerScanNestedBlockAndMultilineString() {
        let content = """
        /* 外层 /* 内层 */ TODO: 还在块注释里 */
        let poem = \"\"\"
        TODO: 多行字符串里的不算
        \"\"\"
        // XXX: 临时绕过
        """
        let markers = TodoMarkers.scan(path: "A.swift", content: content)
        XCTAssertEqual(markers.map(\.kind), [.todo, .xxx])
        XCTAssertEqual(markers.map(\.line), [1, 5])
        XCTAssertEqual(markers[1].message, "临时绕过")
    }

    func testMarkerScanHashHtmlPlainAndDataFiles() {
        let python = """
        #!/usr/bin/env python3
        # TODO: 脚本待办
        x = "# FIXME: 字符串里的不算"
        """
        let pyMarkers = TodoMarkers.scan(path: "tool.py", content: python)
        XCTAssertEqual(pyMarkers.map(\.kind), [.todo])
        XCTAssertEqual(pyMarkers[0].line, 2)

        let html = "<!-- HACK: 临时样式 -->\n<p>TODO: 正文不算</p>\n"
        let htmlMarkers = TodoMarkers.scan(path: "index.html", content: html)
        XCTAssertEqual(htmlMarkers.map(\.kind), [.hack])
        XCTAssertEqual(htmlMarkers[0].message, "临时样式")

        let markdown = "# 计划\n\nTODO: 写文档\n"
        let mdMarkers = TodoMarkers.scan(path: "README.md", content: markdown)
        XCTAssertEqual(mdMarkers.map(\.kind), [.todo])
        XCTAssertEqual(mdMarkers[0].message, "写文档")

        // 数据文件不扫。
        XCTAssertTrue(TodoMarkers.scan(
            path: "data.json", content: "{\"note\": \"TODO: 数据\"}"
        ).isEmpty)
        XCTAssertTrue(TodoMarkers.scan(
            path: "Info.plist", content: "<!-- TODO: 数据 -->"
        ).isEmpty)
    }

    func testMarkerGroupingCountsFilterAndAdjacent() {
        let files = [
            snapshot("B.swift", "// FIXME: 乙\n// TODO: 丙\n"),
            snapshot("A.swift", "// TODO: 甲\n"),
        ]
        let markers = TodoMarkers.scan(files: files)
        XCTAssertEqual(markers.map(\.filePath),
                       ["A.swift", "B.swift", "B.swift"])
        XCTAssertEqual(TodoMarkers.grouped(markers).map(\.filePath),
                       ["A.swift", "B.swift"])
        XCTAssertEqual(TodoMarkers.counts(markers)[.todo], 2)
        XCTAssertEqual(TodoMarkers.counts(markers)[.fixme], 1)
        XCTAssertEqual(
            TodoMarkers.filtered(markers, kind: .todo, query: "")
                .map(\.message),
            ["甲", "丙"]
        )
        XCTAssertEqual(
            TodoMarkers.filtered(markers, kind: nil, query: "乙")
                .map(\.kind),
            [.fixme]
        )
        // 上/下一个跨文件循环；无当前位置从头/尾开始。
        XCTAssertEqual(
            TodoMarkers.adjacentMarker(
                in: markers, afterFilePath: "A.swift", line: 1,
                forward: true
            )?.message,
            "乙"
        )
        XCTAssertEqual(
            TodoMarkers.adjacentMarker(
                in: markers, afterFilePath: "B.swift", line: 2,
                forward: true
            )?.message,
            "甲" // 循环回第一个
        )
        XCTAssertEqual(
            TodoMarkers.adjacentMarker(
                in: markers, afterFilePath: "A.swift", line: 1,
                forward: false
            )?.message,
            "丙" // 循环到最后一个
        )
        XCTAssertEqual(
            TodoMarkers.adjacentMarker(
                in: markers, afterFilePath: nil, line: nil,
                forward: true
            )?.message,
            "甲"
        )
        XCTAssertNil(TodoMarkers.adjacentMarker(
            in: [], afterFilePath: nil, line: nil, forward: true
        ))
    }

    // MARK: - Store 集成（真项目、真落盘、真跳转）

    private func makeWorkspace() -> (WorkspaceStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "MiniXcodeTests-\(UUID().uuidString)", isDirectory: true
            )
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
        return (workspace, directory)
    }

    func testWorkspaceReplaceInProjectSavesAndJumpSelects() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(workspace.createProject(
            name: "Demo", template: .swiftUIApp
        ))
        workspace.addFile(path: "Views/HomeView.swift")
        let home = try XCTUnwrap(workspace.allFiles.first {
            $0.relativePath == "Views/HomeView.swift"
        })
        // 未保存的编辑缓冲也要被搜到/替换（快照口径）。
        home.content = "// TODO: 改名\nlet oldName = oldName\n"
        XCTAssertTrue(home.isDirty)

        let outcome = ProjectSearch.search(
            files: workspace.fileSnapshots, query: "oldName",
            options: ProjectSearchOptions()
        )
        XCTAssertEqual(outcome.shownMatchCount, 2)

        let replaced = workspace.replaceInProject(
            query: "oldName", replacement: "newName",
            options: ProjectSearchOptions()
        )
        XCTAssertNil(replaced.errorMessage)
        XCTAssertEqual(replaced.totalReplacements, 2)
        XCTAssertEqual(home.content, "// TODO: 改名\nlet newName = newName\n")
        // 已保存落盘：节点不脏、项目记录里也是新内容。
        XCTAssertFalse(home.isDirty)
        XCTAssertEqual(
            workspace.currentProject?
                .file(atPath: "Views/HomeView.swift")?.content,
            home.content
        )

        // 标记导航：扫到 TODO，跳转选中关键字并切文件/行。
        let markers = workspace.codeMarkers.filter {
            $0.filePath == "Views/HomeView.swift"
        }
        XCTAssertEqual(markers.map(\.kind), [.todo])
        let marker = try XCTUnwrap(markers.first)
        XCTAssertTrue(workspace.jumpToLocation(
            filePath: marker.filePath,
            range: marker.range, line: marker.line
        ))
        XCTAssertEqual(workspace.selectedFile?.relativePath,
                       "Views/HomeView.swift")
        XCTAssertEqual(workspace.currentLine, 1)
        XCTAssertEqual(workspace.pendingDefinitionJump?.range, marker.range)
        // 文件不存在不乱跳。
        XCTAssertFalse(workspace.jumpToLocation(
            filePath: "Nope.swift",
            range: NSRange(location: 0, length: 1), line: 1
        ))
    }

    func testWorkspaceReplaceSingleMatchAndStale() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(workspace.createProject(
            name: "Demo", template: .swiftUIApp
        ))
        workspace.addFile(path: "A.swift")
        let file = try XCTUnwrap(workspace.allFiles.first {
            $0.relativePath == "A.swift"
        })
        file.content = "foo foo\n"
        workspace.save(file)

        let outcome = ProjectSearch.search(
            files: workspace.fileSnapshots, query: "foo",
            options: ProjectSearchOptions()
        )
        let matches = try XCTUnwrap(outcome.results.first {
            $0.filePath == "A.swift"
        }).matches
        XCTAssertEqual(matches.count, 2)
        XCTAssertTrue(workspace.replaceProjectMatch(
            matches[0], query: "foo", replacement: "bar",
            options: ProjectSearchOptions()
        ))
        XCTAssertEqual(file.content, "bar foo\n")
        XCTAssertFalse(file.isDirty)
        // 第二处旧区间在替换后已错位到非匹配处：拒绝。
        // （"bar foo" 里旧区间 4..<7 正好还是 foo，此处构造
        // 真错位：先改内容再用旧匹配替换。）
        file.content = "bar baz\n"
        XCTAssertFalse(workspace.replaceProjectMatch(
            matches[1], query: "foo", replacement: "bar",
            options: ProjectSearchOptions()
        ))
        XCTAssertEqual(file.content, "bar baz\n")
    }
}

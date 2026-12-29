import XCTest
@testable import MiniXcode

/// Issue Navigator 聚合测试：五类来源适配器、规范化与
/// 指纹、去重（同源/跨源）、聚合器喂入/替换/移除与
/// 「未运行 vs 零问题」区分、计数徽章、筛选/分词搜索/
/// 排序/四种分组、排行与 Markdown 导出转义。
/// 全部走 MXIssueAggregator 纯逻辑，不依赖具体检查器。
final class IssueNavigatorTests: XCTestCase {

    // MARK: - 夹具

    private func sampleInputs() -> [MXIssueInput] {
        [
            .buildDiagnostic(
                message: "Cannot find 'foo' in scope",
                severityRaw: "error",
                filePath: "App/Foo.swift",
                line: 12, column: 5,
                originName: "swiftc"
            ),
            .buildDiagnostic(
                message: "Initialization of immutable value "
                    + "'x' was never used",
                severityRaw: "warning",
                filePath: "App/Foo.swift",
                line: 20, column: 9,
                originName: "swiftc"
            ),
            .lint(
                message: "Line too long",
                severityRaw: "warning",
                filePath: "App/Bar.swift",
                line: 3,
                ruleID: "line_length",
                originName: "MiniLint"
            ),
            .todoMarker(
                markerKind: "FIXME",
                text: "handle empty state",
                filePath: "App/Bar.swift",
                line: 40
            ),
            .todoMarker(
                markerKind: "TODO",
                text: "add tests",
                filePath: "App/Foo.swift",
                line: 55
            ),
            .staticAnalyzer(
                message: "Missing privacy usage description",
                severityRaw: "info",
                filePath: "App/Info.plist",
                ruleID: "privacy-manifest",
                originName: "PrivacyCheck"
            ),
            .testFailure(
                testName: "testLogin()",
                suiteName: "AuthTests",
                failureMessage: "XCTAssertTrue failed",
                filePath: "Tests/AuthTests.swift",
                line: 88
            ),
        ]
    }

    private func sampleAggregator(
        mode: MXIssueDedupMode = .perSource
    ) -> MXIssueAggregator {
        MXIssueAggregator(inputs: sampleInputs(), dedupMode: mode)
    }

    // MARK: - 严重度解析与适配器

    func testSeverityParseKnownSynonyms() {
        XCTAssertEqual(MXIssueSeverity.parse("error"), .error)
        XCTAssertEqual(MXIssueSeverity.parse(" Fatal "), .error)
        XCTAssertEqual(MXIssueSeverity.parse("FAILED"), .error)
        XCTAssertEqual(MXIssueSeverity.parse("warning"), .warning)
        XCTAssertEqual(MXIssueSeverity.parse("warn"), .warning)
        XCTAssertEqual(MXIssueSeverity.parse("note"), .info)
        XCTAssertEqual(MXIssueSeverity.parse("information"), .info)
        XCTAssertEqual(MXIssueSeverity.parse("style"), .hint)
        XCTAssertEqual(MXIssueSeverity.parse("hint"), .hint)
        XCTAssertNil(MXIssueSeverity.parse("banana"))
        XCTAssertNil(MXIssueSeverity.parse(""))
    }

    func testSeverityOrderingAndTitles() {
        XCTAssertTrue(MXIssueSeverity.error < .warning)
        XCTAssertTrue(MXIssueSeverity.warning < .info)
        XCTAssertTrue(MXIssueSeverity.info < .hint)
        XCTAssertEqual(
            MXIssueSeverity.error.title(chinese: true), "错误"
        )
        XCTAssertEqual(
            MXIssueSeverity.warning.title(chinese: false),
            "Warning"
        )
        XCTAssertEqual(MXIssueSeverity.error.badgeLetter, "E")
    }

    func testBuildAndLintAdaptersDefaultUnknownToWarning() {
        let build = MXIssueInput.buildDiagnostic(
            message: "mystery", severityRaw: "???"
        )
        XCTAssertEqual(build.source, .buildDiagnostic)
        XCTAssertEqual(build.severity, .warning)

        let lint = MXIssueInput.lint(
            message: "mystery", severityRaw: "???"
        )
        XCTAssertEqual(lint.source, .lint)
        XCTAssertEqual(lint.severity, .warning)

        let note = MXIssueInput.buildDiagnostic(
            message: "declared here", severityRaw: "note"
        )
        XCTAssertEqual(note.severity, .info)
    }

    func testStaticAnalyzerAdapterDefaultsUnknownToInfo() {
        let input = MXIssueInput.staticAnalyzer(
            message: "consider", severityRaw: "???"
        )
        XCTAssertEqual(input.source, .staticAnalyzer)
        XCTAssertEqual(input.severity, .info)
    }

    func testTodoMarkerSeverityMapping() {
        XCTAssertEqual(
            MXIssueInput.todoMarker(
                markerKind: "FIXME", text: "x"
            ).severity,
            .warning
        )
        XCTAssertEqual(
            MXIssueInput.todoMarker(
                markerKind: "hack", text: "x"
            ).severity,
            .warning
        )
        XCTAssertEqual(
            MXIssueInput.todoMarker(
                markerKind: "TODO", text: "x"
            ).severity,
            .info
        )
        XCTAssertEqual(
            MXIssueInput.todoMarker(
                markerKind: "WHATEVER", text: "x"
            ).severity,
            .info
        )
        let empty = MXIssueInput.todoMarker(
            markerKind: " todo ", text: "   "
        )
        XCTAssertEqual(empty.message, "TODO")
        XCTAssertEqual(empty.category, "TODO")
    }

    func testTestFailureAdapter() {
        let input = MXIssueInput.testFailure(
            testName: "testLogin()",
            suiteName: "AuthTests",
            failureMessage: "XCTAssertTrue failed"
        )
        XCTAssertEqual(input.source, .testFailure)
        XCTAssertEqual(input.severity, .error)
        XCTAssertEqual(
            input.message,
            "testLogin(): XCTAssertTrue failed"
        )
        XCTAssertEqual(input.category, "AuthTests")

        let nameOnly = MXIssueInput.testFailure(
            testName: "testLogout()"
        )
        XCTAssertEqual(nameOnly.message, "testLogout()")
    }

    // MARK: - 规范化

    func testPathNormalization() {
        XCTAssertEqual(
            MXIssueNormalizer.normalizePath(
                "  .\\App\\\\Foo.swift "
            ),
            "App/Foo.swift"
        )
        XCTAssertEqual(
            MXIssueNormalizer.normalizePath("./App//Bar.swift"),
            "App/Bar.swift"
        )
        XCTAssertEqual(
            MXIssueNormalizer.normalizePath("/abs/path.swift"),
            "/abs/path.swift"
        )
        XCTAssertNil(MXIssueNormalizer.normalizePath("   "))
        XCTAssertNil(MXIssueNormalizer.normalizePath(nil))
        // 大小写不臆测改动。
        XCTAssertEqual(
            MXIssueNormalizer.normalizePath("App/FOO.swift"),
            "App/FOO.swift"
        )
    }

    func testMessageNormalizationAndEmptySkipped() {
        XCTAssertEqual(
            MXIssueNormalizer.normalizeMessage(
                "  a \n\t b   c "
            ),
            "a b c"
        )
        var aggregator = MXIssueAggregator()
        aggregator.replace(
            source: .lint,
            with: [
                MXIssueInput(
                    source: .lint, severity: .warning,
                    message: "   "
                ),
                MXIssueInput(
                    source: .lint, severity: .warning,
                    message: "real"
                ),
            ]
        )
        XCTAssertEqual(aggregator.issues.count, 1)
        XCTAssertEqual(aggregator.issues.first?.message, "real")
        // 喂入条数仍如实记录原始条数。
        XCTAssertEqual(aggregator.runs.first?.fedCount, 2)
    }

    func testInvalidLineColumnDropped() {
        let aggregator = MXIssueAggregator(inputs: [
            MXIssueInput(
                source: .lint, severity: .warning,
                message: "x", filePath: "A.swift",
                line: 0, column: -3
            ),
        ])
        let issue = aggregator.issues[0]
        XCTAssertNil(issue.line)
        XCTAssertNil(issue.column)
        XCTAssertEqual(issue.locationText(), "A.swift")
        XCTAssertTrue(issue.hasLocation)
    }

    func testLocationTextFormats() {
        let aggregator = sampleAggregator()
        let error = aggregator.issues.first {
            $0.severity == .error && $0.source == .buildDiagnostic
        }
        XCTAssertEqual(error?.locationText(), "Foo.swift:12:5")
        XCTAssertEqual(
            error?.locationText(fullPath: true),
            "App/Foo.swift:12:5"
        )
        XCTAssertEqual(error?.fileName, "Foo.swift")

        let noFile = MXIssueAggregator(inputs: [
            MXIssueInput(
                source: .other, severity: .info,
                message: "global"
            ),
        ]).issues[0]
        XCTAssertNil(noFile.locationText())
        XCTAssertFalse(noFile.hasLocation)
    }

    // MARK: - 去重

    func testDedupSameSourceMergesOccurrences() {
        let input = MXIssueInput.lint(
            message: "Line too long",
            severityRaw: "warning",
            filePath: "App/Bar.swift",
            line: 3,
            ruleID: "line_length",
            originName: "MiniLint"
        )
        let aggregator = MXIssueAggregator(
            inputs: [input, input, input]
        )
        XCTAssertEqual(aggregator.issues.count, 1)
        XCTAssertEqual(aggregator.issues[0].occurrences, 3)
        XCTAssertEqual(aggregator.issues[0].origins, ["MiniLint"])
    }

    func testDedupKeepsDifferentLineOrRuleSeparate() {
        let aggregator = MXIssueAggregator(inputs: [
            .lint(message: "x", severityRaw: "warning",
                  filePath: "A.swift", line: 1,
                  ruleID: "r1"),
            .lint(message: "x", severityRaw: "warning",
                  filePath: "A.swift", line: 2,
                  ruleID: "r1"),
            .lint(message: "x", severityRaw: "warning",
                  filePath: "A.swift", line: 1,
                  ruleID: "r2"),
        ])
        XCTAssertEqual(aggregator.issues.count, 3)
    }

    func testPerSourceKeepsCrossSourceDuplicates() {
        let aggregator = MXIssueAggregator(inputs: [
            .buildDiagnostic(
                message: "unused", severityRaw: "warning",
                filePath: "A.swift", line: 1
            ),
            .lint(
                message: "unused", severityRaw: "warning",
                filePath: "A.swift", line: 1
            ),
        ])
        XCTAssertEqual(aggregator.issues.count, 2)
    }

    func testCrossSourceDedupMergesAndTakesHighestSeverity() {
        let aggregator = MXIssueAggregator(
            inputs: [
                .lint(
                    message: "unused", severityRaw: "style",
                    filePath: "A.swift", line: 1,
                    originName: "MiniLint"
                ),
                .buildDiagnostic(
                    message: "unused", severityRaw: "error",
                    filePath: "A.swift", line: 1,
                    originName: "swiftc"
                ),
            ],
            dedupMode: .crossSource
        )
        XCTAssertEqual(aggregator.issues.count, 1)
        let issue = aggregator.issues[0]
        XCTAssertEqual(issue.severity, .error)
        XCTAssertEqual(issue.occurrences, 2)
        XCTAssertEqual(
            Set(issue.sources),
            [.lint, .buildDiagnostic]
        )
        XCTAssertEqual(issue.origins, ["MiniLint", "swiftc"])
        // 按来源计数时合并条目在两个来源都算。
        XCTAssertEqual(
            aggregator.counts(for: .lint).total, 1
        )
        XCTAssertEqual(
            aggregator.counts(for: .buildDiagnostic).total, 1
        )
    }

    func testFingerprintStableAndDistinct() {
        let first = sampleAggregator()
        let second = sampleAggregator()
        XCTAssertEqual(
            first.issues.map(\.id), second.issues.map(\.id)
        )
        XCTAssertEqual(
            Set(first.issues.map(\.id)).count,
            first.issues.count
        )
        for issue in first.issues {
            XCTAssertEqual(issue.id.count, 16)
        }
    }

    func testMergeKeepsLongestDetail() {
        let aggregator = MXIssueAggregator(inputs: [
            MXIssueInput(
                source: .lint, severity: .warning,
                message: "x", detail: "short",
                filePath: "A.swift", line: 1
            ),
            MXIssueInput(
                source: .lint, severity: .warning,
                message: "x",
                detail: "a much longer explanation",
                filePath: "A.swift", line: 1
            ),
        ])
        XCTAssertEqual(aggregator.issues.count, 1)
        XCTAssertEqual(
            aggregator.issues[0].detail,
            "a much longer explanation"
        )
    }

    // MARK: - 聚合器喂入 / 替换 / 移除

    func testMissingSourcesVsFedEmpty() {
        var aggregator = MXIssueAggregator()
        XCTAssertFalse(aggregator.hasAnyData)
        XCTAssertEqual(
            aggregator.missingSources.count, 5
        )
        // 跑过且 0 条：不再算未运行。
        aggregator.replace(source: .lint, with: [])
        XCTAssertTrue(aggregator.hasAnyData)
        XCTAssertFalse(
            aggregator.missingSources.contains(.lint)
        )
        XCTAssertTrue(aggregator.issues.isEmpty)
        XCTAssertEqual(aggregator.runs.first?.fedCount, 0)
    }

    func testReplaceSwapsOnlyThatChecker() {
        var aggregator = sampleAggregator()
        XCTAssertEqual(aggregator.issues.count, 7)
        aggregator.replace(
            source: .lint,
            originName: "MiniLint",
            with: [
                .lint(
                    message: "new lint issue",
                    severityRaw: "error",
                    filePath: "App/Baz.swift", line: 1,
                    originName: "MiniLint"
                ),
            ]
        )
        XCTAssertEqual(aggregator.issues.count, 7)
        XCTAssertTrue(aggregator.issues.contains {
            $0.message == "new lint issue"
        })
        XCTAssertFalse(aggregator.issues.contains {
            $0.message == "Line too long"
        })
        // 其它来源不受影响。
        XCTAssertTrue(aggregator.issues.contains {
            $0.source == .testFailure
        })
    }

    func testAddAccumulatesAndRemoveRestoresMissing() {
        var aggregator = MXIssueAggregator()
        aggregator.add(
            [.lint(message: "a", severityRaw: "warning")],
            source: .lint, originName: "MiniLint"
        )
        aggregator.add(
            [.lint(message: "b", severityRaw: "warning")],
            source: .lint, originName: "MiniLint"
        )
        XCTAssertEqual(aggregator.issues.count, 2)
        XCTAssertEqual(aggregator.runs.first?.fedCount, 2)

        aggregator.remove(source: .lint, originName: "MiniLint")
        XCTAssertTrue(aggregator.issues.isEmpty)
        XCTAssertTrue(
            aggregator.missingSources.contains(.lint)
        )
    }

    func testBatchSourceOverridesInputSource() {
        var aggregator = MXIssueAggregator()
        // 条目自报来源与批次不一致时以批次为准，
        // 保证 replace 能删干净。
        aggregator.replace(
            source: .staticAnalyzer,
            with: [
                MXIssueInput(
                    source: .lint, severity: .info,
                    message: "mislabeled"
                ),
            ]
        )
        XCTAssertEqual(
            aggregator.issues.first?.source, .staticAnalyzer
        )
        aggregator.replace(source: .staticAnalyzer, with: [])
        XCTAssertTrue(aggregator.issues.isEmpty)
    }

    func testClear() {
        var aggregator = sampleAggregator()
        aggregator.clear()
        XCTAssertTrue(aggregator.issues.isEmpty)
        XCTAssertFalse(aggregator.hasAnyData)
        XCTAssertEqual(aggregator.missingSources.count, 5)
    }

    // MARK: - 计数与徽章

    func testCountsAndBadge() {
        let aggregator = sampleAggregator()
        let counts = aggregator.counts
        XCTAssertEqual(counts.error, 2)
        XCTAssertEqual(counts.warning, 3)
        XCTAssertEqual(counts.info, 2)
        XCTAssertEqual(counts.hint, 0)
        XCTAssertEqual(counts.total, 7)
        XCTAssertTrue(counts.hasErrors)
        XCTAssertEqual(aggregator.badgeText(), "2E 3W")
        XCTAssertEqual(
            aggregator.badgeText(includeInfoAndHint: true),
            "2E 3W 2I"
        )
        XCTAssertEqual(
            aggregator.counts(for: .todoMarker).total, 2
        )
        XCTAssertEqual(aggregator.affectedFileCount, 4)
    }

    func testBadgeNilWhenCleanAndSummaryText() {
        let empty = MXIssueCounts()
        XCTAssertNil(empty.badgeText())
        XCTAssertEqual(
            empty.summaryText(chinese: true), "无问题"
        )
        XCTAssertEqual(
            empty.summaryText(chinese: false), "No issues"
        )
        var counts = MXIssueCounts()
        counts.error = 1
        counts.warning = 2
        XCTAssertEqual(
            counts.summaryText(chinese: true),
            "1 个错误，2 个警告"
        )
        XCTAssertEqual(
            counts.summaryText(chinese: false),
            "1 error, 2 warnings"
        )
    }

    func testTopFilesAndRules() {
        let aggregator = sampleAggregator()
        let top = aggregator.topFiles(limit: 2)
        XCTAssertEqual(top.first?.path, "App/Foo.swift")
        XCTAssertEqual(top.first?.counts.total, 3)
        XCTAssertEqual(top.count, 2)
        XCTAssertTrue(aggregator.topFiles(limit: 0).isEmpty)

        let rules = aggregator.topRules()
        XCTAssertEqual(
            Set(rules.map(\.ruleID)),
            ["line_length", "privacy-manifest"]
        )
    }

    // MARK: - 筛选 / 搜索 / 排序

    func testQuerySeverityAndSourceFilters() {
        let aggregator = sampleAggregator()
        var query = MXIssueQuery()
        query.severities = [.error]
        XCTAssertEqual(aggregator.query(query).count, 2)

        query = MXIssueQuery()
        query.sources = [.todoMarker, .testFailure]
        XCTAssertEqual(aggregator.query(query).count, 3)

        query = MXIssueQuery()
        query.minimumSeverity = .warning
        XCTAssertEqual(aggregator.query(query).count, 5)

        query = MXIssueQuery()
        query.fileSubstring = "bar.swift"
        XCTAssertEqual(aggregator.query(query).count, 2)
    }

    func testQuerySearchTokensAreAND() {
        let aggregator = sampleAggregator()
        var query = MXIssueQuery()
        query.searchText = "foo scope"
        let results = aggregator.query(query)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(
            results.first?.message,
            "Cannot find 'foo' in scope"
        )

        query.searchText = "LINE_LENGTH"
        XCTAssertEqual(aggregator.query(query).count, 1)

        query.searchText = "foo nonexistenttoken"
        XCTAssertTrue(aggregator.query(query).isEmpty)

        query.searchText = "   "
        XCTAssertFalse(query.isFiltering)
        XCTAssertEqual(aggregator.query(query).count, 7)
    }

    func testQueryOnlyWithLocation() {
        var aggregator = sampleAggregator()
        aggregator.add(
            [MXIssueInput(
                source: .other, severity: .info,
                message: "global note"
            )],
            source: .other
        )
        var query = MXIssueQuery()
        query.onlyWithLocation = true
        let results = aggregator.query(query)
        XCTAssertEqual(results.count, 7)
        XCTAssertTrue(results.allSatisfy(\.hasLocation))
    }

    func testSortOrders() {
        let aggregator = sampleAggregator()

        var query = MXIssueQuery()
        query.sort = .severityFirst
        let bySeverity = aggregator.query(query)
        XCTAssertEqual(bySeverity.first?.severity, .error)
        XCTAssertEqual(bySeverity.last?.severity, .info)

        query.sort = .fileFirst
        let byFile = aggregator.query(query)
        XCTAssertEqual(byFile.first?.filePath, "App/Bar.swift")
        XCTAssertEqual(byFile.first?.line, 3)

        query.sort = .sourceFirst
        let bySource = aggregator.query(query)
        XCTAssertEqual(
            bySource.first?.source, .buildDiagnostic
        )
        XCTAssertEqual(bySource.last?.source, .testFailure)
    }

    func testSortNewestFirstPutsUndatedLast() {
        let old = Date(timeIntervalSince1970: 1_000)
        let new = Date(timeIntervalSince1970: 2_000)
        let aggregator = MXIssueAggregator(inputs: [
            MXIssueInput(
                source: .lint, severity: .error,
                message: "undated error"
            ),
            MXIssueInput(
                source: .lint, severity: .info,
                message: "old", timestamp: old
            ),
            MXIssueInput(
                source: .lint, severity: .info,
                message: "new", timestamp: new
            ),
        ])
        var query = MXIssueQuery()
        query.sort = .newestFirst
        XCTAssertEqual(
            aggregator.query(query).map(\.message),
            ["new", "old", "undated error"]
        )
    }

    // MARK: - 分组

    func testGroupBySeverity() {
        let aggregator = sampleAggregator()
        var query = MXIssueQuery()
        query.groupBy = .severity
        let groups = aggregator.groups(query)
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(
            groups.map { $0.title(chinese: true) },
            ["错误", "警告", "信息"]
        )
        XCTAssertEqual(groups[0].issues.count, 2)
        XCTAssertEqual(groups[0].counts.error, 2)
    }

    func testGroupBySource() {
        let aggregator = sampleAggregator()
        var query = MXIssueQuery()
        query.groupBy = .source
        let groups = aggregator.groups(query)
        XCTAssertEqual(groups.count, 5)
        XCTAssertEqual(
            groups.first?.title(chinese: false),
            "Build Diagnostics"
        )
        XCTAssertEqual(
            groups.last?.title(chinese: false),
            "Test Failures"
        )
    }

    func testGroupByFileWithNoFileLast() {
        var aggregator = sampleAggregator()
        aggregator.add(
            [MXIssueInput(
                source: .other, severity: .error,
                message: "global failure"
            )],
            source: .other
        )
        var query = MXIssueQuery()
        query.groupBy = .file
        let groups = aggregator.groups(query)
        XCTAssertEqual(
            groups.last?.title(chinese: true), "（无文件）"
        )
        // 错误最多的文件组在前（Foo 与 AuthTests 各 1 错误，
        // Foo 总数更多）。
        XCTAssertEqual(groups.first?.key, "file-App/Foo.swift")
        let total = groups.reduce(0) { $0 + $1.issues.count }
        XCTAssertEqual(total, 8)
    }

    func testGroupByCategory() {
        let aggregator = sampleAggregator()
        var query = MXIssueQuery()
        query.groupBy = .category
        let groups = aggregator.groups(query)
        let titles = groups.map { $0.title(chinese: true) }
        XCTAssertTrue(titles.contains("FIXME"))
        XCTAssertTrue(titles.contains("TODO"))
        XCTAssertTrue(titles.contains("AuthTests"))
        XCTAssertEqual(titles.last, "（未分类）")
    }

    func testGroupNoneAndEmpty() {
        let aggregator = sampleAggregator()
        var query = MXIssueQuery()
        query.groupBy = .none
        XCTAssertEqual(aggregator.groups(query).count, 1)
        XCTAssertEqual(
            aggregator.groups(query)[0].issues.count, 7
        )

        query.searchText = "no-such-token"
        XCTAssertTrue(aggregator.groups(query).isEmpty)
    }

    // MARK: - Markdown 导出

    func testMarkdownExportContent() {
        let aggregator = sampleAggregator()
        let markdown = MXIssueMarkdownExporter.export(
            aggregator: aggregator, chinese: true
        )
        XCTAssertTrue(markdown.contains("# 问题报告"))
        XCTAssertTrue(markdown.contains("不是全量扫描"))
        XCTAssertTrue(markdown.contains("问题总数（去重后）：7"))
        XCTAssertTrue(markdown.contains("## 来源覆盖"))
        XCTAssertTrue(markdown.contains("构建诊断"))
        XCTAssertTrue(markdown.contains("已喂入"))
        XCTAssertTrue(
            markdown.contains("Cannot find 'foo' in scope")
        )
        XCTAssertTrue(
            markdown.contains("App/Foo.swift:12:5")
        )
        XCTAssertTrue(markdown.contains("[line_length]"))
    }

    func testMarkdownExportMarksNotRunSources() {
        var aggregator = MXIssueAggregator()
        aggregator.replace(source: .lint, with: [])
        let markdown = MXIssueMarkdownExporter.export(
            aggregator: aggregator, chinese: false
        )
        XCTAssertTrue(markdown.contains("Not run"))
        XCTAssertTrue(markdown.contains("not a full scan"))
        XCTAssertTrue(
            markdown.contains("No issues in the sources fed")
        )
    }

    func testMarkdownExportNoDataAndFilteredEmpty() {
        let empty = MXIssueAggregator()
        let markdown = MXIssueMarkdownExporter.export(
            aggregator: empty, chinese: true
        )
        XCTAssertTrue(markdown.contains("尚无任何来源喂入数据"))

        var query = MXIssueQuery()
        query.searchText = "no-such-token"
        let filtered = MXIssueMarkdownExporter.export(
            aggregator: sampleAggregator(),
            query: query,
            chinese: true
        )
        XCTAssertTrue(filtered.contains("当前筛选下无问题"))
        XCTAssertTrue(filtered.contains("当前筛选显示：0"))
    }

    func testMarkdownEscapesPipesAndNewlines() {
        let aggregator = MXIssueAggregator(inputs: [
            MXIssueInput(
                source: .lint, severity: .warning,
                message: "a | b\nc",
                filePath: "A|B.swift", line: 1
            ),
        ])
        let markdown = MXIssueMarkdownExporter.export(
            aggregator: aggregator, chinese: false
        )
        XCTAssertTrue(markdown.contains("a \\| b c"))
        XCTAssertTrue(markdown.contains("A\\|B.swift:1"))
        // 表格行不能被消息里的换行打断成两行。
        let rows = markdown.split(separator: "\n").filter {
            $0.contains("a \\| b c")
        }
        XCTAssertEqual(rows.count, 1)
    }

    func testMarkdownRespectsQueryGrouping() {
        var query = MXIssueQuery()
        query.groupBy = .source
        query.severities = [.error]
        let markdown = MXIssueMarkdownExporter.export(
            aggregator: sampleAggregator(),
            query: query,
            chinese: false
        )
        XCTAssertTrue(markdown.contains("## Build Diagnostics (1)"))
        XCTAssertTrue(markdown.contains("## Test Failures (1)"))
        XCTAssertFalse(markdown.contains("Line too long"))
    }

    // MARK: - 编码往返

    func testIssueCodableRoundTrip() throws {
        let issue = sampleAggregator().issues[0]
        let data = try JSONEncoder().encode(issue)
        let decoded = try JSONDecoder().decode(
            MXIssue.self, from: data
        )
        XCTAssertEqual(decoded, issue)
    }
}

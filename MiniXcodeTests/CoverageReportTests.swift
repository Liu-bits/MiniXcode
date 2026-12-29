import XCTest
@testable import MiniXcode

/// 代码覆盖率报告测试：xccov / LLVM / 通用 files 三种结构
/// 解析、汇总与分档、排序/搜索/低覆盖筛选、函数级明细
/// （含 LLVM regions/segments 推导与未归属函数）、
/// Markdown/CSV 导出转义、容错推导/钳制/警告与错误处理。
/// 全部走 MXCoverageParser 纯逻辑，不依赖文件与界面。
final class CoverageReportTests: XCTestCase {

    // MARK: - 夹具

    private let xccovJSON = """
    {
      "coveredLines": 35,
      "executableLines": 55,
      "lineCoverage": 0.6363636,
      "targets": [
        {
          "name": "App.app",
          "coveredLines": 30,
          "executableLines": 50,
          "lineCoverage": 0.6,
          "files": [
            {
              "name": "Foo.swift",
              "path": "/Users/dev/App/Foo.swift",
              "coveredLines": 10,
              "executableLines": 20,
              "lineCoverage": 0.5,
              "functions": [
                {
                  "name": "foo()",
                  "lineNumber": 5,
                  "executionCount": 3,
                  "coveredLines": 8,
                  "executableLines": 10,
                  "lineCoverage": 0.8
                },
                {
                  "name": "bar()",
                  "lineNumber": 20,
                  "executionCount": 0,
                  "coveredLines": 0,
                  "executableLines": 10,
                  "lineCoverage": 0
                }
              ]
            },
            {
              "name": "Bar.swift",
              "path": "/Users/dev/App/Bar.swift",
              "coveredLines": 20,
              "executableLines": 30,
              "lineCoverage": 0.6666666,
              "functions": [
                {
                  "name": "baz()",
                  "lineNumber": 3,
                  "executionCount": 1,
                  "coveredLines": 20,
                  "executableLines": 30,
                  "lineCoverage": 0.6666666
                }
              ]
            }
          ]
        },
        {
          "name": "AppTests.xctest",
          "coveredLines": 5,
          "executableLines": 5,
          "lineCoverage": 1,
          "files": [
            {
              "name": "FooTests.swift",
              "path": "/Users/dev/AppTests/FooTests.swift",
              "coveredLines": 5,
              "executableLines": 5,
              "lineCoverage": 1,
              "functions": []
            }
          ]
        }
      ]
    }
    """

    private let llvmJSON = """
    {
      "version": "2.0.1",
      "type": "llvm.coverage.json.export",
      "data": [
        {
          "files": [
            {
              "filename": "/src/A.c",
              "summary": {
                "lines": {"count": 20, "covered": 5, "percent": 25},
                "functions": {"count": 2, "covered": 1, "percent": 50},
                "regions": {"count": 4, "covered": 1, "percent": 25},
                "branches": {"count": 6, "covered": 3, "percent": 50}
              }
            },
            {
              "filename": "/src/B.c",
              "summary": {
                "lines": {"count": 10, "covered": 10, "percent": 100},
                "functions": {"count": 1, "covered": 1, "percent": 100}
              }
            }
          ],
          "functions": [
            {
              "name": "_foo",
              "demangledName": "foo()",
              "count": 0,
              "regions": [[1, 1, 5, 2, 0, 0, 0, 0]],
              "filenames": ["/src/A.c"]
            },
            {
              "name": "_bar",
              "demangledName": "bar()",
              "count": 3,
              "regions": [
                [10, 1, 12, 2, 3, 0, 0, 0],
                [12, 1, 14, 2, 0, 0, 0, 0]
              ],
              "filenames": ["/src/A.c"]
            },
            {
              "name": "_orphan",
              "count": 1,
              "regions": [[1, 1, 2, 2, 1, 0, 0, 0]],
              "filenames": ["/src/Gone.c"]
            }
          ],
          "totals": {
            "lines": {"count": 30, "covered": 15, "percent": 50}
          }
        }
      ]
    }
    """

    private func parseXccov() throws -> MXCoverageReport {
        try MXCoverageParser.parse(
            text: xccovJSON, sourceFileName: "coverage.json"
        )
    }

    // MARK: - xccov 解析与汇总

    func testXccovParsingTotalsTargetsFilesFunctions() throws {
        let report = try parseXccov()
        XCTAssertEqual(report.sourceKind, .xccov)
        XCTAssertEqual(report.sourceFileName, "coverage.json")
        XCTAssertEqual(report.coveredLines, 35)
        XCTAssertEqual(report.executableLines, 55)
        XCTAssertEqual(report.uncoveredLines, 20)
        XCTAssertEqual(report.percentText, "63.6%")
        XCTAssertEqual(report.targets.count, 2)
        XCTAssertEqual(report.targets.first?.name, "App.app")
        XCTAssertEqual(report.targets.first?.percentText, "60.0%")
        XCTAssertEqual(report.fileCount, 3)
        XCTAssertEqual(report.functionCount, 3)
        XCTAssertEqual(report.uncoveredFunctionCount, 1)
        XCTAssertTrue(report.warnings.isEmpty)
        XCTAssertFalse(report.totalsDifferFromFileSum)

        let foo = try XCTUnwrap(
            report.allFiles.first { $0.name == "Foo.swift" }
        )
        XCTAssertEqual(foo.targetName, "App.app")
        XCTAssertEqual(foo.lineCoverage, 0.5, accuracy: 0.0001)
        XCTAssertEqual(foo.uncoveredLines, 10)
        XCTAssertEqual(foo.band, .fair)
        XCTAssertEqual(foo.functions.count, 2)
        XCTAssertEqual(foo.coveredFunctionCount, 1)
        XCTAssertEqual(foo.totalFunctionCount, 2)
        XCTAssertEqual(
            try XCTUnwrap(foo.functionCoverage), 0.5, accuracy: 0.0001
        )
        // 函数明细最差在前：bar() 零覆盖排第一。
        XCTAssertEqual(
            foo.functionsByCoverageAscending.map(\.name),
            ["bar()", "foo()"]
        )
        let bar = try XCTUnwrap(foo.functions.last)
        XCTAssertEqual(bar.lineNumber, 20)
        XCTAssertEqual(bar.executionCount, 0)
        XCTAssertTrue(bar.isUncovered)
        XCTAssertEqual(bar.band, .zero)
    }

    func testSummaryBandsAndAverage() throws {
        let report = try parseXccov()
        XCTAssertEqual(report.fileCount(in: .fair), 2)
        XCTAssertEqual(report.fileCount(in: .excellent), 1)
        XCTAssertEqual(report.fileCount(in: .zero), 0)
        XCTAssertEqual(report.fileCount(in: .noExecutableLines), 0)
        let average = try XCTUnwrap(report.averageFileCoverage)
        XCTAssertEqual(average, (0.5 + 20.0 / 30.0 + 1) / 3,
                       accuracy: 0.0001)
    }

    // MARK: - 排序 / 筛选 / 搜索

    func testSortingModes() throws {
        let report = try parseXccov()
        func names(_ sort: MXCoverageFileSort) -> [String] {
            var query = MXCoverageFileQuery()
            query.sort = sort
            return report.files(matching: query).map(\.name)
        }
        XCTAssertEqual(
            names(.coverageAscending),
            ["Foo.swift", "Bar.swift", "FooTests.swift"]
        )
        XCTAssertEqual(
            names(.coverageDescending),
            ["FooTests.swift", "Bar.swift", "Foo.swift"]
        )
        // 未覆盖同为 10 行时覆盖率低者在前。
        XCTAssertEqual(
            names(.uncoveredDescending),
            ["Foo.swift", "Bar.swift", "FooTests.swift"]
        )
        XCTAssertEqual(
            names(.executableDescending),
            ["Bar.swift", "Foo.swift", "FooTests.swift"]
        )
        XCTAssertEqual(
            names(.nameAscending),
            ["Bar.swift", "Foo.swift", "FooTests.swift"]
        )
    }

    func testLowCoverageThresholdStrictAndSearch() throws {
        let report = try parseXccov()
        XCTAssertEqual(
            report.lowCoverageFiles().map(\.name),
            ["Foo.swift", "Bar.swift"]
        )
        // 阈值严格小于：50% 的文件不进 <50%。
        XCTAssertTrue(report.lowCoverageFiles(threshold: 0.5).isEmpty)
        XCTAssertEqual(
            report.lowCoverageFiles(threshold: 0.51).map(\.name),
            ["Foo.swift"]
        )

        var query = MXCoverageFileQuery()
        query.searchText = "bar()"
        XCTAssertEqual(
            report.files(matching: query).map(\.name), ["Foo.swift"]
        )
        query.searchText = "apptests"
        XCTAssertEqual(
            report.files(matching: query).map(\.name),
            ["FooTests.swift"]
        )
        query.searchText = ""
        query.targetName = "AppTests.xctest"
        XCTAssertEqual(
            report.files(matching: query).map(\.name),
            ["FooTests.swift"]
        )
        query.targetName = nil
        query.minimumExecutableLines = 25
        XCTAssertEqual(
            report.files(matching: query).map(\.name), ["Bar.swift"]
        )
        query.minimumExecutableLines = 0
        query.maximumCoverage = 0.8
        XCTAssertEqual(report.files(matching: query).count, 2)
    }

    func testLowCoverageFunctions() throws {
        let report = try parseXccov()
        XCTAssertEqual(
            report.lowCoverageFunctions().map(\.name),
            ["bar()", "baz()"]
        )
        XCTAssertEqual(
            report.lowCoverageFunctions(limit: 1).map(\.name),
            ["bar()"]
        )
        XCTAssertTrue(
            report.lowCoverageFunctions(threshold: 0).isEmpty
        )
    }

    // MARK: - LLVM 解析

    func testLLVMParsingSummaryRegionsAndUnassigned() throws {
        let report = try MXCoverageParser.parse(text: llvmJSON)
        XCTAssertEqual(report.sourceKind, .llvm)
        XCTAssertEqual(report.coveredLines, 15)
        XCTAssertEqual(report.executableLines, 30)
        XCTAssertEqual(report.percentText, "50.0%")
        XCTAssertEqual(report.targets.count, 1)
        XCTAssertEqual(report.targets.first?.name, "")
        XCTAssertEqual(
            report.targets.first?.displayName(chinese: true), "全部文件"
        )
        XCTAssertEqual(
            report.targets.first?.displayName(chinese: false),
            "All Files"
        )

        let fileA = try XCTUnwrap(
            report.allFiles.first { $0.name == "A.c" }
        )
        XCTAssertEqual(fileA.coveredLines, 5)
        XCTAssertEqual(fileA.executableLines, 20)
        XCTAssertEqual(fileA.lineCoverage, 0.25, accuracy: 0.0001)
        XCTAssertEqual(fileA.band, .low)
        // 函数覆盖率优先 summary 原值（50%），不是明细推导。
        XCTAssertEqual(
            try XCTUnwrap(fileA.functionCoverage), 0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(fileA.regionsSummary?.count, 4)
        XCTAssertEqual(fileA.branchesSummary?.covered, 3)

        XCTAssertEqual(fileA.functions.count, 2)
        let foo = try XCTUnwrap(
            fileA.functions.first { $0.name == "foo()" }
        )
        XCTAssertEqual(foo.lineNumber, 1)
        XCTAssertEqual(foo.executionCount, 0)
        XCTAssertEqual(foo.executableLines, 5)
        XCTAssertEqual(foo.coveredLines, 0)
        XCTAssertTrue(foo.isUncovered)

        // bar 区域行并集 10...14 共 5 行，已覆盖 10...12 共 3 行。
        let bar = try XCTUnwrap(
            fileA.functions.first { $0.name == "bar()" }
        )
        XCTAssertEqual(bar.executableLines, 5)
        XCTAssertEqual(bar.coveredLines, 3)
        XCTAssertEqual(bar.lineCoverage, 0.6, accuracy: 0.0001)
        XCTAssertEqual(bar.lineNumber, 10)

        // 对不上文件的函数单列并记警告，不丢弃。
        XCTAssertEqual(report.unassignedFunctions.map(\.name), ["_orphan"])
        XCTAssertEqual(report.functionCount, 3)
        XCTAssertEqual(
            report.warnings.map(\.kind), [.unassignedFunction]
        )
        XCTAssertEqual(report.warnings.first?.count, 1)
        XCTAssertEqual(
            report.lowCoverageFunctions().map(\.name),
            ["foo()", "bar()"]
        )
    }

    func testLLVMSegmentsFallbackAndNonCodeRegions() throws {
        let json = """
        {"data": [{
          "files": [{
            "filename": "/src/C.c",
            "segments": [
              [1, 1, 2, true, true, false],
              [2, 1, 0, true, true, false],
              [3, 1, 0, false, false, false],
              [4, 1, 1, true, true, false]
            ]
          }],
          "functions": [{
            "name": "onlyCode",
            "count": 1,
            "regions": [
              [1, 1, 10, 1, 0, 0, 0, 2],
              [2, 1, 3, 1, 1, 0, 0, 0]
            ],
            "filenames": ["/src/C.c"]
          }]
        }]}
        """
        let report = try MXCoverageParser.parse(text: json)
        let file = try XCTUnwrap(report.allFiles.first)
        // hasCount 的行 1/2/4 可执行，其中 1/4 已覆盖。
        XCTAssertEqual(file.executableLines, 3)
        XCTAssertEqual(file.coveredLines, 2)
        // 非代码区域（kind 2）不计入函数行数。
        let function = try XCTUnwrap(file.functions.first)
        XCTAssertEqual(function.executableLines, 2)
        XCTAssertEqual(function.coveredLines, 2)
        XCTAssertEqual(function.lineNumber, 2)
        // totals 缺失时头条为文件之和。
        XCTAssertEqual(report.coveredLines, 2)
        XCTAssertEqual(report.executableLines, 3)
    }

    func testLLVMMultipleDataEntriesBecomeTargets() throws {
        let json = """
        {"data": [
          {"files": [{"filename": "/a.c", "summary":
            {"lines": {"count": 10, "covered": 10, "percent": 100}}}]},
          {"files": [{"filename": "/b.c", "summary":
            {"lines": {"count": 10, "covered": 0, "percent": 0}}}]}
        ]}
        """
        let report = try MXCoverageParser.parse(text: json)
        XCTAssertEqual(report.targets.count, 2)
        XCTAssertEqual(report.fileCount, 2)
        XCTAssertEqual(report.percentText, "50.0%")
        XCTAssertEqual(report.fileCount(in: .zero), 1)
    }

    // MARK: - 通用结构

    func testGenericFilesAndBareArrays() throws {
        let generic = """
        {"files": [{
          "name": "Only.swift",
          "path": "Sources/Only.swift",
          "coveredLines": 3,
          "executableLines": 4,
          "functions": [{
            "name": "only()",
            "lineNumber": 2,
            "executionCount": 1,
            "coveredLines": 3,
            "executableLines": 4
          }]
        }]}
        """
        let report = try MXCoverageParser.parse(text: generic)
        XCTAssertEqual(report.sourceKind, .genericFiles)
        XCTAssertEqual(report.percentText, "75.0%")
        XCTAssertEqual(report.allFiles.first?.functions.count, 1)

        let bareFiles = """
        [{"filename": "/x.c", "summary":
          {"lines": {"count": 4, "covered": 1, "percent": 25}}}]
        """
        let bareReport = try MXCoverageParser.parse(text: bareFiles)
        XCTAssertEqual(bareReport.sourceKind, .genericFiles)
        XCTAssertEqual(bareReport.percentText, "25.0%")

        let bareTargets = """
        [{"name": "T", "files": [{
          "name": "A.swift", "path": "A.swift",
          "coveredLines": 1, "executableLines": 2
        }]}]
        """
        let targetReport = try MXCoverageParser.parse(text: bareTargets)
        XCTAssertEqual(targetReport.sourceKind, .xccov)
        XCTAssertEqual(targetReport.targets.first?.name, "T")
        // target 行数缺失时用文件之和。
        XCTAssertEqual(targetReport.targets.first?.coveredLines, 1)
        XCTAssertEqual(targetReport.percentText, "50.0%")
    }

    // MARK: - 容错推导 / 钳制 / 警告

    func testPercentOnlyAndPercentOverOne() throws {
        let json = """
        {"targets": [{"name": "T", "files": [
          {"name": "A.swift", "path": "A.swift",
           "lineCoverage": 0.25},
          {"name": "B.swift", "path": "B.swift",
           "lineCoverage": 25},
          {"name": "Empty.swift", "path": "Empty.swift",
           "coveredLines": 0, "executableLines": 0,
           "lineCoverage": 0}
        ]}]}
        """
        let report = try MXCoverageParser.parse(text: json)
        let fileA = try XCTUnwrap(
            report.allFiles.first { $0.name == "A.swift" }
        )
        XCTAssertFalse(fileA.hasLineCounts)
        XCTAssertEqual(fileA.lineCoverage, 0.25, accuracy: 0.0001)
        XCTAssertEqual(fileA.band, .low)
        let fileB = try XCTUnwrap(
            report.allFiles.first { $0.name == "B.swift" }
        )
        // 大于 1 的覆盖率按百分数理解。
        XCTAssertEqual(fileB.lineCoverage, 0.25, accuracy: 0.0001)
        // 明确 0/0 的文件是「无可执行行」，不算低覆盖。
        let empty = try XCTUnwrap(
            report.allFiles.first { $0.name == "Empty.swift" }
        )
        XCTAssertEqual(empty.band, .noExecutableLines)
        XCTAssertEqual(
            report.lowCoverageFiles().map(\.name),
            ["A.swift", "B.swift"]
        )
    }

    func testDerivedAndClampedCountsWithWarnings() throws {
        let json = """
        {"targets": [{"name": "T", "files": [
          {"name": "Derived.swift", "path": "Derived.swift",
           "executableLines": 40, "lineCoverage": 0.25},
          {"name": "Derived2.swift", "path": "Derived2.swift",
           "coveredLines": 10, "lineCoverage": 0.5},
          {"name": "Clamped.swift", "path": "Clamped.swift",
           "coveredLines": 30, "executableLines": 20},
          {"name": "Negative.swift", "path": "Negative.swift",
           "coveredLines": -5, "executableLines": 10}
        ]}]}
        """
        let report = try MXCoverageParser.parse(text: json)
        let derived = try XCTUnwrap(
            report.allFiles.first { $0.name == "Derived.swift" }
        )
        XCTAssertEqual(derived.coveredLines, 10)
        let derived2 = try XCTUnwrap(
            report.allFiles.first { $0.name == "Derived2.swift" }
        )
        XCTAssertEqual(derived2.executableLines, 20)
        let clamped = try XCTUnwrap(
            report.allFiles.first { $0.name == "Clamped.swift" }
        )
        XCTAssertEqual(clamped.coveredLines, 20)
        XCTAssertEqual(clamped.lineCoverage, 1, accuracy: 0.0001)
        let negative = try XCTUnwrap(
            report.allFiles.first { $0.name == "Negative.swift" }
        )
        XCTAssertEqual(negative.coveredLines, 0)
        let kinds = Dictionary(
            uniqueKeysWithValues: report.warnings.map {
                ($0.kind, $0.count)
            }
        )
        XCTAssertEqual(kinds[.derivedCounts], 2)
        XCTAssertEqual(kinds[.clampedCounts], 2)
        XCTAssertTrue(
            report.warnings.first {
                $0.kind == .derivedCounts
            }?.message(chinese: true).contains("反推") ?? false
        )
    }

    func testMalformedSkippedDuplicateKeptUniqueIDs() throws {
        let json = """
        {"targets": [{"name": "T", "files": [
          42,
          {"coveredLines": 1, "executableLines": 2},
          {"name": "A.swift", "path": "A.swift",
           "coveredLines": 1, "executableLines": 2},
          {"name": "A.swift", "path": "A.swift",
           "coveredLines": 2, "executableLines": 2}
        ]}]}
        """
        let report = try MXCoverageParser.parse(text: json)
        XCTAssertEqual(report.fileCount, 2)
        XCTAssertEqual(
            Set(report.allFiles.map(\.id)).count, 2,
            "重复文件也要有唯一 id，列表才不会撞"
        )
        let kinds = Dictionary(
            uniqueKeysWithValues: report.warnings.map {
                ($0.kind, $0.count)
            }
        )
        XCTAssertEqual(kinds[.skippedMalformedEntry], 2)
        XCTAssertEqual(kinds[.duplicateFile], 1)
    }

    func testTotalsDifferFromFileSumIsSurfaced() throws {
        let json = """
        {"coveredLines": 100, "executableLines": 100,
         "targets": [{"name": "T",
           "coveredLines": 100, "executableLines": 100,
           "files": [{"name": "A.swift", "path": "A.swift",
             "coveredLines": 1, "executableLines": 2}]}]}
        """
        let report = try MXCoverageParser.parse(text: json)
        XCTAssertTrue(report.totalsDifferFromFileSum)
        XCTAssertEqual(report.summedFileCoveredLines, 1)
        XCTAssertTrue(
            report.textReport(chinese: true).contains("不一致")
        )
        XCTAssertTrue(
            report.markdownReport(chinese: false)
                .contains("differ from the file sum")
        )
    }

    func testBOMAndStringNumbers() throws {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("""
        {"files": [{"name": "A.swift", "path": "A.swift",
          "coveredLines": "3", "executableLines": "4"}]}
        """.utf8))
        let report = try MXCoverageParser.parse(data: data)
        XCTAssertEqual(report.percentText, "75.0%")
    }

    // MARK: - 错误处理

    func testErrors() {
        XCTAssertThrowsError(
            try MXCoverageParser.parse(text: "")
        ) { error in
            XCTAssertEqual(error as? MXCoverageError, .emptyData)
        }
        XCTAssertThrowsError(
            try MXCoverageParser.parse(text: "  \n ")
        ) { error in
            XCTAssertEqual(error as? MXCoverageError, .emptyData)
        }
        XCTAssertThrowsError(
            try MXCoverageParser.parse(text: "{not json")
        ) { error in
            guard case .invalidJSON = error as? MXCoverageError else {
                return XCTFail("应为 invalidJSON，实际 \(error)")
            }
        }
        XCTAssertThrowsError(
            try MXCoverageParser.parse(text: #"{"hello": 1}"#)
        ) { error in
            XCTAssertEqual(
                error as? MXCoverageError, .unrecognizedFormat
            )
        }
        XCTAssertThrowsError(
            try MXCoverageParser.parse(text: #"{"targets": []}"#)
        ) { error in
            XCTAssertEqual(
                error as? MXCoverageError, .noCoverageData
            )
        }
        XCTAssertThrowsError(
            try MXCoverageParser.parse(
                text: #"{"targets": [{"name": "T", "files": []}]}"#
            )
        ) { error in
            XCTAssertEqual(
                error as? MXCoverageError, .noCoverageData
            )
        }
        // 错误文案双语且给出出路（--summary-only）。
        let tooLarge = MXCoverageError.fileTooLarge(
            bytes: 100 * 1024 * 1024,
            limit: MXCoverageParser.maximumBytes
        )
        XCTAssertTrue(
            tooLarge.message(chinese: true).contains("--summary-only")
        )
        XCTAssertTrue(
            tooLarge.message(chinese: false).contains("--summary-only")
        )
        XCTAssertTrue(
            MXCoverageError.unrecognizedFormat
                .message(chinese: true).contains("xccov")
        )
    }

    // MARK: - 导出

    func testMarkdownAndCSVExport() throws {
        let report = try parseXccov()
        let markdown = report.markdownReport(chinese: true)
        XCTAssertTrue(markdown.contains("# 代码覆盖率报告"))
        XCTAssertTrue(markdown.contains("**63.6%**"))
        XCTAssertTrue(markdown.contains("## 低覆盖文件（<80.0%）"))
        XCTAssertTrue(markdown.contains("Foo.swift"))
        XCTAssertTrue(markdown.contains("bar()"))
        XCTAssertTrue(markdown.contains("DerivedData"))
        let english = report.markdownReport(chinese: false)
        XCTAssertTrue(english.contains("# Code Coverage Report"))
        XCTAssertTrue(english.contains("Low-coverage files"))

        let csv = report.csvReport(chinese: false)
        let csvLines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(csvLines.count, 4)
        XCTAssertTrue(csvLines[0].hasPrefix("target,file,path,"))
        // 覆盖率升序：Foo 在最前，百分数为纯数字。
        XCTAssertTrue(csvLines[1].contains("Foo.swift"))
        XCTAssertTrue(csvLines[1].contains(",50.0,"))
        XCTAssertTrue(csv.hasSuffix("\n"))

        let functionCSV = report.functionCSVReport(chinese: true)
        let functionLines = functionCSV
            .split(separator: "\n").map(String.init)
        XCTAssertEqual(functionLines.count, 4)
        XCTAssertTrue(functionLines[0].contains("函数"))
        XCTAssertTrue(functionLines[1].contains("bar()"))

        let text = report.textReport(chinese: true)
        XCTAssertTrue(text.contains("非本机生成"))
        XCTAssertTrue(text.contains("低覆盖文件"))
    }

    func testExportEscaping() throws {
        let json = """
        {"targets": [{"name": "T, \\"quoted\\"", "files": [{
          "name": "A|B.swift",
          "path": "Sources/A,B|A.swift",
          "coveredLines": 1,
          "executableLines": 4,
          "functions": [{
            "name": "f(a, \\"b\\")",
            "lineNumber": 1,
            "executionCount": 0,
            "coveredLines": 0,
            "executableLines": 4
          }]
        }]}]}
        """
        let report = try MXCoverageParser.parse(text: json)
        let markdown = report.markdownReport(chinese: true)
        XCTAssertTrue(markdown.contains("A\\|B.swift")
            || markdown.contains("Sources/A,B\\|A.swift"))
        XCTAssertFalse(markdown.contains("| A|B"))
        let csv = report.csvReport(chinese: false)
        XCTAssertTrue(csv.contains("\"T, \"\"quoted\"\"\""))
        XCTAssertTrue(csv.contains("\"Sources/A,B|A.swift\""))
        let functionCSV = report.functionCSVReport(chinese: false)
        XCTAssertTrue(functionCSV.contains("\"f(a, \"\"b\"\")\""))
    }

    func testMarkdownFunctionTruncationIsStated() {
        let functions = (0..<55).map { index in
            MXCoverageFunction(
                name: "f\(index)()",
                filePath: "A.swift",
                executionCount: 0,
                coveredLines: 0,
                executableLines: 10
            )
        }
        let file = MXCoverageFile(
            name: "A.swift", path: "A.swift",
            coveredLines: 0, executableLines: 550,
            functions: functions
        )
        var report = MXCoverageReport(sourceKind: .xccov)
        report.targets = [MXCoverageTarget(
            name: "T", coveredLines: 0, executableLines: 550,
            files: [file]
        )]
        report.coveredLines = 0
        report.executableLines = 550
        report.lineCoverage = 0
        let markdown = report.markdownReport(chinese: true)
        XCTAssertTrue(markdown.contains("仅列最差 50 个，共 55 个"))
        // 函数 CSV 不截断：表头 + 55 行。
        let csvLines = report.functionCSVReport(chinese: true)
            .split(separator: "\n")
        XCTAssertEqual(csvLines.count, 56)
    }

    // MARK: - 格式化 / 分档 / 双语文案

    func testFormatAndBandBoundaries() {
        XCTAssertEqual(MXCoverageFormat.clampCoverage(25), 0.25)
        XCTAssertEqual(MXCoverageFormat.clampCoverage(150), 1)
        XCTAssertEqual(MXCoverageFormat.clampCoverage(-1), 0)
        XCTAssertEqual(MXCoverageFormat.clampCoverage(.nan), 0)
        XCTAssertEqual(MXCoverageFormat.percentText(0.429), "42.9%")
        XCTAssertEqual(MXCoverageFormat.percentNumber(1), "100.0")

        func band(_ coverage: Double) -> MXCoverageBand {
            MXCoverageFormat.band(
                coverage: coverage, executableLines: 10,
                hasLineCounts: true
            )
        }
        XCTAssertEqual(band(0), .zero)
        XCTAssertEqual(band(0.49), .low)
        XCTAssertEqual(band(0.5), .fair)
        XCTAssertEqual(band(0.79), .fair)
        XCTAssertEqual(band(0.8), .good)
        XCTAssertEqual(band(0.89), .good)
        XCTAssertEqual(band(0.9), .excellent)
        XCTAssertEqual(
            MXCoverageFormat.band(
                coverage: 0, executableLines: 0, hasLineCounts: true
            ),
            .noExecutableLines
        )
    }

    func testBilingualTitlesAndCommands() {
        XCTAssertEqual(
            MXCoverageSourceKind.xccov.title(chinese: true),
            "xccov (Xcode)"
        )
        XCTAssertTrue(
            MXCoverageSourceKind.genericFiles
                .title(chinese: true).contains("通用")
        )
        XCTAssertTrue(
            MXCoverageSourceKind.xccov.exportCommand
                .contains("xcrun xccov view --report --json")
        )
        XCTAssertTrue(
            MXCoverageSourceKind.llvm.exportCommand
                .contains("llvm-cov export")
        )
        XCTAssertEqual(
            MXCoverageBand.excellent.title(chinese: true),
            "优（≥90%）"
        )
        XCTAssertEqual(
            MXCoverageFileSort.coverageAscending
                .title(chinese: false),
            "Coverage ↑"
        )
        XCTAssertFalse(
            MXCoverageWarningKind.skippedMalformedEntry
                .message(chinese: false, count: 2).isEmpty
        )
    }

    func testManualModelDefaults() {
        let file = MXCoverageFile(
            name: "A.swift", coveredLines: 1, executableLines: 4
        )
        XCTAssertEqual(file.path, "A.swift")
        XCTAssertEqual(file.lineCoverage, 0.25, accuracy: 0.0001)
        XCTAssertNil(file.functionCoverage)
        XCTAssertNil(file.totalFunctionCount)
        let function = MXCoverageFunction(
            name: "f()", executionCount: 0
        )
        XCTAssertEqual(function.lineCoverage, 0)
        XCTAssertTrue(function.isUncovered)
        let metric = MXCoverageMetric(count: 0, covered: 0)
        XCTAssertEqual(metric.coverage, 1)
    }
}

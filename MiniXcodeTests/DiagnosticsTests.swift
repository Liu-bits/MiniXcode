import XCTest
@testable import MiniXcode

/// Necessary functional tests: test discovery from source, XCTest /
/// Swift Testing log parsing, performance sampling math + persistence,
/// and .ips / legacy .crash parsing + import store.
final class DiagnosticsTests: XCTestCase {

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - 测试发现

    func testDiscoveryFindsXCTestAndSwiftTesting() {
        let files = [
            ProjectFile(relativePath: "Tests/CalcTests.swift", content: """
            import XCTest

            final class CalcTests: XCTestCase {
                func testAdd() {
                    XCTAssertEqual(1 + 1, 2)
                }
                func testAsyncFetch() async throws {}
                func helperNotATest() {}
                // func testCommentedOut() {}
                let fake = "func testInString() {}"
            }

            extension CalcTests {
                func testFromExtension() {}
            }

            class BaseTests: XCTestCase {}
            final class ChildTests: BaseTests {
                func testInheritedSuite() {}
            }

            struct PlainStruct {
                func testNotInXCTestCase() {}
            }
            """),
            ProjectFile(relativePath: "Tests/ModernTests.swift", content: """
            import Testing

            struct ModernTests {
                @Test func additionWorks() {}
                @Test("带名字") func namedTest() async {}
            }

            @Test func topLevelTest() {}
            """),
            ProjectFile(relativePath: "ContentView.swift", content: """
            import SwiftUI
            struct ContentView: View { var body: some View { Text("hi") } }
            """),
        ]

        let discovered = TestDiscovery.discover(in: files)
        let ids = Set(discovered.map(\.id))
        XCTAssertEqual(ids, [
            "CalcTests/testAdd",
            "CalcTests/testAsyncFetch",
            "CalcTests/testFromExtension",
            "ChildTests/testInheritedSuite",
            "ModernTests/additionWorks",
            "ModernTests/namedTest",
            "ModernTests/topLevelTest",
        ])
        let add = discovered.first { $0.name == "testAdd" }
        XCTAssertEqual(add?.filePath, "Tests/CalcTests.swift")
        XCTAssertEqual(add?.line, 4)
        XCTAssertEqual(add?.framework, .xctest)
        XCTAssertEqual(
            discovered.first { $0.name == "additionWorks" }?.framework,
            .swiftTesting
        )
    }

    func testTemplateFileIsDiscoverable() {
        let path = TestTemplateFactory.testFilePath(projectName: "My Cool App")
        XCTAssertEqual(path, "Tests/MyCoolAppTests.swift")
        let content = TestTemplateFactory.makeTestFileContent(
            projectName: "My Cool App"
        )
        let discovered = TestDiscovery.discover(in: [
            ProjectFile(relativePath: path, content: content),
        ])
        XCTAssertEqual(Set(discovered.map(\.id)), [
            "MyCoolAppTests/testExample",
            "MyCoolAppTests/testStringIsNotEmpty",
        ])
    }

    // MARK: - 测试日志解析

    func testParseXCTestLog() {
        let log = """
        Test Suite 'All tests' started at 2026-12-28 20:00:00.000.
        Test Case '-[DemoTests.CalcTests testAdd]' started.
        Test Case '-[DemoTests.CalcTests testAdd]' passed (0.123 seconds).
        /Users/dev/Demo/Tests/CalcTests.swift:42: error: -[CalcTests testDivide] : XCTAssertEqual failed: ("1") is not equal to ("2")
        Test Case '-[DemoTests.CalcTests testDivide]' failed (0.045 seconds).
        Test Case 'CalcTests.testSkippedOne' skipped (0.001 seconds).
        Test Suite 'CalcTests' failed at 2026-12-28 20:00:01.000.
        \t Executed 3 tests, with 1 failure (0 unexpected) in 0.169 (0.200) seconds
        """
        let parsed = TestLogParser.parse(log)
        XCTAssertEqual(parsed.reportedExecutedCount, 3)
        XCTAssertEqual(parsed.results.count, 3)

        let summary = TestRunSummary(results: parsed.results)
        XCTAssertEqual(summary.passedCount, 1)
        XCTAssertEqual(summary.failedCount, 1)
        XCTAssertEqual(summary.skippedCount, 1)
        XCTAssertEqual(summary.totalDurationSeconds, 0.169, accuracy: 0.0001)

        let failed = parsed.results.first { $0.outcome == .failed }
        XCTAssertEqual(failed?.id, "CalcTests/testDivide")
        XCTAssertEqual(failed?.failureLine, 42)
        XCTAssertEqual(
            failed?.failureFilePath,
            "/Users/dev/Demo/Tests/CalcTests.swift"
        )
        XCTAssertTrue(
            failed?.failureMessage?.contains("XCTAssertEqual failed") ?? false
        )
    }

    func testParseTruncatedLogKeepsFailureOnly() {
        // 日志被截断：只有断言失败行，没有结果行，也不能丢。
        let log = "/tmp/AppTests.swift:7: error: -[AppTests testBoom] : failed - boom"
        let parsed = TestLogParser.parse(log)
        XCTAssertEqual(parsed.results.count, 1)
        XCTAssertEqual(parsed.results.first?.outcome, .failed)
        XCTAssertEqual(parsed.results.first?.failureLine, 7)
    }

    func testParseSwiftTestingLog() {
        let log = """
        ◇ Test run started.
        ◇ Suite "ModernTests" started.
        ✔ Test additionWorks() passed after 0.001 seconds.
        ✘ Test divisionWorks() recorded an issue at ModernTests.swift:12:3: Expectation failed: (1 / 0) == 0
        ✘ Test divisionWorks() failed after 0.002 seconds with 1 issue.
        ✘ Suite "ModernTests" failed after 0.003 seconds with 1 issue.
        """
        let parsed = TestLogParser.parse(log)
        XCTAssertEqual(parsed.results.count, 2)
        let passed = parsed.results.first { $0.outcome == .passed }
        XCTAssertEqual(passed?.id, "ModernTests/additionWorks")
        XCTAssertEqual(passed?.durationSeconds ?? 0, 0.001, accuracy: 0.0001)
        let failed = parsed.results.first { $0.outcome == .failed }
        XCTAssertEqual(failed?.id, "ModernTests/divisionWorks")
        XCTAssertEqual(failed?.failureLine, 12)
        XCTAssertTrue(
            failed?.failureMessage?.contains("Expectation failed") ?? false
        )
    }

    func testParseGarbageReturnsEmpty() {
        XCTAssertTrue(TestLogParser.parse("hello world\nnothing here").results.isEmpty)
        XCTAssertTrue(TestLogParser.parse("").results.isEmpty)
    }

    func testCoordinatorImportSelectionAndPersistence() throws {
        let root = try temporaryDirectory()
        let coordinator = TestRunCoordinator(rootURL: root)
        let project = MiniXcodeProject(
            name: "Demo",
            bundleIdentifier: "com.example.demo",
            template: .swiftUIApp,
            files: [
                ProjectFile(
                    relativePath: "Tests/DemoTests.swift",
                    content: TestTemplateFactory.makeTestFileContent(
                        projectName: "Demo"
                    )
                ),
            ]
        )
        coordinator.refreshDiscovery(project: project)
        XCTAssertEqual(coordinator.discovered.count, 2)
        XCTAssertEqual(coordinator.selectedTests.count, 2)
        coordinator.setSelected(coordinator.discovered[0], selected: false)
        XCTAssertEqual(coordinator.selectedTests.count, 1)
        coordinator.selectAll()
        XCTAssertEqual(coordinator.selectedTests.count, 2)

        // 垃圾文本不覆盖、返回 nil。
        XCTAssertNil(coordinator.importLog("no results", projectName: "Demo"))
        XCTAssertNil(coordinator.lastRecord)

        let record = coordinator.importLog(
            "Test Case '-[DemoTests testExample]' passed (0.010 seconds).",
            projectName: "Demo"
        )
        XCTAssertEqual(record?.summary.passedCount, 1)
        XCTAssertEqual(
            coordinator.result(for: coordinator.discovered[0])?.outcome,
            .passed
        )

        // 新实例从磁盘恢复记录。
        let restored = TestRunCoordinator(rootURL: root)
        XCTAssertEqual(restored.lastRecord?.summary.passedCount, 1)
        restored.clearRecord()
        XCTAssertNil(TestRunCoordinator(rootURL: root).lastRecord)
    }

    // MARK: - 性能日志

    func testPerformanceSamplingMathAndStats() throws {
        let root = try temporaryDirectory()
        let monitor = PerformanceMonitor(
            rootURL: root,
            readingProvider: {
                PerformanceReading(
                    residentMemoryBytes: 100,
                    cpuTimeSeconds: 0,
                    thermalState: "nominal",
                    isLowPowerMode: false,
                    freeDiskBytes: 1000
                )
            }
        )
        let start = Date(timeIntervalSince1970: 1_000)
        monitor.startRecording(label: "测试记录", now: start)
        // 首个采样点无前值，CPU 为 nil；之后 1 秒墙钟烧 0.5 秒 CPU = 50%。
        monitor.appendSample(
            reading: PerformanceReading(
                residentMemoryBytes: 300,
                cpuTimeSeconds: 0.5,
                thermalState: "fair",
                isLowPowerMode: true,
                freeDiskBytes: 900
            ),
            at: start.addingTimeInterval(1)
        )
        monitor.appendSample(
            reading: PerformanceReading(
                residentMemoryBytes: 200,
                cpuTimeSeconds: 0.75,
                thermalState: "serious",
                isLowPowerMode: true,
                freeDiskBytes: 800
            ),
            at: start.addingTimeInterval(2)
        )
        let session = monitor.stopRecording(now: start.addingTimeInterval(2))
        let unwrapped = try XCTUnwrap(session)
        XCTAssertEqual(unwrapped.samples.count, 3)
        XCTAssertNil(unwrapped.samples[0].cpuPercent)
        XCTAssertEqual(unwrapped.samples[1].cpuPercent ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(unwrapped.samples[2].cpuPercent ?? 0, 25, accuracy: 0.001)
        XCTAssertEqual(unwrapped.peakMemoryBytes, 300)
        XCTAssertEqual(unwrapped.averageMemoryBytes, 200)
        XCTAssertEqual(unwrapped.averageCPUPercent ?? 0, 37.5, accuracy: 0.001)
        XCTAssertEqual(unwrapped.worstThermalState, "serious")
        XCTAssertEqual(unwrapped.durationSeconds, 2, accuracy: 0.001)
        XCTAssertTrue(
            PerformanceMonitor.plainTextReport(for: unwrapped)
                .contains("测试记录")
        )

        // 历史落盘并可恢复、删除。
        let restored = PerformanceMonitor(rootURL: root)
        XCTAssertEqual(restored.sessions.count, 1)
        XCTAssertEqual(restored.sessions.first?.label, "测试记录")
        restored.deleteSession(id: unwrapped.id)
        XCTAssertTrue(PerformanceMonitor(rootURL: root).sessions.isEmpty)
    }

    func testPerformanceSamplerReadsRealProcess() {
        // 真读数冒烟：本进程常驻内存与累计 CPU 必然大于 0。
        let memory = PerformanceSampler.residentMemoryBytes()
        XCTAssertNotNil(memory)
        XCTAssertGreaterThan(memory ?? 0, 0)
        XCTAssertGreaterThan(PerformanceSampler.cpuTimeSeconds() ?? 0, 0)
        XCTAssertFalse(
            PerformanceSampler.thermalStateName(.nominal).isEmpty
        )
    }

    // MARK: - 崩溃日志

    private var ipsFixture: String {
        """
        {"app_name":"MyApp","bundleID":"com.example.myapp","app_version":"1.2 (34)","os_version":"iPhone OS 26.0 (23A100)","timestamp":"2026-12-28 20:00:00.00 +0800","bug_type":"309"}
        {
          "procName": "MyApp",
          "bundleInfo": {"CFBundleIdentifier": "com.example.myapp", "CFBundleShortVersionString": "1.2", "CFBundleVersion": "34"},
          "osVersion": {"train": "iPhone OS 26.0", "build": "23A100"},
          "modelCode": "iPhone14,5",
          "captureTime": "2026-12-28 20:00:00.00 +0800",
          "exception": {"type": "EXC_BAD_ACCESS", "signal": "SIGSEGV", "codes": "KERN_INVALID_ADDRESS at 0x0000000000000000"},
          "termination": {"namespace": "SIGNAL", "code": 11, "indicator": "Segmentation fault: 11"},
          "faultingThread": 0,
          "threads": [
            {"name": "com.apple.main-thread", "frames": [
              {"imageIndex": 0, "imageOffset": 12345, "symbol": "ContentView.body.getter", "symbolLocation": 67},
              {"imageIndex": 1, "imageOffset": 6789, "symbol": "UIApplicationMain", "symbolLocation": 123}
            ]},
            {"frames": [{"imageIndex": 1, "imageOffset": 1}]}
          ],
          "usedImages": [
            {"name": "MyApp", "path": "/private/var/containers/Bundle/Application/ABC/MyApp.app/MyApp"},
            {"name": "UIKitCore", "path": "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore"}
          ]
        }
        """
    }

    func testParseIPS() throws {
        let report = try XCTUnwrap(
            CrashLogParser.parse(text: ipsFixture, fileName: "MyApp-2026.ips")
        )
        XCTAssertEqual(report.processName, "MyApp")
        XCTAssertEqual(report.bundleIdentifier, "com.example.myapp")
        XCTAssertEqual(report.appVersion, "1.2 (34)")
        XCTAssertEqual(report.osVersion, "iPhone OS 26.0 (23A100)")
        XCTAssertEqual(report.deviceModel, "iPhone14,5")
        XCTAssertEqual(report.exceptionType, "EXC_BAD_ACCESS (SIGSEGV)")
        XCTAssertTrue(report.exceptionCodes?.contains("KERN_INVALID_ADDRESS") ?? false)
        XCTAssertTrue(report.terminationReason?.contains("SIGNAL") ?? false)
        XCTAssertEqual(report.crashedThreadName, "com.apple.main-thread")
        XCTAssertNotNil(report.crashedAt)
        XCTAssertEqual(report.frames.count, 2)
        XCTAssertEqual(report.appFrames.count, 1)
        XCTAssertEqual(report.appFrames.first?.symbol, "ContentView.body.getter")
        XCTAssertEqual(report.appFrames.first?.symbolOffset, "67")
        XCTAssertFalse(report.frames[1].isAppFrame)
        XCTAssertTrue(report.summaryText.contains("EXC_BAD_ACCESS"))
    }

    func testParseLegacyCrash() throws {
        let text = """
        Process:               MyApp [1234]
        Identifier:            com.example.myapp
        Version:               1.2 (34)
        OS Version:            iPhone OS 17.4 (21E219)
        Date/Time:             2026-12-28 20:00:00.123 +0800
        Exception Type:        EXC_CRASH (SIGABRT)
        Exception Codes:       0x0000000000000000, 0x0000000000000000
        Termination Reason:    SIGNAL 6 Abort trap: 6
        Crashed Thread:        0  Dispatch queue: com.apple.main-thread

        Thread 0 Crashed:: Dispatch queue: com.apple.main-thread
        0   MyApp                   0x0000000102ab3c40 ContentView.body.getter + 67
        1   libsystem_kernel.dylib  0x00000001a2b3c4d5 __pthread_kill + 8

        Thread 1:
        0   libsystem_pthread.dylib 0x00000001a2b3c4d6 start_wqthread + 1
        """
        let report = try XCTUnwrap(
            CrashLogParser.parse(text: text, fileName: "MyApp.crash")
        )
        XCTAssertEqual(report.processName, "MyApp")
        XCTAssertEqual(report.bundleIdentifier, "com.example.myapp")
        XCTAssertEqual(report.exceptionType, "EXC_CRASH (SIGABRT)")
        XCTAssertEqual(report.frames.count, 2)
        XCTAssertEqual(report.appFrames.count, 1)
        XCTAssertEqual(report.appFrames.first?.symbol, "ContentView.body.getter")
        XCTAssertEqual(report.appFrames.first?.symbolOffset, "67")
        XCTAssertEqual(report.appFrames.first?.address, "0x0000000102ab3c40")
        XCTAssertNotNil(report.crashedAt)
    }

    func testParseGarbageCrashReturnsNil() {
        XCTAssertNil(CrashLogParser.parse(text: "not a crash log", fileName: "x.txt"))
        XCTAssertNil(CrashLogParser.parse(text: "", fileName: "x.ips"))
    }

    func testCrashLogStoreImportDeleteAndDuplicates() throws {
        let directory = try temporaryDirectory()
        let store = CrashLogStore(directoryURL: directory)
        XCTAssertTrue(store.reports.isEmpty)

        let first = try store.importReport(
            text: ipsFixture, preferredFileName: "MyApp.ips"
        )
        XCTAssertEqual(store.reports.count, 1)
        XCTAssertEqual(first.processName, "MyApp")

        // 同名导入不覆盖，自动加后缀。
        let second = try store.importReport(
            text: ipsFixture, preferredFileName: "MyApp.ips"
        )
        XCTAssertEqual(store.reports.count, 2)
        XCTAssertNotEqual(first.fileName, second.fileName)

        // 认不出的文本报错且不落盘。
        XCTAssertThrowsError(
            try store.importReport(text: "garbage", preferredFileName: "bad.ips")
        )
        XCTAssertEqual(store.reports.count, 2)

        // 新实例从目录恢复。
        let restored = CrashLogStore(directoryURL: directory)
        XCTAssertEqual(restored.reports.count, 2)
        XCTAssertEqual(restored.unparseableFileCount, 0)

        try restored.delete(first)
        XCTAssertEqual(restored.reports.count, 1)
        XCTAssertEqual(
            CrashLogStore(directoryURL: directory).reports.count, 1
        )
    }
}

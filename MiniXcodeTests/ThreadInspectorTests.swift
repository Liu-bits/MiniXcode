import XCTest
@testable import MiniXcode

/// 线程检查器提示测试：作用域上下文判定（主线程/后台/actor/
/// nonisolated/未知）、主队列 sync 死锁、后台改 UI 与
/// @Published/@State、阻塞主线程/协作池、持锁跨 await、
/// 全局可变状态、@unchecked Sendable、assumeIsolated、
/// detached/裸 Thread、注释字符串不误报、形态清单计数，
/// 以及命令面板与帮助登记。全部走 MXThreadInspector 纯逻辑。
final class ThreadInspectorTests: XCTestCase {

    private func analyze(
        _ source: String, path: String = "A.swift"
    ) -> MXThreadInspectorReport {
        MXThreadInspector.analyze(files: [
            ProjectFileSnapshot(path: path, content: source)
        ])
    }

    private func findings(
        _ report: MXThreadInspectorReport, _ kind: MXThreadFindingKind
    ) -> [MXThreadFinding] {
        report.findings.filter { $0.kind == kind }
    }

    // MARK: - 主队列 sync

    func testMainQueueSyncOnMainWarnsBackgroundSilent() {
        let report = analyze("""
        @MainActor func load() {
            DispatchQueue.main.sync { }
        }
        func background() {
            DispatchQueue.global().async {
                DispatchQueue.main.sync { }
            }
        }
        func unknown() {
            DispatchQueue.main.sync { }
        }
        """)
        let syncs = findings(report, .mainQueueSync)
        XCTAssertEqual(syncs.count, 2)
        XCTAssertEqual(syncs.first?.severity, .warning)
        XCTAssertEqual(syncs.first?.confidence, .likely)
        XCTAssertEqual(syncs.first?.context, .main)
        XCTAssertEqual(syncs.last?.severity, .info)
        XCTAssertEqual(syncs.last?.context, .unknown)
    }

    // MARK: - 后台改 UI / @Published

    func testUIOffMainOnlyInBackground() {
        let report = analyze("""
        class VC: UIViewController {
            func load() {
                DispatchQueue.global().async {
                    self.label.text = "x"
                    self.view.addSubview(self.label)
                }
                DispatchQueue.main.async {
                    self.label.text = "y"
                }
            }
        }
        """)
        let ui = findings(report, .uiOffMain)
        XCTAssertEqual(ui.count, 2)
        XCTAssertTrue(ui.allSatisfy { $0.context == .background })
        XCTAssertTrue(ui.allSatisfy { $0.severity == .warning })
    }

    func testPublishedOffMainAndDeclarationNotCounted() {
        let report = analyze("""
        @MainActor class Store: ObservableObject {
            @Published var count = 0
            func inc() { count += 1 }
        }
        class VM: ObservableObject {
            @Published var name = ""
            func load() {
                Task.detached { self.name = "x" }
                DispatchQueue.main.async { self.name = "y" }
            }
        }
        """)
        let published = findings(report, .publishedOffMain)
        XCTAssertEqual(published.count, 1)
        XCTAssertEqual(published.first?.subject, "name =")
        XCTAssertEqual(published.first?.context, .background)
        XCTAssertEqual(report.siteCount(.published), 2)
        XCTAssertEqual(findings(report, .detachedTask).count, 1)
    }

    func testTaskInheritsMainActorAndActorIsOffMain() {
        let report = analyze("""
        @MainActor class VM: ObservableObject {
            @Published var count = 0
            func load() { Task { count += 1 } }
        }
        actor Worker {
            func load() { label.text = "x" }
        }
        struct ContentView: View {
            @State var title = ""
            func load() {
                DispatchQueue.global().async { title = "x" }
            }
        }
        """)
        XCTAssertEqual(findings(report, .publishedOffMain).count, 1)
        XCTAssertEqual(
            findings(report, .publishedOffMain).first?.subject,
            "title ="
        )
        let ui = findings(report, .uiOffMain)
        XCTAssertEqual(ui.count, 1)
        XCTAssertEqual(ui.first?.context, .actor)
        XCTAssertEqual(report.siteCount(.mainActor), 1)
        XCTAssertEqual(report.siteCount(.actor), 1)
        XCTAssertEqual(report.siteCount(.task), 1)
        XCTAssertEqual(report.siteCount(.state), 1)
    }

    func testExtensionInheritsIsolationAndNonisolatedIsInfo() {
        let report = analyze("""
        @MainActor class VM: ObservableObject {
            @Published var count = 0
        }
        extension VM {
            func load() { count += 1 }
        }
        class Service {
            nonisolated func load() { label.text = "x" }
        }
        """)
        XCTAssertTrue(findings(report, .publishedOffMain).isEmpty)
        let ui = findings(report, .uiOffMain)
        XCTAssertEqual(ui.count, 1)
        XCTAssertEqual(ui.first?.severity, .info)
        XCTAssertEqual(ui.first?.context, .nonisolated)
    }

    func testURLSessionCompletionIsBackgroundUnknownClosureSilent() {
        let report = analyze("""
        class VC: UIViewController {
            func load() {
                URLSession.shared.dataTask(with: url) { _, _, _ in
                    self.label.text = "x"
                }.resume()
                mystery {
                    self.label.text = "y"
                }
            }
        }
        """)
        XCTAssertEqual(findings(report, .uiOffMain).count, 1)
    }

    // MARK: - 阻塞

    func testBlockingMainAsyncAndBackground() {
        let report = analyze("""
        @MainActor func freeze() {
            Thread.sleep(forTimeInterval: 1)
        }
        func work() async {
            Thread.sleep(forTimeInterval: 1)
        }
        func background() {
            DispatchQueue.global().async {
                Thread.sleep(forTimeInterval: 1)
            }
        }
        func unknown() {
            Thread.sleep(forTimeInterval: 1)
        }
        """)
        let main = findings(report, .blockingMain)
        XCTAssertEqual(main.count, 2)
        XCTAssertEqual(main.first?.severity, .warning)
        XCTAssertEqual(main.first?.context, .main)
        XCTAssertEqual(main.last?.severity, .info)
        let async = findings(report, .blockingAsync)
        XCTAssertEqual(async.count, 1)
    }

    func testSemaphoreWaitInAsyncAndMain() {
        let report = analyze("""
        let sema = DispatchSemaphore(value: 0)
        func waitAsync() async { sema.wait() }
        @MainActor func waitMain() { sema.wait() }
        """)
        XCTAssertEqual(findings(report, .blockingAsync).count, 1)
        let main = findings(report, .blockingMain)
        XCTAssertEqual(main.count, 1)
        XCTAssertEqual(main.first?.severity, .warning)
        XCTAssertEqual(report.siteCount(.semaphore), 1)
    }

    func testLockAcrossAwait() {
        let report = analyze("""
        class Box {
            let lock = NSLock()
            func load() async {
                lock.lock()
                await fetch()
                lock.unlock()
            }
            func safe() async {
                lock.lock()
                lock.unlock()
                await fetch()
            }
        }
        """)
        let held = findings(report, .lockAcrossAwait)
        XCTAssertEqual(held.count, 1)
        XCTAssertEqual(held.first?.subject, "lock.lock()")
        XCTAssertEqual(report.siteCount(.lock), 1)
    }

    // MARK: - 全局状态 / Sendable

    func testGlobalMutableState() {
        let report = analyze("""
        var counter = 0
        @MainActor var mainCounter = 0
        nonisolated(unsafe) var legacy = 0
        class Config {
            static var sharedCount = 0
            static let name = "x"
            static var computed: Int { 42 }
        }
        @MainActor class MainConfig {
            static var count = 0
        }
        actor Store {
            static var count = 0
        }
        """)
        let globals = findings(report, .globalMutableState)
        XCTAssertEqual(globals.count, 3)
        XCTAssertTrue(globals.contains { $0.subject == "var counter" })
        XCTAssertTrue(globals.contains {
            $0.subject == "static var Config.sharedCount"
        })
        XCTAssertTrue(globals.contains {
            $0.subject.contains("nonisolated(unsafe)")
        })
    }

    func testUncheckedSendableNeedsGuard() {
        let report = analyze("""
        final class Cache: @unchecked Sendable {
            var values: [String] = []
        }
        final class LockedCache: @unchecked Sendable {
            private let lock = NSLock()
            var values: [String] = []
        }
        final class Immutable: @unchecked Sendable {
            let value = 1
        }
        """)
        let unchecked = findings(report, .uncheckedSendable)
        XCTAssertEqual(unchecked.count, 1)
        XCTAssertEqual(
            unchecked.first?.subject, "Cache: @unchecked Sendable"
        )
        XCTAssertEqual(unchecked.first?.severity, .warning)
    }

    // MARK: - assumeIsolated / detached / 裸 Thread

    func testAssumeIsolatedDetachedRawThreadGlobalSync() {
        let report = analyze("""
        func background() {
            DispatchQueue.global().async {
                MainActor.assumeIsolated { }
            }
        }
        @MainActor func ok() {
            MainActor.assumeIsolated { }
        }
        func spawn() {
            Task.detached { }
            Thread.detachNewThread { }
            DispatchQueue.global().sync { }
        }
        """)
        let assumed = findings(report, .assumeIsolatedOffMain)
        XCTAssertEqual(assumed.count, 1)
        XCTAssertEqual(assumed.first?.severity, .warning)
        XCTAssertEqual(findings(report, .detachedTask).count, 1)
        XCTAssertEqual(findings(report, .rawThread).count, 1)
        let globalSync = findings(report, .globalQueueSync)
        XCTAssertEqual(globalSync.count, 1)
        XCTAssertEqual(globalSync.first?.severity, .info)
    }

    // MARK: - 注释/字符串与清单

    func testCommentsAndStringsDoNotCount() {
        let report = analyze("""
        @MainActor func load() {
            // DispatchQueue.main.sync { }
            let text = "Task.detached Thread.sleep"
            /* label.text = "x" */
            _ = text
        }
        """)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(report.siteCount(.mainActor), 1)
        XCTAssertEqual(report.siteCount(.detachedTask), 0)
    }

    func testSiteInventoryCounts() {
        let report = analyze("""
        @MainActor class AppModel: ObservableObject {
            @Published var count = 0
        }
        actor Cache { }
        class Service {
            let queue = DispatchQueue(label: "work")
            let lock = NSLock()
            let sema = DispatchSemaphore(value: 0)
            func run() {
                Task { }
                Task.detached { }
                DispatchQueue.main.async { }
                DispatchQueue.global().async { }
            }
        }
        struct ContentView: View {
            @State var flag = false
            var body: some View { Text("hi") }
        }
        """)
        XCTAssertEqual(report.scannedFileCount, 1)
        XCTAssertEqual(report.siteCount(.mainActor), 1)
        XCTAssertEqual(report.siteCount(.actor), 1)
        XCTAssertEqual(report.siteCount(.task), 1)
        XCTAssertEqual(report.siteCount(.detachedTask), 1)
        XCTAssertEqual(report.siteCount(.mainQueue), 1)
        XCTAssertEqual(report.siteCount(.globalQueue), 1)
        XCTAssertEqual(report.siteCount(.customQueue), 1)
        XCTAssertEqual(report.queueCount, 3)
        XCTAssertEqual(report.taskCount, 2)
        XCTAssertEqual(report.siteCount(.lock), 1)
        XCTAssertEqual(report.siteCount(.semaphore), 1)
        XCTAssertEqual(report.siteCount(.published), 1)
        XCTAssertEqual(report.siteCount(.state), 1)
        XCTAssertEqual(report.warningCount, 0)
    }

    func testNonSwiftFilesSkippedAndEmptyReport() {
        let report = MXThreadInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "README.md", content: "Task.detached { }"
            )
        ])
        XCTAssertEqual(report.scannedFileCount, 0)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertTrue(report.sites.isEmpty)
        let text = report.textReport(chinese: true)
        XCTAssertTrue(text.contains("非运行时线程检查器"))
    }

    // MARK: - 报告 / 跳转位置 / 登记

    func testTextReportBilingual() {
        let report = analyze("""
        @MainActor func load() {
            DispatchQueue.main.sync { }
        }
        """)
        let chinese = report.textReport(chinese: true)
        XCTAssertTrue(chinese.contains("线程检查器提示"))
        XCTAssertTrue(chinese.contains("主队列 sync"))
        XCTAssertTrue(chinese.contains("并发形态清单"))
        let english = report.textReport(chinese: false)
        XCTAssertTrue(english.contains("Thread Inspector Hints"))
        XCTAssertTrue(english.contains("Main-Queue sync"))
    }

    func testFindingLocationForJump() {
        let report = MXThreadInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "Sources/A.swift",
                content: "@MainActor func load() {\n"
                    + "    DispatchQueue.main.sync { }\n}"
            )
        ])
        let sync = findings(report, .mainQueueSync).first
        XCTAssertEqual(sync?.filePath, "Sources/A.swift")
        XCTAssertEqual(sync?.line, 2)
        XCTAssertEqual(sync?.locationText, "A.swift:2")
    }

    func testCommandAndHelpRegistration() {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        let results = MXCommandRegistry.search(
            query: "线程检查器", context: context
        )
        XCTAssertTrue(results.contains { $0.id == .openThreadInspector })
        let english = MXCommandRegistry.search(
            query: "thread inspector", context: context
        )
        XCTAssertTrue(english.contains { $0.id == .openThreadInspector })

        var noProject = context
        noProject.hasProject = false
        let command = MXCommandRegistry.command(for: .openThreadInspector)
        XCTAssertEqual(
            command?.unmetRequirement(in: noProject), .project
        )

        let topics = MXHelpGuide.search("线程检查器")
        XCTAssertTrue(topics.contains { $0.id == "diagnostics" })
    }
}

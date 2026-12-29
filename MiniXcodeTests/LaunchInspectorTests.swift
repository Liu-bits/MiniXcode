import XCTest
@testable import MiniXcode

/// 启动性能提示测试：启动路径认定（@main / delegate /
/// 根视图 / 根控制器 / 一层辅助函数 / 构造类型 init）、
/// 同步 IO/阻塞/主队列 sync、延后执行不误报、主队列
/// async 降档、网络/数据库/解码/授权/synchronize、
/// SDK/状态对象/单例/TabView 聚合、过长启动函数、
/// 启动屏与度量、注释字符串不误报、形态清单计数，
/// 以及命令面板与帮助登记。全部走 MXLaunchInspector 纯逻辑。
final class LaunchInspectorTests: XCTestCase {

    private func analyze(
        _ source: String, path: String = "App.swift"
    ) -> MXLaunchInspectorReport {
        MXLaunchInspector.analyze(files: [
            ProjectFileSnapshot(path: path, content: source)
        ])
    }

    private func findings(
        _ report: MXLaunchInspectorReport,
        _ kind: MXLaunchFindingKind
    ) -> [MXLaunchFinding] {
        report.findings.filter { $0.kind == kind }
    }

    // MARK: - 启动路径认定

    func testSyncIOInAppInitAndFakeCodeIgnored() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            init() {
                let data = try? Data(contentsOf: url)
                _ = data
                // Data(contentsOf: fake) 注释里的不算
                let note = "Data(contentsOf: fake)"
                _ = note
            }
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        """)
        let io = findings(report, .synchronousIOInLaunch)
        XCTAssertEqual(io.count, 1)
        XCTAssertEqual(io.first?.severity, .warning)
        XCTAssertEqual(io.first?.confidence, .likely)
        XCTAssertEqual(io.first?.scope, "DemoApp.init")
        XCTAssertEqual(report.entryCount, 1)
        XCTAssertEqual(report.siteCount(.synchronousIO), 1)
        XCTAssertGreaterThanOrEqual(report.siteCount(.entry), 2)
    }

    func testNoEntryNoFindings() {
        let report = analyze("""
        func load() {
            _ = try? Data(contentsOf: url)
            Thread.sleep(forTimeInterval: 1)
        }
        """)
        XCTAssertEqual(report.entryCount, 0)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertTrue(report.sites.isEmpty)
    }

    func testCleanAppNoFindings() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { ContentView() }
            }
        }
        struct ContentView: View {
            var body: some View { Text("hello") }
        }
        """)
        XCTAssertEqual(report.entryCount, 1)
        XCTAssertTrue(report.findings.isEmpty)
    }

    func testHelperOneLevelOnly() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            init() { prepare() }
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        func prepare() {
            _ = try? Data(contentsOf: url)
            deeper()
        }
        func deeper() {
            Thread.sleep(forTimeInterval: 1)
        }
        """)
        let io = findings(report, .synchronousIOInLaunch)
        XCTAssertEqual(io.count, 1)
        XCTAssertEqual(io.first?.confidence, .possible)
        XCTAssertTrue(io.first?.scope.contains("prepare()") ?? false)
        // 只展开一层：deeper 里的阻塞不算启动路径。
        XCTAssertTrue(findings(report, .blockingWaitInLaunch).isEmpty)
    }

    func testConstructedTypeInitExpanded() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            @StateObject var store = Store()
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        class Store: ObservableObject {
            init() { _ = try? Data(contentsOf: url) }
        }
        """)
        let io = findings(report, .synchronousIOInLaunch)
        XCTAssertEqual(io.count, 1)
        XCTAssertEqual(io.first?.confidence, .possible)
        XCTAssertTrue(io.first?.scope.contains("Store.init") ?? false)
        XCTAssertEqual(report.siteCount(.eagerState), 1)

        // 没被启动路径构造的类型，init 里的 IO 不算。
        let untouched = analyze("""
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        class Store: ObservableObject {
            init() { _ = try? Data(contentsOf: url) }
        }
        """)
        XCTAssertTrue(
            findings(untouched, .synchronousIOInLaunch).isEmpty
        )
    }

    func testSceneDelegateRootController() {
        let report = analyze("""
        class SceneDelegate: UIResponder, UIWindowSceneDelegate {
            func scene(
                _ scene: UIScene,
                willConnectTo session: UISceneSession,
                options connectionOptions: UIScene.ConnectionOptions
            ) {
                window?.rootViewController = RootViewController()
            }
        }
        class RootViewController: UIViewController {
            override func viewDidLoad() {
                super.viewDidLoad()
                _ = try? Data(contentsOf: url)
            }
        }
        class OtherViewController: UIViewController {
            override func viewDidLoad() {
                _ = try? Data(contentsOf: url)
            }
        }
        """)
        let io = findings(report, .synchronousIOInLaunch)
        XCTAssertEqual(io.count, 1)
        XCTAssertEqual(io.first?.confidence, .likely)
        XCTAssertEqual(
            io.first?.scope, "RootViewController.viewDidLoad"
        )
        XCTAssertEqual(report.entryCount, 1)
    }

    // MARK: - 延后执行

    func testDeferredWorkNotFlagged() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            init() {
                Task { _ = try? Data(contentsOf: url) }
                DispatchQueue.global().async {
                    Thread.sleep(forTimeInterval: 1)
                }
            }
            var body: some Scene {
                WindowGroup { ContentView() }
            }
        }
        struct ContentView: View {
            var body: some View {
                Text("x").task {
                    _ = try? await URLSession.shared.data(from: url)
                }
            }
        }
        """)
        XCTAssertTrue(
            findings(report, .synchronousIOInLaunch).isEmpty
        )
        XCTAssertTrue(findings(report, .blockingWaitInLaunch).isEmpty)
        XCTAssertTrue(findings(report, .networkInLaunch).isEmpty)
        XCTAssertGreaterThanOrEqual(report.siteCount(.deferred), 3)
    }

    func testMainAsyncDowngraded() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            init() {
                DispatchQueue.main.async {
                    _ = try? Data(contentsOf: url)
                }
            }
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        """)
        let io = findings(report, .synchronousIOInLaunch)
        XCTAssertEqual(io.count, 1)
        XCTAssertEqual(io.first?.severity, .info)
        XCTAssertEqual(io.first?.confidence, .possible)
        XCTAssertTrue(report.sites.contains {
            $0.kind == .deferred
                && $0.subject.contains("main.async")
        })
    }

    // MARK: - 阻塞 / 网络 / 数据库 / 解码 / 授权

    func testDelegateBlockingAndMainSync() {
        let report = analyze("""
        class AppDelegate: NSObject, UIApplicationDelegate {
            func application(
                _ application: UIApplication,
                didFinishLaunchingWithOptions
                    launchOptions: [UIApplication.LaunchOptionsKey: Any]?
            ) -> Bool {
                Thread.sleep(forTimeInterval: 0.5)
                semaphore.wait()
                DispatchQueue.main.sync { }
                return true
            }
        }
        """)
        let blocking = findings(report, .blockingWaitInLaunch)
        XCTAssertEqual(blocking.count, 2)
        XCTAssertTrue(blocking.allSatisfy { $0.severity == .warning })
        let mainSync = findings(report, .mainQueueSyncInLaunch)
        XCTAssertEqual(mainSync.count, 1)
        XCTAssertEqual(mainSync.first?.severity, .warning)
        XCTAssertEqual(report.entryCount, 1)
    }

    func testRootOnAppearNetworkAndNonRootIgnored() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { ContentView() }
            }
        }
        struct ContentView: View {
            var body: some View {
                Text("x").onAppear {
                    URLSession.shared.dataTask(with: url).resume()
                }
            }
        }
        struct SettingsView: View {
            var body: some View {
                Text("y").onAppear {
                    URLSession.shared.dataTask(with: url).resume()
                }
            }
        }
        """)
        let network = findings(report, .networkInLaunch)
        XCTAssertEqual(network.count, 1)
        XCTAssertEqual(network.first?.scope, "ContentView.onAppear")
    }

    func testViewInitHeavyPossible() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        struct RowView: View {
            init() { _ = try? Data(contentsOf: url) }
            var body: some View { Text("row") }
        }
        """)
        let io = findings(report, .synchronousIOInLaunch)
        XCTAssertEqual(io.count, 1)
        XCTAssertEqual(io.first?.confidence, .possible)
        XCTAssertEqual(io.first?.scope, "RowView.init")
    }

    func testDatabaseDecodeAuthAndDefaultsSync() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            init() {
                container.loadPersistentStores { _, _ in }
                _ = try? JSONDecoder().decode(
                    [Int].self, from: data
                )
                center.requestAuthorization(options: []) { _, _ in }
                UserDefaults.standard.synchronize()
            }
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        """)
        XCTAssertEqual(
            findings(report, .databaseLoadInLaunch).count, 1
        )
        XCTAssertEqual(findings(report, .heavyWorkInLaunch).count, 1)
        XCTAssertEqual(
            findings(report, .authorizationPromptInLaunch).count, 1
        )
        XCTAssertEqual(
            findings(report, .defaultsSynchronizeInLaunch).count, 1
        )
        XCTAssertEqual(report.siteCount(.database), 1)
        XCTAssertEqual(report.siteCount(.authorization), 1)
    }

    // MARK: - 聚合提示

    func testSDKAggregateThreshold() {
        let three = analyze("""
        class AppDelegate: NSObject, UIApplicationDelegate {
            func application(
                _ application: UIApplication,
                didFinishLaunchingWithOptions
                    launchOptions: [UIApplication.LaunchOptionsKey: Any]?
            ) -> Bool {
                FirebaseApp.configure()
                SentrySDK.start { _ in }
                Purchases.configure(withAPIKey: key)
                return true
            }
        }
        """)
        let many = findings(three, .manySDKsInLaunch)
        XCTAssertEqual(many.count, 1)
        XCTAssertEqual(many.first?.severity, .warning)
        XCTAssertTrue(many.first?.subject.contains("3") ?? false)
        XCTAssertEqual(three.siteCount(.sdk), 3)

        let two = analyze("""
        class AppDelegate: NSObject, UIApplicationDelegate {
            func application(
                _ application: UIApplication,
                didFinishLaunchingWithOptions
                    launchOptions: [UIApplication.LaunchOptionsKey: Any]?
            ) -> Bool {
                FirebaseApp.configure()
                SentrySDK.start { _ in }
                return true
            }
        }
        """)
        XCTAssertTrue(findings(two, .manySDKsInLaunch).isEmpty)
        XCTAssertEqual(two.siteCount(.sdk), 2)

        // 启动路径外的 SDK 初始化不登记。
        let outside = analyze("""
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        func setupLater() {
            FirebaseApp.configure()
            SentrySDK.start { _ in }
            Purchases.configure(withAPIKey: key)
        }
        """)
        XCTAssertEqual(outside.siteCount(.sdk), 0)
        XCTAssertTrue(findings(outside, .manySDKsInLaunch).isEmpty)
    }

    func testEagerStateAggregate() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            @StateObject var a = AStore()
            @StateObject var b = BStore()
            @StateObject var c = CStore()
            @StateObject var d = DStore()
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        class AStore: ObservableObject {}
        class BStore: ObservableObject {}
        class CStore: ObservableObject {}
        class DStore: ObservableObject {}
        """)
        XCTAssertEqual(
            findings(report, .eagerStateObjects).count, 1
        )
        XCTAssertGreaterThanOrEqual(report.siteCount(.eagerState), 4)

        let three = analyze("""
        @main
        struct DemoApp: App {
            @StateObject var a = AStore()
            @StateObject var b = BStore()
            @StateObject var c = CStore()
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        class AStore: ObservableObject {}
        class BStore: ObservableObject {}
        class CStore: ObservableObject {}
        """)
        XCTAssertTrue(findings(three, .eagerStateObjects).isEmpty)
    }

    func testManySingletons() {
        let report = analyze("""
        class AppDelegate: NSObject, UIApplicationDelegate {
            func application(
                _ application: UIApplication,
                didFinishLaunchingWithOptions
                    launchOptions: [UIApplication.LaunchOptionsKey: Any]?
            ) -> Bool {
                _ = Alpha.shared
                _ = Beta.shared
                _ = Gamma.shared
                _ = Delta.shared
                _ = Epsilon.shared
                return true
            }
        }
        """)
        let many = findings(report, .manySingletonsInLaunch)
        XCTAssertEqual(many.count, 1)
        XCTAssertEqual(many.first?.confidence, .possible)
        XCTAssertTrue(many.first?.subject.contains("5") ?? false)
    }

    func testEagerTabViews() {
        let tabs = (1...5).map {
            "Text(\"p\($0)\").tabItem { Text(\"t\($0)\") }"
        }.joined(separator: "\n                ")
        let report = analyze("""
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { ContentView() }
            }
        }
        struct ContentView: View {
            var body: some View {
                TabView {
                \(tabs)
                }
            }
        }
        """)
        let eager = findings(report, .eagerTabViews)
        XCTAssertEqual(eager.count, 1)
        XCTAssertTrue(eager.first?.subject.contains("5") ?? false)
    }

    func testLargeLaunchFunction() {
        func source(lines: Int) -> String {
            let statements = (1...lines)
                .map { "        _ = \($0)" }
                .joined(separator: "\n")
            return """
            class AppDelegate: NSObject, UIApplicationDelegate {
                func application(
                    _ application: UIApplication,
                    didFinishLaunchingWithOptions
                        launchOptions: [UIApplication.LaunchOptionsKey: Any]?
                ) -> Bool {
            \(statements)
                    return true
                }
            }
            """
        }
        let info = findings(
            analyze(source(lines: 45)), .largeLaunchFunction
        )
        XCTAssertEqual(info.count, 1)
        XCTAssertEqual(info.first?.severity, .info)
        let warning = findings(
            analyze(source(lines: 85)), .largeLaunchFunction
        )
        XCTAssertEqual(warning.count, 1)
        XCTAssertEqual(warning.first?.severity, .warning)
        XCTAssertTrue(findings(
            analyze(source(lines: 10)), .largeLaunchFunction
        ).isEmpty)
    }

    // MARK: - 度量 / 启动屏

    func testMissingMetricsAndSignpostSuppresses() {
        let report = analyze("""
        @main
        struct DemoApp: App {
            init() {
                _ = try? Data(contentsOf: url)
                URLSession.shared.dataTask(with: url).resume()
            }
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        """)
        XCTAssertEqual(
            findings(report, .missingLaunchMetrics).count, 1
        )

        let measured = analyze("""
        @main
        struct DemoApp: App {
            init() {
                os_signpost(.begin, log: log, name: name)
                _ = try? Data(contentsOf: url)
                URLSession.shared.dataTask(with: url).resume()
            }
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        """)
        XCTAssertTrue(
            findings(measured, .missingLaunchMetrics).isEmpty
        )
        XCTAssertGreaterThanOrEqual(measured.siteCount(.metrics), 1)
    }

    func testMissingLaunchScreen() {
        let app = """
        @main
        struct DemoApp: App {
            var body: some Scene {
                WindowGroup { Text("hi") }
            }
        }
        """
        let missing = MXLaunchInspector.analyze(files: [
            ProjectFileSnapshot(path: "App.swift", content: app),
            ProjectFileSnapshot(
                path: "Info.plist",
                content: "<plist><dict></dict></plist>"
            ),
        ])
        XCTAssertEqual(missing.scannedPlistCount, 1)
        XCTAssertEqual(
            findings(missing, .missingLaunchScreen).count, 1
        )

        let present = MXLaunchInspector.analyze(files: [
            ProjectFileSnapshot(path: "App.swift", content: app),
            ProjectFileSnapshot(
                path: "Info.plist",
                content: "<plist><dict><key>UILaunchScreen</key>"
                    + "<dict/></dict></plist>"
            ),
        ])
        XCTAssertTrue(
            findings(present, .missingLaunchScreen).isEmpty
        )
    }

    // MARK: - 报告 / 跳转位置 / 登记

    func testTextReportBilingualAndLocation() {
        let report = MXLaunchInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "Sources/App.swift",
                content: """
                @main
                struct DemoApp: App {
                    init() { _ = try? Data(contentsOf: url) }
                    var body: some Scene {
                        WindowGroup { Text("hi") }
                    }
                }
                """
            )
        ])
        let io = findings(report, .synchronousIOInLaunch).first
        XCTAssertEqual(io?.filePath, "Sources/App.swift")
        XCTAssertEqual(io?.line, 3)
        XCTAssertEqual(io?.locationText, "App.swift:3")

        let chinese = report.textReport(chinese: true)
        XCTAssertTrue(chinese.contains("启动性能提示"))
        XCTAssertTrue(chinese.contains("启动期同步文件 IO"))
        XCTAssertTrue(chinese.contains("启动形态清单"))
        let english = report.textReport(chinese: false)
        XCTAssertTrue(english.contains("Launch Performance Hints"))
        XCTAssertTrue(
            english.contains("Synchronous File IO at Launch")
        )
        XCTAssertTrue(english.contains("Launch Sites"))
    }

    func testCommandAndHelpRegistration() {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        let results = MXCommandRegistry.search(
            query: "启动性能", context: context
        )
        XCTAssertTrue(results.contains { $0.id == .openLaunchInspector })
        let english = MXCommandRegistry.search(
            query: "launch performance", context: context
        )
        XCTAssertTrue(english.contains { $0.id == .openLaunchInspector })

        var noProject = context
        noProject.hasProject = false
        let command = MXCommandRegistry.command(
            for: .openLaunchInspector
        )
        XCTAssertEqual(
            command?.unmetRequirement(in: noProject), .project
        )

        let topics = MXHelpGuide.search("启动性能")
        XCTAssertTrue(topics.contains { $0.id == "diagnostics" })
    }
}

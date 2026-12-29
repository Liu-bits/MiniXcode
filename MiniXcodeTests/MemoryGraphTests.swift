import XCTest
@testable import MiniXcode

/// 内存图 / 引用循环提示测试：静态引用图建边（强/weak/
/// unowned/Observed/static/集合/别名/初始化器推断）、强环
/// 检测与弱边断环、强 delegate、存储闭包捕获 self、Timer/
/// 通知/Combine 滞留形态、注释字符串不误报、同名消歧计数，
/// 以及命令面板与帮助登记。全部走 MXMemoryGraphAnalyzer 纯逻辑。
final class MemoryGraphTests: XCTestCase {

    private func analyze(
        _ source: String, path: String = "A.swift"
    ) -> MXMemoryGraphReport {
        MXMemoryGraphAnalyzer.analyze(files: [
            ProjectFileSnapshot(path: path, content: source)
        ])
    }

    private func analyze(
        files: [(String, String)]
    ) -> MXMemoryGraphReport {
        MXMemoryGraphAnalyzer.analyze(files: files.map {
            ProjectFileSnapshot(path: $0.0, content: $0.1)
        })
    }

    private func findings(
        _ report: MXMemoryGraphReport, _ kind: MXMemoryFindingKind
    ) -> [MXMemoryFinding] {
        report.findings.filter { $0.kind == kind }
    }

    // MARK: - 强引用环

    func testStrongCycleBetweenTwoClasses() {
        let report = analyze("""
        class A {
            var b: B?
        }
        class B {
            var a: A?
        }
        """)
        XCTAssertEqual(report.nodes.count, 2)
        XCTAssertEqual(report.strongEdgeCount, 2)
        XCTAssertEqual(report.cycles, [["A", "B", "A"]])
        let cycles = findings(report, .strongCycle)
        XCTAssertEqual(cycles.count, 1)
        XCTAssertEqual(cycles.first?.subject, "A → B → A")
        XCTAssertEqual(cycles.first?.severity, .warning)
        XCTAssertTrue(report.nodes.allSatisfy { $0.inCycle })
    }

    func testWeakEdgeBreaksCycle() {
        let report = analyze("""
        class A {
            var b: B?
        }
        class B {
            weak var a: A?
        }
        """)
        XCTAssertTrue(report.cycles.isEmpty)
        XCTAssertTrue(findings(report, .strongCycle).isEmpty)
        XCTAssertEqual(report.nonOwningEdgeCount, 1)
        XCTAssertFalse(report.nodes.contains { $0.inCycle })
    }

    func testCycleThroughStructAndEnum() {
        let structReport = analyze("""
        class A {
            var s: S?
        }
        struct S {
            var b: B?
        }
        class B {
            var a: A?
        }
        """)
        XCTAssertEqual(structReport.cycles.count, 1)
        XCTAssertEqual(structReport.cycles.first?.count, 4)

        let enumReport = analyze("""
        enum E {
            case wrap(B)
            case empty
        }
        class B {
            var e: E?
        }
        """)
        XCTAssertEqual(enumReport.cycles.count, 1)
        XCTAssertTrue(enumReport.edges.contains {
            $0.fromName == "E" && $0.toName == "B"
                && $0.propertyName == "wrap"
        })
    }

    func testActorParticipatesInCycle() {
        let report = analyze("""
        actor Cache {
            var owner: Owner?
        }
        class Owner {
            var cache: Cache?
        }
        """)
        XCTAssertEqual(report.cycles.count, 1)
    }

    func testNestedTypeCycleAndQualifiedReference() {
        let report = analyze("""
        class Outer {
            class Inner {
                var outer: Outer?
            }
            var inner: Inner?
        }
        class User {
            var inner: Outer.Inner?
        }
        """)
        XCTAssertEqual(report.cycles, [["Inner", "Outer", "Inner"]])
        XCTAssertNotNil(report.node(id: "Outer.Inner"))
        XCTAssertTrue(report.edges.contains {
            $0.fromName == "User" && $0.toName == "Inner"
        })
    }

    func testSelfReferenceIsInfoNotCycle() {
        let report = analyze("""
        class Node {
            var next: Node?
            weak var parent: Node?
        }
        """)
        XCTAssertTrue(report.cycles.isEmpty)
        let selfRefs = findings(report, .selfReference)
        XCTAssertEqual(selfRefs.count, 1)
        XCTAssertEqual(selfRefs.first?.propertyName, "next")
        XCTAssertEqual(selfRefs.first?.severity, .info)
    }

    func testStaticSingletonIsRootNotCycle() {
        let report = analyze("""
        class Store {
            static let shared = Store()
            var child = Child()
        }
        class Child {}
        """)
        XCTAssertTrue(report.cycles.isEmpty)
        XCTAssertTrue(findings(report, .selfReference).isEmpty)
        XCTAssertEqual(report.staticEdgeCount, 1)
        XCTAssertEqual(
            report.node(id: "Store")?.hasStaticInstance, true
        )
        XCTAssertTrue(report.edges.contains {
            $0.fromName == "Store" && $0.toName == "Child"
                && $0.strength == .strong
        })
    }

    // MARK: - 建边口径

    func testCollectionOptionalAndGenericEdges() {
        let report = analyze("""
        class A {
            var kids: [B] = []
            var map: [String: B] = [:]
            var dict: Dictionary<String, B> = [:]
            var maybe: Optional<B>
            var box: Box<B>?
        }
        struct Box<T> {
            var value: T?
        }
        class B {}
        """)
        let edges = report.edges.filter { $0.fromName == "A" }
        // kids/map/dict/maybe 各一条，Box<B> 同时连 Box 与 B。
        XCTAssertEqual(edges.count, 6)
        XCTAssertTrue(edges.allSatisfy { $0.toName == "B" || $0.toName == "Box" })
        XCTAssertEqual(edges.filter { $0.isCollection }.count, 3)
    }

    func testInitializerInferenceAndFactoryNotGuessed() {
        let report = analyze("""
        class A {
            var child = Child()
            var shared = Child.shared
            var made = makeChild()
            var kids = [Child(), Other()]
        }
        class Child {
            static let shared = Child()
        }
        class Other {}
        func makeChild() -> Child { Child() }
        """)
        let fromA = report.edges.filter { $0.fromName == "A" }
        XCTAssertTrue(fromA.contains {
            $0.propertyName == "child" && $0.toName == "Child"
        })
        XCTAssertTrue(fromA.contains {
            $0.propertyName == "shared" && $0.toName == "Child"
        })
        XCTAssertFalse(fromA.contains { $0.propertyName == "made" })
        XCTAssertTrue(fromA.contains {
            $0.propertyName == "kids" && $0.toName == "Other"
                && $0.isCollection
        })
    }

    func testComputedPropertyNoEdgeObserverStored() {
        let report = analyze("""
        class A {
            var computed: B { B() }
            var observed: B? { didSet {} }
        }
        extension A {
            var extComputed: B { B() }
        }
        protocol P {
            var delegate: Q? { get set }
        }
        protocol Q: AnyObject {}
        class B {}
        """)
        let edges = report.edges.filter { $0.fromName == "A" }
        XCTAssertEqual(edges.count, 1)
        XCTAssertEqual(edges.first?.propertyName, "observed")
        XCTAssertTrue(findings(report, .strongDelegate).isEmpty)
    }

    func testClosureTypeParametersDoNotRetain() {
        let report = analyze("""
        class A {
            var handler: (B) -> Void = { _ in }
        }
        class B {}
        """)
        XCTAssertEqual(report.closurePropertyCount, 1)
        XCTAssertTrue(report.edges.isEmpty)
    }

    func testTypeAliases() {
        let report = analyze("""
        typealias Handler = () -> Void
        typealias ChildRef = Child
        class A {
            var onTap: Handler?
            var child: ChildRef?
            func setup() {
                onTap = { self.refresh() }
            }
            func refresh() {}
        }
        class Child {}
        """)
        XCTAssertEqual(report.closurePropertyCount, 1)
        XCTAssertTrue(report.edges.contains {
            $0.fromName == "A" && $0.toName == "Child"
        })
        XCTAssertEqual(findings(report, .closureCapturesSelf).count, 1)
    }

    func testObservedObjectNonOwningStateObjectStrong() {
        let observed = analyze("""
        class VM {
            var view: V?
        }
        struct V {
            @ObservedObject var vm: VM
        }
        """)
        XCTAssertTrue(observed.cycles.isEmpty)
        XCTAssertEqual(observed.nonOwningEdgeCount, 1)

        let stateObject = analyze("""
        class VM {
            var view: V?
        }
        struct V {
            @StateObject var vm = VM()
        }
        """)
        XCTAssertEqual(stateObject.cycles.count, 1)
    }

    func testMultiBindingOnlyFirst() {
        let report = analyze("""
        class A {
            var a: Child, b: Other
        }
        class Child {}
        class Other {}
        """)
        XCTAssertEqual(report.edges.count, 1)
        XCTAssertEqual(report.edges.first?.toName, "Child")
    }

    func testCommentsAndStringsDoNotCreateNodes() {
        let report = analyze("""
        // class Fake { var a: A }
        /* class Fake2 { var b: B } */
        class A {
            var text = "class Fake3 { var c: C }"
            var x: Int = 0
        }
        """)
        XCTAssertEqual(report.nodes.map { $0.name }, ["A"])
        XCTAssertTrue(report.findings.isEmpty)
    }

    func testDuplicateTypeNamesAmbiguousSkippedAndCounted() {
        let report = analyze(files: [
            ("One.swift", "class Dup { var x: Int = 0 }\n"
                + "class Local { var d: Dup? }"),
            ("Two.swift", "class Dup { var y: Int = 0 }"),
            ("Three.swift", "class User { var d: Dup? }"),
        ])
        XCTAssertEqual(report.nodes.filter { $0.name == "Dup" }.count, 2)
        // 同文件引用可消歧，跨文件同名跳过并计数。
        XCTAssertTrue(report.edges.contains { $0.fromName == "Local" })
        XCTAssertFalse(report.edges.contains { $0.fromName == "User" })
        XCTAssertGreaterThanOrEqual(report.ambiguousReferenceCount, 1)
    }

    func testNonSwiftFilesIgnored() {
        let report = analyze(files: [
            ("README.md", "class Fake { var a: Fake? }"),
            ("A.swift", "class A {}"),
        ])
        XCTAssertEqual(report.scannedFileCount, 1)
        XCTAssertEqual(report.nodes.map { $0.name }, ["A"])
    }

    // MARK: - 强 delegate

    func testStrongDelegateAndWeakDelegate() {
        let strong = analyze("""
        protocol FooDelegate: AnyObject {}
        class A {
            var delegate: FooDelegate?
        }
        """)
        let found = findings(strong, .strongDelegate)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.propertyName, "delegate")
        XCTAssertEqual(
            strong.node(id: "FooDelegate")?.isClassConstrained, true
        )

        let weak = analyze("""
        protocol FooDelegate: AnyObject {}
        class A {
            weak var delegate: FooDelegate?
        }
        """)
        XCTAssertTrue(findings(weak, .strongDelegate).isEmpty)
    }

    func testDelegateByTypeNameAndParentNotFlagged() {
        let report = analyze("""
        protocol FooDelegate: AnyObject {}
        class A {
            var handler: FooDelegate?
        }
        class Parent {}
        class Child {
            var parent: Parent?
        }
        """)
        let found = findings(report, .strongDelegate)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.subject, "A")
    }

    func testProtocolAnyObjectTransitive() {
        let report = analyze("""
        protocol Base: AnyObject {}
        protocol Sub: Base {}
        protocol Plain {}
        """)
        XCTAssertEqual(report.node(id: "Sub")?.isClassConstrained, true)
        XCTAssertEqual(report.node(id: "Plain")?.isClassConstrained, false)
    }

    // MARK: - 存储闭包捕获 self

    func testStoredClosureCapturesSelfForms() {
        let bare = analyze("""
        class A {
            var onTap: (() -> Void)?
            func setup() {
                onTap = { self.refresh() }
            }
            func refresh() {}
        }
        """)
        XCTAssertEqual(findings(bare, .closureCapturesSelf).count, 1)
        XCTAssertEqual(
            findings(bare, .closureCapturesSelf).first?.line, 4
        )

        let selfPrefixed = analyze("""
        class A {
            var onTap: (() -> Void)?
            func setup() {
                self.onTap = { print(self) }
            }
        }
        """)
        XCTAssertEqual(
            findings(selfPrefixed, .closureCapturesSelf).count, 1
        )

        let lazy = analyze("""
        class A {
            lazy var handler: () -> Void = { self.refresh() }
            func refresh() {}
        }
        """)
        XCTAssertEqual(findings(lazy, .closureCapturesSelf).count, 1)
    }

    func testWeakAndUnownedCapture() {
        let weak = analyze("""
        class A {
            var onTap: (() -> Void)?
            func setup() {
                onTap = { [weak self] in self?.refresh() }
            }
            func refresh() {}
        }
        """)
        XCTAssertTrue(weak.findings.isEmpty)

        let unowned = analyze("""
        class A {
            var onTap: (() -> Void)?
            func setup() {
                onTap = { [unowned self] in self.refresh() }
            }
            func refresh() {}
        }
        """)
        XCTAssertEqual(findings(unowned, .unownedCapture).count, 1)
        XCTAssertTrue(findings(unowned, .closureCapturesSelf).isEmpty)
    }

    func testClosureViaStrongChildOnly() {
        let strong = analyze("""
        class A {
            let child = Child()
            func setup() {
                child.onTap = { self.refresh() }
            }
            func refresh() {}
        }
        class Child {
            var onTap: (() -> Void)?
        }
        """)
        let found = findings(strong, .closureCapturesSelfViaChild)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.subject.contains("child") ?? false)

        let weakChild = analyze("""
        class A {
            weak var child: Child?
            func setup() {
                child?.onTap = { self.refresh() }
            }
            func refresh() {}
        }
        class Child {
            var onTap: (() -> Void)?
        }
        """)
        XCTAssertTrue(
            findings(weakChild, .closureCapturesSelfViaChild).isEmpty
        )

        let local = analyze("""
        class A {
            func setup() {
                let c = Child()
                c.onTap = { self.refresh() }
            }
            func refresh() {}
        }
        class Child {
            var onTap: (() -> Void)?
        }
        """)
        XCTAssertTrue(
            findings(local, .closureCapturesSelfViaChild).isEmpty
        )
    }

    func testStructClosureAndExtensionForms() {
        let structReport = analyze("""
        struct V {
            var onTap: (() -> Void)?
            mutating func setup() {
                onTap = { print(self) }
            }
        }
        """)
        XCTAssertTrue(structReport.findings.isEmpty)

        let ext = analyze("""
        class A {
            var onTap: (() -> Void)?
            func refresh() {}
        }
        extension A {
            func setup() {
                onTap = { self.refresh() }
            }
        }
        """)
        XCTAssertEqual(findings(ext, .closureCapturesSelf).count, 1)

        let external = analyze("""
        extension UIViewController {
            func setup() {
                self.onTap = { self.refresh() }
            }
        }
        """)
        let found = findings(external, .closureCapturesSelf)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .possible)
    }

    // MARK: - Timer / 通知 / Combine

    func testRepeatingTimerTargetAndClosure() {
        let target = analyze("""
        class A {
            var timer: Timer?
            func start() {
                timer = Timer.scheduledTimer(
                    timeInterval: 1, target: self,
                    selector: #selector(tick), repeats: true
                )
            }
            @objc func tick() {}
        }
        """)
        let found = findings(target, .repeatingTimer)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.confidence, .likely)
        XCTAssertEqual(found.first?.propertyName, "timer")

        let once = analyze("""
        class A {
            var timer: Timer?
            func start() {
                timer = Timer.scheduledTimer(
                    timeInterval: 1, target: self,
                    selector: #selector(tick), repeats: false
                )
            }
            @objc func tick() {}
        }
        """)
        XCTAssertTrue(findings(once, .repeatingTimer).isEmpty)

        let closure = analyze("""
        class A {
            var timer: Timer?
            func start() {
                timer = Timer.scheduledTimer(
                    withTimeInterval: 1, repeats: true
                ) { _ in self.tick() }
            }
            func tick() {}
        }
        """)
        XCTAssertEqual(findings(closure, .repeatingTimer).count, 1)

        let weakClosure = analyze("""
        class A {
            var timer: Timer?
            func start() {
                timer = Timer.scheduledTimer(
                    withTimeInterval: 1, repeats: true
                ) { [weak self] _ in self?.tick() }
            }
            func tick() {}
        }
        """)
        XCTAssertTrue(findings(weakClosure, .repeatingTimer).isEmpty)

        let displayLink = analyze("""
        class A {
            var link: CADisplayLink?
            func start() {
                link = CADisplayLink(
                    target: self, selector: #selector(tick)
                )
            }
            @objc func tick() {}
        }
        """)
        XCTAssertEqual(findings(displayLink, .repeatingTimer).count, 1)
    }

    func testNotificationObserverClosure() {
        let strong = analyze("""
        class A {
            func start() {
                NotificationCenter.default.addObserver(
                    forName: .init("x"), object: nil, queue: .main
                ) { _ in self.refresh() }
            }
            func refresh() {}
        }
        """)
        XCTAssertEqual(
            findings(strong, .notificationObserver).count, 1
        )

        let weak = analyze("""
        class A {
            func start() {
                NotificationCenter.default.addObserver(
                    forName: .init("x"), object: nil, queue: .main
                ) { [weak self] _ in self?.refresh() }
            }
            func refresh() {}
        }
        """)
        XCTAssertTrue(findings(weak, .notificationObserver).isEmpty)

        let selector = analyze("""
        class A {
            func start() {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(refresh),
                    name: nil, object: nil
                )
            }
            @objc func refresh() {}
        }
        """)
        XCTAssertTrue(findings(selector, .notificationObserver).isEmpty)
    }

    func testCombineSinkStoredAndAssignOn() {
        let stored = analyze("""
        class A {
            var cancellables: Set<AnyCancellable> = []
            func bind(p: PassthroughSubject<Int, Never>) {
                p.sink { _ in self.refresh() }
                    .store(in: &cancellables)
            }
            func refresh() {}
        }
        """)
        XCTAssertEqual(findings(stored, .combineSink).count, 1)

        let receiveValue = analyze("""
        class A {
            var cancellables: Set<AnyCancellable> = []
            func bind(p: PassthroughSubject<Int, Never>) {
                p.sink(receiveValue: { _ in self.refresh() })
                    .store(in: &cancellables)
            }
            func refresh() {}
        }
        """)
        XCTAssertEqual(findings(receiveValue, .combineSink).count, 1)

        let notStored = analyze("""
        class A {
            func bind(p: PassthroughSubject<Int, Never>) {
                p.sink { _ in self.refresh() }
            }
            func refresh() {}
        }
        """)
        XCTAssertTrue(findings(notStored, .combineSink).isEmpty)

        let assign = analyze("""
        class A {
            var value: Int = 0
            func bind(p: PassthroughSubject<Int, Never>) {
                p.assign(to: \\.value, on: self)
            }
        }
        """)
        XCTAssertEqual(findings(assign, .combineAssignOn).count, 1)

        let assignPublished = analyze("""
        class A {
            @Published var value: Int = 0
            func bind(p: PassthroughSubject<Int, Never>) {
                p.assign(to: &$value)
            }
        }
        """)
        XCTAssertTrue(findings(assignPublished, .combineAssignOn).isEmpty)
    }

    // MARK: - 报告与登记

    func testTextReportAndEmptyProject() {
        let empty = MXMemoryGraphAnalyzer.analyze(files: [])
        XCTAssertEqual(empty.scannedFileCount, 0)
        XCTAssertTrue(empty.nodes.isEmpty)
        XCTAssertTrue(empty.textReport(chinese: true).contains("静态分析"))

        let report = analyze("""
        class A {
            var b: B?
        }
        class B {
            var a: A?
        }
        """)
        let text = report.textReport(chinese: true)
        XCTAssertTrue(text.contains("A → B → A"))
        XCTAssertTrue(text.contains("非运行时堆快照"))
        let english = report.textReport(chinese: false)
        XCTAssertTrue(english.contains("Strong Reference Cycle"))
    }

    func testFindingLocationForJump() {
        let report = analyze(files: [
            ("Sources/A.swift", "class A {\n    var b: B?\n}"),
            ("Sources/B.swift", "class B {\n    var a: A?\n}"),
        ])
        let cycle = findings(report, .strongCycle).first
        XCTAssertEqual(cycle?.filePath, "Sources/A.swift")
        XCTAssertEqual(cycle?.line, 2)
        XCTAssertEqual(cycle?.propertyName, "b")
    }

    func testCommandAndHelpRegistration() {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        let results = MXCommandRegistry.search(
            query: "内存图", context: context
        )
        XCTAssertTrue(results.contains { $0.id == .openMemoryGraph })
        let english = MXCommandRegistry.search(
            query: "retain cycle", context: context
        )
        XCTAssertTrue(english.contains { $0.id == .openMemoryGraph })

        var noProject = context
        noProject.hasProject = false
        let command = MXCommandRegistry.command(for: .openMemoryGraph)
        XCTAssertEqual(
            command?.unmetRequirement(in: noProject), .project
        )

        let topics = MXHelpGuide.search("引用循环")
        XCTAssertTrue(topics.contains { $0.id == "diagnostics" })
    }
}

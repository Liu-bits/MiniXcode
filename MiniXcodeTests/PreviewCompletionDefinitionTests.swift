import XCTest
@testable import MiniXcode

/// SwiftUI 预览（本地解释渲染子集）、代码补全（关键字/符号索引）、
/// 跳转定义（项目内符号）的功能测试。全部纯逻辑，不连网不编译。
final class PreviewCompletionDefinitionTests: XCTestCase {

    // MARK: - 符号索引

    private let sampleSource = """
    import SwiftUI
    // struct Fake: View {}
    let greeting = "struct AlsoFake {}"
    struct ContentView: View {
        @State private var count = 0
        var body: some View { Text("hi") }
        func increment() { count += 1 }
    }
    extension ContentView {
        func reset() {}
    }
    enum Direction {
        case north, south = 2, east
    }
    class Helper {
        class func make() {}
        static var shared = Helper()
    }
    struct Outer {
        struct Inner {
            var value = 1
        }
    }
    """

    private func sampleIndex() -> SymbolIndex {
        SymbolIndex.build(files: [
            ProjectFileSnapshot(
                path: "ContentView.swift", content: sampleSource
            ),
            ProjectFileSnapshot(path: "README.md", content: "struct Nope {}"),
        ])
    }

    func testSymbolIndexDeclarationsAndContainers() {
        let index = sampleIndex()
        // 注释/字符串里的假声明、非 Swift 文件都不进索引。
        XCTAssertTrue(index.symbols(named: "Fake").isEmpty)
        XCTAssertTrue(index.symbols(named: "AlsoFake").isEmpty)
        XCTAssertTrue(index.symbols(named: "Nope").isEmpty)
        // class func 里的 func 不是类型名。
        XCTAssertTrue(index.symbols(named: "func").isEmpty)

        let contentView = index.definitions(of: "ContentView")
        XCTAssertEqual(contentView.map(\.kind), [.struct, .extension])

        let count = index.symbols(named: "count").first
        XCTAssertEqual(count?.kind, .variable)
        XCTAssertEqual(count?.containerName, "ContentView")

        let increment = index.symbols(named: "increment").first
        XCTAssertEqual(increment?.kind, .function)
        XCTAssertEqual(increment?.containerName, "ContentView")
        XCTAssertTrue(increment?.detail.contains("func increment") == true)

        // extension 成员的容器是被扩展类型。
        XCTAssertEqual(
            index.symbols(named: "reset").first?.containerName,
            "ContentView"
        )
        // enum 多 case 一行（含 raw value）都收。
        for name in ["north", "south", "east"] {
            let symbol = index.symbols(named: name).first
            XCTAssertEqual(symbol?.kind, .enumCase, name)
            XCTAssertEqual(symbol?.containerName, "Direction", name)
        }
        XCTAssertEqual(
            index.symbols(named: "make").first?.containerName, "Helper"
        )
        XCTAssertEqual(
            index.symbols(named: "shared").first?.containerName, "Helper"
        )
        // 嵌套类型与成员容器。
        XCTAssertEqual(
            index.symbols(named: "Inner").first?.containerName, "Outer"
        )
        XCTAssertEqual(
            index.symbols(named: "value").first?.containerName, "Inner"
        )
        // 顶层 let 无容器。
        XCTAssertNil(index.symbols(named: "greeting").first?.containerName)
        XCTAssertEqual(
            index.symbols(named: "greeting").first?.kind, .constant
        )
    }

    func testSymbolIndexLocalsSwitchCaseAndSuperInit() {
        let source = """
        class Base {
            init() {}
        }
        class Child: Base {
            override init() {
                super.init()
                let local = 1
                _ = local
            }
            func pick() {
                switch direction {
                case .north:
                    break
                case other:
                    break
                }
            }
        }
        """
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(path: "A.swift", content: source)
        ])
        // super.init() 是调用不是声明，只收两个 init 声明。
        XCTAssertEqual(index.definitions(of: "init").count, 2)
        // 函数内局部变量不冒充成员。
        XCTAssertNil(index.symbols(named: "local").first?.containerName)
        // switch 里的 case 不是 enum case 声明。
        XCTAssertTrue(index.symbols(named: "other").isEmpty)
        XCTAssertTrue(index.symbols(named: "north").isEmpty)
    }

    func testDefinitionsPreferTypeAndCurrentFile() {
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(
                path: "A.swift", content: "struct Same {}\n"
            ),
            ProjectFileSnapshot(
                path: "B.swift",
                content: "struct Same {}\nextension Same {}\n"
            ),
        ])
        let candidates = index.definitions(
            of: "Same", preferringFile: "B.swift"
        )
        XCTAssertEqual(candidates.count, 3)
        // 类型声明在 extension 前，同级当前文件优先。
        XCTAssertEqual(candidates[0].filePath, "B.swift")
        XCTAssertEqual(candidates[0].kind, .struct)
        XCTAssertEqual(candidates[1].filePath, "A.swift")
        XCTAssertEqual(candidates[2].kind, .extension)
        XCTAssertTrue(index.definitions(of: "String").isEmpty)
    }

    func testSourceMaskPreservesLengthAndNewlines() {
        let source = "let a = \"x\\ny\" // struct Fake {}\nstruct Real {}"
        let masked = SwiftSourceMask.mask(source)
        XCTAssertEqual(
            (masked as NSString).length, (source as NSString).length
        )
        XCTAssertFalse(masked.contains("Fake"))
        XCTAssertTrue(masked.contains("struct Real"))
        XCTAssertEqual(
            masked.components(separatedBy: "\n").count,
            source.components(separatedBy: "\n").count
        )
    }

    // MARK: - 光标单词（跳转定义入口）

    func testWordAtCursor() {
        let text = "let count = otherCount"
        XCTAssertEqual(EditorWord.word(at: 5, in: text)?.word, "count")
        XCTAssertEqual(EditorWord.word(at: 9, in: text)?.word, "count")
        XCTAssertEqual(
            EditorWord.word(at: 9, in: text)?.range,
            NSRange(location: 4, length: 5)
        )
        // $count 返回 count 本身。
        let binding = EditorWord.word(at: 3, in: "$count")
        XCTAssertEqual(binding?.word, "count")
        XCTAssertEqual(binding?.range, NSRange(location: 1, length: 5))
        // 字符串内、数字字面量、空白处无单词。
        XCTAssertNil(EditorWord.word(at: 3, in: "\"count\""))
        XCTAssertNil(EditorWord.word(at: 2, in: "123abc"))
        XCTAssertNil(EditorWord.word(at: 10, in: "let count = 1"))
    }

    // MARK: - 补全上下文与候选

    func testCompletionContext() {
        let plain = CompletionEngine.context(
            in: "let cou", cursorOffset: 7
        )
        XCTAssertEqual(plain?.prefix, "cou")
        XCTAssertEqual(plain?.range, NSRange(location: 4, length: 3))
        XCTAssertEqual(plain?.isMemberAccess, false)

        let member = CompletionEngine.context(
            in: "view.pad", cursorOffset: 8
        )
        XCTAssertEqual(member?.prefix, "pad")
        XCTAssertEqual(member?.isMemberAccess, true)

        let dotOnly = CompletionEngine.context(
            in: "view.", cursorOffset: 5
        )
        XCTAssertEqual(dotOnly?.prefix, "")
        XCTAssertEqual(dotOnly?.isMemberAccess, true)

        XCTAssertNil(CompletionEngine.context(
            in: "let ", cursorOffset: 4
        ))
        let forced = CompletionEngine.context(
            in: "let ", cursorOffset: 4, force: true
        )
        XCTAssertEqual(forced?.prefix, "")
        XCTAssertEqual(forced?.isMemberAccess, false)

        // 字符串/注释/小数点/范围运算符里不补全。
        XCTAssertNil(CompletionEngine.context(
            in: "\"cou", cursorOffset: 4
        ))
        XCTAssertNil(CompletionEngine.context(
            in: "// cou", cursorOffset: 6
        ))
        XCTAssertNil(CompletionEngine.context(
            in: "1.5", cursorOffset: 3
        ))
        XCTAssertNil(CompletionEngine.context(
            in: "a...", cursorOffset: 4
        ))
    }

    func testCompletionsKeywordSymbolBuiltinAndMember() {
        let index = sampleIndex()
        func labels(
            _ prefix: String, member: Bool = false
        ) -> [CompletionItem] {
            CompletionEngine.completions(
                for: CompletionContext(
                    prefix: prefix,
                    range: NSRange(location: 0, length: prefix.count),
                    isMemberAccess: member
                ),
                index: index
            )
        }
        XCTAssertTrue(labels("str").contains {
            $0.label == "struct" && $0.kind == .keyword
        })
        XCTAssertTrue(labels("Cont").contains {
            $0.label == "ContentView"
                && $0.kind == .symbol(.struct)
        })
        XCTAssertTrue(labels("VSt").contains {
            $0.label == "VStack" && $0.kind == .builtinType
        })
        // 成员访问：修饰符静态表 + 项目成员符号（带容器说明）。
        XCTAssertTrue(labels("pad", member: true).contains {
            $0.label == "padding" && $0.kind == .modifier
        })
        let increment = labels("inc", member: true)
            .first { $0.label == "increment" }
        XCTAssertEqual(increment?.detail, "func · ContentView")
        XCTAssertTrue(labels("", member: true).contains {
            $0.label == "count"
        })
        // 排序：大小写精确前缀优先。
        XCTAssertEqual(labels("Coun").first?.label, "ContentView")
        XCTAssertEqual(labels("count").first?.label, "count")
    }

    func testApplyingCompletionAndSnippetPlaceholder() {
        let index = sampleIndex()
        let items = CompletionEngine.completions(
            for: CompletionContext(
                prefix: "fun",
                range: NSRange(location: 0, length: 3),
                isMemberAccess: false
            ),
            index: index
        )
        let snippet = items.first { $0.kind == .snippet }
        XCTAssertEqual(snippet?.label, "func")
        let applied = CompletionEngine.applying(
            snippet!, to: "fun",
            replacing: NSRange(location: 0, length: 3)
        )
        XCTAssertTrue(applied.text.hasPrefix("func <#name#>"))
        XCTAssertEqual(
            (applied.text as NSString).substring(with: applied.selection),
            "<#name#>"
        )

        let symbol = CompletionItem(
            label: "ContentView", insertText: "ContentView",
            detail: "struct", kind: .symbol(.struct)
        )
        let replaced = CompletionEngine.applying(
            symbol, to: "let view = Cont",
            replacing: NSRange(location: 11, length: 4)
        )
        XCTAssertEqual(replaced.text, "let view = ContentView")
        XCTAssertEqual(
            replaced.selection,
            NSRange(location: 22, length: 0)
        )
    }

    // MARK: - 预览解释器

    private func flatten(_ node: PreviewNode) -> [PreviewNode] {
        var result = [node]
        switch node {
        case .button(_, let children, _),
             .stack(_, _, _, let children, _),
             .zstack(let children, _),
             .group(let children, _),
             .scrollView(_, let children, _),
             .list(let children, _),
             .form(let children, _),
             .section(_, let children, _),
             .navigationStack(let children, _),
             .unsupported(_, _, let children, _):
            for child in children {
                result.append(contentsOf: flatten(child))
            }
        default:
            break
        }
        return result
    }

    private func texts(in document: PreviewDocument) -> [String] {
        guard let root = document.root else { return [] }
        return flatten(root).compactMap { node in
            if case .text(let text, _) = node { return text }
            return nil
        }
    }

    func testPreviewTemplateContentView() {
        let source = """
        import SwiftUI

        struct ContentView: View {
            @State private var count = 0

            var body: some View {
                VStack(spacing: 16) {
                    Text("Demo")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                    Text("Hello from MiniXcode")
                        .foregroundColor(.secondary)
                    Button("Count: \\(count)") {
                        count += 1
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }
        }

        struct ContentView_Previews: PreviewProvider {
            static var previews: some View {
                ContentView()
            }
        }
        """
        let document = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: source,
            projectFiles: [
                ProjectFileSnapshot(
                    path: "ContentView.swift", content: source
                )
            ]
        )
        XCTAssertEqual(document.rootName, "ContentView")
        XCTAssertEqual(document.diagnostics, [])
        guard case .stack(let axis, let spacing, _, let children, let style)
            = document.root else {
            return XCTFail("root should be VStack, got \(String(describing: document.root))")
        }
        XCTAssertEqual(axis, "vertical")
        XCTAssertEqual(spacing, 16)
        XCTAssertEqual(style.padding, 16)
        XCTAssertEqual(children.count, 3)
        // @State 字面量默认值参与插值求值。
        XCTAssertEqual(
            texts(in: document), ["Demo", "Hello from MiniXcode"]
        )
        guard case .text(_, let titleStyle) = children[0] else {
            return XCTFail("first child should be Text")
        }
        XCTAssertEqual(titleStyle.fontName, "largeTitle")
        XCTAssertEqual(titleStyle.fontWeight, "bold")
        guard case .button(let title, _, let buttonStyle) = children[2]
        else {
            return XCTFail("third child should be Button")
        }
        XCTAssertEqual(title, "Count: 0")
        XCTAssertEqual(buttonStyle.buttonStyle, "borderedProminent")
    }

    func testPreviewHashPreviewRootAndSelection() {
        let source = """
        import SwiftUI
        struct ContentView: View {
            var body: some View { Text("Root") }
        }
        #Preview("My Preview") {
            ContentView()
        }
        """
        let files = [ProjectFileSnapshot(
            path: "ContentView.swift", content: source
        )]
        let document = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: source,
            projectFiles: files
        )
        XCTAssertEqual(document.rootName, "My Preview")
        XCTAssertTrue(document.availableRoots.contains("ContentView"))
        XCTAssertEqual(texts(in: document), ["Root"])

        let selected = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: source,
            projectFiles: files, selectedRoot: "ContentView"
        )
        XCTAssertEqual(selected.rootName, "ContentView")
        XCTAssertTrue(SwiftUIPreview.hasPreviewable(content: source))
        XCTAssertFalse(SwiftUIPreview.hasPreviewable(
            content: "struct Model { let x = 1 }"
        ))
    }

    func testPreviewCrossFileCustomViewExpansion() {
        let detail = """
        import SwiftUI
        struct DetailView: View {
            let title: String
            var subtitle = "default sub"
            var body: some View {
                VStack {
                    Text(title)
                    Text(subtitle)
                }
            }
        }
        """
        let content = """
        import SwiftUI
        struct ContentView: View {
            var body: some View {
                DetailView(title: "Hello")
            }
        }
        """
        let document = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: content,
            projectFiles: [
                ProjectFileSnapshot(
                    path: "ContentView.swift", content: content
                ),
                ProjectFileSnapshot(
                    path: "DetailView.swift", content: detail
                ),
            ]
        )
        XCTAssertEqual(texts(in: document), ["Hello", "default sub"])
        XCTAssertEqual(document.diagnostics, [])
    }

    func testPreviewUnsupportedAndDiagnosticsAreHonest() {
        let source = """
        import SwiftUI
        struct ContentView: View {
            var body: some View {
                VStack {
                    Chart {
                        Text("inside")
                    }
                    Text("blurred")
                        .blur(radius: 3)
                        .unknownModifier()
                }
            }
        }
        """
        let document = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: source,
            projectFiles: []
        )
        let nodes = flatten(document.root!)
        XCTAssertTrue(nodes.contains { node in
            if case .unsupported(let name, _, _, _) = node {
                return name == "Chart"
            }
            return false
        })
        // 占位框内的子内容照常渲染。
        XCTAssertTrue(texts(in: document).contains("inside"))
        XCTAssertTrue(document.diagnostics.contains {
            $0.contains("Chart")
        })
        XCTAssertTrue(document.diagnostics.contains {
            $0.contains(".blur")
        })
        XCTAssertTrue(document.diagnostics.contains {
            $0.contains(".unknownModifier")
        })
    }

    func testPreviewConditionalsAndForEach() {
        let source = """
        import SwiftUI
        struct ContentView: View {
            let flag: Bool
            var body: some View {
                VStack {
                    if false {
                        Text("hidden")
                    } else {
                        Text("shown")
                    }
                    if flag {
                        Text("maybe")
                    } else {
                        Text("other")
                    }
                    ForEach(0..<3) { i in
                        Text("Item \\(i)")
                    }
                }
            }
        }
        """
        let document = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: source,
            projectFiles: []
        )
        let rendered = texts(in: document)
        XCTAssertTrue(rendered.contains("shown"))
        XCTAssertFalse(rendered.contains("hidden"))
        // 无法求值的条件只渲染 if 分支并标注。
        XCTAssertTrue(rendered.contains("maybe"))
        XCTAssertFalse(rendered.contains("other"))
        XCTAssertTrue(document.diagnostics.contains {
            $0.contains("条件分支")
        })
        XCTAssertEqual(
            rendered.filter { $0.hasPrefix("Item ") },
            ["Item 0", "Item 1", "Item 2"]
        )
    }

    func testPreviewModifiersNavigationAndControls() {
        let source = """
        import SwiftUI
        struct ContentView: View {
            @State private var wifi = true
            @State private var name = ""
            var body: some View {
                NavigationStack {
                    Form {
                        Section("Network") {
                            Toggle("Wi-Fi", isOn: $wifi)
                            TextField("Name", text: $name)
                        }
                        Label("Star", systemImage: "star")
                        Image(systemName: "heart.fill")
                        Text("styled")
                            .padding(.horizontal, 20)
                            .foregroundStyle(.red)
                            .background(Color.blue)
                            .frame(maxWidth: .infinity)
                            .cornerRadius(8)
                            .font(.system(size: 20, weight: .bold))
                    }
                    .navigationTitle("Settings")
                }
            }
        }
        """
        let document = SwiftUIPreview.document(
            filePath: "ContentView.swift", content: source,
            projectFiles: []
        )
        XCTAssertEqual(document.diagnostics, [])
        let nodes = flatten(document.root!)
        XCTAssertTrue(nodes.contains { node in
            if case .toggle(let title, let isOn, _) = node {
                return title == "Wi-Fi" && isOn
            }
            return false
        })
        XCTAssertTrue(nodes.contains { node in
            if case .textField(let placeholder, let isSecure, _) = node {
                return placeholder == "Name" && !isSecure
            }
            return false
        })
        XCTAssertTrue(nodes.contains { node in
            if case .section(let header, _, _) = node {
                return header == "Network"
            }
            return false
        })
        XCTAssertTrue(nodes.contains { node in
            if case .image(let systemName, _) = node {
                return systemName == "heart.fill"
            }
            return false
        })
        // navigationTitle 挂在 Form 节点样式上。
        XCTAssertTrue(nodes.contains {
            $0.style.navigationTitle == "Settings"
        })
        let styled = nodes.first { node in
            if case .text(let text, _) = node { return text == "styled" }
            return false
        }
        XCTAssertEqual(styled?.style.padding, 20)
        XCTAssertEqual(styled?.style.paddingEdges, ["horizontal"])
        XCTAssertEqual(styled?.style.foreground, .named("red"))
        XCTAssertEqual(styled?.style.background, .named("blue"))
        XCTAssertEqual(styled?.style.maxWidthInfinity, true)
        XCTAssertEqual(styled?.style.cornerRadius, 8)
        XCTAssertEqual(styled?.style.fontSize, 20)
        XCTAssertEqual(styled?.style.fontWeight, "bold")
    }

    func testPreviewNoViewAndRecursionGuard() {
        let empty = SwiftUIPreview.document(
            filePath: "Model.swift",
            content: "struct Model { let x = 1 }",
            projectFiles: []
        )
        XCTAssertNil(empty.root)
        XCTAssertTrue(empty.diagnostics.contains {
            $0.contains("没有找到")
        })

        let recursive = """
        import SwiftUI
        struct LoopView: View {
            var body: some View {
                LoopView()
            }
        }
        """
        let document = SwiftUIPreview.document(
            filePath: "LoopView.swift", content: recursive,
            projectFiles: []
        )
        XCTAssertTrue(document.diagnostics.contains {
            $0.contains("递归")
        })
        if case .unsupported(let name, _, _, _) = document.root {
            XCTAssertEqual(name, "LoopView")
        } else {
            XCTFail("recursive view should become placeholder")
        }
    }
}

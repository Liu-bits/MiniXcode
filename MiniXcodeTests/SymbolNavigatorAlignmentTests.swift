import XCTest
@testable import MiniXcode

final class SymbolNavigatorAlignmentTests: XCTestCase {

    private let source = """
    import SwiftUI

    struct ContentView: View {
        var count = 0
        func increment() { count += 1 }
    }

    // MARK: - Helpers
    func helper() {}
    """

    func testNonSwiftAndEmptySourcesHaveNoSymbols() {
        XCTAssertTrue(FileOutline.build(path: "README.md", content: source).isEmpty)
        XCTAssertTrue(FileOutline.build(path: "Empty.swift", content: "import Foundation\n").isEmpty)
    }

    func testTypeFilterKeepsTypesAndMarksButNotMembers() {
        let nodes = FileOutline.build(path: "A.swift", content: source)
        let types = FileOutline.filtered(nodes, filter: .types)
        let rows = FileOutline.visibleRows(types)
        XCTAssertTrue(rows.contains { $0.node.entry.title == "ContentView" })
        XCTAssertTrue(rows.contains { $0.node.entry.isMark })
        XCTAssertFalse(rows.contains { $0.node.entry.title == "count" })
    }

    func testMemberFilterKeepsMembersAndAncestorTypes() {
        let nodes = FileOutline.build(path: "A.swift", content: source)
        let members = FileOutline.filtered(nodes, filter: .members)
        let rows = FileOutline.visibleRows(members)
        XCTAssertTrue(rows.contains { $0.node.entry.title == "count" })
        XCTAssertTrue(rows.contains { $0.node.entry.title == "ContentView" })
    }

    func testSearchIsCaseInsensitiveAndEmptyQueryReturnsNoRows() {
        let nodes = FileOutline.build(path: "A.swift", content: source)
        XCTAssertTrue(FileOutline.search(nodes, query: "  ").isEmpty)
        XCTAssertTrue(FileOutline.search(nodes, query: "nope").isEmpty)
        XCTAssertFalse(FileOutline.search(nodes, query: "CONTENT").isEmpty)
    }

    func testSymbolChainForNestedMember() {
        let nodes = FileOutline.build(path: "A.swift", content: source)
        let chain = FileOutline.symbolChain(nodes, atLine: 6)
        XCTAssertEqual(chain.map(\.entry.title), ["ContentView", "increment"])
    }

    func testProjectScopeGroupsSymbolsByFile() {
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: source),
            ProjectFileSnapshot(path: "B.swift", content: "struct Beta {\n    var value = 1\n}\n")
        ]
        let nodes = FileOutline.buildProject(files: files)
        XCTAssertEqual(nodes.map(\.entry.title), ["A.swift", "B.swift"])
        XCTAssertTrue(nodes[0].children.contains { $0.entry.title == "ContentView" })
        XCTAssertTrue(nodes[1].children.contains { $0.entry.title == "Beta" })
    }

    func testFunctionAndPropertyFilters() {
        let nodes = FileOutline.build(path: "A.swift", content: source)
        let functions = FileOutline.filtered(nodes, filter: .functions)
        let functionRows = FileOutline.visibleRows(functions)
        XCTAssertTrue(functionRows.contains { $0.node.entry.title == "helper" })
        XCTAssertFalse(functionRows.contains { $0.node.entry.title == "count" })

        let properties = FileOutline.filtered(nodes, filter: .properties)
        let propertyRows = FileOutline.visibleRows(properties)
        XCTAssertTrue(propertyRows.contains { $0.node.entry.title == "count" })
        XCTAssertFalse(propertyRows.contains { $0.node.entry.title == "helper" })
    }

    func testProjectScopePrunesEmptyGroupsAfterFiltering() {
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: "// MARK: - Foo\n")
        ]
        let nodes = FileOutline.buildProject(files: files)
        XCTAssertEqual(nodes.count, 1)
        let filtered = FileOutline.filtered(nodes, filter: .functions)
        XCTAssertTrue(filtered.isEmpty)
    }

    func testProjectScopeSearchDoesNotKeepEmptyFileGroups() {
        let files = [
            ProjectFileSnapshot(path: "A.swift", content: "// MARK: - Foo\n")
        ]
        let nodes = FileOutline.buildProject(files: files)
        XCTAssertTrue(FileOutline.search(nodes, query: "zzz").isEmpty)
        XCTAssertTrue(FileOutline.search(nodes, query: "A.swift").isEmpty)
    }

    func testJumpTargetPathUsesSymbolPathOrFallback() {
        let symbol = ProjectSymbol(
            name: "Beta", kind: .struct, filePath: "B.swift",
            line: 1, nameRange: NSRange(location: 0, length: 4),
            containerName: nil, detail: ""
        )
        XCTAssertEqual(
            FileOutline.jumpTargetPath(
                for: .symbol(symbol), fallback: "A.swift"
            ),
            "B.swift"
        )
        XCTAssertEqual(
            FileOutline.jumpTargetPath(
                for: .mark(title: "X", line: 1, range: NSRange(location: 0, length: 0)),
                fallback: "A.swift"
            ),
            "A.swift"
        )
    }
}

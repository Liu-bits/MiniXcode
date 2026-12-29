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
}

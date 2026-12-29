import XCTest
@testable import MiniXcode

final class EditorFoldingAlignmentTests: XCTestCase {

    private let nestedSource = """
    struct ContentView: View {
        var body: some View {
            VStack {
                Text("hi")
                Text("bye")
            }
        }
    }
    """

    func testFoldedPlaceholderAppearsAndUnfoldsAway() {
        let folded = EditorAssist.projection(
            text: nestedSource, collapsed: [3]
        )
        XCTAssertTrue(folded.displayText.contains("…"))
        let unfolded = EditorAssist.projection(
            text: nestedSource, collapsed: []
        )
        XCTAssertFalse(unfolded.displayText.contains("…"))
    }

    func testFoldedPlaceholderMapsToSourceLineEnd() {
        let projection = EditorAssist.projection(
            text: nestedSource, collapsed: [3]
        )
        let headEnd = (nestedSource as NSString).range(of: "VStack {").location
            + ("VStack {" as NSString).length
        let displayHeadEnd = projection.displayOffset(
            forSourceOffset: headEnd
        )!
        let sourceOffset = projection.sourceOffset(
            forDisplayOffset: displayHeadEnd + 1
        )
        XCTAssertEqual(sourceOffset, headEnd)
    }

    func testRestoredCollapsedFoldLinesPrunesInvalidHeads() {
        let regions = EditorAssist.foldRegions(in: nestedSource)
        let restored = EditorAssist.restoredCollapsedFoldLines(
            [3, 99], regions: regions
        )
        XCTAssertEqual(restored, [3])
    }

    func testCharLiteralBracesAreMasked() {
        let text = """
        let c = '{'
        func real() {
            print(1)
        }
        """
        let regions = EditorAssist.foldRegions(in: text)
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].startLine, 2)
    }

    func testCppDigitSeparatorsAreNotMasked() {
        let text = """
        int x = 1'000'000;
        func real() {
            print(1)
        }
        """
        let regions = EditorAssist.foldRegions(in: text)
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].startLine, 2)
    }

    func testSwiftApostropheDoesNotMaskFollowingBrace() {
        let text = "let x = don't { \n    print(1)\n}"
        let regions = EditorAssist.foldRegions(in: text)
        XCTAssertEqual(regions.count, 1)
    }
}

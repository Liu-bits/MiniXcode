import XCTest
@testable import MiniXcode

final class FindNavigatorAlignmentTests: XCTestCase {

    private func snapshot(_ path: String, _ content: String) -> ProjectFileSnapshot {
        ProjectFileSnapshot(path: path, content: content)
    }

    func testEmptyQueryIsNotAnErrorAndHasNoResults() {
        let outcome = ProjectSearch.search(
            files: [snapshot("A.swift", "foo\n")],
            query: "",
            options: ProjectSearchOptions()
        )
        XCTAssertNil(outcome.errorMessage)
        XCTAssertTrue(outcome.results.isEmpty)
        XCTAssertEqual(outcome.shownMatchCount, 0)
        XCTAssertFalse(outcome.isTruncated)
    }

    func testNoResultsReportsSearchedFiles() {
        let outcome = ProjectSearch.search(
            files: [snapshot("A.swift", "nothing here\n")],
            query: "zzz",
            options: ProjectSearchOptions()
        )
        XCTAssertNil(outcome.errorMessage)
        XCTAssertTrue(outcome.results.isEmpty)
        XCTAssertEqual(outcome.shownMatchCount, 0)
        XCTAssertEqual(outcome.searchedFileCount, 1)
    }

    func testTruncationIsReportedForLargeResultSets() {
        let content = String(repeating: "foo ", count: 2500)
        let outcome = ProjectSearch.search(
            files: [snapshot("Big.swift", content)],
            query: "foo",
            options: ProjectSearchOptions()
        )
        XCTAssertTrue(outcome.isTruncated)
        XCTAssertEqual(outcome.shownMatchCount, ProjectSearch.maxMatches)
        let count = ProjectSearch.countMatches(
            files: [snapshot("Big.swift", content)],
            query: "foo",
            options: ProjectSearchOptions()
        )
        XCTAssertEqual(count.matches, 2500)
    }
}

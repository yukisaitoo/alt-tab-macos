import XCTest

final class QueryIssueOrderTests: XCTestCase {
    func testSnapshotAnswersOnlyApplyForTheNewestIssue() {
        var order = QueryIssueOrder()
        let old = order.issue()
        let new = order.issue()
        XCTAssertFalse(order.accepts(old))
        XCTAssertTrue(order.accepts(new))
    }
}

import XCTest

final class ExceptionRowSummaryTests: XCTestCase {
    private func summary(_ hide: ExceptionHidePreference, _ ignore: ExceptionIgnorePreference, dock: Bool = false) -> String {
        ExceptionRowSummary.text(ExceptionEntry(bundleIdentifier: "com.foo", hide: hide, ignore: ignore, hideDockPreview: dock),
                                 hide: "Hide", ignore: "Ignore", dockPreview: "Dock")
    }

    func testEachActiveRuleIsNamedWithoutItsCondition() {
        XCTAssertEqual(summary(.whenNoOpenWindow, .none), "Hide")
        XCTAssertEqual(summary(.none, .whenFullscreen), "Ignore")
        XCTAssertEqual(summary(.always, .always), "Hide • Ignore")
    }

    func testTheDockOptionComesLast() {
        XCTAssertEqual(summary(.none, .none, dock: true), "Dock")
        XCTAssertEqual(summary(.always, .always, dock: true), "Hide • Ignore • Dock")
    }

    func testNoRuleGivesAnEmptySummary() {
        XCTAssertEqual(summary(.none, .none), "")
    }
}

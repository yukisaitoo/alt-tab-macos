import XCTest

final class ExceptionRowSummaryTests: XCTestCase {
    private func summary(_ hide: ExceptionHidePreference, _ ignore: ExceptionIgnorePreference, titles: [String]? = nil,
                         dock: Bool = false) -> String {
        ExceptionRowSummary.text(ExceptionEntry(bundleIdentifier: "com.foo", hide: hide, ignore: ignore, windowTitleContains: titles,
                                                hideDockPreview: dock),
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

    func testATitleRuleWithoutANonEmptyPatternIsLeftOut() {
        XCTAssertEqual(summary(.windowTitleContains, .none, titles: nil), "")
        XCTAssertEqual(summary(.windowTitleContains, .whenFullscreen, titles: [""]), "Ignore")
        XCTAssertEqual(summary(.windowTitleContains, .none, titles: ["Debug"]), "Hide")
    }
}

final class ExceptionBundleIdEditTests: XCTestCase {
    private let ids = ["com.a", "com.b", "com.a"]

    func testTheValueIsTrimmed() {
        XCTAssertEqual(ExceptionBundleIdEdit.resolve("  com.c \n", editing: 1, ids: ids), .accept("com.c"))
    }

    func testAnEmptyValueReverts() {
        XCTAssertEqual(ExceptionBundleIdEdit.resolve("   ", editing: 1, ids: ids), .revert)
    }

    func testAnIdAnotherEntryHasSelectsThatEntry() {
        XCTAssertEqual(ExceptionBundleIdEdit.resolve(" com.a", editing: 1, ids: ids), .selectExisting(0))
    }

    func testAnUnchangedIdIsKeptEvenWhenAnotherEntrySharesIt() {
        XCTAssertEqual(ExceptionBundleIdEdit.resolve("com.a", editing: 2, ids: ids), .accept("com.a"))
    }
}

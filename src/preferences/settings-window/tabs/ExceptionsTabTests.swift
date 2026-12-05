import XCTest

final class ExceptionRowSummaryTests: XCTestCase {
    private func summary(_ hide: ExceptionHidePreference, _ ignore: ExceptionIgnorePreference, titles: [String]? = nil) -> String {
        ExceptionRowSummary.text(ExceptionEntry(bundleIdentifier: "com.foo", hide: hide, ignore: ignore, windowTitleContains: titles),
                                 hide: { "Hide: \($0)" }, ignore: { "Ignore: \($0)" })
    }

    func testEachActiveRuleIsWordedWithItsCondition() {
        XCTAssertEqual(summary(.whenNoOpenWindow, .none), "Hide: whenNoOpenWindow")
        XCTAssertEqual(summary(.none, .whenFullscreen), "Ignore: whenFullscreen")
        XCTAssertEqual(summary(.always, .always), "Hide: always • Ignore: always")
    }

    func testNoRuleGivesAnEmptySummary() {
        XCTAssertEqual(summary(.none, .none), "")
    }

    func testATitleRuleWithoutANonEmptyPatternIsLeftOut() {
        XCTAssertEqual(summary(.windowTitleContains, .none, titles: nil), "")
        XCTAssertEqual(summary(.windowTitleContains, .whenFullscreen, titles: [""]), "Ignore: whenFullscreen")
        XCTAssertEqual(summary(.windowTitleContains, .none, titles: ["Debug"]), "Hide: windowTitleContains")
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

import XCTest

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

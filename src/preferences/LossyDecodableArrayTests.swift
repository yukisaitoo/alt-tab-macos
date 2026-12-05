import XCTest

final class LossyDecodableArrayTests: XCTestCase {
    private func decode(_ json: String) throws -> LossyDecodableArray<ExceptionEntry> {
        try JSONDecoder().decode(LossyDecodableArray<ExceptionEntry>.self, from: Data(json.utf8))
    }

    /// One entry with a `hide` case this build doesn't know (a newer build's, or a hand edit) must not lose the others.
    func testAnUnreadableEntryIsSkippedAndTheOthersAreKept() throws {
        let result = try decode("""
            [{"bundleIdentifier":"com.a","hide":"1","ignore":"0"},
             {"bundleIdentifier":"com.b","hide":"9","ignore":"0"},
             {"bundleIdentifier":"com.c","hide":"0","ignore":"2"}]
            """)
        XCTAssertEqual(result.elements.map { $0.bundleIdentifier }, ["com.a", "com.c"])
        XCTAssertEqual(result.skipped, 1)
    }

    func testANonObjectElementIsSkipped() throws {
        let result = try decode(#"[3, {"bundleIdentifier":"com.a","hide":"1","ignore":"0"}]"#)
        XCTAssertEqual(result.elements.map { $0.bundleIdentifier }, ["com.a"])
        XCTAssertEqual(result.skipped, 1)
    }

    func testAValueThatIsNotAnArrayFails() {
        XCTAssertThrowsError(try decode(#"{"bundleIdentifier":"com.a"}"#))
    }
}

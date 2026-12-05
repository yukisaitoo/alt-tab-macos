import XCTest

final class ExceptionEntryTests: XCTestCase {
    private func decode(_ json: String) throws -> ExceptionEntry {
        try JSONDecoder().decode(ExceptionEntry.self, from: Data(json.utf8))
    }

    func testAnEntrySavedWithoutTheDockKeyReadsWithTheDockPreviewShown() throws {
        let e = try decode(#"{"bundleIdentifier":"com.apple.FaceTime","hide":"2","ignore":"0"}"#)
        XCTAssertEqual(e, ExceptionEntry(bundleIdentifier: "com.apple.FaceTime", hide: .whenNoOpenWindow, ignore: .none))
    }

    func testTheDockKeyIsRead() throws {
        XCTAssertTrue(try decode(#"{"bundleIdentifier":"com.a","hide":"0","ignore":"0","hideDockPreview":true}"#).hideDockPreview)
    }

    func testASingleTitlePatternReadsAsAList() throws {
        XCTAssertEqual(try decode(#"{"bundleIdentifier":"com.a","hide":"3","ignore":"0","windowTitleContains":"Debug"}"#).windowTitleContains,
                       ["Debug"])
    }

    func testAnEntrySurvivesASaveAndRead() throws {
        let e = ExceptionEntry(bundleIdentifier: "com.a", hide: .windowTitleContains, ignore: .whenFullscreen,
                               windowTitleContains: ["x", "y"], hideDockPreview: true)
        XCTAssertEqual(try JSONDecoder().decode(ExceptionEntry.self, from: JSONEncoder().encode(e)), e)
    }
}

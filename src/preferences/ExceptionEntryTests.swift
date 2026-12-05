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

    func testARetiredHideValueReadsAsDontHideAndKeepsTheOtherRules() throws {
        let e = try decode(#"{"bundleIdentifier":"com.a","hide":"3","ignore":"2","windowTitleContains":["Debug"],"hideDockPreview":true}"#)
        XCTAssertEqual(e, ExceptionEntry(bundleIdentifier: "com.a", hide: .none, ignore: .whenFullscreen, hideDockPreview: true))
    }

    func testAnEntrySurvivesASaveAndRead() throws {
        let e = ExceptionEntry(bundleIdentifier: "com.a", hide: .always, ignore: .whenFullscreen, hideDockPreview: true)
        XCTAssertEqual(try JSONDecoder().decode(ExceptionEntry.self, from: JSONEncoder().encode(e)), e)
    }
}

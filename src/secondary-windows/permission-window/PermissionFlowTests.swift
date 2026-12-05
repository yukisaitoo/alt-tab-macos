import XCTest

final class PermissionFlowTests: XCTestCase {
    /// Accessibility first; `.skipped` resolves Screen Recording like `.granted`; revoking Accessibility walks
    /// back to step 1, because the step is derived from status, never from a stored cursor.
    func testLiveStepIsAccessibilityThenScreenRecordingThenNone() {
        XCTAssertEqual(PermissionFlow.liveStep(accessibility: .notGranted, screenRecording: .notGranted), .accessibility)
        XCTAssertEqual(PermissionFlow.liveStep(accessibility: .granted, screenRecording: .notGranted), .screenRecording)
        XCTAssertNil(PermissionFlow.liveStep(accessibility: .granted, screenRecording: .granted))
        XCTAssertNil(PermissionFlow.liveStep(accessibility: .granted, screenRecording: .skipped))
        XCTAssertEqual(PermissionFlow.liveStep(accessibility: .notGranted, screenRecording: .granted), .accessibility)
    }

    /// A step not yet reached is `.upcoming` even with the same status it has while live; a resolved step stays
    /// `.done` while an earlier one is live again.
    func testCardStateIsPositional() {
        XCTAssertEqual(PermissionFlow.state(of: .accessibility, accessibility: .notGranted, screenRecording: .notGranted), .live)
        XCTAssertEqual(PermissionFlow.state(of: .screenRecording, accessibility: .notGranted, screenRecording: .notGranted), .upcoming)
        XCTAssertEqual(PermissionFlow.state(of: .accessibility, accessibility: .granted, screenRecording: .notGranted), .done)
        XCTAssertEqual(PermissionFlow.state(of: .screenRecording, accessibility: .granted, screenRecording: .skipped), .done)
        XCTAssertEqual(PermissionFlow.state(of: .screenRecording, accessibility: .notGranted, screenRecording: .granted), .done)
    }

    func testWaiveIsOfferedOnlyOnTheScreenRecordingStep() {
        XCTAssertTrue(PermissionFlow.showsWaiveOption(accessibility: .granted, screenRecording: .notGranted))
        XCTAssertFalse(PermissionFlow.showsWaiveOption(accessibility: .notGranted, screenRecording: .notGranted))
        XCTAssertFalse(PermissionFlow.showsWaiveOption(accessibility: .granted, screenRecording: .granted))
        XCTAssertFalse(PermissionFlow.showsWaiveOption(accessibility: .granted, screenRecording: .skipped))
    }

    func testOnlyASkippedScreenRecordingOffersGrantOnceAccessibilityIsGranted() {
        XCTAssertTrue(PermissionFlow.offersGrantAfterSkip(accessibility: .granted, screenRecording: .skipped))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(accessibility: .granted, screenRecording: .granted))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(accessibility: .granted, screenRecording: .notGranted))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(accessibility: .notGranted, screenRecording: .skipped))
    }

    func testPrimaryActionGrantsUntilCompleteThenCloses() {
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .notGranted, screenRecording: .notGranted), .grant)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: .notGranted), .grant)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: .granted), .close)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: .skipped), .close)
    }

    /// Right after Grant on a skipped step the status still reads `.skipped`; the window must offer to grant, not close.
    func testAnUndoneSkipShowsTheStepLiveBeforeTheCheckReports() {
        let shown = PermissionFlow.shownScreenRecording(.skipped, skipPreference: false)
        XCTAssertEqual(shown, .notGranted)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: shown), .grant)
        XCTAssertEqual(PermissionFlow.shownScreenRecording(.skipped, skipPreference: true), .skipped)
        XCTAssertEqual(PermissionFlow.shownScreenRecording(.granted, skipPreference: false), .granted)
        XCTAssertEqual(PermissionFlow.shownScreenRecording(.notGranted, skipPreference: false), .notGranted)
    }
}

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
        XCTAssertTrue(PermissionFlow.offersGrantAfterSkip(.screenRecording, accessibility: .granted, screenRecording: .skipped))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(.screenRecording, accessibility: .granted, screenRecording: .granted))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(.screenRecording, accessibility: .granted, screenRecording: .notGranted))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(.accessibility, accessibility: .granted, screenRecording: .skipped))
        XCTAssertFalse(PermissionFlow.offersGrantAfterSkip(.screenRecording, accessibility: .notGranted, screenRecording: .skipped))
    }

    func testPrimaryActionGrantsUntilCompleteThenCloses() {
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .notGranted, screenRecording: .notGranted), .grant)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: .notGranted), .grant)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: .granted), .close)
        XCTAssertEqual(PermissionFlow.primaryAction(accessibility: .granted, screenRecording: .skipped), .close)
    }
}

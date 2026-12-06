import XCTest

/// Pins the window lifecycle: the AX element end policy and the reducer's lifecycle transitions. See
/// WindowLifecycleSpecs.md.
final class WindowLifecycleTests: XCTestCase {
    private static let reaperPid: pid_t = 15690
    private static let finderPid: pid_t = 681
    private static let reaperMainWid: CGWindowID = 4274   // "Country Dance - REAPER v7.78"

    /// A one-Space state with the REAPER and Finder apps, the given windows and the given frontmost pid.
    private func state(_ windows: [TrackedWindow], frontmost: pid_t) -> TrackedWindowState {
        var s = TrackedWindowState()
        s.windows = windows
        s.apps[Self.reaperPid] = TrackedApp(state: ApplicationState(pid: Self.reaperPid,
            bundleIdentifier: "com.cockos.reaper", localizedName: "REAPER", isHidden: false),
            isActive: frontmost == Self.reaperPid)
        s.apps[Self.finderPid] = TrackedApp(state: ApplicationState(pid: Self.finderPid,
            bundleIdentifier: "com.apple.finder", localizedName: "Finder", isHidden: false),
            isActive: frontmost == Self.finderPid)
        s.frontmostPid = frontmost
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1]
        return s
    }

    // MARK: AX element end policy

    func testAxNodeReplacementAlwaysKeepsTheWindow() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .foundReplacement, surfacePresent: false,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: false), .replacementFound)
    }

    func testAxDestroyAndWindowServerAbsenceConfirmClose() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .noAnswer, surfacePresent: false,
            isTabbed: true, groupShrank: false, groupGone: false, axQueryCoversWindow: false, appHidden: false), .confirmedClosed)
    }

    func testRetainedSurfaceDoesNotShieldSemanticClose() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: false), .confirmedClosed)
    }

    func testWholeTabGroupCloseConfirmsWhenNoPublishedWindowHostsTheGroup() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: false, groupGone: true, axQueryCoversWindow: true, appHidden: false), .confirmedClosed)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .noAnswer, surfacePresent: true,
            isTabbed: true, groupShrank: false, groupGone: true, axQueryCoversWindow: true, appHidden: false), .inconclusive)
    }

    func testHiddenAppAbsenceRemainsPending() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: true), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: true, groupGone: true, axQueryCoversWindow: true, appHidden: true), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: false,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: true), .confirmedClosed)
    }

    func testAmbiguousTabAndOutOfScopeAbsencesRemainPending() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: false), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: false, appHidden: false), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: true, groupGone: false, axQueryCoversWindow: true, appHidden: false), .confirmedClosed)
    }

    /// A background tab adopted by inactive-tab discovery and never selected has no tab count of its own.
    /// Its element ends while it lives (an app rebuilding its tree) and the app rebuilt its `AXTabGroup` too,
    /// so no published window names the old group token. A live sibling must still be asked and keep it,
    /// or `groupGone` alone condemns a live tab.
    func testATabWithoutItsOwnCountStillAsksItsSiblings() {
        let evidence = AxElementEndPolicy.siblingEvidence(siblings: [2, 3], previousTabCount: nil) { wid in
            (present: wid == 3, tabCount: nil)
        }
        XCTAssertTrue(evidence.mayLive)
        XCTAssertFalse(evidence.shrank)
    }

    func testAShrinkIsJudgedAgainstTheTabsOwnCount() {
        XCTAssertTrue(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: 3) { _ in (true, 2) }.shrank)
        XCTAssertFalse(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: 3) { _ in (true, 3) }.shrank)
        XCTAssertFalse(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: nil) { _ in (true, 1) }.shrank)
        XCTAssertFalse(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: 3) { _ in (false, nil) }.mayLive)
    }

    /// A tab is judged on its group's evidence before AX coverage is consulted: coverage governs non-tab windows.
    func testATabCloseDoesNotNeedAxCoverage() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: true, groupGone: false, axQueryCoversWindow: false, appHidden: false), .confirmedClosed)
    }

    // MARK: lifecycle transitions in the reducer

    func testWindowServerDestroyRetiresTheSurfaceBeforeRemovingIt() throws {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Main", order: 0)],
            frontmost: Self.reaperPid)
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperMainWid))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.lifecycle, .surfaceEnded)
        let retirement = try XCTUnwrap(effects.firstIndex(of: .retireSurface(Self.reaperMainWid)))
        let removal = try XCTUnwrap(effects.firstIndex(of: .removeWindow(Self.reaperMainWid)))
        XCTAssertLessThan(retirement, removal)
    }

    func testAxElementEndWaitsForCrossSourceReconciliation() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Main", order: 0)],
            frontmost: Self.reaperPid)
        let effects = WindowEventReducer.reduce(&s, .axElementEnded(wid: Self.reaperMainWid))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.lifecycle, .axElementEnded)
        XCTAssertTrue(effects.contains(.reconcileAxElementEnd(Self.reaperMainWid)))
        XCTAssertFalse(effects.contains(.removeWindow(Self.reaperMainWid)))
        _ = WindowEventReducer.reduce(&s, .axElementReconciled(
            wid: Self.reaperMainWid, verdict: .inconclusive))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.lifecycle, .replacementPending)
    }

    func testAxElementEndHidesTheWindowOnlyOnceItLeftTheScreen() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Main", order: 0)],
            frontmost: Self.reaperPid)
        s.windows[0].isOrderedIn = true
        _ = WindowEventReducer.reduce(&s, .axElementEnded(wid: Self.reaperMainWid))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.isClosingOffScreen(appHidden: false), false)
        _ = WindowEventReducer.reduce(&s, .windowOrderedOut(wid: Self.reaperMainWid, inSpaceTransition: false))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.isClosingOffScreen(appHidden: false), true)
        _ = WindowEventReducer.reduce(&s, .axElementReconciled(
            wid: Self.reaperMainWid, verdict: .replacementFound))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.isClosingOffScreen(appHidden: false), false)
    }

    func testHiddenAppElementEndKeepsItsOffScreenWindow() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Main", order: 0)],
            frontmost: Self.reaperPid)
        _ = WindowEventReducer.reduce(&s, .windowOrderedOut(wid: Self.reaperMainWid, inSpaceTransition: false))
        _ = WindowEventReducer.reduce(&s, .axElementEnded(wid: Self.reaperMainWid))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.isClosingOffScreen(appHidden: true), false)
        XCTAssertEqual(s.window(Self.reaperMainWid)?.isClosingOffScreen(appHidden: false), true)
        _ = WindowEventReducer.reduce(&s, .axElementReconciled(
            wid: Self.reaperMainWid, verdict: .inconclusive))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.isClosingOffScreen(appHidden: false), false)
    }

    func testAxReplacementHealsWhileConfirmedCloseRemoves() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Main", order: 0)],
            frontmost: Self.reaperPid)
        _ = WindowEventReducer.reduce(&s, .axElementEnded(wid: Self.reaperMainWid))
        let healed = WindowEventReducer.reduce(&s, .axElementReconciled(
            wid: Self.reaperMainWid, verdict: .replacementFound))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.lifecycle, .alive)
        XCTAssertFalse(healed.contains(.removeWindow(Self.reaperMainWid)))
        _ = WindowEventReducer.reduce(&s, .axElementEnded(wid: Self.reaperMainWid))
        let closed = WindowEventReducer.reduce(&s, .axElementReconciled(
            wid: Self.reaperMainWid, verdict: .confirmedClosed))
        XCTAssertEqual(s.window(Self.reaperMainWid)?.lifecycle, .confirmedClosed)
        XCTAssertTrue(closed.contains(.removeWindow(Self.reaperMainWid)))
    }
}

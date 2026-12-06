import XCTest

/// Pins the split between the two Space-switch reactions: the leading edge reads the topology and nothing
/// else, the trailing edge keeps the work that has to wait for the transition's storm to be over. Drives
/// `WindowEventReducer.reduce` directly to assert each branch's exact effect list. See
/// WindowEventReducerSpaceSpecs.md.
final class WindowEventReducerSpaceTests: XCTestCase {

    private static let pid: pid_t = 4711
    private static let widA: CGWindowID = 5001
    private static let widB: CGWindowID = 5002

    /// One window on each of two Spaces, sitting on Space 1 — the shape a Space switch acts on.
    private func state() -> TrackedWindowState {
        var s = TrackedWindowState()
        s.windows = [trackedWindow(Self.widA, Self.pid, order: 0),
                     trackedWindow(Self.widB, Self.pid, order: 1, spaceIds: [2], spaceIndexes: [2])]
        s.apps[Self.pid] = TrackedApp(
            state: ApplicationState(pid: Self.pid, bundleIdentifier: "com.apple.TextEdit",
                                    localizedName: "TextEdit", isHidden: false),
            isActive: true)
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1, 2: 2]
        s.frontmostPid = Self.pid
        return s
    }

    // MARK: - A. The leading edge is the topology read, and nothing else

    /// The leading edge exists to make ONE cheap fact current before the summon that follows it. A repaint
    /// here is the trap: the per-window membership and the WindowServer re-query have not run yet, so it
    /// draws the transition's window storm mid-churn and the list re-orders under the user. Exact equality,
    /// so re-adding any of it fails here rather than in a live run weeks later.
    func testSpaceTransitionStartedEmitsTheTopologyReadAlone() {
        var s = state()
        let effects = WindowEventReducer.reduce(&s, .spaceTransitionStarted)
        XCTAssertEqual(effects, [.refreshSpacesTopology])
    }

    /// It asks the shell to re-read `Spaces`; it is not a place to write the model. The per-window
    /// correction that follows a Space switch belongs to `.spacesSynced`, on real CGS answers.
    func testSpaceTransitionStartedTouchesNoWindowState() {
        var s = state()
        let before = s.windows
        _ = WindowEventReducer.reduce(&s, .spaceTransitionStarted)
        XCTAssertEqual(s.windows, before)
        XCTAssertEqual(s.visibleSpaces, [1])
    }

    // MARK: - B. The trailing edge keeps the expensive half

    /// The half that has to wait for the transition's create/destroy storm to be over: an early answer here
    /// describes a state that stops being true a frame later, and would be written onto `spaceIds` as
    /// authoritative. Collapsing the two branches would either run this early or drop it.
    func testSpaceChangeSettledKeepsMembershipAndTheStateRequery() {
        var s = state()
        let effects = WindowEventReducer.reduce(&s, .spaceChangeSettled)
        XCTAssertTrue(effects.contains(.refreshSpacesTopologyAndSync))
        XCTAssertTrue(effects.contains(.queryWindowServerState(wids: [Self.widA, Self.widB])))
        XCTAssertTrue(effects.contains(.checkShortcutsForFocusedWindow))
        XCTAssertTrue(effects.contains { if case .refreshUi = $0 { return true } else { return false } })
        XCTAssertFalse(effects.contains(.refreshSpacesTopology),
                       "the settled pass owns the full refresh; emitting the leading edge's cheap read too "
                       + "would re-read the topology twice for nothing")
    }

    /// Every capture costs the OS's permission service three signature validations, and recapturing every
    /// window on every Space switch was enough to exhaust it on a busy desktop. Only the arriving
    /// Space's windows are recaptured; a window on a Space that is not on screen keeps its thumbnail.
    func testSpaceChangeSettledRecapturesOnlyWindowsOnVisibleSpaces() {
        var s = state()
        let effects = WindowEventReducer.reduce(&s, .spaceChangeSettled)
        XCTAssertTrue(effects.contains(.refreshUi(wids: [Self.widA], onlyWhileSwitcherOpen: false)),
                      "widA is on the visible Space 1, so the switch should recapture it")
        XCTAssertFalse(effects.contains {
            if case .refreshUi(let wids, _) = $0 { return wids.contains(Self.widB) } else { return false }
        },
                       "widB is on Space 2, which is not on screen: recapturing it costs the OS for nothing")
    }

    // MARK: - C. Scope and completion are separate facts: silence is skipped, an answer is applied

    /// A window outside `queried` keeps its Space and phantom state, because the map cannot place it. The pass
    /// captures its wid list on main, queries off-main, and lands later, so a window discovered in that gap is
    /// in the model but was never asked about.
    func testAnAnswerDoesNotWipeAWindowItNeverAskedAbout() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spacesSynced(windowToSpaces: [Self.widA: [1]],
            queried: [Self.widA], answered: [Self.widA], placedByWindowServer: [], topologyChanged: false))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [2], "widB was never queried, so nothing was learnt")
        XCTAssertFalse(s.isPhantom(s.windows[1]))
    }

    /// Skipping is for SILENCE only. `Spaces.query` enumerates every Space and keeps whatever CGS lists, so
    /// the map is not limited to the wids the pass asked about — a window appended mid-flight is usually in
    /// it, and that answer beats the current-Space GUESS its discovery fell back on when its own per-window
    /// query came back empty. Dropping it would leave the window drawn under the wrong Space.
    func testAnAnswerIsAppliedEvenToAWindowItNeverAskedAbout() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spacesSynced(windowToSpaces: [Self.widB: [1]],
            queried: [Self.widA], answered: [Self.widA, Self.widB],
            placedByWindowServer: [], topologyChanged: false))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [1])
    }

    /// A wid the pass asked about whose direct query FAILED: attempted is not answered, so this is silence
    /// and the window keeps its last membership.
    func testAQueriedWindowWhoseDirectQueryFailedKeepsItsLastMembership() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spacesSynced(windowToSpaces: [Self.widA: [1]],
            queried: [Self.widA, Self.widB], answered: [Self.widA],
            placedByWindowServer: [], topologyChanged: false))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [2])
        XCTAssertFalse(s.isPhantom(s.windows[1]))
    }

    /// The other half, which must keep working: a wid the pass DID ask about, answered `[]`, and the
    /// WindowServer does not place either. THAT is CGS answering "no Space", and it is what retires a group's
    /// dead members and hands a closed window to the sweep, so neither skip above may swallow it.
    func testAnExplicitEmptyAnswerWipesAQueriedWindow() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spacesSynced(
            windowToSpaces: [Self.widA: [1], Self.widB: []], queried: [Self.widA, Self.widB],
            answered: [Self.widA, Self.widB], placedByWindowServer: [], topologyChanged: false))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [])
        XCTAssertTrue(s.isPhantom(s.windows[1]))
    }

    // MARK: - D. An empty Space answer is not evidence on its own

    /// CGS answers a non-NULL EMPTY array for a wid it has no record of at all — measured on macOS 26 for
    /// wid 0, 1, 999999 and UINT32_MAX — so "this window is on no Space" and "there is no such window" reach
    /// the reducer as the same value, and the strong phantom signal would hide the window on both. When the
    /// WindowServer contradicts the emptiness (it knows the wid and places it on a Space), the window keeps
    /// the last membership CGS itself reported instead of being wiped and hidden with no way back.
    func testAContradictedEmptyKeepsTheLastKnownMembership() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spacesSynced(
            windowToSpaces: [Self.widA: [1], Self.widB: []], queried: [Self.widA, Self.widB],
            answered: [Self.widA, Self.widB], placedByWindowServer: [Self.widB], topologyChanged: false))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [2], "the last CGS-reported membership, not a guess")
        XCTAssertFalse(s.isPhantom(s.windows[1]))
    }

    /// The contradiction must not resurrect a window CGS places somewhere new: a real answer always wins over
    /// the keep, or a window that genuinely moved Space would be frozen at its old one.
    func testAPlacedWindowStillTakesItsNewSpace() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spacesSynced(windowToSpaces: [Self.widA: [1], Self.widB: [1]],
            queried: [Self.widA, Self.widB], answered: [Self.widA, Self.widB],
            placedByWindowServer: [Self.widB], topologyChanged: false))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [1])
    }

    // MARK: - E. A transition that never commits, and transitions that overlap

    /// **A swipe the user abandons.** Three fingers travel a little and lift below the Dock's commit
    /// threshold: the WindowServer really does begin moving windows, so the transition's leading edge fires,
    /// and then the Space it settles on is the one it started on. Nothing changed, and the reducer must
    /// agree that nothing changed — a model that took the START of a transition as its answer would be left
    /// filtering and sorting for a Space the user never reached, with no second event coming to correct it.
    func testATransitionThatNeverCommitsLeavesTheModelWhereItWas() {
        var s = state()
        let before = s.windows
        _ = WindowEventReducer.reduce(&s, .spaceTransitionStarted)
        _ = WindowEventReducer.reduce(&s, .spaceChangeSettled)
        XCTAssertEqual(s.visibleSpaces, [1])
        XCTAssertEqual(s.windows, before, "an abandoned transition is not evidence about any window")
        // the requery answers with the Spaces the windows started on, and every window stays where it was
        _ = WindowEventReducer.reduce(&s, .spacesSynced(windowToSpaces: [Self.widA: [1], Self.widB: [2]],
            queried: [Self.widA, Self.widB], answered: [Self.widA, Self.widB], placedByWindowServer: [],
            topologyChanged: false))
        XCTAssertEqual(s.windows.map { $0.spaceIds }, before.map { $0.spaceIds })
        XCTAssertFalse(s.windows.contains { s.isPhantom($0) })
    }

    /// The settled pass still asks, even when nothing moved. The reducer cannot know the swipe was abandoned
    /// — only the answer can say so — so the requery is what makes the two cases converge rather than the
    /// reducer guessing between them.
    func testAnAbandonedTransitionStillRequeries() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, .spaceTransitionStarted)
        let effects = WindowEventReducer.reduce(&s, .spaceChangeSettled)
        XCTAssertTrue(effects.contains(.refreshSpacesTopologyAndSync))
        XCTAssertTrue(effects.contains(.queryWindowServerState(wids: [Self.widA, Self.widB])))
    }

    /// **Swipes faster than the animation.** Each one starts a transition while the last is still running, so
    /// the leading edges arrive back to back with no settle between them. The edge carries no per-transition
    /// state, so a second one must be exactly the first — anything accumulated here would be a leak that
    /// grows with how fast the user swipes.
    func testOverlappingTransitionsAreIdempotent() {
        var s = state()
        let first = WindowEventReducer.reduce(&s, .spaceTransitionStarted)
        let snapshot = s.windows
        let second = WindowEventReducer.reduce(&s, .spaceTransitionStarted)
        XCTAssertEqual(first, second)
        XCTAssertEqual(s.windows, snapshot)
    }

    // MARK: - F. A window admitted on attention learns its Space when its discovery lands

    private func discoveryLanded(_ wid: CGWindowID, spaceIds: [UInt64]) -> ReducerInput {
        .discoveryLanded(wid: wid, accepted: true, newlyTracked: false, adoptedAsInactiveTab: false,
                         spaceMembership: .known(spaceIds), isOrderedIn: true, tabGroup: .standalone)
    }

    /// Without the membership, the app confirming the close is read as out of scope and the window is kept.
    func testAWindowAdmittedOnAttentionLearnsItsSpaceWhenDiscoveryLands() {
        var s = state()
        _ = WindowEventReducer.reduce(&s, discoveryLanded(Self.widA, spaceIds: [1]))
        XCTAssertEqual(s.window(Self.widA)?.spaceMembershipObservation, .known([1]))
    }

    func testALaterDiscoveryDoesNotOverwriteAnObservedMembership() {
        var s = state()
        s.windows[1].spaceMembershipObservation = .known([2])
        _ = WindowEventReducer.reduce(&s, discoveryLanded(Self.widB, spaceIds: [1]))
        XCTAssertEqual(s.window(Self.widB)?.spaceMembershipObservation, .known([2]))
        XCTAssertEqual(s.window(Self.widB)?.spaceIds, [2])
    }

    // MARK: - G. A window discovered with no frame asks the WindowServer for one

    /// A window created at 0x0 and sized a millisecond later: the resize arrived while it was untracked,
    /// nothing re-read the frame, and the tile kept a 0x0 window whose capture never matched it.
    func testADiscoveryWithNoFrameAsksTheWindowServerForOne() {
        var s = state()
        s.windows[0].size = CGSize(width: 0, height: 0)
        let effects = WindowEventReducer.reduce(&s, discoveryLanded(Self.widA, spaceIds: [1]))
        XCTAssertTrue(effects.contains(.queryWindowServerState(wids: [Self.widA])))
    }

    func testADiscoveryWithAFrameAsksNothingMore() {
        var s = state()
        let effects = WindowEventReducer.reduce(&s, discoveryLanded(Self.widA, spaceIds: [1]))
        XCTAssertFalse(effects.contains(.queryWindowServerState(wids: [Self.widA])))
    }

    // MARK: - H. A member that left a fullscreen group lends the group nothing

    /// A tab dragged out of a fullscreen window onto its own fullscreen Space still carries the membership
    /// until normalize unlinks it. It is a separate window by then, so the remaining representative, still
    /// waiting for its own capture, must not borrow its pixels.
    func testARepresentativeDoesNotBorrowTheThumbnailOfAMemberThatLeft() {
        let frame = (size: CGSize(width: 1440, height: 900), position: CGPoint.zero)
        var rep = trackedWindow(1, Self.pid, order: 0, spaceIds: [2], spaceIndexes: [2],
            size: frame.size, position: frame.position, isOrderedIn: true)
        rep.isFullscreen = true
        rep.hasThumbnail = false
        var departed = trackedWindow(2, Self.pid, order: 1, spaceIds: [3], spaceIndexes: [3],
            size: frame.size, position: frame.position)
        departed.isFullscreen = true
        var s = state()
        s.windows = [rep, departed]
        s.visibleSpaces = [2]
        s.spaceIndexById = [2: 2, 3: 3]
        s.formGroup([2, 1], representative: 1, reason: "fixture")
        let effects = WindowEventReducer.reconcile(&s)
        XCTAssertNil(s.groups.groupId(of: 2), "precondition: normalize unlinked the departed member")
        XCTAssertFalse(effects.contains(.copyThumbnail(from: 2, to: 1)), "effects were \(effects)")
    }
}

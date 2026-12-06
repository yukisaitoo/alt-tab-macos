import XCTest

final class WindowEventReducerDiscoveryTests: XCTestCase {
    private func geometry(_ state: inout TrackedWindowState, _ now: TimeInterval, wid: CGWindowID = 7,
                          resized: Bool = false, transitioning: Bool = false) -> [ReducerEffect] {
        state.now = now
        return WindowEventReducer.reduce(&state, .windowMovedOrResized(wid: wid, resized: resized,
            inSpaceTransition: transitioning))
    }

    private func landed(_ state: inout TrackedWindowState, accepted: Bool) {
        _ = WindowEventReducer.reduce(&state, .discoveryLanded(wid: 7, accepted: accepted, newlyTracked: false,
            adoptedAsInactiveTab: false, spaceMembership: .unavailable, isOrderedIn: true, tabGroup: .unknown))
    }

    func testFrameByFrameRejectedPopupDiscoversOncePerSecond() {
        var state = TrackedWindowState()
        var discoveries = 0
        for frame in 0..<180 {
            discoveries += geometry(&state, Double(frame) / 60).filter { $0 == .discoverWindow(wid: 7) }.count
            landed(&state, accepted: false)
        }
        XCTAssertEqual(discoveries, 3)
    }

    func testInFlightDiscoveryAlsoCapsSubsequentMoves() {
        var state = TrackedWindowState()
        XCTAssertEqual(geometry(&state, 4), [.discoverWindow(wid: 7)])
        XCTAssertEqual(geometry(&state, 4.01), [])
        XCTAssertEqual(geometry(&state, 4.99), [])
        XCTAssertEqual(geometry(&state, 5), [.discoverWindow(wid: 7)])
    }

    func testZeroSizeCreationKeepsItsFirstMoveAndResizeDiscovery() {
        var state = TrackedWindowState()
        XCTAssertEqual(WindowEventReducer.reduce(&state, .windowCreated(wid: 7, now: 4,
            inSpaceTransition: false)), [.discoverWindow(wid: 7)])
        landed(&state, accepted: false)
        XCTAssertEqual(geometry(&state, 4.01), [.discoverWindow(wid: 7)])
        landed(&state, accepted: false)
        XCTAssertEqual(geometry(&state, 4.02, resized: true), [.discoverWindow(wid: 7)])
        XCTAssertEqual(geometry(&state, 4.03, resized: true), [.discoverWindow(wid: 7)])
        XCTAssertEqual(geometry(&state, 4.04), [.discoverWindow(wid: 7)])
    }

    func testFocusAndOrderInCanDiscoverChangedSemanticsDuringCap() {
        for input in [ReducerInput.windowFocused(wid: 7, now: 4.01),
                      .windowOrderedIn(wid: 7, now: 4.01, inSpaceTransition: false)] {
            var state = TrackedWindowState()
            _ = geometry(&state, 4)
            XCTAssertTrue(WindowEventReducer.reduce(&state, input).contains(.discoverWindow(wid: 7)))
            XCTAssertNil(state.carried.moveDiscoveryAt[7])
        }
    }

    func testLaterMoveCanDiscoverChangedSemanticsWithoutExplicitSignals() {
        var state = TrackedWindowState()
        _ = geometry(&state, 4)
        landed(&state, accepted: false)
        XCTAssertEqual(geometry(&state, 5.01), [.discoverWindow(wid: 7)])
    }

    func testAdmissionClearsTheMoveAttempt() {
        var state = TrackedWindowState()
        _ = geometry(&state, 4)
        landed(&state, accepted: true)
        XCTAssertNil(state.carried.moveDiscoveryAt[7])
    }

    func testTrackedGeometryIsNeverCapped() {
        var state = TrackedWindowState()
        state.windows = [trackedWindow(7, 42, "Document", order: 0, size: CGSize(width: 300, height: 200),
            position: .zero, creationOrder: 0)]
        state.carried.moveDiscoveryAt[7] = 4
        for time in [4.01, 4.02, 4.03] {
            XCTAssertEqual(geometry(&state, time), [.queryWindowServerState(wids: [7])])
        }
    }

    func testDestroyAndCreateClearCapBeforeWindowIdReuse() {
        for input in [ReducerInput.windowDestroyed(wid: 7),
                      .windowCreated(wid: 7, now: 4.01, inSpaceTransition: false)] {
            var state = TrackedWindowState()
            _ = geometry(&state, 4)
            _ = WindowEventReducer.reduce(&state, input)
            XCTAssertNil(state.carried.moveDiscoveryAt[7])
            XCTAssertEqual(geometry(&state, 4.02), [.discoverWindow(wid: 7)])
        }
    }

    /// A wid that joined a Space untracked, or whose snapshots read transparent, and is destroyed before it
    /// lands leaves nothing behind for a later owner of the wid.
    func testDestroyDrainsTheUntrackedJoinAndTransparentRereads() {
        var s = TrackedWindowState()
        s.visibleSpaces = [1]
        _ = WindowEventReducer.reduce(&s, .spaceMembershipChanged(wid: 7, spaceId: 1, added: true, now: 1, inSpaceTransition: false))
        s.carried.transparentRereads[7] = 2
        XCTAssertEqual(s.carried.untrackedJoinedSpace[7], 1, "precondition: the join was recorded")
        _ = WindowEventReducer.reduce(&s, .windowDestroyed(wid: 7))
        XCTAssertNil(s.carried.untrackedJoinedSpace[7])
        XCTAssertNil(s.carried.transparentRereads[7])
    }

    func testSpaceTransitionDoesNotSpendTheFirstMoveAfterSettling() {
        var state = TrackedWindowState()
        _ = geometry(&state, 4)
        _ = WindowEventReducer.reduce(&state, .spaceTransitionStarted)
        XCTAssertEqual(geometry(&state, 4.01, transitioning: true), [])
        XCTAssertTrue(state.carried.moveDiscoveryAt.isEmpty)
        _ = WindowEventReducer.reduce(&state, .spaceChangeSettled)
        XCTAssertEqual(geometry(&state, 4.02), [.discoverWindow(wid: 7)])
    }

    func testEachWindowHasItsOwnLeadingAttempt() {
        var state = TrackedWindowState()
        _ = geometry(&state, 4)
        XCTAssertEqual(geometry(&state, 4.01, wid: 8), [.discoverWindow(wid: 8)])
        XCTAssertEqual(geometry(&state, 4.02), [])
    }

    func testLazyExpirationAndHardCapBoundMissingDestroyEvents() {
        var state = TrackedWindowState()
        for wid: CGWindowID in 1...300 {
            _ = geometry(&state, Double(wid) / 1000, wid: wid)
            XCTAssertLessThanOrEqual(state.carried.moveDiscoveryAt.count, 256)
        }
        XCTAssertNil(state.carried.moveDiscoveryAt[1])
        XCTAssertNotNil(state.carried.moveDiscoveryAt[300])
        _ = geometry(&state, 2, wid: 301)
        XCTAssertEqual(state.carried.moveDiscoveryAt, [301: 2])
    }

    private static let finderPid: pid_t = 42
    private static let outgoing: CGWindowID = 10
    private static let incoming: CGWindowID = 11

    /// Finder Cmd+T up to the moment attention names the new tab: the tab is created and joins the Space
    /// untracked, the tab it replaced leaves it (held), and attention admits the new wid from its row.
    private func cmdTAdmittedOnAttention(spaceIds: [UInt64] = [1],
                                         others: [TrackedWindow] = []) -> TrackedWindowState {
        var state = TrackedWindowState()
        state.windows = [trackedWindow(Self.outgoing, Self.finderPid, order: 0, isOrderedIn: true)] + others
        state.apps[Self.finderPid] = TrackedApp(state: ApplicationState(pid: Self.finderPid,
            bundleIdentifier: "com.apple.finder", localizedName: "Finder", isHidden: false), isActive: true)
        state.frontmostPid = Self.finderPid
        state.visibleSpaces = [1]
        state.spaceIndexById = [1: 1]
        reduce(&state, 1, .windowCreated(wid: Self.incoming, now: 1, inSpaceTransition: false))
        reduce(&state, 1.01, .spaceMembershipChanged(wid: Self.incoming, spaceId: 1, added: true, now: 1.01,
                                                     inSpaceTransition: false))
        reduce(&state, 1.02, .spaceMembershipChanged(wid: Self.outgoing, spaceId: 1, added: false, now: 1.02,
                                                     inSpaceTransition: false))
        state.windows.append(trackedWindow(Self.incoming, Self.finderPid, order: state.windows.count,
            spaceIds: spaceIds, spaceIndexes: spaceIds.map { _ in 1 }, isOrderedIn: !spaceIds.isEmpty))
        return state
    }

    @discardableResult
    private func reduce(_ state: inout TrackedWindowState, _ now: TimeInterval, _ input: ReducerInput) -> [ReducerEffect] {
        state.now = now
        return WindowEventReducer.reduce(&state, input)
    }

    @discardableResult
    private func landed(_ state: inout TrackedWindowState, _ now: TimeInterval, spaceIds: [UInt64] = [1]) -> [ReducerEffect] {
        reduce(&state, now, .discoveryLanded(wid: Self.incoming, accepted: true, newlyTracked: false,
            adoptedAsInactiveTab: false, spaceMembership: .known(spaceIds), isOrderedIn: !spaceIds.isEmpty,
            tabGroup: .standalone))
    }

    /// Finder Cmd+T with the app naming the new tab before its discovery: attention admits the wid from its
    /// WindowServer row, so the landing is not `newlyTracked`. It must still consume the handover recorded
    /// while the wid was untracked, or the edge and inheritance stay keyed on a tracked wid.
    func testAnAttentionAdmittedTabConsumesItsHandoverWhenDiscoveryLands() {
        var state = cmdTAdmittedOnAttention()
        XCTAssertNotNil(state.carried.pendingHandoverEdge[Self.incoming], "precondition: the edge waits for the wid")
        landed(&state, 1.1)
        XCTAssertEqual(state.window(Self.incoming)?.replacedWid, Self.outgoing)
        XCTAssertEqual(state.window(Self.outgoing)?.replacedByWid, Self.incoming)
        XCTAssertEqual(Set(state.groups.siblingWids(of: Self.incoming) ?? []), [Self.outgoing, Self.incoming])
        XCTAssertNil(state.carried.pendingHandoverEdge[Self.incoming])
        XCTAssertNil(state.carried.pendingGroupInheritance[Self.incoming])
        XCTAssertNil(state.carried.pendingFocusPromotion[Self.incoming])
        XCTAssertFalse(state.carried.recentlyCreated.contains(Self.incoming))
    }

    /// Attention admits a window whose row is not on screen yet with no Space; that is not a leave, so the
    /// handover still applies when the landing finds it on the Space.
    func testAnAttentionAdmittedTabWithNoSpaceYetStillTakesItsHandover() {
        var state = cmdTAdmittedOnAttention(spaceIds: [])
        reduce(&state, 1.05, .windowOrderedIn(wid: Self.incoming, now: 1.05, inSpaceTransition: false))
        landed(&state, 1.1)
        XCTAssertEqual(state.window(Self.incoming)?.replacedWid, Self.outgoing)
        XCTAssertEqual(Set(state.groups.siblingWids(of: Self.incoming) ?? []), [Self.outgoing, Self.incoming])
    }

    /// The same tab, superseded by the next one before its discovery lands: tracked by then, it left its Space
    /// through the tracked branch, so the landing must drop what it gathered rather than front a background tab.
    func testAnAttentionAdmittedTabSupersededBeforeItsLandingIsNotFronted() {
        var state = cmdTAdmittedOnAttention()
        reduce(&state, 1.2, .spaceMembershipChanged(wid: 12, spaceId: 1, added: true, now: 1.2, inSpaceTransition: false))
        reduce(&state, 1.21, .spaceMembershipChanged(wid: Self.incoming, spaceId: 1, added: false, now: 1.21,
                                                     inSpaceTransition: false))
        XCTAssertNotNil(state.carried.pendingFocusPromotion[Self.incoming], "precondition: the tracked leave drained nothing")
        let order = state.window(Self.incoming)?.lastFocusOrder
        landed(&state, 1.5, spaceIds: [])
        XCTAssertEqual(state.window(Self.incoming)?.lastFocusOrder, order)
        XCTAssertNil(state.carried.pendingFocusPromotion[Self.incoming])
        XCTAssertNil(state.carried.pendingHandoverEdge[Self.incoming])
        XCTAssertNil(state.carried.pendingGroupInheritance[Self.incoming])
    }

    /// Attention placed the new tab when the app named it; the user then moved to another app's window. The
    /// tab's landing after that groups it but does not take the front back.
    func testALateLandingOfAnAttentionAdmittedTabDoesNotRetakeTheFront() {
        let other: CGWindowID = 20, otherPid: pid_t = 43
        var state = cmdTAdmittedOnAttention(others: [trackedWindow(other, otherPid, order: 1,
            position: CGPoint(x: 500, y: 300), isOrderedIn: true)])
        state.apps[otherPid] = TrackedApp(state: ApplicationState(pid: otherPid, bundleIdentifier: "com.apple.Terminal",
            localizedName: "Terminal", isHidden: false), isActive: false)
        reduce(&state, 1.05, .attentionCommitted(wid: Self.incoming, observed: Self.incoming, at: 1.05))
        reduce(&state, 1.3, .attentionCommitted(wid: other, observed: other, at: 1.3))
        let effects = landed(&state, 1.6)
        XCTAssertEqual(state.mruFrontWid, other)
        XCTAssertFalse(effects.contains(.applyFocus(Self.incoming)))
        XCTAssertEqual(Set(state.groups.siblingWids(of: Self.incoming) ?? []), [Self.outgoing, Self.incoming])
    }
}

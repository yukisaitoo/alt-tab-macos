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
        state.windows = [TrackedWindow(id: "wid-7", wid: 7, pid: 42, title: "Document",
            size: CGSize(width: 300, height: 200), position: .zero,
            spaceIds: [1], spaceIndexes: [1], isOnAllSpaces: false, spaceIsBorrowed: false,
            isFullscreen: false, isFullscreenMirrored: false, isMinimized: false,
            isWindowlessApp: false, cgsPhantomLatch: false, lastFocusOrder: 0,
            creationOrder: 0, hasThumbnail: true)]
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
        XCTAssertNil(state.pendingFocusPromotion[Self.incoming])
        XCTAssertFalse(state.recentlyCreated.contains(Self.incoming))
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
        XCTAssertNotNil(state.pendingFocusPromotion[Self.incoming], "precondition: the tracked leave drained nothing")
        let order = state.window(Self.incoming)?.lastFocusOrder
        landed(&state, 1.5, spaceIds: [])
        XCTAssertEqual(state.window(Self.incoming)?.lastFocusOrder, order)
        XCTAssertNil(state.pendingFocusPromotion[Self.incoming])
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

/// A click on another window of a native-tab app while one of its tabs is still held must not fold that window into
/// the held group: a separate window sits at its own frame, a tab wears the held window's frame or none yet.
final class HeldGroupInheritanceTests: XCTestCase {
    private let pid: pid_t = 42
    private static let names: [CGWindowID: String] = [9: "Desktop", 10: "Documents", 11: "Recents", 20: "Applications", 30: "fs"]

    private func finder(_ wid: CGWindowID, order: Int, spaceIds: [UInt64] = [1], pos: CGPoint = CGPoint(x: 10, y: 10),
                        orderedIn: Bool = true) -> TrackedWindow {
        var w = trackedWindow(wid, pid, Self.names[wid] ?? "x\(wid)", order: order, spaceIds: spaceIds,
            spaceIndexes: spaceIds.map { _ in 1 }, position: pos, isOrderedIn: orderedIn)
        w.spaceMembershipObservation = spaceIds.isEmpty ? .unavailable : .known(spaceIds)
        return w
    }

    private func finderState(_ windows: [TrackedWindow]) -> TrackedWindowState {
        var s = TrackedWindowState()
        s.windows = windows
        s.apps[pid] = TrackedApp(state: ApplicationState(pid: pid, bundleIdentifier: "com.apple.finder",
            localizedName: "Finder", isHidden: false), isActive: true)
        s.frontmostPid = pid
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1]
        return s
    }

    private func isShown(_ s: TrackedWindowState, _ wid: CGWindowID) -> Bool {
        s.windows.contains { $0.wid == wid && !s.isTabbed($0) && !s.isPhantom($0) }
    }

    /// Several untracked joiners can name the leaving tab (a stale edge survives beside a fresh one). The pick
    /// must not depend on Dictionary order, which is seeded per process, or a replay disagrees with the live run.
    func testTheSuccessorAmongSeveralJoinersIsTheSameInEveryProcess() {
        var s = finderState([finder(10, order: 0)])
        s.carried.lastWindowCreatedAt = 0.9
        for wid: CGWindowID in 501...508 {
            s.carried.pendingHandoverEdge[wid] = .init(partnerWid: 10, pendingSideJoined: true)
        }
        _ = WindowEventReducer.reduce(&s, .spaceMembershipChanged(wid: 10, spaceId: 1, added: false, now: 1, inSpaceTransition: false))
        XCTAssertEqual(s.carried.pendingGroupInheritance[508], [10])
        XCTAssertEqual(Set(s.carried.pendingGroupInheritance.keys), [508])
    }

    /// Cmd+T on a one-tab Finder window, attention admits the new tab, then the user clicks another Finder window.
    func testClickingAnotherWindowWhileATabIsHeldKeepsItSeparate() {
        let r = TestReducerRunner(initial: finderState([finder(10, order: 0), finder(20, order: 1, pos: CGPoint(x: 500, y: 300))]))
        r.run([.input(.windowCreated(wid: 11, now: 1, inSpaceTransition: false)),
               .input(.spaceMembershipChanged(wid: 11, spaceId: 1, added: true, now: 1.01, inSpaceTransition: false)),
               .input(.spaceMembershipChanged(wid: 10, spaceId: 1, added: false, now: 1.02, inSpaceTransition: false)),
               .track(finder(11, order: 0)),
               .input(.attentionCommitted(wid: 11, observed: 11, at: 1.05)),
               .input(.attentionCommitted(wid: 20, observed: 20, at: 1.3))])
        XCTAssertNil(r.state.groups.groupId(of: 20))
        XCTAssertTrue(isShown(r.state, 20))
        XCTAssertEqual(r.violations, [])
    }

    /// A background Finder window with tabs goes fullscreen and Finder answers by activating its other window (the
    /// 2026-09-09 sequence, with tabs). Nothing repairs a wrong merge here, so the window would vanish for the session.
    func testATabbedWindowGoingFullscreenDoesNotSwallowTheWindowTheAppActivates() {
        var s = finderState([finder(10, order: 1), finder(9, order: 2, spaceIds: [], orderedIn: false),
                             finder(20, order: 0, pos: CGPoint(x: 500, y: 300))])
        _ = s.formGroup([10, 9], representative: 10, reason: "fixture")
        s.windows[1].spaceIds = [1]
        s.windows[1].spaceIsBorrowed = true
        let r = TestReducerRunner(initial: s)
        r.run([.input(.windowCreated(wid: 30, now: 1, inSpaceTransition: false)),
               .input(.spaceMembershipChanged(wid: 10, spaceId: 1, added: false, now: 1.02, inSpaceTransition: true)),
               .input(.attentionCommitted(wid: 20, observed: 20, at: 1.5))])
        XCTAssertNil(r.state.groups.groupId(of: 20))
        r.run([.setSpaces(visible: [2], index: (2, 2)),
               .input(.spaceMembershipChanged(wid: 10, spaceId: 2, added: true, now: 1.8, inSpaceTransition: true)),
               .input(.windowServerStateRead([WsWindowSnapshot(wid: 10, position: .zero, size: CGSize(width: 1440, height: 900),
                   isFullscreen: true, isVisible: true)])),
               .input(.spaceChangeSettled),
               .input(.holdReleaseCheck(wid: 10, attempt: 0)),
               .input(.titleAndTabsRead(wid: 20, tabGroup: .standalone, reconcileTabs: true, changedSoFar: false)),
               .input(.titleAndTabsRead(wid: 10, tabGroup: .group(titles: ["Documents", "Desktop"], token: nil),
                   reconcileTabs: true, changedSoFar: false))])
        XCTAssertNil(r.state.groups.groupId(of: 20))
        XCTAssertFalse(r.state.windows.first { $0.wid == 20 }.map { r.state.isTabbed($0) } ?? true)
    }
}

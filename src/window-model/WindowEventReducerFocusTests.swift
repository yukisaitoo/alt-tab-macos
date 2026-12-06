import XCTest

/// Pins what may move the window order, and what may not. See WindowEventReducerFocusSpecs.md.
final class WindowEventReducerFocusTests: XCTestCase {

    private static let reaperPid: pid_t = 15690
    private static let finderPid: pid_t = 681
    private static let reaperMainWid: CGWindowID = 4274   // "Country Dance - REAPER v7.78"
    private static let reaperDialogWid: CGWindowID = 4557 // "Insert Multiple Media Items"
    private static let finderWid: CGWindowID = 664        // "Liebesleid"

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

    private func order(_ state: TrackedWindowState, _ wid: CGWindowID) -> Int? {
        state.window(wid)?.lastFocusOrder
    }

    private func placeholder(order: Int) -> TrackedWindow {
        TrackedWindow(id: "pid-\(Self.reaperPid)", wid: nil, pid: Self.reaperPid,
            isWindowlessApp: true, lastFocusOrder: order)
    }

    func testActivatingWindowlessAppUpdatesItsRecentPosition() {
        var front = trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 0)
        front.focusedAt = 10
        var s = state([front, placeholder(order: 1)], frontmost: Self.finderPid)
        s.now = 20
        let effects = WindowEventReducer.reduce(&s, .appActivated(pid: Self.reaperPid, now: s.now))
        XCTAssertEqual(s.windows.first { $0.isWindowlessApp }?.lastFocusOrder, 0)
        XCTAssertEqual(s.windows.first { $0.isWindowlessApp }?.focusedAt, 20)
        XCTAssertEqual(order(s, Self.finderWid), 1)
        XCTAssertTrue(effects.contains { if case .refreshUi = $0 { return true }; return false })
        s.now = 30
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: Self.finderWid,
            observed: Self.finderWid, at: s.now))
        XCTAssertEqual(s.windows.first { $0.isWindowlessApp }?.lastFocusOrder, 1)
    }

    func testLastWindowTransfersItsFocusHistoryToTheAppEntry() {
        var closed = trackedWindow(Self.reaperMainWid, Self.reaperPid, "Closed", order: 0)
        closed.focusedAt = 20
        var other = trackedWindow(Self.finderWid, Self.finderPid, "Other", order: 0)
        other.focusedAt = 10
        let entry = placeholder(order: 1)
        var s = state([other, entry], frontmost: Self.reaperPid)
        s.inheritWindowlessFocus(entry.id, replacing: [closed])
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.lastFocusOrder, 0)
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.focusedAt, 20)
        XCTAssertEqual(order(s, Self.finderWid), 1)
        _ = s.noteFocus(Self.finderWid, at: 30)
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.lastFocusOrder, 1)
    }

    func testDelayedCloseCannotPromoteTheAppAheadOfANewerFocus() {
        var closed = trackedWindow(Self.reaperMainWid, Self.reaperPid, "Closed", order: 1)
        closed.focusedAt = 10
        var other = trackedWindow(Self.finderWid, Self.finderPid, "Other", order: 0)
        other.focusedAt = 20
        let entry = placeholder(order: 1)
        var s = state([other, entry], frontmost: Self.finderPid)
        s.now = 30
        s.inheritWindowlessFocus(entry.id, replacing: [closed])
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.focusedAt, 10)
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.lastFocusOrder, 1)
        XCTAssertEqual(order(s, Self.finderWid), 0)
    }

    func testWindowlessEntryKeepsSeededRankThroughBatchRemoval() {
        let earlier = trackedWindow(900, 99, "Removed earlier", order: 0)
        let closed = trackedWindow(Self.reaperMainWid, Self.reaperPid, "Closed", order: 2)
        let first = trackedWindow(Self.finderWid, Self.finderPid, "First survivor", order: 0)
        let last = trackedWindow(901, Self.finderPid, "Last survivor", order: 1)
        let entry = placeholder(order: 2)
        var s = state([first, last, entry], frontmost: Self.finderPid)
        s.inheritWindowlessFocus(entry.id, replacing: [earlier, closed])
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.focusedAt, 0)
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.lastFocusOrder, 1)
        XCTAssertEqual(order(s, Self.finderWid), 0)
        XCTAssertEqual(order(s, 901), 2)
    }

    func testClosingSeveralWindowsKeepsTheAppsMostRecentPosition() {
        var recent = trackedWindow(Self.reaperMainWid, Self.reaperPid, "Recent", order: 0)
        recent.focusedAt = 20
        var older = trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Older", order: 2)
        older.focusedAt = 5
        var other = trackedWindow(Self.finderWid, Self.finderPid, "Other", order: 0)
        other.focusedAt = 10
        let entry = placeholder(order: 1)
        for removed in [[older, recent], [recent, older]] {
            var s = state([other, entry], frontmost: Self.reaperPid)
            s.inheritWindowlessFocus(entry.id, replacing: removed)
            XCTAssertEqual(s.windows.first { $0.id == entry.id }?.focusedAt, 20)
            XCTAssertEqual(s.windows.first { $0.id == entry.id }?.lastFocusOrder, 0)
        }
    }

    func testBulkClosePreservesTheRelativeOrderOfWindowlessApps() {
        let first = trackedWindow(Self.reaperMainWid, Self.reaperPid, "First", order: 0)
        let second = trackedWindow(900, 99, "Second", order: 1)
        let survivor = trackedWindow(Self.finderWid, Self.finderPid, "Survivor", order: 0)
        for pids in [[Self.reaperPid, 99], [99, Self.reaperPid]] {
            var s = state([survivor], frontmost: Self.finderPid)
            for pid in pids {
                let entry = TrackedWindow(id: "pid-\(pid)", wid: nil, pid: pid,
                    isWindowlessApp: true, lastFocusOrder: s.windows.count)
                s.windows.append(entry)
                s.inheritWindowlessFocus(entry.id, replacing: [first, second])
            }
            XCTAssertEqual(s.windows.sorted { $0.lastFocusOrder < $1.lastFocusOrder }.map { $0.pid },
                [Self.reaperPid, 99, Self.finderPid])
            XCTAssertEqual(Set(s.windows.map { $0.lastFocusOrder }), [0, 1, 2])
        }
    }

    /// The latch is the scenario, not a gate: `inheritWindowlessFocus` does not read it. The shell creates
    /// the placeholder because every remaining window is phantom, and the kernel inherits from that window.
    func testPhantomWindowTransfersItsFocusHistoryToTheAppEntry() {
        var phantom = trackedWindow(Self.reaperMainWid, Self.reaperPid, "Phantom", order: 0)
        phantom.focusedAt = 20
        phantom.cgsPhantomLatch = true
        var other = trackedWindow(Self.finderWid, Self.finderPid, "Other", order: 1)
        other.focusedAt = 10
        let entry = placeholder(order: 2)
        var s = state([phantom, other, entry], frontmost: Self.reaperPid)
        s.inheritWindowlessFocus(entry.id)
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.focusedAt, 20)
        XCTAssertEqual(s.windows.first { $0.id == entry.id }?.lastFocusOrder, 0)
        XCTAssertEqual(Set(s.windows.map { $0.lastFocusOrder }), [0, 1, 2])
    }

    func testNewWindowlessAppCannotInheritAnotherAppsFocus() {
        var other = trackedWindow(Self.finderWid, Self.finderPid, "Other", order: 0)
        other.focusedAt = 20
        let entry = placeholder(order: 1)
        var s = state([other, entry], frontmost: Self.finderPid)
        s.inheritWindowlessFocus(entry.id, replacing: [other])
        XCTAssertEqual(s.windows.first { $0.id == entry.id }, entry)
        XCTAssertEqual(order(s, Self.finderWid), 0)
    }

    func testStaleWindowlessEntryCannotClaimFocusForAnAppWithARealWindow() {
        let entry = placeholder(order: 2)
        var s = state([trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 0),
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Real", order: 1), entry], frontmost: Self.finderPid)
        let before = s.windows
        s.now = 20
        let effects = WindowEventReducer.reduce(&s, .appActivated(pid: Self.reaperPid, now: s.now))
        XCTAssertEqual(s.windows, before)
        XCTAssertTrue(effects.isEmpty)
    }

    // MARK: the front of the MRU after a removal

    /// Another app holds slot 1, but focus never crosses apps because a window closed: the frontmost app's
    /// own next window takes the front, and `.applyFocus` names it so the live model agrees.
    func testRemovingTheFocusedWindowPromotesTheFrontmostAppsNextWindow() {
        var s = state([
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Insert Multiple Media Items", order: 0),
            trackedWindow(Self.finderWid, Self.finderPid, "Liebesleid", order: 1),
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Country Dance - REAPER v7.78", order: 2),
        ], frontmost: Self.reaperPid)
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperDialogWid))
        XCTAssertTrue(effects.contains(.applyFocus(Self.reaperMainWid)))
        XCTAssertEqual(order(s, Self.reaperMainWid), 0)
    }

    /// An ordinary close of a background window leaves slot 0 alone — nothing to repair, nothing bumped.
    func testRemovingANonFrontWindowPromotesNothing() {
        var s = state([
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Country Dance - REAPER v7.78", order: 0),
            trackedWindow(Self.finderWid, Self.finderPid, "Liebesleid", order: 1),
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Insert Multiple Media Items", order: 2),
        ], frontmost: Self.reaperPid)
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperDialogWid))
        XCTAssertFalse(effects.contains { if case .applyFocus = $0 { return true } else { return false } })
        XCTAssertEqual(order(s, Self.reaperMainWid), 0)
    }

    /// The frontmost app's last window closes: there is nothing of its own left to promote, so the global
    /// shift stands (the app is on its way to windowless).
    func testRemovingTheFrontmostAppsOnlyWindowPromotesNothing() {
        var s = state([
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Country Dance - REAPER v7.78", order: 0),
            trackedWindow(Self.finderWid, Self.finderPid, "Liebesleid", order: 1),
        ], frontmost: Self.reaperPid)
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperMainWid))
        XCTAssertFalse(effects.contains { if case .applyFocus = $0 { return true } else { return false } })
    }

    /// A minimized window is off screen and never received the focus the closing window gave up.
    func testMinimizedWindowsAreNotPromoted() {
        var s = state([
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Insert Multiple Media Items", order: 0),
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Country Dance - REAPER v7.78", order: 1,
                isMinimized: true),
            trackedWindow(Self.finderWid, Self.finderPid, "Liebesleid", order: 2),
        ], frontmost: Self.reaperPid)
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperDialogWid))
        XCTAssertFalse(effects.contains(.applyFocus(Self.reaperMainWid)))
    }

    func testMinimizingTheFocusedWindowPromotesTheFrontmostAppsNextWindow() {
        var s = state([
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Dialog", order: 0),
            trackedWindow(Self.finderWid, Self.finderPid, "Liebesleid", order: 1),
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Main", order: 2),
        ], frontmost: Self.reaperPid)
        s.carried.offScreen.insert(Self.reaperDialogWid)
        let snapshot = WsWindowSnapshot(wid: Self.reaperDialogWid, position: CGPoint(x: 10, y: 10),
            size: CGSize(width: 800, height: 600), isFullscreen: false, isVisible: false, isMinimized: true)
        let effects = WindowEventReducer.reduce(&s, .windowServerStateRead([snapshot]))
        XCTAssertTrue(effects.contains(.applyFocus(Self.reaperMainWid)))
        XCTAssertEqual(s.mruFrontWid, Self.reaperMainWid)
    }

    /// An inactive tab is off screen too — what the user sees is its group's representative.
    func testInactiveTabsAreNotPromoted() throws {
        let backgroundTab: CGWindowID = 4600
        var s = state([
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Insert Multiple Media Items", order: 0),
            trackedWindow(backgroundTab, Self.reaperPid, "background tab", order: 1),
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Country Dance - REAPER v7.78", order: 2),
        ], frontmost: Self.reaperPid)
        s.formGroup([Self.reaperMainWid, backgroundTab], representative: Self.reaperMainWid, reason: "test")
        XCTAssertTrue(s.isTabbed(try XCTUnwrap(s.window(backgroundTab))), "precondition: an inactive tab")
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperDialogWid))
        XCTAssertTrue(effects.contains(.applyFocus(Self.reaperMainWid)))
        XCTAssertFalse(effects.contains(.applyFocus(backgroundTab)))
    }

    /// A phantom is not something the user can see either, so it never takes the slot.
    func testPhantomWindowsAreNotPromoted() throws {
        let phantom: CGWindowID = 4600
        var s = state([
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Insert Multiple Media Items", order: 0),
            trackedWindow(phantom, Self.reaperPid, "phantom", order: 1, cgsPhantomLatch: true),
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "Country Dance - REAPER v7.78", order: 2),
        ], frontmost: Self.reaperPid)
        XCTAssertTrue(s.isPhantom(try XCTUnwrap(s.window(phantom))), "precondition: a phantom")
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperDialogWid))
        XCTAssertTrue(effects.contains(.applyFocus(Self.reaperMainWid)))
        XCTAssertFalse(effects.contains(.applyFocus(phantom)))
    }

    // MARK: nothing physical may move the order

    /// Finder in front with REAPER's window behind it; used by the attention tests in this section.
    private func twoAppState() -> TrackedWindowState {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "REAPER", order: 1),
                       trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 0)],
                      frontmost: Self.finderPid)
        s.now = 100
        return s
    }

    /// **Physical events are not attention.** A raw focus event is the WindowServer saying a window came
    /// forward. That is not the user going there, and it may not say so.
    func testAFocusEventCannotMoveTheOrder() {
        var s = twoAppState()
        _ = WindowEventReducer.reduce(&s, .windowFocused(wid: Self.reaperMainWid, now: 100))
        XCTAssertEqual(s.mruFrontWid, Self.finderWid,
                       "an 808 moved the front; physical evidence is not attention")
    }

    func testAnOrderInCannotMoveTheOrder() {
        var s = twoAppState()
        _ = WindowEventReducer.reduce(&s, .windowOrderedIn(wid: Self.reaperMainWid, now: 100,
                                                           inSpaceTransition: false))
        XCTAssertEqual(s.mruFrontWid, Self.finderWid)
    }

    /// A committed decision is the one thing that may claim the user moved.
    func testCommittedAttentionMovesTheOrder() {
        var s = twoAppState()
        let effects = WindowEventReducer.reduce(&s, .attentionCommitted(wid: Self.reaperMainWid,
                                                                        observed: Self.reaperMainWid, at: 100))
        XCTAssertEqual(s.mruFrontWid, Self.reaperMainWid)
        XCTAssertTrue(effects.contains(.refreshUiImmediately(wids: [Self.reaperMainWid, Self.finderWid])))
    }

    /// Bringing forward the least recent of three windows moves every rank, but only two windows are captured:
    /// the one now in front and the one that held the front. The window between them kept its pixels.
    func testAFocusCapturesOnlyTheNewAndThePreviousFront() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "REAPER", order: 2),
                       trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Insert", order: 1),
                       trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 0)],
                      frontmost: Self.finderPid)
        s.now = 100
        let effects = WindowEventReducer.reduce(&s, .attentionCommitted(wid: Self.reaperMainWid,
                                                                        observed: Self.reaperMainWid, at: 100))
        XCTAssertEqual(s.mruFrontWid, Self.reaperMainWid)
        XCTAssertEqual(s.window(Self.reaperDialogWid)?.lastFocusOrder, 2)
        XCTAssertTrue(effects.contains(.refreshUiImmediately(wids: [Self.reaperMainWid, Self.finderWid])),
                      "\(effects)")
    }

    /// A commit naming a window nobody tracks is ignored rather than fabricating one.
    func testCommittedAttentionForAnUnknownWindowIsIgnored() {
        var s = twoAppState()
        let effects = WindowEventReducer.reduce(&s, .attentionCommitted(wid: 999_999, observed: 999_999, at: 100))
        XCTAssertTrue(effects.isEmpty)
        XCTAssertEqual(s.mruFrontWid, Self.finderWid)
    }

    /// A structural repair is not a claim about the user, so it keeps the coalesced repaint: only a committed
    /// attention decision asks for the immediate one.
    func testAStructuralRepairUsesTheCoalescedRepaint() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "REAPER", order: 0),
                       trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Dialog", order: 1)],
                      frontmost: Self.reaperPid)
        s.now = 100
        let effects = WindowEventReducer.reduce(&s, .windowDestroyed(wid: Self.reaperMainWid))
        XCTAssertTrue(effects.contains { if case .refreshUi(_, false) = $0 { return true }; return false })
        XCTAssertFalse(effects.contains { if case .refreshUiImmediately = $0 { return true }; return false })
    }

    // MARK: a window being born

    /// The birth sequence the WindowServer actually emits, from the live capture: a create, a join of the
    /// visible Space, then discovery once the OS has sized the window (it is published at 0×0 first).
    private func birthSteps(_ wid: CGWindowID, _ pid: pid_t, _ title: String) -> [TestReducerRunner.Step] {
        [.input(.windowCreated(wid: wid, now: 100, inSpaceTransition: false)),
         .input(.spaceMembershipChanged(wid: wid, spaceId: 1, added: true, now: 100,
                                        inSpaceTransition: false)),
         .track(trackedWindow(wid, pid, title, order: 0)),
         .input(.discoveryLanded(wid: wid, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                 queriedSpaceIds: [1], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil))]
    }

    /// **A window being born is not the user going to it**, seen live. The user is in Finder while an app
    /// finishes launching behind them; its windows must be discovered without taking the front. The join of
    /// the visible Space asserts a promotion, which is right for a REUSED wid arriving with no create event
    /// (a tab switch mints no create) and wrong for every birth.
    func testAWindowBornInTheBackgroundDoesNotTakeTheFront() {
        var s = state([trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 0)], frontmost: Self.finderPid)
        s.now = 100
        let harness = TestReducerRunner(initial: s)
        harness.run(birthSteps(Self.reaperDialogWid, Self.reaperPid, "Untitled"))
        XCTAssertEqual(harness.state.mruFrontWid, Self.finderWid,
                       "a window opening behind the user took the front from where they actually were")
        XCTAssertNotNil(harness.state.window(Self.reaperDialogWid), "and it must still be discovered")
    }

    /// The same rule when the born window belongs to the app the user is ALREADY in, seen live: twenty
    /// windows opening at once is not twenty visits, so the window they were on keeps the front. Being in
    /// the app is what makes this the harder half — the frontmost-app test the circumstantial promotion
    /// applies would pass here.
    func testABurstOfWindowsBornInTheFrontmostAppDoesNotMoveTheFront() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "REAPER", order: 0),
                       trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 1)],
                      frontmost: Self.reaperPid)
        s.now = 100
        let harness = TestReducerRunner(initial: s)
        for (i, wid) in [CGWindowID(5001), 5002, 5003].enumerated() {
            harness.run(birthSteps(wid, Self.reaperPid, "Burst \(i)"))
        }
        XCTAssertEqual(harness.state.mruFrontWid, Self.reaperMainWid,
                       "windows being born in the frontmost app moved the front off the window the user was on")
    }

    // MARK: tabs — the app naming one of its own tabs

    /// **A tab switch is an app naming a background tab.** Attention lands on the tile that stands for the
    /// group, so the driver maps the named tab to the current representative; the fact that it named a
    /// DIFFERENT member is the switch itself. Without moving the representative first, the order gets bumped
    /// and the tile keeps showing the tab the user just left.
    func testNamingABackgroundTabMovesTheGroupRepresentative() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Tab A", order: 0),
                       trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Tab B", order: 1)],
                      frontmost: Self.reaperPid)
        s.now = 100
        _ = s.formGroup([Self.reaperMainWid, Self.reaperDialogWid], representative: Self.reaperMainWid,
                        reason: "test")
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: Self.reaperMainWid,
                                                              observed: Self.reaperDialogWid, at: 100))
        let group = s.groups.groupId(of: Self.reaperDialogWid)
        XCTAssertEqual(group.flatMap { s.groups.representativeByGroup[$0] }, Self.reaperDialogWid,
                       "the app said this tab is active; the group still shows the other one")
        XCTAssertEqual(s.mruFrontWid, Self.reaperDialogWid)
    }

    func testSemanticFocusCarriesAHeldGroupPastAnAmbiguousPhysicalJoin() {
        let incomingWid: CGWindowID = 900
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Tab A", order: 0),
                       trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Tab B", order: 1),
                       trackedWindow(incomingWid, Self.reaperPid, "Tab C", order: 2)], frontmost: Self.reaperPid)
        s.now = 100
        s.windows[0].spaceIds = []
        s.windows[0].lastLeftSpaceId = 1
        s.held.insert(Self.reaperMainWid)
        _ = s.formGroup([Self.reaperMainWid, Self.reaperDialogWid], representative: Self.reaperMainWid,
                        reason: "test")
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: incomingWid, observed: incomingWid, at: 100))
        XCTAssertEqual(Set(s.groups.siblingWids(of: incomingWid) ?? []),
                       Set([Self.reaperMainWid, Self.reaperDialogWid, incomingWid]))
        XCTAssertFalse(s.groups.isTabbed(incomingWid))
    }

    func testSemanticFocusDoesNotCarryAHeldGroupFromAnotherSpace() {
        let incomingWid: CGWindowID = 900
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Tab A", order: 0),
                       trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Tab B", order: 1),
                       trackedWindow(incomingWid, Self.reaperPid, "Tab C", order: 2)], frontmost: Self.reaperPid)
        s.now = 100
        s.windows[0].spaceIds = []
        s.windows[0].lastLeftSpaceId = 99
        s.held.insert(Self.reaperMainWid)
        _ = s.formGroup([Self.reaperMainWid, Self.reaperDialogWid], representative: Self.reaperMainWid,
                        reason: "test")
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: incomingWid, observed: incomingWid, at: 100))
        XCTAssertNil(s.groups.groupId(of: incomingWid))
    }

    /// **A held window carrying NO group is not a handover**: a window entering fullscreen is held by accident
    /// (measurement and mechanism at `inheritHeldGroupAtAttention`).
    func testSemanticFocusDoesNotCarryAHeldWindowThatCarriesNoGroup() {
        let incomingWid: CGWindowID = 900
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Window 1", order: 0),
                       trackedWindow(incomingWid, Self.reaperPid, "Window 2", order: 1)], frontmost: Self.reaperPid)
        s.now = 100
        s.windows[0].spaceIds = []
        s.windows[0].lastLeftSpaceId = 1
        s.held.insert(Self.reaperMainWid)
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: incomingWid, observed: incomingWid, at: 100))
        XCTAssertNil(s.groups.groupId(of: incomingWid),
                     "two separate windows of one app were merged on the strength of a hold alone")
        XCTAssertNil(s.groups.groupId(of: Self.reaperMainWid))
    }

    func testUnrenderableNamedTabKeepsPresentableRepresentativeUntilSized() {
        var incoming = trackedWindow(Self.reaperDialogWid, Self.reaperPid, "Tab B", order: 1)
        incoming.size = .zero
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Tab A", order: 0), incoming],
                      frontmost: Self.reaperPid)
        s.now = 100
        _ = s.formGroup([Self.reaperMainWid, Self.reaperDialogWid], representative: Self.reaperMainWid,
                        reason: "test")
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: Self.reaperMainWid,
                                                              observed: Self.reaperDialogWid, at: 100))
        let group = s.groups.groupId(of: Self.reaperDialogWid)
        XCTAssertEqual(group.flatMap { s.groups.representativeByGroup[$0] }, Self.reaperMainWid)
        XCTAssertEqual(s.mruFrontWid, Self.reaperDialogWid)
    }

    /// **The minted chain is tab evidence even before the group exists**: a cmd+T burst member adopted
    /// mid-burst (measurement and mechanism at `heldTabEvidence`).
    func testSemanticFocusCarriesAHeldWindowLinkedByTheMintedChain() {
        let incomingWid: CGWindowID = 900
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Tab A", order: 0),
                       trackedWindow(incomingWid, Self.reaperPid, "Tab B", order: 1)], frontmost: Self.reaperPid)
        s.now = 100
        s.windows[0].spaceIds = []
        s.windows[0].lastLeftSpaceId = 1
        s.held.insert(Self.reaperMainWid)
        s.carried.pendingGroupInheritance[901] = [Self.reaperMainWid, incomingWid]
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: incomingWid, observed: incomingWid, at: 100))
        XCTAssertEqual(Set(s.groups.siblingWids(of: incomingWid) ?? []), Set([Self.reaperMainWid, incomingWid]),
                       "a mid-burst adoption of a chain member was left standing as its own tile")
    }

    /// The chain must name BOTH sides: one that names only the held window is what a fullscreen transition
    /// arms, and the window the app answers with is not in it.
    func testSemanticFocusDoesNotCarryAHeldWindowOutsideTheChain() {
        let incomingWid: CGWindowID = 900
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "Window 1", order: 0),
                       trackedWindow(incomingWid, Self.reaperPid, "Window 2", order: 1)], frontmost: Self.reaperPid)
        s.now = 100
        s.windows[0].spaceIds = []
        s.windows[0].lastLeftSpaceId = 1
        s.held.insert(Self.reaperMainWid)
        s.carried.pendingGroupInheritance[901] = [Self.reaperMainWid]
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: incomingWid, observed: incomingWid, at: 100))
        XCTAssertNil(s.groups.groupId(of: incomingWid))
        XCTAssertNil(s.groups.groupId(of: Self.reaperMainWid))
    }

    /// A window named outside any group is not a tab switch, and must not disturb membership.
    func testNamingAWindowInNoGroupJustMovesTheOrder() {
        var s = state([trackedWindow(Self.reaperMainWid, Self.reaperPid, "REAPER", order: 1),
                       trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 0)],
                      frontmost: Self.reaperPid)
        s.now = 100
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: Self.reaperMainWid,
                                                              observed: Self.reaperMainWid, at: 100))
        XCTAssertEqual(s.mruFrontWid, Self.reaperMainWid)
        XCTAssertTrue(s.groups.membersByGroup.isEmpty)
    }


    // MARK: App Exposé — the re-show around a pick

    /// A long-unfocused window of the front app.
    private static let reaperStaleWid: CGWindowID = 4601

    /// The wids in the order the switcher would draw them.
    private func mruWids(_ state: TrackedWindowState) -> [CGWindowID] {
        state.windows.sorted { $0.lastFocusOrder < $1.lastFocusOrder }.compactMap { $0.wid }
    }

    /// **Picking a window in App Exposé moves that window, and nothing else.**
    ///
    /// App Exposé shows every window of the front app, and the pick puts them all back at once: a burst of
    /// order-ins in the OS's layout order rather than the user's, with no order-out in front of them, either
    /// side of the click that named the window they chose. Read as in-app raises, those order-ins walk the
    /// app's OTHER windows to the top behind the pick, putting a window untouched for hours at the front of
    /// the switcher.
    ///
    /// Another app's window sits BETWEEN the app's own windows in the order, because that is what makes the
    /// damage visible: with them already adjacent, a burst that re-fronts all three changes nothing anybody
    /// can see.
    func testAnAppExposePickMovesOnlyThePickedWindow() {
        var s = state([
            trackedWindow(Self.reaperMainWid, Self.reaperPid, "where the user was", order: 0),
            trackedWindow(Self.finderWid, Self.finderPid, "Finder", order: 1),
            trackedWindow(Self.reaperDialogWid, Self.reaperPid, "another window of the app", order: 2),
            trackedWindow(Self.reaperStaleWid, Self.reaperPid, "not opened in a long time", order: 3),
        ], frontmost: Self.reaperPid)
        s.now = 100
        let harness = TestReducerRunner(initial: s)
        let reshow = { (wid: CGWindowID, now: TimeInterval) -> TestReducerRunner.Step in
            .input(.windowOrderedIn(wid: wid, now: now, inSpaceTransition: false))
        }
        // the OS starts putting the desktop back before the click has been decided
        harness.run([reshow(Self.reaperDialogWid, 100.1), reshow(Self.reaperMainWid, 100.2)])
        XCTAssertEqual(mruWids(harness.state),
                       [Self.reaperMainWid, Self.finderWid, Self.reaperDialogWid, Self.reaperStaleWid],
                       "the re-show burst moved the order on its own; an 815 says a window is on screen, "
                       + "never that the user went to it")
        // the click on the thumbnail, which is the one thing here that names a window
        harness.run([.input(.attentionCommitted(wid: Self.reaperStaleWid, observed: Self.reaperStaleWid,
                                                at: 100.3))])
        // and the tail of the same burst, arriving after the pick
        harness.run([reshow(Self.reaperStaleWid, 100.4), reshow(Self.reaperDialogWid, 100.5),
                     .input(.windowFocused(wid: Self.reaperStaleWid, now: 100.5))])
        XCTAssertEqual(mruWids(harness.state),
                       [Self.reaperStaleWid, Self.reaperMainWid, Self.finderWid, Self.reaperDialogWid],
                       "App Exposé's pick moved more than the window it picked: the windows the user never "
                       + "chose came back at the front, ahead of the other app's window they had used since")
    }

}

/// A native-tab app's held tab and the group it hands over. A click on another of the app's windows while a tab is
/// held must not fold that window into the held group: a separate window sits at its own frame, a tab wears the held
/// window's frame or none yet. And the joiner a leaving tab hands its group to is the same in every process.
final class HeldGroupInheritanceTests: XCTestCase {
    private let pid: pid_t = 42
    private static let names: [CGWindowID: String] = [9: "Desktop", 10: "Documents", 11: "Recents", 20: "Applications"]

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

    /// A background Finder window with tabs goes fullscreen and Finder answers by activating its other window.
    /// Nothing repairs a wrong merge here, so the window would vanish for the session.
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

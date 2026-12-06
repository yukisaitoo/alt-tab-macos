import XCTest

/// Replays through `TestReducerRunner`: the harness's own checks (a clean end-to-end replay of the new-tab
/// creation race produces no violations, and each hand-corrupted state trips the invariant built to catch it),
/// plus reducer behaviour pinned as captured event sequences — holds and handovers, minted tabs, tab reads
/// and standalone splits, MRU repairs, and the z-order seed. Scenarios built from user actions live in
/// `TestScenarioSimulatorTests`.
final class TestReducerRunnerTests: XCTestCase {

    private func window(_ wid: CGWindowID, pid: pid_t = 500, title: String = "~",
                        size: CGSize? = CGSize(width: 757, height: 583),
                        position: CGPoint? = CGPoint(x: 683, y: 101),
                        spaceIds: [UInt64] = [], spaceIsBorrowed: Bool = false,
                        lastFocusOrder: Int = 0) -> TrackedWindow {
        TrackedWindow(id: "wid-\(wid)", wid: wid, pid: pid, title: title, size: size, position: position,
            spaceIds: spaceIds, spaceIndexes: [], isOnAllSpaces: false, spaceIsBorrowed: spaceIsBorrowed,
            isFullscreen: false, isFullscreenMirrored: false, isMinimized: false,
            isWindowlessApp: false, cgsPhantomLatch: false, lastFocusOrder: lastFocusOrder,
            creationOrder: Int(wid), hasThumbnail: true)
    }

    private func state(windows: [TrackedWindow], frontmostPid: pid_t? = 500) -> TrackedWindowState {
        var s = TrackedWindowState()
        s.windows = windows
        s.apps[500] = TrackedApp(state: ApplicationState(pid: 500, bundleIdentifier: "com.apple.Terminal",
            localizedName: "Terminal", isHidden: false), isActive: true)
        s.visibleSpaces = [3]
        s.spaceIndexById = [3: 1]
        s.frontmostPid = frontmostPid
        return s
    }

    /// The creation race, replayed clean: the old active's 1326 lands before the new tab's discovery; the
    /// hold keeps its tile through the gap; the new tab's AX titles claim it atomically; the hold releases
    /// once the claim lands. Every step must satisfy every invariant.
    func testNewTabCreationRaceReplaysWithoutViolations() {
        let old = window(100, spaceIds: [3], lastFocusOrder: 0)
        let harness = TestReducerRunner(initial: state(windows: [old]))
        harness.run([
            .input(.windowCreated(wid: 101, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.1, inSpaceTransition: false)),
            .track(window(101, spaceIds: [3])),
            .input(.discoveryLanded(wid: 101, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: ["~", "~"], tabGroupToken: nil)),
            .input(.holdReleaseCheck(wid: 100, attempt: 0)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 101)?.sorted(), [100, 101])
        XCTAssertFalse(harness.state.groups.isTabbed(101))
        XCTAssertTrue(harness.state.groups.isTabbed(100))
        // the hold released the moment the claim landed (isTabbed), not at the safety cap
        XCTAssertTrue(harness.state.held.isEmpty)
        XCTAssertEqual(harness.state.window(101)?.lastFocusOrder, 0)
    }

    /// A tabbed member holding a GENUINE Space (not borrowed, not held, no creation in flight) is the
    /// claimed-real-window bug class (a theft); the invariant must flag it.
    func testHarnessFlagsAClaimedOnSpaceWindow() {
        var s = state(windows: [window(1, spaceIds: [3], lastFocusOrder: 0),
                                window(2, spaceIds: [3], lastFocusOrder: 1)])
        s.formGroup([1, 2], representative: 1, reason: "test")
        let harness = TestReducerRunner(initial: s)
        XCTAssertTrue(harness.violations.contains { $0.contains("GENUINE Space") && $0.contains("wid-2") },
                      "violations were: \(harness.violations)")
    }

    /// A non-fullscreen group spanning two frames is the cross-frame theft; the invariant
    /// must flag it. (The borrowed marker keeps the on-Space check quiet, isolating the frame check.)
    func testHarnessFlagsAGroupSpanningDistinctFrames() {
        var s = state(windows: [window(1, spaceIds: [3], lastFocusOrder: 0),
                                window(2, position: CGPoint(x: 712, y: 130), spaceIds: [3],
                                       spaceIsBorrowed: true, lastFocusOrder: 1)])
        s.formGroup([1, 2], representative: 1, reason: "test")
        let harness = TestReducerRunner(initial: s)
        XCTAssertTrue(harness.violations.contains { $0.contains("distinct frames") },
                      "violations were: \(harness.violations)")
    }

    /// The focused window claimed as a background tab (an ejection) must be flagged.
    func testHarnessFlagsAHiddenFocusedWindow() {
        var s = state(windows: [window(1, spaceIds: [], lastFocusOrder: 0),
                                window(2, spaceIds: [3], spaceIsBorrowed: false, lastFocusOrder: 1)])
        s.formGroup([1, 2], representative: 2, reason: "test")
        let harness = TestReducerRunner(initial: s)
        XCTAssertTrue(harness.violations.contains { $0.contains("focused window wid-1 is hidden") },
                      "violations were: \(harness.violations)")
    }

    /// A group whose representative is not the most recently focused presentable member (the tab-switch
    /// churn shape) must be flagged.
    func testHarnessFlagsARepresentativeThatIgnoresFocus() {
        var s = state(windows: [window(1, spaceIds: [3], lastFocusOrder: 0),
                                window(2, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([1, 2], representative: 2, reason: "test")
        let harness = TestReducerRunner(initial: s)
        XCTAssertTrue(harness.violations.contains { $0.contains("focus says #1") },
                      "violations were: \(harness.violations)")
    }

    /// A group whose representative was never tracked shows no tile while a member still holds the screen.
    func testHarnessFlagsAClaimedGroupWithNoTile() {
        var s = state(windows: [window(2, spaceIds: [3], spaceIsBorrowed: true, lastFocusOrder: 0)], frontmostPid: nil)
        s.formGroup([1, 2], representative: 1, reason: "test")
        let violations = TestReducerRunner(initial: s).violations
        XCTAssertTrue(violations.contains { $0.contains("ZERO tiles") }, "violations were: \(violations)")
    }

    /// A group whose every member is Space-less and unheld is dead remains (Finder keeps destroyed tab
    /// windows): its representative falls to its own phantom verdict and hides.
    func testADeadGroupShowsNoTile() {
        var s = state(windows: [window(1, spaceIds: [], lastFocusOrder: 0), window(2, spaceIds: [], lastFocusOrder: 1)],
                      frontmostPid: nil)
        s.formGroup([1, 2], representative: 1, reason: "test")
        XCTAssertTrue(s.isPhantom(s.window(1)!))
    }

    /// A Space-less, ungrouped, unheld window still on screen stands as a stray tile.
    func testHarnessFlagsAShownSpacelessStray() {
        var s = state(windows: [window(1, spaceIds: [], lastFocusOrder: 0)], frontmostPid: nil)
        s.windows[0].isOrderedIn = true
        let violations = TestReducerRunner(initial: s).violations
        XCTAssertTrue(violations.contains { $0.contains("Space-less ungrouped window wid-1 is not hidden") },
                      "violations were: \(violations)")
    }

    /// A member grouped but left Space-less is not a reconcile fixed point: the next pass lends it the
    /// representative's Space.
    func testHarnessFlagsAStateReconcileWouldStillChange() {
        var s = state(windows: [window(1, spaceIds: [3], lastFocusOrder: 0), window(2, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([1, 2], representative: 1, reason: "test")
        let violations = TestReducerRunner(initial: s).violations
        XCTAssertTrue(violations.contains { $0.contains("NOT at a fixed point") }, "violations were: \(violations)")
    }

    /// A group the OS confirmed (`tabCount > 1`) may differ in height, as a tab bar grows the window, not in width.
    func testHarnessFlagsAConfirmedGroupSpanningDistinctWidths() {
        var s = state(windows: [window(1, spaceIds: [3], lastFocusOrder: 0),
                                window(2, size: CGSize(width: 757, height: 543), spaceIds: [3], spaceIsBorrowed: true,
                                       lastFocusOrder: 1)])
        s.windows[0].tabCount = 2
        s.formGroup([1, 2], representative: 1, reason: "test")
        XCTAssertFalse(TestReducerRunner(initial: s).violations.contains { $0.contains("spans distinct") })
        s.windows[1].size = CGSize(width: 800, height: 543)
        let violations = TestReducerRunner(initial: s).violations
        XCTAssertTrue(violations.contains { $0.contains("spans distinct widths") }, "violations were: \(violations)")
    }

    /// The shell stamps an attention commit with the dispatch's own clock, so a replayed commit sets the
    /// runner's clock like every other input that carries its time.
    func testAnAttentionCommitAdvancesTheClockToItsTime() {
        let harness = TestReducerRunner(initial: state(windows: [window(100, spaceIds: [3])]))
        harness.run([.input(.attentionCommitted(wid: 100, observed: 100, at: 10.0))])
        XCTAssertEqual(harness.state.now, 10.0)
    }

    /// A Space-less, ungrouped, unheld window shown as a tile (an orphaned ex-representative: once its
    /// borrow is cleared it must hide) — the phantom rule must hide it; a held one is exempt.
    func testHarnessSpacelessStrayIsHiddenAndHeldIsExempt() {
        let stray = window(1, spaceIds: [], lastFocusOrder: 0)
        var s = state(windows: [stray, window(2, spaceIds: [3], lastFocusOrder: 1)], frontmostPid: nil)
        // Space-less + ungrouped ⇒ phantom ⇒ hidden: no violation
        XCTAssertEqual(TestReducerRunner(initial: s).violations, [])
        // held ⇒ exempt from phantom ⇒ shown, still no violation (the hold is the sanctioned exemption)
        s.held = [1]
        XCTAssertEqual(TestReducerRunner(initial: s).violations, [])
    }

    /// Leaving a group drops no Space. The borrow MARKER stays, which is what the orphaned ex-representative
    /// case needs (claim rules read it, so the ex-member never looks genuinely on-screen); only real
    /// evidence — a `spacesSynced` map miss, a 1325/1326 delta — may empty the Space, and that is also what
    /// retires a member that is genuinely gone.
    ///
    /// "Move Tab to New Window" re-forms the group around the two members that stayed, and the exact-set form
    /// ungroups the window the user tore out. An empty `spaceIds` is the strong phantom signal — "CGS places
    /// this window nowhere" — so stripping the lent Space would assert that about a window CGS has on Space
    /// 3; measured live, its tile vanishes for 515ms until the next `spacesSynced` re-reads the truth.
    func testLeavingAGroupKeepsTheLentSpaceSoALiveWindowIsNotHidden() {
        var s = state(windows: [window(1, spaceIds: [3], lastFocusOrder: 2),
                                window(2, spaceIds: [3], spaceIsBorrowed: true, lastFocusOrder: 0),
                                window(3, spaceIds: [3], lastFocusOrder: 1)])
        s.formGroup([1, 2], representative: 2, reason: "test")
        s.formGroup([1, 3], representative: 1, reason: "test")   // exact-set: 2 is ungrouped
        let tornOut = s.window(2)!
        XCTAssertEqual(tornOut.spaceIds, [3],
                       "leaving a group must not assert 'CGS places this window nowhere' on its own")
        XCTAssertTrue(tornOut.spaceIsBorrowed,
                      "the Space stays OUR annotation, so every claim rule still sees through it")
        XCTAssertFalse(s.isPhantom(tornOut), "the window the user just tore out must keep its tile")
    }

    /// A tab minted by a switch, then FULLSCREENED before its discovery lands, must keep the fullscreen Space
    /// it was given — not be forced Space-less as a backgrounded tab, which would make it phantom and leave
    /// its window with no tile.
    ///
    /// Both look the same to `pendingSpaceRemoval`, which remembers that an UNTRACKED wid left a Space:
    /// a backgrounding tab leaves its Space and stays nowhere, while a window going fullscreen leaves its old
    /// Space having just joined a new one. So the pending removal stores the Space it left, and counts only
    /// when the discovery query returns nothing or that same Space (which the per-window CGS query reports
    /// stale right after backgrounding).
    func testMintedTabThatGoesFullscreenBeforeDiscoveryKeepsItsSpace() {
        var s = TrackedWindowState()
        s.apps[1] = TrackedApp(state: ApplicationState(pid: 1, bundleIdentifier: "com.apple.finder",
            localizedName: "Finder", isHidden: false), isActive: true)
        s.visibleSpaces = [100]
        s.spaceIndexById = [1: 1, 100: 2]
        s.frontmostPid = 1
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // the minted tab announces itself on the windowed Space, still untracked
            .input(.spaceMembershipChanged(wid: 5, spaceId: 1, added: true, now: 100.0, inSpaceTransition: false)),
            // the user fullscreens: it joins the fullscreen Space, then leaves the windowed one
            .input(.spaceMembershipChanged(wid: 5, spaceId: 100, added: true, now: 100.1, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 5, spaceId: 1, added: false, now: 100.2, inSpaceTransition: false)),
            // discovery finally lands, and CGS agrees it is on the fullscreen Space
            .track(win(5, pid: 1, size: CGSize(width: 1440, height: 900), spaceIds: [100], fullscreen: true)),
            .input(.discoveryLanded(wid: 5, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [100], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.window(5)?.spaceIds, [100])
        XCTAssertFalse(harness.state.isPhantom(harness.state.window(5)!))
    }

    /// A new tab opened while AltTab's launch scan is in flight: the scan saw the outgoing tab on screen, and
    /// its Space removal arrived before discovery. The per-window order-out subscription may not yet exist.
    /// The stale snapshot must not keep the outgoing tab separate from its group.
    func testATabBackgroundedBeforeItsDiscoveryLandsJoinsTheGroup() {
        // The user is in the new tab (101); the outgoing one (100) is behind it.
        let finderWindow = { (wid: CGWindowID, spaceIds: [UInt64]) in
            self.window(wid, title: "lwouis", size: CGSize(width: 920, height: 436),
                        position: CGPoint(x: 391, y: 272), spaceIds: spaceIds, lastFocusOrder: wid == 101 ? 0 : 1)
        }
        for sawOrderOut in [false, true] {
            let harness = TestReducerRunner(initial: state(windows: []))
            if sawOrderOut { harness.run([.input(.windowOrderedOut(wid: 100, inSpaceTransition: false))]) }
            harness.run([
                .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
                .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
                .track(finderWindow(100, [3])),
                .input(.discoveryLanded(wid: 100, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                        queriedSpaceIds: [], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
                .track(finderWindow(101, [3])),
                .input(.discoveryLanded(wid: 101, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                        queriedSpaceIds: [3], isOrderedIn: true, tabTitles: ["lwouis", "lwouis", "lwouis"],
                                        tabGroupToken: nil)),
                .track(finderWindow(99, [])),
                .input(.discoveryLanded(wid: 99, accepted: true, newlyTracked: true, adoptedAsInactiveTab: true,
                                        queriedSpaceIds: [], isOrderedIn: false, tabTitles: nil, tabGroupToken: nil)),
            ])
            XCTAssertEqual(harness.violations, [], "sawOrderOut=\(sawOrderOut)")
            XCTAssertEqual(harness.state.groups.siblingWids(of: 101)?.sorted(), [99, 100, 101],
                           "sawOrderOut=\(sawOrderOut): \(harness.trace)")
            XCTAssertTrue(harness.state.groups.isTabbed(100), "sawOrderOut=\(sawOrderOut)")
            XCTAssertEqual(harness.state.window(100)?.isOrderedIn, false, "sawOrderOut=\(sawOrderOut)")
        }
    }

    /// A Cmd+T burst, as logged on macOS 26.6.2: the user's window (100) backgrounds behind the first new tab
    /// and is held, then that tab (101) backgrounds behind the next one before its own discovery lands.
    /// Holding 101 too would draw two tiles for one window until the group forms.
    func testASecondTabBackgroundedBeforeDiscoveryIsNotHeldBesideTheFirst() {
        let finderWindow = { (wid: CGWindowID, spaceIds: [UInt64]) in
            self.window(wid, title: "Recents", size: CGSize(width: 920, height: 436),
                        position: CGPoint(x: 162, y: 117), spaceIds: spaceIds, lastFocusOrder: 0)
        }
        let harness = TestReducerRunner(initial: state(windows: [finderWindow(100, [3])]))
        harness.run([
            .input(.windowCreated(wid: 101, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.windowCreated(wid: 102, now: 10.12, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 102, spaceId: 3, added: true, now: 10.12, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: false, now: 10.12, inSpaceTransition: false)),
            .track(finderWindow(101, [])),
            .input(.discoveryLanded(wid: 101, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [], isOrderedIn: false, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.held, [100], "trace: \(harness.trace)")
    }

    /// A Cmd+T burst, as logged on macOS 27: a middle tab's discovery lands after the burst's last tab has
    /// been discovered and is already drawn at the same frame. Holding the late tab, ungrouped, drew a second
    /// tile until the next release check.
    func testATabDiscoveredAfterItsReplacementIsDrawnIsNotHeld() {
        let finderWindow = { (wid: CGWindowID, spaceIds: [UInt64]) in
            self.window(wid, title: "lwouis", size: CGSize(width: 812, height: 452),
                        position: CGPoint(x: 449, y: 429), spaceIds: spaceIds, lastFocusOrder: 0)
        }
        let harness = TestReducerRunner(initial: state(windows: [finderWindow(100, [3])]))
        harness.run([
            .input(.windowCreated(wid: 101, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.windowCreated(wid: 102, now: 10.5, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 102, spaceId: 3, added: true, now: 10.5, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: false, now: 10.5, inSpaceTransition: false)),
            .input(.windowCreated(wid: 103, now: 11.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 103, spaceId: 3, added: true, now: 11.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 102, spaceId: 3, added: false, now: 11.0, inSpaceTransition: false)),
            .track(finderWindow(103, [3])),
            .input(.discoveryLanded(wid: 103, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: ["lwouis", "lwouis", "lwouis", "lwouis"],
                                    tabGroupToken: nil)),
            .input(.holdReleaseCheck(wid: 100, attempt: 0)),
            .track(finderWindow(101, [])),
            .input(.discoveryLanded(wid: 101, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [], isOrderedIn: false, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertFalse(harness.state.held.contains(101), "trace: \(harness.trace)")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 103)?.sorted(), [100, 101, 103])
    }

    /// Two same-size windows of one app, the bottom one's background tabs filed under the top one because
    /// their frozen origin is where the top one now sits. Switching to one of those tabs in the
    /// bottom window groups it with the bottom window's outgoing tab, and the union must not follow the
    /// wrong link into the top window, which is still on screen at its own frame: it would be hidden as a tab.
    func testALinkToAWindowShownElsewhereIsNotFollowedIntoTheGroup() {
        let size = CGSize(width: 1000, height: 440)
        func finderWindow(_ wid: CGWindowID, y: CGFloat, onScreen: Bool, focus: Int) -> TrackedWindow {
            var w = window(wid, title: "lwouis", size: size, position: CGPoint(x: 80, y: y),
                           spaceIds: onScreen ? [3] : [], lastFocusOrder: focus)
            w.isOrderedIn = onScreen
            return w
        }
        var s = state(windows: [finderWindow(20, y: 600, onScreen: true, focus: 0),
                                finderWindow(10, y: 80, onScreen: true, focus: 1),
                                finderWindow(11, y: 80, onScreen: false, focus: 2),
                                finderWindow(12, y: 80, onScreen: false, focus: 3)])
        s.formGroup([10, 11, 12], representative: 10, reason: "test")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 11, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.windowOrderedOut(wid: 20, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 20, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.windowOrderedIn(wid: 11, now: 10.0, inSpaceTransition: false)),
            .input(.windowServerStateRead([WsWindowSnapshot(wid: 11, position: CGPoint(x: 80, y: 600), size: size,
                                                            isFullscreen: false, isVisible: true)])),
        ])
        XCTAssertFalse(harness.state.groups.siblingWids(of: 11)?.contains(10) ?? false)
        XCTAssertFalse(harness.state.isTabbed(harness.state.window(10)!))
        XCTAssertFalse(harness.state.isPhantom(harness.state.window(10)!))
    }

    /// A held fullscreen tile stays held while a SEPARATE fullscreen window of the same app, on another
    /// Space, has the identical frame: that window is not its replacement. A ⌘T burst inside a fullscreen
    /// Finder window churns UNTRACKED wids on the fullscreen Space, so the tracked active's own 1326 arms the
    /// hold; releasing it to the look-alike would leave nothing drawn for the window, so it would go phantom
    /// and its tile would vanish. The events are transcribed from a live capture.
    func testFullscreenBurstKeepsTheHeldTileWhileAnotherFullscreenWindowExists() {
        let fs = CGSize(width: 1440, height: 900)
        var s = TrackedWindowState()
        finderApp(&s)
        s.windows = [
            win(91409, size: fs, spaceIds: [5335], fullscreen: true, focus: 0),   // the window being burst into
            win(75934, size: fs, spaceIds: [4594], fullscreen: true, focus: 1),   // a SEPARATE window, same frame
        ]
        s.visibleSpaces = [5335]
        s.spaceIndexById = [5335: 3, 4594: 2, 3628: 1]
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // 19:36:51.242 the burst's tabs churn as untracked wids on the fullscreen Space
            .input(.spaceMembershipChanged(wid: 91483, spaceId: 5335, added: true, now: 100.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 91484, spaceId: 5335, added: true, now: 100.001, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 91410, spaceId: 5335, added: false, now: 100.002, inSpaceTransition: false)),
            // 19:36:51.245 the tracked active backgrounds behind the newest tab ⇒ the hold arms
            .input(.spaceMembershipChanged(wid: 91409, spaceId: 5335, added: false, now: 100.003, inSpaceTransition: false)),
            // 19:36:51.499 the Spaces re-query confirms it is on no Space (CGS probed it: empty)
            .input(.spacesSynced(windowToSpaces: [75934: [4594]], queried: [91409, 75934],
                answered: [91409, 75934], placedByWindowServer: [], topologyChanged: false)),
            // ~19:36:51.6 the hold-release check fires while the burst is still going
            .input(.holdReleaseCheck(wid: 91409, attempt: 0)),
        ])
        XCTAssertEqual(harness.violations, [])
        // the tile is still standing: held, therefore not phantom, therefore drawn
        XCTAssertTrue(harness.state.held.contains(91409), "trace: \(harness.trace)")
        XCTAssertFalse(harness.state.isPhantom(harness.state.window(91409)!))
        // and the unrelated fullscreen window is untouched on its own Space
        XCTAssertEqual(harness.state.window(75934)?.spaceIds, [4594])
    }

    private func finderApp(_ s: inout TrackedWindowState, pid: pid_t = 779) {
        s.apps[pid] = TrackedApp(state: ApplicationState(pid: pid, bundleIdentifier: "com.apple.finder",
            localizedName: "Finder", isHidden: false), isActive: true)
        s.frontmostPid = pid
    }

    private func win(_ wid: CGWindowID, pid: pid_t = 779, size: CGSize, position: CGPoint = .zero, spaceIds: [UInt64],
                     borrowed: Bool = false, fullscreen: Bool = false, leftSpace: UInt64? = nil,
                     focus: Int = 0, title: String = "lwouis") -> TrackedWindow {
        TrackedWindow(id: "wid-\(wid)", wid: wid, pid: pid, title: title, size: size, position: position,
            spaceIds: spaceIds, spaceIndexes: [], isOnAllSpaces: false, spaceIsBorrowed: borrowed,
            isFullscreen: fullscreen, isFullscreenMirrored: false, isMinimized: false,
            isWindowlessApp: false, cgsPhantomLatch: false, lastLeftSpaceId: leftSpace, lastFocusOrder: focus,
            creationOrder: Int(wid), hasThumbnail: true)
    }

    /// A representative that goes Space-less must not borrow a Space that CONTRADICTS the one it just left.
    /// Background tabs carry borrowed Spaces, and a tab left over from the window's pre-fullscreen life still
    /// carries the OLD windowed Space. Borrowing that back would put a fullscreen group on a Space it has long
    /// left; its own tabs would then read as "genuinely on-screen" and could no longer be claimed, so the
    /// window would flash two tiles. A borrowed source is still accepted: every tab of a windowed window has a
    /// borrowed Space, and refusing those makes the representative vanish mid-swap.
    func testRepresentativeDoesNotBorrowASpaceItJustLeft() {
        var s = TrackedWindowState()
        finderApp(&s)
        let fs = CGSize(width: 1440, height: 900)
        s.windows = [
            win(1, size: fs, spaceIds: [1], borrowed: true, fullscreen: true, focus: 1),   // stale pre-fullscreen borrow
            win(2, size: fs, spaceIds: [100], fullscreen: true, focus: 0),     // the rep; its 1326 is next
        ]
        s.visibleSpaces = [100]
        s.spaceIndexById = [1: 1, 100: 2]
        s.formGroup([2, 1], representative: 2, reason: "fixture")
        let harness = TestReducerRunner(initial: s)
        // the Space switch takes the fullscreen window off its Space for a beat
        harness.run([.input(.spaceMembershipChanged(wid: 2, spaceId: 100, added: false, now: 100.0,
                                                    inSpaceTransition: false))])
        XCTAssertNotEqual(harness.state.window(2)?.spaceIds, [1],
                          "borrowed the stale Space of the window's pre-fullscreen life: \(harness.trace)")
    }

    /// ...but a borrowed source on the Space it just left is accepted.
    func testRepresentativeBorrowsABorrowedSpaceItJustLeft() {
        var s = TrackedWindowState()
        finderApp(&s)
        let fs = CGSize(width: 1440, height: 900)
        s.windows = [
            win(1, size: fs, spaceIds: [100], borrowed: true, fullscreen: true, focus: 1),
            win(2, size: fs, spaceIds: [100], fullscreen: true, focus: 0),
        ]
        s.visibleSpaces = [100]
        s.spaceIndexById = [1: 1, 100: 2]
        s.formGroup([2, 1], representative: 2, reason: "fixture")
        let harness = TestReducerRunner(initial: s)
        harness.run([.input(.spaceMembershipChanged(wid: 2, spaceId: 100, added: false, now: 100.0,
                                                    inSpaceTransition: false))])
        XCTAssertEqual(harness.state.window(2)?.spaceIds, [100], "\(harness.trace)")
    }

    /// The minted-tab pairing must require the SAME Space. It is a time-based pair — an untracked wid joins,
    /// a representative leaves a beat later — so without matching the Space, a tab joining one window's
    /// fullscreen Space gets paired with an unrelated window's representative leaving the windowed Space, and
    /// the two windows are merged into one group.
    func testMintedTabPairingIgnoresARepresentativeLeavingAnotherSpace() {
        var s = TrackedWindowState()
        finderApp(&s)
        s.windows = [
            win(10, size: CGSize(width: 900, height: 600), spaceIds: [1], focus: 0),          // windowed window
            win(11, size: CGSize(width: 900, height: 600), spaceIds: [1], borrowed: true, focus: 1),
        ]
        s.visibleSpaces = [1, 100]
        s.spaceIndexById = [1: 1, 100: 2]
        s.formGroup([10, 11], representative: 10, reason: "fixture")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // an untracked tab joins the FULLSCREEN Space of some other window
            .input(.spaceMembershipChanged(wid: 99, spaceId: 100, added: true, now: 100.0, inSpaceTransition: false)),
            // the WINDOWED window's representative leaves ITS Space a beat later — unrelated
            .input(.spaceMembershipChanged(wid: 10, spaceId: 1, added: false, now: 100.01, inSpaceTransition: false)),
            .track(win(99, size: CGSize(width: 1440, height: 900), spaceIds: [100], fullscreen: true, focus: 0)),
            .input(.discoveryLanded(wid: 99, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [100], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertFalse(harness.state.groups.siblingWids(of: 99)?.contains(10) ?? false,
                       "merged two windows via the time-based pairing: \(harness.trace)")
    }

    /// On a FULLSCREEN Finder window, switching the visible tab to "Movies" then immediately opening the
    /// switcher must show "Movies". A fullscreen switch to a REUSED background wid reaches physical discovery
    /// with no promotion attached — no 808, no create, and (the wid untracked at its Space-join) no
    /// `pendingFocusPromotion` — so the switched-to tab is learned only via the show's AX scan, which
    /// `.track`s it at the BACK of the MRU. Geometry elects it as the group's visible (`newlyDiscovered`),
    /// but `groupRepresentative` picks by focus order, so a background sibling focused more recently would
    /// win the tile. Discovery fronts the elected-visible newly-discovered tab so it represents its group at
    /// once.
    func testFullscreenTabSwitchToAReusedWidFrontsItAtDiscovery() {
        var s = TrackedWindowState()
        finderApp(&s)
        let fs = CGSize(width: 1440, height: 900)
        // The group's other tabs as they stand before the switch is discovered: Space-less background tabs
        // of the fullscreen window, both focused MORE RECENTLY than the tab about to be discovered. (They're
        // ungrouped + Space-less here → phantom-hidden, the state right after their old active backgrounded;
        // the currently-focused window is a separate on-screen window, so neither hidden tab is the front.)
        s.windows = [
            win(200, size: CGSize(width: 900, height: 600), spaceIds: [22], focus: 0),  // the current front
            win(39, size: fs, spaceIds: [], fullscreen: true, focus: 1),   // more recent than 134 → would wrongly win the tile
            win(141, size: fs, spaceIds: [], fullscreen: true, focus: 2),
        ]
        s.visibleSpaces = [22]
        s.spaceIndexById = [22: 1]
        let harness = TestReducerRunner(initial: s)
        // The AX scan discovers the switched-to "Movies" tab: tracked at the BACK of the MRU, on the
        // fullscreen Space, with NO preceding focus / create / Space-join event to have fronted it.
        harness.run([
            .track(win(134, size: fs, spaceIds: [22], fullscreen: true, focus: 0, title: "Movies")),
            .input(.discoveryLanded(wid: 134, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [22], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
        // The switched-to tab represents its group — the switcher shows "Movies", not a background sibling.
        let gid = harness.state.groups.groupId(of: 134)
        XCTAssertNotNil(gid, "the fullscreen tabs grouped: \(harness.trace)")
        XCTAssertEqual(gid.flatMap { harness.state.groups.representativeByGroup[$0] }, 134,
                       "the newly-discovered active tab must represent, not the more-recently-focused sibling: \(harness.trace)")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 134)?.sorted(), [39, 134, 141])
        XCTAssertEqual(harness.state.window(134)?.lastFocusOrder, 0, "the switched-to tab was fronted at discovery")
    }

    /// The group token doing the job `recentPairingWindow` does by timing: two tabs whose AX titles name
    /// nobody (composed titles) and whose frames share no cluster (the tab bar resized one of them)
    /// still end up in one group, because each named the same `AXTabGroup` element while it was selected.
    /// The tell is that no pairing WINDOW is involved: the second read lands whenever it lands.
    func testTabsJoinOneGroupByTokenWhenTitlesAndFramesNameNobody() {
        var s = TrackedWindowState()
        finderApp(&s)
        s.windows = [
            win(20, size: CGSize(width: 1017, height: 610), spaceIds: [1], focus: 0, title: "Downloads"),
            win(21, size: CGSize(width: 1017, height: 565), spaceIds: [], focus: 1, title: "Documents"),
        ]
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1]
        let harness = TestReducerRunner(initial: s)
        // 20 is the selected tab, and its read is what says WHICH element this group is
        harness.run([.input(.titleAndTabsRead(wid: 20, tabTitles: ["1. bash", "2. ssh"], tabGroupToken: 4242,
                                              reconcileTabs: true, changedSoFar: false))])
        XCTAssertNil(harness.state.groups.siblingWids(of: 20), "titles alone name nobody")
        // the user switches tabs: 21 comes on-screen, 20 backgrounds (the two halves the reducer otherwise
        // has to pair on a clock — here they only set the physical state, they decide nothing)
        harness.run([
            .input(.spaceMembershipChanged(wid: 21, spaceId: 1, added: true, now: 100.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 20, spaceId: 1, added: false, now: 100.4, inSpaceTransition: false)),
        ])
        // ...and 21's own read names the SAME element, long after any pairing window would have closed
        harness.run([.input(.titleAndTabsRead(wid: 21, tabTitles: ["1. bash", "2. ssh"], tabGroupToken: 4242,
                                              reconcileTabs: true, changedSoFar: false))])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 21)?.sorted(), [20, 21],
            "the shared AXTabGroup element groups them where titles and frames cannot")
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
    }

    func testUnknownTabReadCannotOverwriteTheLastCompletedObservation() {
        var tracked = window(20, spaceIds: [3])
        tracked.tabGroupObservation = .group(titles: ["A", "B"], token: 42)
        tracked.tabCount = 2
        let harness = TestReducerRunner(initial: state(windows: [tracked]))
        harness.run([.input(.titleAndTabsRead(wid: 20, tabGroup: .unknown,
            reconcileTabs: true, changedSoFar: false))])
        XCTAssertEqual(harness.state.window(20)?.tabGroupObservation,
            .group(titles: ["A", "B"], token: 42))
        XCTAssertEqual(harness.state.window(20)?.tabCount, 2)
    }

    func testCompletedStandaloneObservationIsDistinctFromUnknown() {
        var tracked = window(20, spaceIds: [3])
        tracked.tabGroupObservation = .group(titles: ["A", "B"], token: 42)
        tracked.tabCount = 2
        let harness = TestReducerRunner(initial: state(windows: [tracked]))
        harness.run([.input(.titleAndTabsRead(wid: 20, tabGroup: .standalone,
            reconcileTabs: true, changedSoFar: false))])
        XCTAssertEqual(harness.state.window(20)?.tabGroupObservation, .standalone)
        XCTAssertEqual(harness.state.window(20)?.tabCount, 0)
    }

    func testParentTabReadKeepsTheDetachedWindowAsTheNextSwitchTarget() {
        var parent = window(20, title: "parent", spaceIds: [3], lastFocusOrder: 0)
        let background = window(21, title: "window title", lastFocusOrder: 3)
        var detached = window(22, title: "detached", size: CGSize(width: 757, height: 552),
                              position: CGPoint(x: 683, y: 132), spaceIds: [3], lastFocusOrder: 1)
        let browser = window(23, pid: 600, spaceIds: [3], lastFocusOrder: 2)
        parent.isOrderedIn = true
        detached.isOrderedIn = true
        detached.alpha = 0
        detached.tabGroupObservation = .standalone
        var s = state(windows: [parent, detached, browser, background])
        s.apps[600] = TrackedApp(state: ApplicationState(pid: 600, bundleIdentifier: "com.brave.Browser",
            localizedName: "Brave Browser", isHidden: false))
        s.formGroup([21, 22], representative: 22, reason: "fixture")
        s.groups.recordToken(42, for: 21)
        s.groups.recordToken(42, for: 22)
        let focusEffects = WindowEventReducer.reduce(&s, .attentionCommitted(wid: 22, observed: 22, at: 1))
        let refresh = ReducerEffect.queryWindowServerState(wids: [22])
        XCTAssertTrue(focusEffects.contains(refresh), "the detached window's animation-time alpha needs a fresh read")
        _ = WindowEventReducer.reduce(&s, .windowServerStateRead([
            WsWindowSnapshot(wid: 22, position: detached.position!, size: detached.size!,
                isFullscreen: false, isVisible: true, isMinimized: false, alpha: 1),
        ]))
        _ = WindowEventReducer.reduce(&s, .attentionCommitted(wid: 20, observed: 20, at: 2))
        _ = WindowEventReducer.reduce(&s, .titleAndTabsRead(wid: 20,
            tabGroup: .group(titles: ["parent", "tab title"], token: 42),
            reconcileTabs: true, changedSoFar: false))
        XCTAssertEqual(s.groups.siblingWids(of: 20)?.sorted(), [20, 21])
        XCTAssertNil(s.groups.groupId(of: 22))
        let switchable = s.windows.filter { !s.isTabbed($0) && !s.isPhantom($0) }
            .sorted { $0.lastFocusOrder < $1.lastFocusOrder }
        XCTAssertEqual(switchable.compactMap { $0.wid }, [20, 22, 23])
        XCTAssertEqual(TestReducerRunner(initial: s).violations, [])
    }

    private func activeTabTornIntoWindowState() -> TrackedWindowState {
        let size = CGSize(width: 920, height: 436)
        var escaped = window(20, title: "Escaped", size: size, position: CGPoint(x: 550, y: 520),
                             spaceIds: [3], lastFocusOrder: 0)
        var remaining = window(21, title: "Remaining", size: size, position: CGPoint(x: 507, y: 456),
                               spaceIds: [3], lastFocusOrder: 1)
        var background = window(22, title: "Background", size: size, position: CGPoint(x: 507, y: 456),
                                spaceIds: [3], spaceIsBorrowed: true, lastFocusOrder: 2)
        escaped.tabCount = 3
        remaining.tabCount = 3
        background.tabCount = 3
        escaped.isOrderedIn = true
        escaped.spaceMembershipObservation = .known([3])
        remaining.isOrderedIn = true
        remaining.spaceMembershipObservation = .known([3])
        let observation = TabGroupObservation.group(titles: ["Escaped", "Remaining", "Background"], token: 42)
        escaped.tabGroupObservation = observation
        remaining.tabGroupObservation = observation
        background.tabGroupObservation = observation
        var s = state(windows: [escaped, remaining, background])
        s.formGroup([20, 21, 22], representative: 20, reason: "fixture")
        // Until the split verdict, the second ordered-in member is the sanctioned drag-out transition.
        s.held.insert(21)
        return s
    }

    /// Dragging the selected Finder tab out leaves TWO ordered-in windows on the same Space, and the selected
    /// wid reports a completed standalone AX read. Two settled, distinct frames confirm that this is not a
    /// transient tab switch, so the escaped window must regain its own tile.
    func testStandaloneActiveTabAtASecondPhysicalFrameLeavesItsOldGroup() {
        let harness = TestReducerRunner(initial: activeTabTornIntoWindowState())
        harness.run([
            .input(.titleAndTabsRead(wid: 20, tabGroup: .standalone,
                                     reconcileTabs: true, changedSoFar: false)),
            .input(.standaloneTabCheck(wid: 20, siblingWid: 21, attempt: 0)),
            .input(.standaloneTabCheck(wid: 20, siblingWid: 21, attempt: 1)),
        ])
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
        XCTAssertNil(harness.state.groups.groupId(of: 20), "the torn-out window needs its own tile")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 21)?.sorted(), [21, 22])
        XCTAssertEqual(harness.state.window(20)?.tabCount, 0)
        XCTAssertTrue(harness.trace.contains { $0.contains("standalone split confirmed #20") })
    }

    /// The same tear-out, from the state a real one is in (captured live). The group splits even though the
    /// escaped tab carries two facts the fixture above lacks:
    /// - it may already be recorded standalone: when it was DISPLACED before being dragged out, the read that
    ///   followed the displacement recorded it standalone (only the selected tab exposes a tab bar), so the
    ///   read reporting the tear-out is not a group→standalone edge;
    /// - it may still wear `spaceIsBorrowed`, because every pass that keeps a group coherent re-applies that
    ///   annotation to the members, while CGS places the window on a Space in its own right.
    func testStandaloneAnswerSplitsEvenWhenTheWindowWasAlreadyRecordedStandalone() {
        var initial = activeTabTornIntoWindowState()
        if let i = initial.windowIndex(20) {
            initial.windows[i].tabGroupObservation = .standalone
            initial.windows[i].spaceIsBorrowed = true
        }
        let harness = TestReducerRunner(initial: initial)
        harness.run([
            .input(.titleAndTabsRead(wid: 20, tabGroup: .standalone,
                                     reconcileTabs: true, changedSoFar: false)),
            .input(.standaloneTabCheck(wid: 20, siblingWid: 21, attempt: 0)),
            .input(.standaloneTabCheck(wid: 20, siblingWid: 21, attempt: 1)),
        ])
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
        // The arming is asserted on its own: the two timer inputs above are hand-fed and would split the
        // group whether or not anything armed them.
        XCTAssertTrue(harness.trace.contains { $0.contains("standalone #20 peer=#21") })
        XCTAssertNil(harness.state.groups.groupId(of: 20), "the torn-out window needs its own tile")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 21)?.sorted(), [21, 22])
        XCTAssertTrue(harness.trace.contains { $0.contains("standalone split confirmed #20") })
    }

    /// An INACTIVE tab answers standalone on every read and must never arm the split: it is ordered out,
    /// which is the physical fact that separates it from a window that escaped its group.
    func testStandaloneAnswerFromAnOrderedOutTabArmsNothing() {
        var initial = activeTabTornIntoWindowState()
        if let i = initial.windowIndex(20) { initial.windows[i].isOrderedIn = false }
        let harness = TestReducerRunner(initial: initial)
        harness.run([
            .input(.titleAndTabsRead(wid: 20, tabGroup: .standalone,
                                     reconcileTabs: true, changedSoFar: false)),
        ])
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 20)?.sorted(), [20, 21, 22])
        XCTAssertTrue(harness.trace.contains { $0.contains("standalone #20 peer=none") })
    }

    /// A tab switch can briefly answer standalone too. If AX names the group again before the physical
    /// confirmation fires, that newer answer wins and membership remains intact.
    func testTransientStandaloneAnswerCannotSplitARecoveredTabGroup() {
        let harness = TestReducerRunner(initial: activeTabTornIntoWindowState())
        harness.run([
            .input(.titleAndTabsRead(wid: 20, tabGroup: .standalone,
                                     reconcileTabs: true, changedSoFar: false)),
            .input(.standaloneTabCheck(wid: 20, siblingWid: 21, attempt: 0)),
            .input(.titleAndTabsRead(wid: 20,
                                     tabGroup: .group(titles: ["Escaped", "Remaining", "Background"], token: 42),
                                     reconcileTabs: true, changedSoFar: false)),
            .input(.standaloneTabCheck(wid: 20, siblingWid: 21, attempt: 1)),
        ])
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 20)?.sorted(), [20, 21, 22])
        XCTAssertFalse(harness.trace.contains { $0.contains("standalone split confirmed") })
    }

    /// A completed read whose titles name no window: a group shrinks only on a POSITIVE signal.
    func testTitlesThatNameNothingKeepTheGroup() {
        var s = TrackedWindowState()
        finderApp(&s)
        let sz = CGSize(width: 1017, height: 610)
        s.windows = [
            win(20, size: sz, spaceIds: [1], focus: 0, title: "Downloads — -zsh — 140×35"),
            win(21, size: sz, spaceIds: [], focus: 1, title: "Documents — -zsh — 140×35"),
        ]
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1]
        s.formGroup([20, 21], representative: 20, reason: "fixture")
        let harness = TestReducerRunner(initial: s)
        harness.run([.input(.titleAndTabsRead(wid: 20, tabTitles: ["nothing", "matches"], tabGroupToken: nil, reconcileTabs: true,
                                              changedSoFar: false))])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 20)?.sorted(), [20, 21],
            "a read that named nothing must not dissolve the group")
        XCTAssertEqual(harness.state.groups.representativeByGroup.values.sorted(), [20])
    }

    /// A title read that CHANGES group membership must leave the state at a reconcile fixed point, so derived
    /// per-member facts — above all the fullscreen mirror, copied from each group's active tab — are current:
    /// a tab that left a fullscreen group must not keep wearing that group's fullscreen flag.
    /// The move here is a background tab dragged from a fullscreen window into a windowed one. The title path
    /// cannot claim it (its fullscreen window is still on screen), but the token path can: a dragged tab reads
    /// the destination's `AXTabGroup` element from then on.
    func testTitleReadThatChangesMembershipLeavesAFixedPoint() {
        var s = TrackedWindowState()
        finderApp(&s)
        let windowed = CGSize(width: 900, height: 600)
        s.windows = [
            win(20, size: windowed, spaceIds: [1], focus: 0),                                  // windowed active
            win(30, size: CGSize(width: 1440, height: 900), spaceIds: [100], fullscreen: true, focus: 1),
            win(21, size: windowed, spaceIds: [100], borrowed: true, fullscreen: true, focus: 2), // frozen tab of 30
        ]
        s.windows[0].isOrderedIn = true
        s.windows[1].isOrderedIn = true
        s.windows[2].isFullscreenMirrored = true      // its fullscreen flag is MIRRORED from 30, not its own
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1, 100: 2]
        s.formGroup([30, 21], representative: 30, reason: "fixture")
        s.groups.recordToken(7, for: 30)
        s.groups.recordToken(42, for: 20)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // dropped into 20's bar, 21 is selected there and reads 20's element; with 20 still on screen it
            // names no claimable window, so the group it came from is kept
            .input(.titleAndTabsRead(wid: 21, tabGroup: .group(titles: ["lwouis", "lwouis"], token: 42),
                                     reconcileTabs: true, changedSoFar: false)),
            // the user selects 20 again, and its read claims 21 by that element
            .input(.titleAndTabsRead(wid: 20, tabGroup: .group(titles: ["lwouis", "lwouis"], token: 42),
                                     reconcileTabs: true, changedSoFar: false)),
        ])
        XCTAssertEqual(harness.violations, [], "convergence: \(harness.trace)")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 21)?.sorted(), [20, 21], "\(harness.trace)")
        XCTAssertFalse(harness.state.window(21)!.isFullscreen, "stale mirror survived the move")
        XCTAssertFalse(harness.state.window(21)!.isFullscreenMirrored)
    }

    /// Closing the active tab of a fullscreen window leaves its other tab in no group, still wearing the
    /// fullscreen flag copied from the closed one. The next reconcile asks the WindowServer once, keeps the
    /// value until the answer lands, and the answer replaces it.
    func testAWindowLeftInNoGroupWithAMirroredFullscreenFlagIsAskedOnce() {
        var s = TrackedWindowState()
        finderApp(&s)
        s.windows = [
            win(20, size: CGSize(width: 900, height: 600), spaceIds: [1], focus: 0),
            win(30, size: CGSize(width: 1440, height: 900), spaceIds: [100], fullscreen: true, focus: 1),
            win(21, size: CGSize(width: 900, height: 600), spaceIds: [100], borrowed: true, fullscreen: true, focus: 2),
        ]
        s.windows[0].isOrderedIn = true
        s.windows[2].isFullscreenMirrored = true
        s.visibleSpaces = [1]
        s.spaceIndexById = [1: 1, 100: 2]
        s.formGroup([30, 21], representative: 30, reason: "fixture")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.windowDestroyed(wid: 30)),
            .input(.windowOrderedOut(wid: 20, inSpaceTransition: false)),
            .input(.windowOrderedOut(wid: 20, inSpaceTransition: false)),
        ])
        let asked = harness.requests.filter {
            if case .queryWindowServerState(let wids) = $0 { return wids.contains(21) } else { return false }
        }
        XCTAssertEqual(asked.count, 1, "\(harness.trace)")
        XCTAssertTrue(harness.state.window(21)!.isFullscreen, "kept until the answer lands")
        harness.run([.input(.windowServerStateRead([WsWindowSnapshot(wid: 21, position: .zero,
            size: CGSize(width: 900, height: 600), isFullscreen: false, isVisible: true)]))])
        XCTAssertFalse(harness.state.window(21)!.isFullscreen, "\(harness.trace)")
        XCTAssertFalse(harness.state.window(21)!.isFullscreenMirrored)
        XCTAssertTrue(harness.state.carried.fullscreenRechecksAsked.isEmpty)
    }

    /// The stuck switcher: two alt-tabs in a row into the SAME app, 219ms apart in a captured log. The first is a
    /// cross-app activation, the second a switch inside the app that is already frontmost — which produces no
    /// activation at all, so the app's answer (its AX focus notification, or the read AltTab makes after its
    /// own focus) is the only thing that says the user moved. Since re-focusing an already-focused window
    /// emits nothing either, a second switch that goes unheard is never corrected, and every later alt-tab
    /// lands on the window the user is already in.
    func testTwoAltTabsIntoTheSameAppBothMoveTheOrder() {
        let appA = window(100, spaceIds: [3], lastFocusOrder: 1)
        let appB = window(101, spaceIds: [3], lastFocusOrder: 2)
        let other = window(200, pid: 700, spaceIds: [3], lastFocusOrder: 0)   // the app we alt-tab away from
        var s = state(windows: [appA, appB, other], frontmostPid: 700)
        s.apps[700] = TrackedApp(state: ApplicationState(pid: 700, bundleIdentifier: "com.tencent.xinWeChat",
            localizedName: "WeChat", isHidden: false), isActive: true)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // alt-tab 1: AltTab focuses the app's window A; the activation arrives, then the app names A
            .setFrontmost(pid: 500),
            .input(.appActivated(pid: 500, now: 10.0)),
            .input(.attentionCommitted(wid: 100, observed: 100, at: 10.0)),
            // alt-tab 2, a beat later: AltTab focuses window B inside the app that is already frontmost, and
            // the app names B. No activation follows, and the 808 it produces is not attention.
            .input(.attentionCommitted(wid: 101, observed: 101, at: 10.219)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.window(101)?.lastFocusOrder, 0, "the second alt-tab's focus was heard")
        XCTAssertEqual(harness.state.window(100)?.lastFocusOrder, 1)
    }

    /// An app that HIDES its window instead of closing it (WeChat to the tray) keeps the CGWindow, so
    /// reopening re-shows the SAME wid — no create event, no 808, just an order-in of a wid we had removed.
    /// Discovery then takes ~80ms, and a user alt-tabbing inside that gap must not strand the window at the
    /// very back of the MRU, behind even the windowless placeholders (Weixin on the last tile). It must land
    /// where its order-in earns: behind the window focused during the gap, ahead of everything older.
    func testReshownWindowLandsBehindWhatWasFocusedDuringItsDiscoveryGap() {
        let focusedInGap = window(100, spaceIds: [3], lastFocusOrder: 0)
        let older = window(101, spaceIds: [3], lastFocusOrder: 1)
        var s = state(windows: [focusedInGap, older], frontmostPid: 600)
        s.apps[600] = TrackedApp(state: ApplicationState(pid: 600, bundleIdentifier: "com.tencent.xinWeChat",
            localizedName: "WeChat", isHidden: false), isActive: true)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // WeChat is frontmost and re-shows its hidden window: untracked wid, so only a discovery is armed
            .input(.windowOrderedIn(wid: 150, now: 10.0, inSpaceTransition: false)),
            // the user alt-tabs to another app's window before that discovery lands
            .setFrontmost(pid: 500),
            .input(.attentionCommitted(wid: 100, observed: 100, at: 10.1)),
            .track(window(150, pid: 600, spaceIds: [3])),
            .input(.discoveryLanded(wid: 150, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.window(100)?.lastFocusOrder, 0, "the window focused during the gap keeps the front")
        // Its app was frontmost at the order-in, so discovery places it at the order-in's time (a
        // circumstantial promotion), behind the attention that came after it.
        XCTAssertNotNil(harness.state.window(150))
        XCTAssertEqual(harness.state.window(150)?.lastFocusOrder, 1, "behind the window focused during the gap")
        XCTAssertEqual(harness.state.window(101)?.lastFocusOrder, 2, "ahead of everything older")
    }

    /// The same order-in, but the window turns out to belong to an app that was NOT frontmost when it
    /// appeared. An untracked order-in is circumstantial — it only means focus for the frontmost app's own
    /// window — and the pid can only be checked once discovery names it. No promotion.
    func testReshownWindowOfAnAppThatWasNotFrontmostIsNotPromoted() {
        let front = window(100, spaceIds: [3], lastFocusOrder: 0)
        var s = state(windows: [front], frontmostPid: 500)
        s.apps[600] = TrackedApp(state: ApplicationState(pid: 600, bundleIdentifier: "com.tencent.xinWeChat",
            localizedName: "WeChat", isHidden: false), isActive: false)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.windowOrderedIn(wid: 150, now: 10.0, inSpaceTransition: false)),
            .track(window(150, pid: 600, spaceIds: [3])),
            .input(.discoveryLanded(wid: 150, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.window(100)?.lastFocusOrder, 0)
        XCTAssertEqual(harness.state.window(150)?.lastFocusOrder, 1, "appended, not promoted")
    }

    /// Leaving fullscreen must not re-front the app's other windows. Recorded on macOS 26 with two Chrome
    /// windows and another app's window between them in the MRU: fullscreen the front Chrome window, then
    /// leave fullscreen. Nobody focuses the other Chrome window, but the desktop Space comes back on screen
    /// and every window on it is ordered in. Nothing physical may move the order, so "Chrome(1)/Other/
    /// Chrome(2)" must stay that way.
    ///
    /// The timestamps are the capture's. In the capture the Space notification landed 519ms after the last
    /// order-in, so it is not replayed: `inSpaceTransition` was false for the whole re-show and could never
    /// have been the gate.
    func testLeavingFullscreenDoesNotRefrontTheAppsOtherWindows() {
        let wentFullscreen = window(37901, spaceIds: [4], lastFocusOrder: 0)
        let otherApp = window(44617, pid: 700, spaceIds: [4], lastFocusOrder: 1)
        let sibling = window(51081, spaceIds: [4], lastFocusOrder: 2)
        var s = state(windows: [wentFullscreen, otherApp, sibling])
        s.apps[700] = TrackedApp(state: ApplicationState(pid: 700, bundleIdentifier: "com.anthropic.claudefordesktop",
            localizedName: "Claude", isHidden: false), isActive: false)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            // entering fullscreen takes the desktop Space off screen; these 816s beat the Space notification
            .input(.windowOrderedIn(wid: 37901, now: 22.015, inSpaceTransition: false)),
            .input(.windowOrderedOut(wid: 37901, inSpaceTransition: false)),
            .input(.windowOrderedOut(wid: 44617, inSpaceTransition: false)),
            .input(.windowOrderedOut(wid: 51081, inSpaceTransition: false)),
            // leaving it brings them back, still ahead of the Space notification
            .input(.windowOrderedIn(wid: 37901, now: 26.196, inSpaceTransition: false)),
            .input(.windowOrderedIn(wid: 44617, now: 26.206, inSpaceTransition: false)),
            .input(.windowOrderedIn(wid: 51081, now: 26.206, inSpaceTransition: false)),
            .input(.windowFocused(wid: 37901, now: 26.216)),
        ])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(harness.state.window(37901)?.lastFocusOrder, 0, "the window we fullscreened keeps the front")
        XCTAssertEqual(harness.state.window(44617)?.lastFocusOrder, 1, "the other app's window was not overtaken")
        XCTAssertEqual(harness.state.window(51081)?.lastFocusOrder, 2, "the untouched sibling stayed where it was")
    }

    // MARK: - the handover edge (`recordHandover`)
    //
    // The kernel guards that read `replacedByWid` / `replacedWid` are decoration unless the edge is actually
    // written from the event stream, so these pin the recording rather than the decision. The two halves of a
    // handover — the outgoing tab's 1326 and the incoming tab's 1325 on the same Space — are separate
    // WindowServer datagrams whose order nothing pins, so BOTH arrival orders are tested. That is the same
    // thing `TestScenarioSimulator.HandoverOrder` fuzzes end-to-end.

    private func handoverState() -> TrackedWindowState {
        state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0), window(101, spaceIds: [], lastFocusOrder: 1)])
    }

    func testHandoverIsRecordedWhenTheLeaveLandsFirst() {
        let harness = TestReducerRunner(initial: handoverState())
        harness.run([
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.01, inSpaceTransition: false)),
        ])
        XCTAssertEqual(harness.state.window(100)?.replacedByWid, 101)
        XCTAssertEqual(harness.state.window(101)?.replacedWid, 100)
    }

    /// The same handover, delivered the other way round — the join first, its paired leave lagging. This is
    /// the order the live captures happen to show (`fullscreenTabSwitchEvents`), and the pairing must not
    /// depend on it.
    func testHandoverIsRecordedWhenTheJoinLandsFirst() {
        let harness = TestReducerRunner(initial: handoverState())
        harness.run([
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
        ])
        XCTAssertEqual(harness.state.window(100)?.replacedByWid, 101)
        XCTAssertEqual(harness.state.window(101)?.replacedWid, 100)
    }

    /// Time-pairing alone crosses wires between apps — one app's tab backgrounding while another's window
    /// arrives on the same Space is a coincidence, not a handover. The pid is known here, so it is checked
    /// here, rather than left for a consumer to catch later.
    func testHandoverIsNotRecordedAcrossApps() {
        var s = handoverState()
        s.windows.append(window(200, pid: 700, spaceIds: []))
        s.apps[700] = TrackedApp(state: ApplicationState(pid: 700, bundleIdentifier: "com.other",
            localizedName: "Other", isHidden: false), isActive: false)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 200, spaceId: 3, added: true, now: 10.01, inSpaceTransition: false)),
        ])
        XCTAssertNil(harness.state.window(100)?.replacedByWid)
        XCTAssertNil(harness.state.window(200)?.replacedWid)
    }

    /// A Space SWITCH emits joins and leaves for many unrelated windows at once, and any pairing among them
    /// is invented. Muted for the same reason discovery is.
    func testHandoverIsNotRecordedDuringASpaceTransition() {
        let harness = TestReducerRunner(initial: handoverState())
        harness.run([
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: true)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.01, inSpaceTransition: true)),
        ])
        XCTAssertNil(harness.state.window(100)?.replacedByWid)
        XCTAssertNil(harness.state.window(101)?.replacedWid)
    }

    /// Two events far enough apart are not one event. The window is `recentPairingWindow`, shared with every
    /// other pairing in the reducer.
    func testHandoverIsNotRecordedOutsideThePairingWindow() {
        let harness = TestReducerRunner(initial: handoverState())
        harness.run([
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 12.0, inSpaceTransition: false)),
        ])
        XCTAssertNil(harness.state.window(100)?.replacedByWid)
        XCTAssertNil(harness.state.window(101)?.replacedWid)
    }

    /// **The MINTED switch.** Finder mints a brand-new wid per tab switch with no create event, so the
    /// incoming half of the handover is a wid we have never seen — and it is the case with the least other
    /// evidence, since a minted tab shares no size cluster with the frozen siblings it belongs to and
    /// fullscreen exposes no AXTabGroup to re-read. The edge is held (`pendingHandoverEdge`) and applied when
    /// the wid is discovered.
    func testHandoverToAnUntrackedWidIsAppliedAtItsDiscovery() {
        let harness = TestReducerRunner(initial: state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0)]))
        harness.run([
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .track(window(900, spaceIds: [3])),
            .input(.discoveryLanded(wid: 900, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.state.window(100)?.replacedByWid, 900)
        XCTAssertEqual(harness.state.window(900)?.replacedWid, 100)
    }

    /// Entering fullscreen changes the visible Space before the topology callback catches up. The exact
    /// handover still names the minted successor, so group inheritance must not depend on the stale snapshot.
    func testFullscreenHandoverInheritsItsGroupWhileVisibleSpacesAreStale() {
        var s = state(windows: [window(100, spaceIds: [30], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        s.visibleSpaces = [3]
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.windowCreated(wid: 900, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 30, added: true, now: 10.01,
                                           inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 30, added: false, now: 10.02,
                                           inSpaceTransition: false)),
        ])
        XCTAssertEqual(harness.state.carried.pendingGroupInheritance[900]?.sorted(), [100, 101])
    }

    /// During a Space transition no handover edge is recorded, so the time fallback is what hands the group to
    /// a minted tab that joined the same Space a moment before the outgoing tab left.
    func testMintedTabSwitchDuringASpaceTransitionInheritsTheGroup() {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: true)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: true)),
        ])
        XCTAssertEqual(harness.state.carried.pendingGroupInheritance[900]?.sorted(), [100, 101])
    }

    /// A mint superseded on a Space the visible list does not name still hands its pending group to the mint
    /// that replaced it, rather than keeping it and later re-forming the group around a background tab.
    func testSupersededMintOnASpaceNotListedVisibleHandsItsGroupOn() {
        var s = state(windows: [window(100, spaceIds: [30], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.windowCreated(wid: 900, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 30, added: true, now: 10.01, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 30, added: false, now: 10.02, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 901, spaceId: 30, added: true, now: 10.60, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 30, added: false, now: 10.61, inSpaceTransition: false)),
        ])
        XCTAssertEqual(harness.state.carried.pendingGroupInheritance[901]?.sorted(), [100, 101, 900])
        XCTAssertNil(harness.state.carried.pendingGroupInheritance[900])
    }

    /// A superseded mint is paired with its successor by time alone, so the successor can be a separate window
    /// of the same app created a moment earlier on another Space. A mint that then lands on screen, ordered in
    /// on its own fullscreen Space, is not anybody's background tab and keeps its own tile.
    func testSupersededMintThatLandsOnScreenDoesNotJoinItsSuccessorsGroup() {
        var rep = window(100, spaceIds: [2], lastFocusOrder: 0)
        var tab = window(101, spaceIds: [], lastFocusOrder: 1)
        var mint = window(200, spaceIds: [2])
        rep.isFullscreen = true
        rep.isOrderedIn = true
        tab.isFullscreen = true
        mint.isFullscreen = true
        var s = state(windows: [rep, tab])
        s.formGroup([100, 101], representative: 100, reason: "test")
        s.visibleSpaces = [2]
        s.spaceIndexById = [1: 1, 2: 2]
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 200, spaceId: 2, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.windowOrderedOut(wid: 100, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 2, added: false, now: 10.01, inSpaceTransition: false)),
            .setSpaces(visible: [1], index: (1, 1)),
            .input(.windowCreated(wid: 300, now: 10.1, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 200, spaceId: 2, added: false, now: 10.2, inSpaceTransition: false)),
            .track(window(300, size: CGSize(width: 600, height: 400), position: CGPoint(x: 40, y: 40), spaceIds: [1])),
            .input(.discoveryLanded(wid: 300, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [1], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
            .input(.spaceMembershipChanged(wid: 200, spaceId: 2, added: true, now: 10.3, inSpaceTransition: false)),
            .track(mint),
            .input(.discoveryLanded(wid: 200, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [2], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertFalse(harness.state.groups.siblingWids(of: 300)?.contains(200) ?? false, "\(harness.trace)")
        XCTAssertTrue(harness.state.carried.pendingGroupMembership.isEmpty)
    }

    /// A superseded mint joins the window it was superseded in, not wherever its successor is when the mint is
    /// finally discovered: a successor torn out into a window of its own (which then gains a tab) no longer
    /// stands for the mint's window.
    func testSupersededMintDoesNotFollowItsSuccessorIntoAnotherWindow() {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        let first = TestReducerRunner(initial: s)
        first.run([
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .input(.windowCreated(wid: 901, now: 10.1, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 901, spaceId: 3, added: true, now: 10.11, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: false, now: 10.12, inSpaceTransition: false)),
            .track(window(901, spaceIds: [3])),
            .input(.discoveryLanded(wid: 901, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(first.state.groups.siblingWids(of: 901)?.sorted(), [100, 101, 901])
        var torn = first.state
        let elsewhere = CGPoint(x: 80, y: 600)
        torn.windows.append(window(1100, position: elsewhere, spaceIds: [3], lastFocusOrder: torn.windows.count))
        if let i = torn.windowIndex(901) {
            torn.windows[i].position = elsewhere
            torn.windows[i].spaceIds = []
        }
        _ = torn.removeFromGroup(901, reason: "test")
        torn.formGroup([1100, 901], representative: 1100, reason: "test")
        let second = TestReducerRunner(initial: torn)
        second.run([
            .track(window(900, spaceIds: [])),
            .input(.discoveryLanded(wid: 900, accepted: true, newlyTracked: true, adoptedAsInactiveTab: true,
                                    queriedSpaceIds: [], isOrderedIn: false, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(second.state.groups.siblingWids(of: 1100)?.sorted(), [901, 1100], "\(second.trace)")
        XCTAssertEqual(second.state.groups.siblingWids(of: 100)?.sorted(), [100, 101, 900], "\(second.trace)")
        XCTAssertTrue(second.state.carried.pendingGroupMembership.isEmpty)
    }

    /// The successor closing first does not strand the mint: its window's other members still name the group.
    func testSupersededMintStillJoinsItsWindowAfterItsSuccessorCloses() {
        let harness = TestReducerRunner(initial: supersededMintFixture())
        harness.run(supersededMintSteps + [
            .input(.windowDestroyed(wid: 901)),
            .track(window(900, spaceIds: [])),
            .input(.discoveryLanded(wid: 900, accepted: true, newlyTracked: true, adoptedAsInactiveTab: true,
                                    queriedSpaceIds: [], isOrderedIn: false, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 100)?.sorted(), [100, 101, 900], "\(harness.trace)")
        XCTAssertTrue(harness.state.carried.pendingGroupMembership.isEmpty)
    }

    /// A waiting mint's entry ends with its window: each member that goes is struck from it, and the last one
    /// takes the entry with it.
    func testAWaitingMintIsForgottenWhenItsWindowsMembersAreGone() {
        let harness = TestReducerRunner(initial: supersededMintFixture())
        harness.run(supersededMintSteps + [.input(.windowDestroyed(wid: 100))])
        XCTAssertEqual(harness.state.carried.pendingGroupMembership[900], [101], "\(harness.trace)")
        harness.run([.input(.windowDestroyed(wid: 101))])
        XCTAssertNil(harness.state.carried.pendingGroupMembership[900], "\(harness.trace)")
    }

    /// Window 100 with background tab 101; a switch mints 900, then a new tab 901 supersedes it before discovery
    /// and is discovered itself, so 900 waits to join with peers [100, 101].
    private func supersededMintFixture() -> TrackedWindowState {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        return s
    }

    private var supersededMintSteps: [TestReducerRunner.Step] {
        [
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .input(.windowCreated(wid: 901, now: 10.1, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 901, spaceId: 3, added: true, now: 10.11, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: false, now: 10.12, inSpaceTransition: false)),
            .track(window(901, spaceIds: [3])),
            .input(.discoveryLanded(wid: 901, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ]
    }

    /// A minted tab arrives wearing the frame it had as a BACKGROUND tab, and nothing will correct it: the
    /// order-in that moved it onto its parent's frame fires before we ever subscribe to that wid, and a
    /// background tab gets no geometry events. So the group formation has to ask the WindowServer, exactly as
    /// the tracked half of the same handover does on its Space-join. Measured live (2026-08-29): clicking a
    /// background window's tab fronted that window, and its new active tab still sat at the OTHER window's
    /// cascade position — a frame every geometry rule then reasons from.
    func testMintedTabSwitchRefreshesTheIncomingFrameFromTheWindowServer() {
        var s = state(windows: [window(100, spaceIds: [30], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        s.visibleSpaces = [3]
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.windowCreated(wid: 900, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 30, added: true, now: 10.01,
                                           inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 30, added: false, now: 10.02,
                                           inSpaceTransition: false)),
            .track(window(900, spaceIds: [30])),
            .input(.discoveryLanded(wid: 900, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [30], isOrderedIn: true, tabTitles: nil,
                                    tabGroupToken: nil)),
        ])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 900)?.sorted(), [100, 101, 900])
        let asked = harness.requests.contains {
            if case .queryWindowServerState(let wids) = $0 { return wids.contains(900) && wids.contains(100) }
            return false
        }
        XCTAssertTrue(asked, "the minted tab's frame was never re-read from the WindowServer")
    }

    /// The pid check `recordHandover` does inline for two tracked windows has to happen at CONSUMPTION when
    /// one side was untracked — that is the first moment the pid exists. A coincidence between two apps must
    /// not survive the wait.
    func testPendingHandoverIsDroppedWhenTheDiscoveredWidBelongsToAnotherApp() {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0)])
        s.apps[700] = TrackedApp(state: ApplicationState(pid: 700, bundleIdentifier: "com.other",
            localizedName: "Other", isHidden: false), isActive: false)
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .track(window(900, pid: 700, spaceIds: [3])),
            .input(.discoveryLanded(wid: 900, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [3], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertNil(harness.state.window(100)?.replacedByWid)
        XCTAssertNil(harness.state.window(900)?.replacedWid)
        XCTAssertNil(harness.state.groups.groupId(of: 900))
    }

    /// A mint that is SUPERSEDED before discovery ever reaches it (a second switch, or a tab opened on top)
    /// never becomes a window, so the edge naming it must die with it rather than wait forever — the same
    /// drain the creation flag and the focus promotion get.
    func testPendingHandoverIsDrainedWhenTheMintIsSuperseded() {
        let harness = TestReducerRunner(initial: state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0)]))
        harness.run([
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: false, now: 10.2, inSpaceTransition: false)),
        ])
        XCTAssertNil(harness.state.carried.pendingHandoverEdge[900])
    }

    /// The OTHER way a mint never becomes a window: admission rejects it at discovery (for example, an
    /// auxiliary panel). A wid rejected by admission leaves no pending handover or group-inheritance entry
    /// (the rationale is at the drain in `WindowEventReducer`).
    func testPendingHandoverIsDrainedWhenTheMintIsRejectedByAdmission() {
        let harness = TestReducerRunner(initial: state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0)]))
        harness.run([
            .input(.spaceMembershipChanged(wid: 900, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .input(.discoveryLanded(wid: 900, accepted: false, newlyTracked: false, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [], isOrderedIn: true, tabTitles: nil, tabGroupToken: nil)),
        ])
        XCTAssertNil(harness.state.carried.pendingHandoverEdge[900])
        XCTAssertNil(harness.state.carried.pendingGroupInheritance[900])
    }

    /// **The handover names a representative; it must not shrink the group.** When the app's AXTabGroup
    /// titles land in the same `discoveryLanded` as the mint, they group the incoming tab with every tab of
    /// the window — and `formGroup` is exact-set, so re-forming from the inherited pair evicted the rest.
    /// Measured live (2026-09-04): a tab opened while the cold scan was still running turned one 4-tab Finder
    /// window into two tiles, because `axTitles` formed [900, 100, 101, 102] and the handover immediately
    /// split it back into [900, 100].
    func testMintedTabSwitchKeepsTheTabsTheTitlesAlreadyGrouped() {
        var s = state(windows: [window(100, title: "t", spaceIds: [30], lastFocusOrder: 0),
                                window(101, title: "t", spaceIds: [], lastFocusOrder: 1),
                                window(102, title: "t", spaceIds: [], lastFocusOrder: 2)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        s.visibleSpaces = [3]
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.windowCreated(wid: 900, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 900, spaceId: 30, added: true, now: 10.01,
                                           inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 30, added: false, now: 10.02,
                                           inSpaceTransition: false)),
            .track(window(900, title: "t", spaceIds: [30])),
            .input(.discoveryLanded(wid: 900, accepted: true, newlyTracked: true, adoptedAsInactiveTab: false,
                                    queriedSpaceIds: [30], isOrderedIn: true,
                                    tabTitles: ["t", "t", "t", "t"], tabGroupToken: 5031)),
        ])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 900)?.sorted(), [100, 101, 102, 900])
        // Asserted on the trace, not just the settled state: a later geometry pass re-forms the full group
        // whenever the evicted tab happens to share the frame, which is what hid this in the model while the
        // live switcher still drew two tiles.
        XCTAssertFalse(harness.trace.contains {
            $0.contains("group form") && $0.contains("reason=mintedTabSwitch") && !$0.contains("102")
        }, "the handover re-formed the group as an exact set and dropped #102, which the AXTabGroup titles "
            + "had just put in it: \(harness.trace)")
    }

    /// The edge is about the CURRENT state, so it expires when either end moves again: a window that rejoins
    /// a Space is no longer the one that was replaced.
    func testHandoverIsClearedWhenTheReplacedWindowComesBack() {
        let harness = TestReducerRunner(initial: handoverState())
        harness.run([
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.01, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: true, now: 20.0, inSpaceTransition: false)),
        ])
        XCTAssertNil(harness.state.window(100)?.replacedByWid)
    }

    // MARK: - drag-out checks and same-frame folds

    /// A tab torn out of its window is still at the parent's frame when the first check runs, 0.4s after its
    /// join, and no leave pairs with that join because the parent's active tab never moved. The first check
    /// must not settle on "same frame, a switch": that ended the checks before the no-leave test, which needs
    /// the pairing window to have elapsed, could run, and the torn-out window stayed hidden in the group.
    func testASameFrameDragOutIsConfirmedOnceThePairingWindowElapses() {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.dragOutCheck(wid: 101, previousRepWid: 100, attempt: 0)),
        ])
        XCTAssertNotNil(harness.state.groups.groupId(of: 101), "nothing is decided at the first check")
        XCTAssertTrue(harness.pendingTimers.contains {
            if case .scheduleDragOutCheck(101, 100, 1) = $0 { return true } else { return false }
        }, "the first check must schedule the second: \(harness.pendingTimers)")
        harness.run([.input(.dragOutCheck(wid: 101, previousRepWid: 100, attempt: 1))])
        XCTAssertNil(harness.state.groups.groupId(of: 101))
    }

    /// A→B→A inside the drag-out window: the user switches to tab B and straight back to A. B's leave clears
    /// its handover edge and normalize lends it the group's Space, so at B's second check A stands genuinely
    /// on the Space and B appears to share it. B left again: it is a background tab, not a torn-out window,
    /// and splitting it off left a ghost tile.
    func testSwitchingAwayAndStraightBackIsNotADragOut() {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 1)])
        s.formGroup([100, 101], representative: 100, reason: "test")
        let harness = TestReducerRunner(initial: s)
        harness.run([
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: true, now: 10.0, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: false, now: 10.01, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 100, spaceId: 3, added: true, now: 10.3, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 101, spaceId: 3, added: false, now: 10.31, inSpaceTransition: false)),
            .input(.dragOutCheck(wid: 101, previousRepWid: 100, attempt: 0)),
            .input(.dragOutCheck(wid: 100, previousRepWid: 101, attempt: 0)),
            .input(.dragOutCheck(wid: 101, previousRepWid: 100, attempt: 1)),
        ])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 100)?.sorted(), [100, 101], "\(harness.trace)")
        XCTAssertTrue(harness.state.groups.isTabbed(101))
    }

    /// Stock Terminal, whose titles never name a tab: geometry forms {100, 101} on 100's count of 2 alone.
    /// Window 102, stacked at the same frame, is then moved to another desktop: ordered out, then Space-less.
    /// The links the first fold wrote must not confirm the second, or 102 is folded in, lent the Space and
    /// hidden as a tab while the count still says the window has only one background tab. An AX read in
    /// between whose titles name nobody must not confirm them either.
    func testACountOnlyGroupDoesNotAbsorbASeparateSameFrameWindow() {
        var s = state(windows: [window(100, spaceIds: [3], lastFocusOrder: 0),
                                window(101, spaceIds: [], lastFocusOrder: 2),
                                window(102, spaceIds: [3], lastFocusOrder: 1)])
        s.windows[0].tabCount = 2
        s.windows[0].isOrderedIn = true
        s.windows[2].isOrderedIn = true
        let harness = TestReducerRunner(initial: s)
        harness.run([.input(.windowOrderedOut(wid: 101, inSpaceTransition: false))])
        XCTAssertEqual(harness.state.groups.siblingWids(of: 100)?.sorted(), [100, 101], "the count-only fold")
        harness.run([
            // Terminal's tab titles name no window, so this read keeps 101 by the stability rule alone and
            // confirms nothing: the group must stay count-only
            .input(.titleAndTabsRead(wid: 100, tabGroup: .group(titles: ["x", "y"], token: nil), reconcileTabs: true,
                                     changedSoFar: false)),
            .input(.windowOrderedOut(wid: 102, inSpaceTransition: false)),
            .input(.spaceMembershipChanged(wid: 102, spaceId: 3, added: false, now: 10.0, inSpaceTransition: false)),
        ])
        XCTAssertNil(harness.state.groups.groupId(of: 102), "\(harness.trace)")
        XCTAssertEqual(harness.state.groups.siblingWids(of: 100)?.sorted(), [100, 101])
    }

    // MARK: - the z-order seed (the very first summon)

    private func mru(_ harness: TestReducerRunner) -> [CGWindowID] {
        harness.state.windows.sorted { $0.lastFocusOrder < $1.lastFocusOrder }.compactMap { $0.wid }
    }

    /// With no focus history at all, screen stacking IS the order: AltTab launched into a desktop it did not
    /// watch being built, and top-most first is the best guess available on that first summon.
    func testZOrderSeedsWindowsWithNoFocusHistory() {
        let harness = TestReducerRunner(initial: state(windows: [
            window(100, spaceIds: [3], lastFocusOrder: 0),
            window(101, spaceIds: [3], lastFocusOrder: 1),
            window(102, spaceIds: [3], lastFocusOrder: 2)]))
        harness.run([.input(.zOrderRead(widsTopFirst: [102, 100, 101]))])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(mru(harness), [102, 100, 101])
    }

    /// ...but a window we WATCHED being focused keeps its place. A real focus is knowledge; stacking is a
    /// guess. Live capture (2026-08-02): the just-focused Terminal tab had backgrounded into its own
    /// window, so the visible-Space query could not see it, and the seed sent it from tile 0 to tile 3 —
    /// ~20ms into the first summon, after the initial pick had been resolved against the old order, so the
    /// highlight came to rest on a window the user never chose.
    func testZOrderNeverDemotesAWindowThatWasActuallyFocused() {
        var focused = window(100, spaceIds: [3], lastFocusOrder: 0)
        focused.focusedAt = 10.0
        let harness = TestReducerRunner(initial: state(windows: [
            focused,
            window(101, spaceIds: [3], lastFocusOrder: 1),
            window(102, spaceIds: [3], lastFocusOrder: 2)]))
        harness.run([.input(.zOrderRead(widsTopFirst: [101, 102]))])   // 100 is off-screen, hence absent
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(mru(harness), [100, 101, 102])
    }

    /// A z-order seed on a cold model (every `focusedAt` still 0) still reports the wids it moved and asks for
    /// a repaint (see `seedFocusOrderFromZOrder`).
    func testZOrderReportsWhatItMovedOnAColdModel() {
        let harness = TestReducerRunner(initial: state(windows: [
            window(100, spaceIds: [3], lastFocusOrder: 0),
            window(101, spaceIds: [3], lastFocusOrder: 1),
            window(102, spaceIds: [3], lastFocusOrder: 2)]))
        harness.run([.input(.zOrderRead(widsTopFirst: [102, 100, 101]))])
        XCTAssertEqual(mru(harness), [102, 100, 101])
        XCTAssertEqual(harness.refreshes.flatMap { $0.wids }.sorted(), [100, 101, 102])
        XCTAssertTrue(harness.trace.contains { $0.contains("zOrder seed reordered") }, "\(harness.trace)")
    }

    /// The other side of it: a seed that genuinely changes nothing must stay silent, or every first summon
    /// repaints for no reason.
    func testZOrderThatChangesNothingSaysNothing() {
        let harness = TestReducerRunner(initial: state(windows: [
            window(100, spaceIds: [3], lastFocusOrder: 0),
            window(101, spaceIds: [3], lastFocusOrder: 1),
            window(102, spaceIds: [3], lastFocusOrder: 2)]))
        harness.run([.input(.zOrderRead(widsTopFirst: [100, 101, 102]))])
        XCTAssertEqual(mru(harness), [100, 101, 102])
        XCTAssertEqual(harness.refreshes.flatMap { $0.wids }, [])
        XCTAssertFalse(harness.trace.contains { $0.contains("zOrder seed reordered") })
    }

    /// A window the query cannot see — a background tab, another Space, minimized — is not being ranked by
    /// it. Those keep their relative order, behind the ones it did see.
    func testZOrderPutsWindowsItCannotSeeBehindTheStackedOnes() {
        let harness = TestReducerRunner(initial: state(windows: [
            window(100, spaceIds: [], lastFocusOrder: 0),
            window(101, spaceIds: [], lastFocusOrder: 1),
            window(102, spaceIds: [3], lastFocusOrder: 2)]))
        harness.run([.input(.zOrderRead(widsTopFirst: [102]))])
        XCTAssertEqual(mru(harness), [102, 100, 101])
    }

    // MARK: - switching to a tab we adopted but never grouped

    /// Clicking a background tab fronts it even when we never managed to GROUP it.
    ///
    /// Finder's tabs share one title and keep a stale frame while they are backgrounded, so the AX-title
    /// match names nothing and geometry sees two different positions: the tab sits tracked, Space-less and
    /// ordered-out, linked to nobody. The switch is then a Space-join for a window `isTabbed` says nothing
    /// about. A gate that writes no focus for it lets the group that forms a beat later, once the tab is
    /// on-screen and readable, re-elect the tab the user just LEFT as the one it draws — the wrong tab, for
    /// good.
    func testSwitchingToAnAdoptedButUngroupedTabFrontsIt() {
        var active = window(549, spaceIds: [3], lastFocusOrder: 0)
        active.isOrderedIn = true
        let adopted = window(544, lastFocusOrder: 1)          // no Space, not ordered in, in no group
        let harness = TestReducerRunner(initial: state(windows: [active, adopted]))
        harness.run([.input(.spaceMembershipChanged(wid: 544, spaceId: 3, added: true, now: 100.0,
                                                    inSpaceTransition: false))])
        XCTAssertEqual(harness.violations, [])
        XCTAssertEqual(mru(harness), [544, 549])
        // and that is what decides the tile once the group finally forms
        let members = [harness.state.window(549)!, harness.state.window(544)!].map { harness.state.tabWindow($0) }
        XCTAssertEqual(TabGroupResolver.groupRepresentative(members), 544)
    }

    /// The same shape with the app in the BACKGROUND is not a tab switch the user made, and must not front
    /// anything: a window quietly rejoining a Space is not attention.
    func testAnUngroupedTabJoiningASpaceOfAnInactiveAppDoesNotFront() {
        var s = state(windows: [window(549, spaceIds: [3], lastFocusOrder: 0), window(544, lastFocusOrder: 1)])
        s.apps[500]?.isActive = false
        s.frontmostPid = nil
        let harness = TestReducerRunner(initial: s)
        harness.run([.input(.spaceMembershipChanged(wid: 544, spaceId: 3, added: true, now: 100.0,
                                                    inSpaceTransition: false))])
        XCTAssertEqual(mru(harness), [549, 544])
    }
}

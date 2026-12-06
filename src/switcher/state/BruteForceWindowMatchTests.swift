import XCTest

/// Pins the `BruteForceWindowMatch` decisions. Pure data in, no AX, no IPC, no globals. Matching inactive tabs
/// by window id is section G and `isPlausibleInactiveTab` section F, each explained at its MARK.
/// `isTargetWindowRoot`, the decision extracted from `AXUIElement.windowsByBruteForce`, is sections A–E:
///
/// The #5849 regression: `_AXUIElementGetWindow` returns the containing window's id for a window's
/// DESCENDANTS too, so a brute-force scan that stopped at the first wid match returned a descendant
/// (`AXOutline` / `AXMenuButton` / `AXGroup`) instead of the `AXWindow` root, and admission
/// dropped the window entirely. These tests guarantee only the `AXWindow` root for the target wid is
/// accepted, so a descendant sharing the wid can never win the scan again.
final class BruteForceWindowMatchTests: XCTestCase {

    private static let targetWid: CGWindowID = 42637 // hodeinavarro's failing Finder window
    private static let otherWid: CGWindowID = 99999

    // MARK: - A. The root window element is accepted

    func testAcceptsAxWindowRootForTargetWid() {
        XCTAssertTrue(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: Self.targetWid, candidateRole: kAXWindowRole, targetWid: Self.targetWid))
    }

    // MARK: - B. Descendants sharing the wid are skipped (the #5849 regression guard)

    func testSkipsAxOutlineDescendant() {
        // Finder: element 697 (AXOutline) precedes element 698 (AXWindow), both owning wid 42637.
        XCTAssertFalse(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: Self.targetWid, candidateRole: kAXOutlineRole, targetWid: Self.targetWid))
    }

    func testSkipsAxMenuButtonDescendant() {
        // Telegram: the "Main menu" AXMenuButton resolved to the Telegram window's wid.
        XCTAssertFalse(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: Self.targetWid, candidateRole: kAXMenuButtonRole, targetWid: Self.targetWid))
    }

    func testSkipsAxGroupDescendant() {
        // Slack: the window transiently presents an AXGroup child owning its wid.
        XCTAssertFalse(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: Self.targetWid, candidateRole: kAXGroupRole, targetWid: Self.targetWid))
    }

    func testSkipsNilRoleDescendant() {
        XCTAssertFalse(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: Self.targetWid, candidateRole: nil, targetWid: Self.targetWid))
    }

    // MARK: - C. A window element belonging to a DIFFERENT wid is not the target

    func testRejectsAxWindowOfOtherWid() {
        XCTAssertFalse(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: Self.otherWid, candidateRole: kAXWindowRole, targetWid: Self.targetWid))
    }

    func testRejectsNilWid() {
        XCTAssertFalse(BruteForceWindowMatch.isTargetWindowRoot(
            candidateWid: nil, candidateRole: kAXWindowRole, targetWid: Self.targetWid))
    }

    // MARK: - D. Scan-order invariant (descendant before root)
    // D and E run the kernel over rows in scan order with a loop written here; they do not cover the
    // adapter's own loop in `AXUIElement.windowsByBruteForce`.

    func testScanSelectsRootNotEarlierDescendant() {
        // hodeinavarro's exact rows: the AXOutline sits BEFORE the AXWindow in scan order.
        let candidates: [(wid: CGWindowID?, role: String?)] = [
            (Self.targetWid, kAXOutlineRole), // element 697
            (Self.targetWid, kAXWindowRole),  // element 698 (the real window)
        ]
        let picked = candidates.firstIndex {
            BruteForceWindowMatch.isTargetWindowRoot(candidateWid: $0.wid, candidateRole: $0.role, targetWid: Self.targetWid)
        }
        XCTAssertEqual(picked, 1, "the scan must skip the earlier AXOutline and select the AXWindow root")
    }

    // MARK: - E. One traversal can collect several target roots

    func testBatchCollectsEveryRequestedRootWithoutAcceptingDescendants() {
        let requested: Set<CGWindowID> = [Self.targetWid, Self.otherWid]
        let candidates: [(wid: CGWindowID?, role: String?)] = [
            (Self.targetWid, kAXOutlineRole),
            (Self.targetWid, kAXWindowRole),
            (777, kAXWindowRole),
            (Self.otherWid, kAXGroupRole),
            (Self.otherWid, kAXWindowRole),
        ]
        var remaining = requested
        for candidate in candidates {
            guard let wid = candidate.wid, remaining.contains(wid),
                  BruteForceWindowMatch.isTargetWindowRoot(
                    candidateWid: wid, candidateRole: candidate.role, targetWid: wid) else { continue }
            remaining.remove(wid)
        }
        XCTAssertTrue(remaining.isEmpty, "one traversal must collect both roots and ignore their earlier descendants")
    }

    // MARK: - F. Whose tab is it? (the 2026-08-01 cross-window adoption)

    /// The two Finder windows of the capture: parked 520pt apart, every tab titled "lwouis".
    private static let requester = CGRect(x: 80, y: 80, width: 1000, height: 440)
    private static let otherWindow = CGRect(x: 80, y: 600, width: 1000, height: 440)

    /// The candidate's own wid, distinct from `otherWid` — the gate must never reject it against itself.
    private static let candidateWid: CGWindowID = 12345

    func testAdoptsATabParkedOnTheRequester() {
        XCTAssertTrue(BruteForceWindowMatch.isPlausibleInactiveTab(
            candidateWid: Self.candidateWid, candidate: Self.requester, requester: Self.requester,
            otherWindowsOfApp: [(Self.otherWid, Self.otherWindow)]))
    }

    /// The captured failure: the scan run for the window at y=80 found a candidate sitting exactly on the
    /// window at y=600. That is the OTHER window's inactive tab — adopting it put a member of window B into
    /// window A's group, and when the user switched to that tab it became A's representative, so every real
    /// member of A stopped being drawn and A vanished from the switcher.
    func testRejectsATabParkedOnAnotherWindowOfTheSameApp() {
        XCTAssertFalse(BruteForceWindowMatch.isPlausibleInactiveTab(
            candidateWid: Self.candidateWid, candidate: Self.otherWindow, requester: Self.requester,
            otherWindowsOfApp: [(Self.otherWid, Self.otherWindow)]))
    }

    /// The deadlock: after Merge All Windows the absorbed tab is ordered out, but the inventory still carries
    /// its own row as visible, at its own frozen frame. Matching that row rejected the candidate against
    /// ITSELF and deferred it to a window that no longer exists, so it was never adopted and its row was never
    /// refreshed. Two tabs of a 6-tab merge were lost from the group permanently (live, 2026-09-17).
    func testAdoptsATabWhoseOwnStaleSurfaceRowIsStillListed() {
        let absorbed = CGRect(x: 913, y: 248, width: 757, height: 543)
        XCTAssertTrue(BruteForceWindowMatch.isPlausibleInactiveTab(
            candidateWid: Self.candidateWid, candidate: absorbed, requester: Self.requester,
            otherWindowsOfApp: [(Self.candidateWid, absorbed), (Self.otherWid, Self.otherWindow)]))
    }

    /// Merge All Windows never converges the absorbed windows' frames: they keep their own cascade positions,
    /// frozen, one 29px step apart from each other and from the merged window. Demanding a match with the
    /// requester would make those tabs permanently un-adoptable, so a frame that sits on NOTHING
    /// is waved through.
    func testAdoptsAMergedTabAtItsOwnFrozenCascadePosition() {
        let merged = CGRect(x: 942, y: 277, width: 757, height: 543)
        let absorbed = CGRect(x: 913, y: 248, width: 757, height: 543)
        XCTAssertTrue(BruteForceWindowMatch.isPlausibleInactiveTab(
            candidateWid: Self.candidateWid, candidate: absorbed, requester: merged, otherWindowsOfApp: []))
    }

    /// A tab whose size has drifted from its parent's (the tab bar resizes members) is still ours: the test is
    /// on position alone, the same fact `TabGroupResolver.framePartitions` keys on.
    func testAdoptsATabWhoseSizeDriftedFromItsParent() {
        let drifted = CGRect(x: 80, y: 80, width: 1000, height: 412)
        XCTAssertTrue(BruteForceWindowMatch.isPlausibleInactiveTab(
            candidateWid: Self.candidateWid, candidate: drifted, requester: Self.requester,
            otherWindowsOfApp: [(Self.otherWid, Self.otherWindow)]))
    }

    /// Nothing known about the requester's frame (no surface row yet): the gate adopts, even a candidate parked
    /// on another window. This is a known gap, not a goal: see "Known gap" in BruteForceWindowMatchSpecs.md.
    func testAdoptsWhenTheRequestersFrameIsUnknown() {
        XCTAssertTrue(BruteForceWindowMatch.isPlausibleInactiveTab(
            candidateWid: Self.candidateWid, candidate: Self.otherWindow, requester: nil,
            otherWindowsOfApp: [(Self.otherWid, Self.otherWindow)]))
    }

    // MARK: - G. Matching inactive tabs by window id (`windowIdTabCount`, `inactiveTabsByWindowId`)

    // A 3-tab stock Terminal window measured on macOS 27: the visible tab, its two background tabs, Terminal's
    // 1680×30 strips and a small stray window, all ordered out and Space-less like the tabs.
    private static let terminalPid: pid_t = 29071
    private static let visibleTab = row(51055, visible: true, mask: 1)
    private static let backgroundTabs = [row(51620), row(49594)]
    private static let strips = [row(48338, size: CGSize(width: 1680, height: 30)), row(48330, size: CGSize(width: 1680, height: 30))]
    private static let stray = row(7743, at: CGPoint(x: 708, y: 407), size: CGSize(width: 260, height: 234))

    private static func row(_ wid: CGWindowID, pid: pid_t = terminalPid, visible: Bool = false, mask: UInt64 = 0,
                            tags: UInt64 = 0, parent: CGWindowID = 0, at origin: CGPoint = .zero,
                            size: CGSize = CGSize(width: 1676, height: 1049)) -> WsRawWindow {
        WsRawWindow(wid: wid, pid: pid, attributes: visible ? WsWindowState.visibleAttribute : 0, level: 0,
                    spaceTypeMask: mask, title: "", parentWid: parent, bounds: CGRect(origin: origin, size: size), tags: tags)
    }

    private func tabs(_ rows: [WsRawWindow], requester: WsRawWindow = visibleTab, tracked: Set<CGWindowID> = [51055],
                      tabCount: Int = 3) -> [CGWindowID] {
        BruteForceWindowMatch.inactiveTabsByWindowId(requester: requester, appWindows: [requester] + rows,
                                                     tracked: tracked, tabCount: tabCount)
    }

    func testTitlesFailWhenTheActivesOwnTitleIsMissingFromItsTabBar() {
        let terminalTabTitles = ["alt-tab-macos — ✳ Disabling default Claude Code commands — claude",
                                 "alt-tab-macos — ◐ Exceptions hide windows options — caffeinate ◂ claude", "alt-tab-macos — -zsh"]
        XCTAssertEqual(BruteForceWindowMatch.windowIdTabCount(
            activeTitle: "alt-tab-macos — ◐ Exceptions hide windows options", axTitles: terminalTabTitles), 3)
    }

    func testTitlesWorkWhenTheActivesOwnTitleIsInItsTabBar() {
        XCTAssertNil(BruteForceWindowMatch.windowIdTabCount(activeTitle: "japanese", axTitles: ["japanese", "code", "Documents"]))
    }

    func testOneTitleIsNoTabGroup() {
        XCTAssertNil(BruteForceWindowMatch.windowIdTabCount(activeTitle: "x", axTitles: ["y"]))
    }

    /// A window's title is briefly empty while it is created, which says nothing about how the app titles tabs.
    func testAnEmptyActiveTitleIsNoSignTitlesFail() {
        XCTAssertNil(BruteForceWindowMatch.windowIdTabCount(activeTitle: "", axTitles: ["a", "b"]))
    }

    func testAdoptsTheBackgroundTabsAndNothingElseOfTheMeasuredTerminal() {
        XCTAssertEqual(tabs(Self.backgroundTabs + Self.strips + [Self.stray]), [51620, 49594])
    }

    /// On a screen-wide maximized window the strips share its width too; their height still sets them apart.
    func testAScreenWideStripIsNoTabOfAScreenWideWindow() {
        let wide = CGSize(width: 1680, height: 1049)
        XCTAssertEqual(tabs([Self.row(51620, size: wide), Self.row(48338, size: CGSize(width: 1680, height: 30))],
                            requester: Self.row(51055, visible: true, mask: 1, size: wide), tabCount: 2), [51620])
    }

    func testAdoptsATabWhoseHeightDriftedByTheTabBar() {
        XCTAssertEqual(tabs([Self.row(51620, size: CGSize(width: 1676, height: 1021))], tabCount: 2), [51620])
    }

    /// A tab selected earlier is tracked: it still fills a slot of the tab bar, and only the other is adopted.
    func testATrackedBackgroundTabCountsAgainstTheTabBarButIsNotReturned() {
        XCTAssertEqual(tabs(Self.backgroundTabs, tracked: [51055, 51620]), [49594])
    }

    /// More tab-shaped windows than the tab bar's other tabs: one is not this window's, and which is undecidable.
    func testRefusesEveryCandidateWhenMoreLookLikeTabsThanTheTabBarHolds() {
        XCTAssertEqual(tabs(Self.backgroundTabs + [Self.row(60001)]), [])
    }

    /// Fewer: one of this window's tabs sits elsewhere (a merged window's tabs stay on their cascade), so the one
    /// at its frame may be another window's tab with that frozen frame.
    func testRefusesEveryCandidateWhenFewerLookLikeTabsThanTheTabBarHolds() {
        XCTAssertEqual(tabs([Self.row(60001)]), [])
    }

    /// A same-frame window on another Space, ordered out but holding that Space: the Space-less windows at the
    /// frame may be its tabs, even when their count fits.
    func testRefusesWhenAnotherWindowAtTheFrameHoldsASpace() {
        XCTAssertEqual(tabs(Self.backgroundTabs + [Self.row(60002, mask: 1)]), [])
    }

    /// A Terminal window on another Space, measured at another position, says nothing about this frame.
    func testAWindowWithASpaceElsewhereChangesNothing() {
        let otherSpace = Self.row(16750, mask: 1, at: CGPoint(x: 931, y: 173), size: CGSize(width: 667, height: 628))
        XCTAssertEqual(tabs(Self.backgroundTabs + [otherSpace]), [51620, 49594])
    }

    func testAMinimizedWindowIsNoTabEvenWithoutASpace() {
        XCTAssertEqual(tabs(Self.backgroundTabs + [Self.row(70001, tags: WsWindowState.minimizedTag)]), [51620, 49594])
    }

    func testASheetIsNoTab() {
        XCTAssertEqual(tabs(Self.backgroundTabs + [Self.row(70002, parent: 51055)]), [51620, 49594])
    }

    func testAnotherAppsWindowIsNoTab() {
        XCTAssertEqual(tabs(Self.backgroundTabs + [Self.row(70003, pid: 1275)]), [51620, 49594])
    }

    /// Hiding the app orders the visible tab out too, so nothing it sits on can be told apart.
    func testNothingIsAdoptedForARequesterThatIsNotOnScreen() {
        XCTAssertEqual(tabs(Self.backgroundTabs, requester: Self.row(51055, mask: 1)), [])
    }

    /// A fullscreen window's background tabs keep their old windowed frame, so position says nothing there.
    func testNothingIsAdoptedForAFullscreenRequester() {
        XCTAssertEqual(tabs(Self.backgroundTabs, requester: Self.row(51055, visible: true, mask: WsWindowState.fullscreenSpaceMask)), [])
    }
}

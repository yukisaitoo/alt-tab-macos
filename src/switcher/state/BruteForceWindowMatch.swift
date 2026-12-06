import Cocoa

/// Pure decision kernel for `AXUIElement.windowsByBruteForce`: given one remote AX element found during the
/// brute-force scan, is it the ROOT window element for its requested wid — or merely one of that window's
/// descendants that happens to resolve to the same wid?
///
/// `_AXUIElementGetWindow` returns the CONTAINING window's id for a window's descendants too, so every
/// button, outline, tab bar, and menu of the target window also matches its wid. Those descendants often sit
/// at a LOWER AXUIElementID than the window element itself, so a scan that stops at the first wid match
/// hands admission a descendant (role `AXOutline` / `AXGroup` / `AXTabGroup` / `AXMenuButton`,
/// subrole nil), which is rightly rejected — and the window vanishes from the switcher entirely.
///
/// Hence a root check: the target's root window element is the one whose role is `AXWindow`. Subrole is
/// judged downstream by `WindowAdmissionResolver` (a real window can be `AXStandardWindow` or `AXDialog`), so we
/// gate on ROLE here, not subrole — filtering by standard subrole alone would drop apps with nonstandard
/// trees. `windowsByBruteForce` is the thin impure adapter: it keeps the cheap requested-wid gate first (so
/// the role read costs IPC only on target windows' descendants) and routes each verdict through this kernel.
enum BruteForceWindowMatch {
    /// True iff `candidate` is the target's root window element: it owns the target wid AND its role is
    /// `AXWindow`. A descendant sharing the wid (any non-`AXWindow` role) returns false, so the scan keeps
    /// going until it reaches the real window element. Both production callers have already matched the wid
    /// and pass it as `candidateWid` and `targetWid` alike, so for them the role half is the whole check.
    static func isTargetWindowRoot(candidateWid: CGWindowID?, candidateRole: String?, targetWid: CGWindowID) -> Bool {
        candidateWid == targetWid && candidateRole == kAXWindowRole
    }

    /// WHOSE tab is this? The inactive-tab scan is run for ONE window's missing tabs and matches candidates on
    /// TITLE alone, which cannot tell two windows apart at all: two Finder windows browsing the same folders
    /// each have a tab called "lwouis". Captured live (2026-08-01) — the scan run for window A adopted a tab
    /// of window B, and when the user later switched to that tab it became the REPRESENTATIVE of A's group, so
    /// every real member of A stopped being drawn and A vanished from the switcher entirely.
    ///
    /// The on-screen gate in `Applications.discoverInactiveTabs` does not reach this: an inactive tab of another
    /// window is not on screen either, so it looks exactly like one of ours.
    ///
    /// The separating fact is where the candidate SITS. A tab is positioned by its parent window, so a candidate
    /// parked exactly on another of this app's windows (as the WindowServer lists them, tracked or not) is that
    /// window's tab, not the requester's. Deliberately one-sided rather than "it must match the requester": Merge All
    /// Windows never converges the absorbed windows' frames — they keep their own cascade positions, frozen — so
    /// demanding a match would make a merged group's tabs permanently un-adoptable. Those frozen frames sit on top of
    /// nothing, so this rule waves them through.
    ///
    /// Position only, not size: a tabbed window's members diverge in size as the tab bar resizes them, which is
    /// the same reason `TabGroupResolver.framePartitions` keys on position.
    ///
    /// **A candidate is never its own blocker**, which is why the frames carry wids rather than being bare
    /// rectangles. The caller reads `otherWindowsOfApp` from the surface inventory, whose rows go stale in
    /// exactly the situation this gate runs in: Merge All Windows orders the absorbed windows out, the
    /// inventory keeps their last-known `visible` bit until a full sweep refreshes it, and the candidate's
    /// own stale row then sits at the candidate's own frozen frame. Without the wid the rule reads "parked on
    /// another window" off the candidate itself and defers it to a window that no longer exists, so the
    /// tab is never adopted and its row never refreshed — a deadlock (measured live 2026-09-17: a 6-tab
    /// merge lost two tabs from the group for good).
    static func isPlausibleInactiveTab(candidateWid: CGWindowID, candidate: CGRect, requester: CGRect?,
                                       otherWindowsOfApp: [(wid: CGWindowID, frame: CGRect)]) -> Bool {
        guard let requester else { return true }
        if samePosition(candidate, requester) { return true }
        return !otherWindowsOfApp.contains { $0.wid != candidateWid && samePosition(candidate, $0.frame) }
    }

    /// The tab bar's count when the inactive-tab scan has to match by window id, nil when titles work. Titles
    /// fail when the active window's own title is missing from its own tab bar: the app composes window titles
    /// from parts its tab titles lack (stock Terminal), so no window title equals any tab title. Finder and
    /// TextEdit list the active's title and keep the title scan. An empty title is no evidence either way: a
    /// window's title is briefly empty while it is created. A title that differs for another reason (Finder set
    /// to show the full path) also lands here, which `inactiveTabsByWindowId`'s exact count keeps safe.
    static func windowIdTabCount(activeTitle: String, axTitles: [String]) -> Int? {
        axTitles.count > 1 && !activeTitle.isEmpty && !axTitles.contains(activeTitle) ? axTitles.count : nil
    }

    /// The untracked windows to adopt as `requester`'s inactive tabs, matched by window id from WindowServer
    /// rows of the requester's app (`appWindows`, tracked ones included). A background tab, measured on
    /// macOS 27 in Finder, TextEdit and Terminal, is ordered out, has Space-type mask 0, is not minimized, is a
    /// top-level window at the requester's level, and sits at its visible tab's position with its size.
    /// Minimized windows and a hidden app's windows keep their Space, and a window on another Space has one, so
    /// the mask rules them out. The size rule is for the ordered-out, Space-less screen-wide strips these apps
    /// keep at (0, 0), where a maximized window also sits; its height allows for the tab bar (`sizeFits`).
    ///
    /// Look-alikes still exist: a window an app keeps after closing it, and the tabs of another tabbed window
    /// whose frozen frame is this one's (a same-frame window on another Space, a fullscreen window's tabs). So
    /// the windows of that shape, tracked or not, must be exactly the tab bar's other `tabCount - 1` tabs, and
    /// any other same-frame window that holds a Space means some of them may be its tabs. Otherwise none is
    /// adopted, because which one is the intruder is undecidable. Exactly, not at most: a tab of this window that
    /// sits elsewhere (Merge All Windows leaves them on a cascade) would otherwise leave a slot an intruder fills.
    /// A wrongly adopted window is hidden from the switcher, while a missed tab only waits until it is selected.
    ///
    /// The requester must be on screen, windowed and not minimized. A hidden app's windows are all ordered
    /// out, and a fullscreen window's background tabs keep their old windowed frame.
    static func inactiveTabsByWindowId(requester: WsRawWindow, appWindows: [WsRawWindow], tracked: Set<CGWindowID>,
                                       tabCount: Int) -> [CGWindowID] {
        guard WsWindowState.isVisible(requester), !WsWindowState.isMinimized(requester),
              !WsWindowState.isFullscreen(requester) else { return [] }
        let sameFrame = appWindows.filter {
            $0.wid != requester.wid && $0.pid == requester.pid && $0.level == requester.level && $0.parentWid == 0
                && samePosition($0.bounds, requester.bounds) && sizeFits($0.bounds, requester.bounds)
        }
        let tabShaped = sameFrame.filter { !WsWindowState.isVisible($0) && !WsWindowState.isMinimized($0) && $0.spaceTypeMask == 0 }
        guard tabShaped.count == tabCount - 1, !sameFrame.contains(where: { $0.spaceTypeMask != 0 }) else { return [] }
        return tabShaped.map { $0.wid }.filter { !tracked.contains($0) }
    }

    /// Rounded exact equality, the same test `TabGroupResolver.samePosition` applies — tabs of one window are
    /// at their parent's origin, so any offset means a different window.
    private static func samePosition(_ a: CGRect, _ b: CGRect) -> Bool {
        Int(a.origin.x.rounded()) == Int(b.origin.x.rounded()) && Int(a.origin.y.rounded()) == Int(b.origin.y.rounded())
    }

    /// How far a tab's height may differ from its visible tab's. Members drift by the tab bar's height when it
    /// resizes them (440 vs 412 in `testAdoptsATabWhoseSizeDriftedFromItsParent`); their width does not.
    private static let tabBarHeightSlack: CGFloat = 40

    private static func sizeFits(_ a: CGRect, _ b: CGRect) -> Bool {
        Int(a.width.rounded()) == Int(b.width.rounded()) && abs(a.height - b.height) <= tabBarHeightSlack
    }
}

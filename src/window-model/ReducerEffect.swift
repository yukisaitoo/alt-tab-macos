import CoreGraphics

/// A request the reducer makes of the shell — every side effect of the orchestration. The shell executes
/// them verbatim, so the reducer decides WHAT happens and the shell only does it.
enum ReducerEffect: Equatable {
    /// acquire + discriminate a possibly-new wid (`Applications.discoverWindow`)
    case discoverWindow(wid: CGWindowID)
    /// AX-probe a just-ordered-out window; feeds back `livenessConfirmedDead` only when the app also stopped
    /// listing the wid (`WindowCloseConfirmation.removeIfClosedAfterOrderOut`)
    case probeWindowLiveness(CGWindowID)
    /// per-window AX read of title/main (+ tabs); feeds back `titleAndTabsRead`
    /// (`Applications.refreshWindowTitleAndTabs`)
    case readTitleAndTabs(wid: CGWindowID, readTabs: Bool)
    /// batched WS geometry/fullscreen query; feeds back `windowServerStateRead`
    /// (`Applications.updateWindowStatesViaWindowServer`); one active batch plus a deduplicated pending set
    case queryWindowServerState(wids: [CGWindowID])
    /// the same query, after the length of an OS animation (`TrackedWindowStateBridge.recheckInterval`)
    case queryWindowServerStateLater(wids: [CGWindowID])
    /// brute-force an app for inactive-tab windows (`InactiveTabDiscovery.scan`). `requesterWid` is
    /// the window whose AXTabGroup named the missing titles — the scan needs it to reject a candidate that is
    /// plainly another window's tab (`BruteForceWindowMatch.isPlausibleInactiveTab`). `windowIdTabCount` is set
    /// when titles can't name the tabs (`BruteForceWindowMatch.windowIdTabCount`): the scan then matches
    /// windows by id instead, bounded by the tab bar's count.
    case discoverInactiveTabs(pid: pid_t, untrackedTitles: [String], requesterWid: CGWindowID, windowIdTabCount: Int?)
    /// set `application.focusedWindow` and re-check shortcut disabling — the pair every focus-bump site fires
    case applyFocus(CGWindowID)
    /// `Switcher.refreshOpenUiAfterExternalEvent(wids)`: capture `wids`, then repaint whatever is open.
    /// `onlyWhileSwitcherOpen` skips both unless the switcher is open or the app windows panel wants the
    /// refresh (`AppWindowsPanel.wantsRefresh`); without it the capture runs with everything closed as well.
    case refreshUi(wids: [CGWindowID], onlyWhileSwitcherOpen: Bool)
    /// Reconcile attention's default selection before a modifier release can commit it.
    case refreshUiImmediately(wids: [CGWindowID])
    /// remove the window from the live model (`Windows.removeWindows`, view/scheduler/subscription cleanup)
    case removeWindow(CGWindowID)
    case reconcileAxElementEnd(CGWindowID)
    /// Preserve a short semantic shell before a WindowServer surface is removed. It may be transferred only
    /// to a new wid whose AX element is explicitly equal.
    case retireSurface(CGWindowID)
    /// copy a sibling's thumbnail onto a freshly-active representative (the app-icon-gap placeholder)
    case copyThumbnail(from: CGWindowID, to: CGWindowID)
    /// hold every capture of this window until its restore animation is over, then take one
    /// (`WindowThumbnails.deferCaptureUntilRestoreEnds`)
    case deferCaptureUntilRestoreEnds(wid: CGWindowID)
    /// re-arm the hold-release re-check, `TrackedWindowStateBridge.recheckInterval` from now
    case scheduleHoldReleaseCheck(wid: CGWindowID, attempt: Int)
    /// re-arm the drag-out re-check, same interval
    case scheduleDragOutCheck(wid: CGWindowID, previousRepWid: CGWindowID, attempt: Int)
    /// confirm that a completed standalone AX read is a real split, not a transient tab-bar gap
    case scheduleStandaloneTabCheck(wid: CGWindowID, siblingWid: CGWindowID, attempt: Int)
    /// re-read the Space topology alone (`Spaces.refresh` — one CGS round-trip, 0.1ms p50), so the switcher
    /// filters and sorts against the Space being ARRIVED on. Fires on the leading edge of a transition.
    case refreshSpacesTopology
    /// refresh Space topology + per-window membership after a Space change settles (`Spaces.refresh` +
    /// `Applications.syncSpacesState`); feeds back `spacesSynced`
    case refreshSpacesTopologyAndSync
    /// re-derive `screenId` from the window's fresh `spaceIds` (`Window.updateScreenId` — an
    /// `NSScreen`-coupled read the reducer can't do)
    case updateScreenId(CGWindowID)
    /// a real window just un-phantomed — drop its app's stale windowless icon placeholder
    case removeWindowlessPlaceholder(pid: pid_t)
    /// the opposite edge: an app's last real window just turned phantom, so the app needs its windowless icon
    /// placeholder NOW (`Application.addWindowlessWindowIfNeeded`, which re-checks the predicate)
    case addWindowlessPlaceholder(pid: pid_t)
    /// the model has no focused-window fact for the process an activation named; issue its bounded AX read
    /// (`FocusedWindowReads.onActivation`)
    case readFocusedWindowOnActivation(pid: pid_t)
    /// re-check shortcut disabling for the frontmost app's focused window (after a Space change settles)
    case checkShortcutsForFocusedWindow
    /// One fact about what this input decided. The shell joins them into one line per input
    /// (`TrackedWindowStateBridge.logDecisions`); the replay harness records them individually as the step's trace.
    case log(String)
}

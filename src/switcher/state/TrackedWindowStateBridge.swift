import Cocoa

/// The IO seam between the live model (`Windows.list` / `Window` objects / `TabGroups` / the pending sets)
/// and the pure `WindowEventReducer`: SNAPSHOT the live model into a `TrackedWindowState`, run the reducer, APPLY
/// the resulting state back onto the live objects, EXECUTE the effects. Runs synchronously on the main
/// thread, so the snapshot can't race the model.
///
/// The per-window half of that is ONE value, not a field list: a live `Window` holds its `TrackedWindow`
/// (`Window.tracked`), so snapshot reads it and apply hands the reduced one back whole. Everything else on
/// `Window` (thumbnail pixels, AX element, screenId…) stays shell-owned and is touched through effects.
class TrackedWindowStateBridge {
    /// Orchestration state with no live-model home — the activation entries, the handover halves, the
    /// off-screen set — parked here between dispatches. See `TrackedWindowState.Carried`.
    static var carried = TrackedWindowState.Carried()
    /// How long the shell waits before each of the reducer's re-checks (hold-release, drag-out, the standalone-tab
    /// check) and before the re-reads `WindowEventReducer.transparentRereadLimit` bounds. The reducer owns the
    /// attempt caps (`holdReleaseMaxAttempts`, `dragOutMaxAttempts`), so the wall-clock backstop is cap × this.
    private static let recheckInterval: TimeInterval = 0.4

    /// Snapshot → reduce → apply → execute, in one call — the shell's one entry point into the reducer.
    static func dispatch(_ input: ReducerInput) {
        Applications.invalidateWindowStateReads(input.invalidatedWindowStateReads)
        var state = snapshot()
        var effects = WindowEventReducer.reduce(&state, input)
        // **The attention decision lands inside the SAME dispatch.** Deferring it to the next runloop turn
        // would let the switcher draw one frame from the old focus order: a stale preselected tile or group tab.
        let attention = AttentionEngine.dispatched(input)
        if let pid = attention.readPid { effects.append(.readFocusedWindowOnActivation(pid: pid)) }
        if let attention = attention.attention {
            let committed = ReducerInput.attentionCommitted(wid: attention.wid,
                observed: attention.observed, at: state.now)
            Applications.invalidateWindowStateReads(committed.invalidatedWindowStateReads)
            effects += WindowEventReducer.reduce(&state, committed)
        }
        apply(state)
        execute(effects)
        logDecisions(input, effects)
    }

    /// The reduction's `.log` facts are JOINED into a single line rather than printed one by one. One user
    /// action produces one input, and one input routinely decides five things (a Space delta, a hold, a
    /// representative move, an MRU bump, a geometry group) — five lines that only mean anything read
    /// together, interleaved in the log with whatever else was happening. One line per event is what a
    /// capture is actually read as.
    private static func logDecisions(_ input: ReducerInput, _ effects: [ReducerEffect]) {
        guard Logger.debugEnabled else { return }
        let facts = effects.compactMap { effect -> String? in
            if case .log(let line) = effect { return line }
            return nil
        }
        // A raw WindowServer event is logged even when it decided nothing — that bare "this event arrived,
        // for this wid" is how a capture shows an event being IGNORED (muted mid Space-transition, an
        // untracked wid, a focus that didn't bump). The async read results and timer re-checks are not: those
        // fire on their own schedule (a resize drag re-queries WS state continuously, a hold re-checks every
        // 0.4s) and saying "nothing happened" that often is noise.
        guard !facts.isEmpty || isWindowServerEvent(input) else { return }
        let line = facts.isEmpty ? describe(input) : "\(describe(input)) | \(facts.joined(separator: " | "))"
        Logger.debug { line }
    }

    private static func isWindowServerEvent(_ input: ReducerInput) -> Bool {
        switch input {
        case .windowCreated, .windowDestroyed, .windowMovedOrResized, .windowOrderedIn, .windowOrderedOut,
             .windowFocused, .spaceMembershipChanged, .spaceTransitionStarted, .spaceChangeSettled,
             .appActivated:
            return true
        case .attentionCommitted:
            return false
        case .discoveryLanded, .titleAndTabsRead, .windowServerStateRead, .spacesSynced,
             .axFocusedWindowRead, .livenessConfirmedDead, .axElementEnded, .axElementReconciled,
             .cgsWindowListsRead, .zOrderRead,
             .holdReleaseCheck, .dragOutCheck, .standaloneTabCheck,
             .axFocusedWindowReadFailed:
            return false
        }
    }

    /// The input as a short log prefix: the case name and its wid, not the whole associated-value dump.
    private static func describe(_ input: ReducerInput) -> String {
        if case .windowServerStateRead(let snapshots) = input {
            return "windowServerStateRead \(snapshots.map { "#\($0.wid)" }.joined(separator: ","))"
        }
        let full = String(describing: input)
        guard let paren = full.firstIndex(of: "(") else { return full }
        let name = String(full[..<paren])
        guard let wid = full.range(of: #"wid: (\d+)"#, options: .regularExpression) else { return name }
        return "\(name) #\(full[wid].dropFirst(5))"
    }

    /// Builds a FRESH `TrackedWindowState()` per dispatch; reducer memory is parked wholesale as `state.carried` (why
    /// it must be: `TrackedWindowState.Carried`). Everything else is a PROJECTION rebuilt from the live model:
    /// `Windows.list`, the app list, `TabGroups.table`, the `Windows.*` pending sets, the `Spaces` topology, the
    /// frontmost pid.
    static func snapshot() -> TrackedWindowState {
        var state = TrackedWindowState()
        // Focus order, not `Windows.list`'s display order (Space or alphabetical): `matchSiblings` and
        // `applyWindowSpaces`' sibling backfill take the first match in list order and rely on the most
        // recently focused member coming first, as `TestReducerRunner`'s `.sortByMru` models. `apply` writes
        // each record back onto its own live `Window` (matched by `id`), so this order never reaches the display.
        state.windows = Windows.list.map(\.tracked).sorted { $0.lastFocusOrder < $1.lastFocusOrder }
        // `isActive` is DERIVED from `frontmostPid`, never read off `NSRunningApplication`. That getter is a
        // full LaunchServices dynamic-property refresh (mach round trip + sysctl + CFString building,
        // allocating throughout), and snapshot() runs on every dispatch, once per app. Read per app per
        // dispatch it was measured as the dominant main-thread cost (51s Instruments trace: 4.9s of 7.6s
        // main-thread CPU, 53% of the process's malloc/free traffic). Deriving also keeps the snapshot
        // self-consistent: reading both could pair `frontmostPid = A` with `apps[B].isActive = true`, and
        // different reducer rules read different halves of that.
        let frontmostPid = Applications.frontmostPid
        for app in Applications.list {
            state.apps[app.pid] = TrackedApp(state: app.state, isActive: app.pid == frontmostPid)
        }
        state.groups = TabGroups.table
        state.held = Windows.windowsHeldVisibleForTab
        state.recentlyCreated = Windows.recentlyCreatedWindows
        state.pendingSpaceRemoval = Windows.windowsPendingSpaceRemoval
        state.pendingFocusPromotion = Windows.windowsPendingFocusPromotion
        state.carried = carried
        state.visibleSpaces = Spaces.visibleSpaces
        state.spaceIndexById = Dictionary(Spaces.idsAndIndexes, uniquingKeysWith: { first, _ in first })
        state.frontmostPid = frontmostPid
        // The time of the input about to be reduced. Stamped here so no reducer branch reads a clock itself
        // (a pure reducer can't) yet every MRU write can say WHEN it happened — see `TrackedWindowState.now`.
        state.now = ProcessInfo.processInfo.systemUptime
        return state
    }

    /// Write the reduced state back onto the live model; the per-window half is `Window.adopt`.
    static func apply(_ state: TrackedWindowState) {
        TabGroups.replace(state.groups)
        Windows.windowsHeldVisibleForTab = state.held
        Windows.recentlyCreatedWindows = state.recentlyCreated
        Windows.windowsPendingSpaceRemoval = state.pendingSpaceRemoval
        Windows.windowsPendingFocusPromotion = state.pendingFocusPromotion
        carried = state.carried
        Applications.frontmostPid = state.frontmostPid
        // `Windows.byWindowId` is already maintained, so the common row (a tracked window) is an O(1) hit and
        // no per-dispatch map is built. The id check keeps this as strict as matching on `id`:
        // a wid whose entry points at some other `Window` falls through to the map, same as a windowless
        // placeholder (`pid-N`, no wid), which is built once and only if such a row shows up.
        var byId: [String: Window]?
        func liveWindow(_ mw: TrackedWindow) -> Window? {
            if let wid = mw.wid, let w = Windows.byWindowId[wid], w.id == mw.id { return w }
            if byId == nil {
                var map = [String: Window]()
                map.reserveCapacity(Windows.list.count)
                for w in Windows.list { map[w.id] = w }
                byId = map
            }
            return byId?[mw.id]
        }
        for mw in state.windows {
            guard let w = liveWindow(mw) else { continue }
            w.adopt(mw)
        }
    }

    private static func recheckLater(_ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + recheckInterval, execute: work)
    }

    private static func execute(_ effects: [ReducerEffect]) {
        for effect in effects {
            switch effect {
            case .discoverWindow(let wid):
                Applications.discoverWindow(wid)
            case .probeWindowLiveness(let wid):
                if let w = Windows.byWindowId[wid] { WindowCloseConfirmation.removeIfClosedAfterOrderOut(w) }
            case .readTitleAndTabs(let wid, let readTabs):
                if let w = Windows.byWindowId[wid], let ax = w.axUiElement {
                    Applications.refreshWindowTitleAndTabs(ax, wid, w.application, readTabs)
                }
            case .queryWindowServerState(let wids):
                Applications.updateWindowStatesViaWindowServer(wids)
            case .queryWindowServerStateLater(let wids):
                recheckLater { Applications.updateWindowStatesViaWindowServer(wids) }
            case .discoverInactiveTabs(let pid, let untrackedTitles, let requesterWid, let windowIdTabCount):
                if let app = Applications.list.first(where: { $0.pid == pid }) {
                    InactiveTabDiscovery.scan(app, untrackedTitles, requesterWid, windowIdTabCount)
                }
            case .applyFocus(let wid):
                if let w = Windows.byWindowId[wid] {
                    w.application.focusedWindow = w
                    App.checkIfShortcutsShouldBeDisabled(w, nil)
                    WindowThumbnails.captureFocusedInBackground(w)
                }
            case .refreshUi(let wids, let onlyWhileSwitcherOpen):
                if !onlyWhileSwitcherOpen || SwitcherSession.isActive || AppWindowsPanel.wantsRefresh(for: wids) {
                    Switcher.refreshOpenUiAfterExternalEvent(wids.compactMap { Windows.byWindowId[$0] })
                }
            case .refreshUiImmediately(let wids):
                Switcher.refreshOpenUiAfterExternalEvent(wids.compactMap { Windows.byWindowId[$0] }, immediately: true)
            case .removeWindow(let wid):
                if let w = Windows.byWindowId[wid] { Windows.removeWindows([w], true) }
            case .reconcileAxElementEnd(let wid):
                WindowCloseConfirmation.reconcileAxElementEnd(wid)
            case .retireSurface(let wid):
                Windows.retireSurfaceForReplacement(wid)
            case .deferCaptureUntilRestoreEnds(let wid):
                if let w = Windows.byWindowId[wid] { WindowThumbnails.deferCaptureUntilRestoreEnds(w) }
            case .copyThumbnail(let from, let to):
                if let src = Windows.byWindowId[from], let dst = Windows.byWindowId[to], dst.thumbnail == nil {
                    dst.thumbnail = src.thumbnail
                    dst.capturedArea = src.capturedArea
                }
            case .scheduleHoldReleaseCheck(let wid, let attempt):
                // Re-checked, not released after one fixed delay: the hold then lasts exactly as long as a
                // discovery is pending, where a fixed delay can expire mid-gap on a slow OS and drop the tile.
                recheckLater { dispatch(.holdReleaseCheck(wid: wid, attempt: attempt)) }
            case .scheduleDragOutCheck(let wid, let previousRepWid, let attempt):
                recheckLater { dispatch(.dragOutCheck(wid: wid, previousRepWid: previousRepWid, attempt: attempt)) }
            case .scheduleStandaloneTabCheck(let wid, let siblingWid, let attempt):
                recheckLater { dispatch(.standaloneTabCheck(wid: wid, siblingWid: siblingWid, attempt: attempt)) }
            case .refreshSpacesTopology:
                Spaces.refresh()
            case .refreshSpacesTopologyAndSync:
                Applications.syncSpacesState()
            case .updateScreenId(let wid):
                Windows.byWindowId[wid]?.updateScreenId()
            case .removeWindowlessPlaceholder(let pid):
                if let app = Applications.list.first(where: { $0.pid == pid }) {
                    // async: callers can run inside a Windows.list iteration, and removing the placeholder
                    // mutates that list
                    DispatchQueue.main.async { app.removeWindowlessAppWindow() }
                }
            case .addWindowlessPlaceholder(let pid):
                if let app = Applications.list.first(where: { $0.pid == pid }) {
                    // async for the same reason as the removal above: the caller can be iterating Windows.list
                    DispatchQueue.main.async { app.addWindowlessWindowIfNeeded() }
                }
            case .readFocusedWindowOnActivation(let pid):
                WindowServerEvents.readFocusedWindowOnActivation(pid)
            case .checkShortcutsForFocusedWindow:
                if let frontmostPid = Applications.frontmostPid,
                   let frontmostApp = Applications.findOrCreate(frontmostPid),
                   let focusedWindow = frontmostApp.focusedWindow {
                    App.checkIfShortcutsShouldBeDisabled(focusedWindow, nil)
                }
            case .log:
                break  // joined into one line per input by `logDecisions`
            }
        }
    }
}

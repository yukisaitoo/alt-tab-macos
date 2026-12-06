import Cocoa

/// Decides whether a window that went quiet was closed: one that ordered out, one whose app stopped answering for
/// its element, or one whose accessibility element ended. Each path asks the owning app, and the last also asks the
/// WindowServer, before the window is removed.
enum WindowCloseConfirmation {
    /// Wids the OS confirmed closed while CGS still lists them: by the liveness probe's second opinion
    /// (`confirmAbsentFromApp`) or by the AX-end reconciliation (`commitAxElementEnd`).
    /// CGS keeps a closed wid in its all-Space list for seconds, and some apps (Slack) keep handing back a
    /// live `AXWindow` element for it by brute-force, so without this the inventory sweep would re-acquire a
    /// window it just removed. Suppresses the SWEEP only; see `Applications.refreshWindowsViaWindowServer`.
    private(set) static var confirmedClosed = Set<CGWindowID>()
    private struct PendingAxEndReconciliation {
        let token: UInt64
        let pid: pid_t
        let isTabbed: Bool
        let groupWids: [CGWindowID]
        let previousTabCount: Int?
        let axQueryCoversWindow: Bool
        /// the group's `AXTabGroup` identities, and whether a member is on a visible Space so the current-Space
        /// AX read would list the group's active tab if the group still existed
        let groupTokens: Set<TabGroupToken>
        let axQueryCoversGroup: Bool
        var ax: AxElementEndAvailability?
        var freshElement: AXUIElement?
        var groupShrank = false
        var groupGone = false
        var surfacePresent: Bool?
    }
    private static var axEndSequence: UInt64 = 0
    private static var pendingAxEnds = [CGWindowID: PendingAxEndReconciliation]()
    /// How long after the destroy the two reads are issued, and how long after that the join gives up on the
    /// reads still outstanding (`timeoutAxElementEnd`). No measurement is recorded for either value.
    private static let axEndQueryDelay: TimeInterval = 0.15
    private static let axEndAnswerBudget: TimeInterval = 2

    static func prune(listed: Set<CGWindowID>, visible: Set<CGWindowID>) {
        confirmedClosed.formIntersection(listed)
        confirmedClosed.subtract(visible)
    }

    static func forget(pid: pid_t) {
        pendingAxEnds = pendingAxEnds.filter { $0.value.pid != pid }
    }

    /// A tracked window just ordered out (left the screen): it was either CLOSED, or merely minimized / hidden
    /// / moved to another Space. WindowServer can't disambiguate promptly — its destroy event (804) lags a real
    /// close by seconds, or never fires at all, for apps that retain the CGWindow after closing the window
    /// (Finder does). The window's AX element, by contrast, dies within ~20ms of a real close. So probe AX off
    /// -main: a live element means it's just off-screen → leave it. `.cannotComplete` (app busy) throws so the
    /// scheduler retries with backoff instead of wrongly concluding the window closed.
    ///
    /// A dead element (`.invalidUIElement`) is NOT proof of a close on its own: some apps silently rebuild a
    /// window's a11y node, which kills our cached ref while the window lives on (the same rebind is why
    /// `Window.focus` retries a raise). So take a second opinion before condemning — ask the app for the
    /// wid again, exactly as discovery would. Measured on macOS 26 (TextEdit): closing a window drops its wid
    /// from `kAXWindows` at once (CGS keeps listing it for seconds), while minimize and app-hide both keep it
    /// there with a still-valid ref. Not found ⇒ really closed ⇒ remove now (prompt, OS-confirmed, NOT
    /// optimistic); found ⇒ our ref was merely stale ⇒ heal it and keep the window.
    ///
    /// The condemn test must be as strong as the one that re-adds the window: condemning on a weaker one
    /// makes a live window (e.g. QQ) disappear and come back seconds later as a "new" window with no MRU history.
    ///
    /// The ordered-out edge is not the only way in, because it is not the only way a window dies. A window
    /// CLOSED while it was already ordered out — parked on another Space, or behind an app-hide — emits no
    /// second order-out, so nothing here is armed for it, and Finder's retained surface keeps the corpse
    /// alive in every list we ask: the WindowServer orders the dead surface back IN when the app comes back,
    /// so it is not even phantom, and the switcher would draw a tile for a window that no longer exists for
    /// the rest of the session (measured on macOS 26: hide Finder, close its window, unhide).
    /// It costs more than one bad tile — the corpse's stale frame stands in as "another window of this app"
    /// in `BruteForceWindowMatch.isPlausibleInactiveTab`, so every tab the app opens over it is rejected
    /// as that window's tab and tab groups stop being adopted at all (measured live, four separate scenarios). So
    /// `Applications.refreshWindowTitleAndTabs` probes the same way (`confirmClosedAfterNoAnswer`), on the one symptom a
    /// corpse cheaply has: the app not answering for its element in the per-show review. That review messages
    /// every window of an app that does not push titles, but of a title-pushing app only the windows
    /// `TabReadPolicy` elects, so such a corpse waits for the rolling backstop (`TabReadPolicySpecs.md`).
    static func removeIfClosedAfterOrderOut(_ window: Window) {
        // An AX destroy usually leads this surface's order-out, so consume that one correlated duplicate.
        // Delivery for another window — or an old delivery for this one — cannot disable the fallback.
        guard let wid = window.cgWindowId,
              AxObserverRegistry.shouldProbeAfterOrderOut(pid: window.application.pid, wid: wid,
                at: ProcessInfo.processInfo.systemUptime) else { return }
        removeIfClosed(window)
    }

    /// The per-show review could not message a window's own element (`Applications.reviewExistingWindows`). Same verdict
    /// path as the order-out, and it keeps the liveness probe, but it deliberately does NOT consume an AX
    /// destroy correlation: a corpse is precisely a window for which this review obtained no usable answer,
    /// so an earlier notification cannot make the backstop skip its independent check.
    static func confirmClosedAfterNoAnswer(_ window: Window) {
        removeIfClosed(window)
    }

    /// Reconcile an app-side node end against an independently queried WindowServer surface. A replacement
    /// AX node heals in place; physical absence confirms a close; retained Electron surfaces are retired only
    /// when AX positively omits a non-tab, current-Space window. Tabs and other-Space AX absences remain
    /// pending unless a positive group shrink, or the group's disappearance from every published window,
    /// corroborates them (`AxElementEndPolicy`).
    static func reconcileAxElementEnd(_ wid: CGWindowID) {
        guard let window = Windows.byWindowId[wid] else { return }
        axEndSequence += 1
        let token = axEndSequence
        let groupWids = TabGroups.siblingWids(of: wid) ?? [wid]
        let previousTabCount = window.tabGroupObservation.titles?.count
            ?? (window.tabCount > 1 ? window.tabCount : nil)
        let axQueryCoversWindow: Bool
        switch window.spaceMembershipObservation {
        case .unavailable: axQueryCoversWindow = false
        case .known(let ids):
            axQueryCoversWindow = ids.isEmpty || ids.contains { Spaces.visibleSpaces.contains($0) }
        }
        let axQueryCoversGroup = groupWids.contains { memberWid in
            guard case .known(let ids) = Windows.byWindowId[memberWid]?.spaceMembershipObservation else { return false }
            return ids.contains { Spaces.visibleSpaces.contains($0) }
        }
        pendingAxEnds[wid] = PendingAxEndReconciliation(token: token, pid: window.application.pid,
            isTabbed: groupWids.count > 1, groupWids: groupWids,
            previousTabCount: previousTabCount, axQueryCoversWindow: axQueryCoversWindow,
            groupTokens: Set(groupWids.compactMap { TabGroups.table.tokenByWid[$0] }),
            axQueryCoversGroup: axQueryCoversGroup)
        DispatchQueue.main.asyncAfter(deadline: .now() + axEndQueryDelay) {
            guard pendingAxEnds[wid]?.token == token else { return }
            queryAxElementEnd(wid: wid, token: token)
            querySurfaceEnd(wid: wid, token: token)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + axEndQueryDelay + axEndAnswerBudget) {
            timeoutAxElementEnd(wid: wid, token: token)
        }
    }

    private static func queryAxElementEnd(wid: CGWindowID, token: UInt64) {
        guard let pending = pendingAxEnds[wid] else { return }
        AXCallScheduler.shared.schedule(key: "wid-\(wid)-ax-end", pid: pending.pid) {
            let outcome = WindowElementAcquisition.outcome(for: wid, pid: pending.pid,
                route: .currentSpaceViaApplicationWindows)
            let siblings = outcome == .absent ? pending.groupWids.filter { $0 != wid } : []
            let (siblingMayLive, groupShrank) = AxElementEndPolicy.siblingEvidence(siblings: siblings,
                previousTabCount: pending.previousTabCount) { siblingWid in
                let sibling = WindowElementAcquisition.outcome(for: siblingWid, pid: pending.pid,
                                                                route: .currentSpaceViaApplicationWindows)
                guard pending.previousTabCount != nil, case let .found(element) = sibling,
                      case .group(let titles, _) = element.tabGroupObservation(pid: pending.pid) else {
                    return (sibling != .absent, nil)
                }
                return (true, titles.count)
            }
            // Every tracked member absent is not yet a close: a tab created a moment ago can be the group's
            // active tab before discovery lands, and it is the only member the app publishes. So ask the app
            // whether any window it publishes still carries the group's identity.
            let groupGone = outcome == .absent && pending.isTabbed && !siblingMayLive && pending.axQueryCoversGroup
                && !pending.groupTokens.isEmpty && !appHostsTabGroup(pid: pending.pid, tokens: pending.groupTokens)
            DispatchQueue.main.async {
                receiveAxElementEnd(wid: wid, token: token, outcome: outcome, groupShrank: groupShrank,
                                    groupGone: groupGone)
            }
        }
    }

    /// Whether a window the app publishes (`kAXWindows` on the current Space, plus its key and main window on
    /// any Space) still names one of these `AXTabGroup` elements. Silence from the app counts as "still hosted":
    /// only a positive answer may condemn.
    private static func appHostsTabGroup(pid: pid_t, tokens: Set<TabGroupToken>) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let published = AXUIElement.onCorrectThread(pid: pid, { try? app.windowsIncludingKeyAndMain() }) else {
            return true
        }
        for window in published {
            switch window.tabGroupObservation(pid: pid) {
                case .unknown: return true
                case .standalone: continue
                case .group(_, let token):
                    if let token, tokens.contains(token) { return true }
            }
        }
        return false
    }

    private static func querySurfaceEnd(wid: CGWindowID, token: UInt64) {
        CGSCallScheduler.run {
            let present = WindowServerQuery.query([wid]).contains { $0.wid == wid }
            DispatchQueue.main.async { receiveSurfaceEnd(wid: wid, token: token, present: present) }
        }
    }

    private static func receiveAxElementEnd(wid: CGWindowID, token: UInt64,
                                            outcome: WindowElementAcquisition.Outcome,
                                            groupShrank: Bool, groupGone: Bool) {
        guard var pending = pendingAxEnds[wid], pending.token == token else { return }
        switch outcome {
        case .found(let element):
            pending.ax = .foundReplacement
            pending.freshElement = element
        case .absent: pending.ax = .absent
        case .busy, .noAnswer: pending.ax = .noAnswer
        }
        pending.groupShrank = groupShrank
        pending.groupGone = groupGone
        pendingAxEnds[wid] = pending
        finishAxElementEnd(wid: wid, token: token)
    }

    private static func receiveSurfaceEnd(wid: CGWindowID, token: UInt64, present: Bool) {
        guard var pending = pendingAxEnds[wid], pending.token == token else { return }
        pending.surfacePresent = present
        pendingAxEnds[wid] = pending
        finishAxElementEnd(wid: wid, token: token)
    }

    private static func finishAxElementEnd(wid: CGWindowID, token: UInt64) {
        guard let pending = pendingAxEnds[wid], pending.token == token, let ax = pending.ax,
              let surfacePresent = pending.surfacePresent else { return }
        // Read at decision time: the AX destroy can lead the app-hide notification.
        let appHidden = Windows.byWindowId[wid]?.application.isHidden ?? false
        let verdict = AxElementEndPolicy.decide(ax: ax, surfacePresent: surfacePresent,
            isTabbed: pending.isTabbed, groupShrank: pending.groupShrank, groupGone: pending.groupGone,
            axQueryCoversWindow: pending.axQueryCoversWindow, appHidden: appHidden)
        commitAxElementEnd(wid: wid, pending: pending, verdict: verdict)
    }

    private static func timeoutAxElementEnd(wid: CGWindowID, token: UInt64) {
        guard let pending = pendingAxEnds[wid], pending.token == token else { return }
        let verdict: AxElementEndVerdict = pending.freshElement != nil ? .replacementFound
            : (pending.surfacePresent == false ? .confirmedClosed : .inconclusive)
        commitAxElementEnd(wid: wid, pending: pending, verdict: verdict)
    }

    private static func commitAxElementEnd(wid: CGWindowID, pending: PendingAxEndReconciliation,
                                           verdict: AxElementEndVerdict) {
        // The evidence behind the verdict, so a capture says WHICH fact condemned or kept the window
        Logger.debug { "axEnd #\(wid) verdict=\(verdict) ax=\(pending.ax.map { "\($0)" } ?? "pending") "
            + "surface=\(pending.surfacePresent.map { "\($0)" } ?? "pending") tabbed=\(pending.isTabbed) "
            + "shrank=\(pending.groupShrank) gone=\(pending.groupGone) "
            + "hidden=\(Windows.byWindowId[wid]?.application.isHidden ?? false)" }
        pendingAxEnds[wid] = nil
        if let fresh = pending.freshElement { Windows.byWindowId[wid]?.rebindAxElement(fresh) }
        if verdict == .confirmedClosed { confirmedClosed.insert(wid) }
        TrackedWindowStateBridge.dispatch(.axElementReconciled(wid: wid, verdict: verdict))
    }

    private static func removeIfClosed(_ window: Window) {
        guard let axWindow = window.axUiElement, let wid = window.cgWindowId else { return }
        let pid = window.application.pid
        // Same key for both entry points (the order-out and the no-answer review), so they collapse into one
        // read rather than two, and an app that rebuilds elements in a burst pays once.
        AXCallScheduler.shared.schedule(key: "wid-\(wid)-liveness", pid: pid) {
            let result = axWindow.liveness(pid: pid)
            if result == .cannotComplete { throw AxError.appUnresponsive }
            guard result == .invalidUIElement else {
                Logger.debug { "liveness #\(wid) result=\(result.rawValue) verdict=alive" }
                return
            }
            try confirmAbsentFromApp(wid: wid, pid: pid)
        }
    }

    /// Ask the OWNING APP whether it still lists this wid, and act on the answer. Runs on the AX pool.
    ///
    /// Only the cheap published-windows route: the brute-force one is time-budgeted, so on an app with high
    /// AXUIElementIDs it can time out on a window that IS there and hand back the same false "closed" this
    /// guard exists to prevent.
    private static func confirmAbsentFromApp(wid: CGWindowID, pid: pid_t) throws {
        // A locked screen makes every app publish zero windows, so `.absent` here says "the screen is
        // locked", not "the window is gone" (measured on macOS 26: locking condemned every tracked window
        // 0.7s later, and they stayed gone until the next WindowServer rescan, which reads as the
        // switcher listing only the frontmost window after a wake). Nothing can be learned in the dark, so
        // throw and let the scheduler re-ask once the screen is back. Only this app-side route is void; the
        // WindowServer half of `reconcileAxElementEnd` keeps answering while locked.
        guard !ScreenLockEvents.isScreenLocked else { throw AxError.retryLater }
        let outcome = WindowElementAcquisition.outcome(for: wid, pid: pid, route: .currentSpaceViaApplicationWindows)
        // Log every verdict: a capture where a window vanished needs to show whether this probe ran
        // at all and what it answered.
        Logger.debug {
            let verdict = outcome == .absent ? "DEAD" : outcome == .busy ? "busy"
                : outcome == .noAnswer ? "noAnswer" : "staleRef"
            return "liveness #\(wid) verdict=\(verdict)"
        }
        // The app never answered, so nothing was learned. Throw rather than condemn: reading silence as "the
        // app says this window is gone" is what the second opinion exists to prevent. A refusal is retried
        // too, without quarantining the app: this answer is still owed, and giving up could leave a closed
        // window listed for seconds or for good (Finder keeps its CGWindow, so no WindowServer destroy comes).
        guard outcome != .busy else { throw AxError.appUnresponsive }
        guard outcome != .noAnswer else { throw AxError.retryLater }
        DispatchQueue.main.async {
            guard case let .found(fresh) = outcome else {
                // The route reaches the current Space plus the app's key/main window, so it does not cover
                // an arbitrary other-Space window. It may condemn only when a completed membership
                // observation puts the window inside that scope; a display value borrowed from a tab or
                // guessed at initialization is not evidence that the query covered it. Nor does a hidden
                // app's list cover its windows (`AxElementEndPolicy`).
                let axQueryCoversWindow = Windows.byWindowId[wid].map { window -> Bool in
                    guard !window.application.isHidden,
                          case let .known(ids) = window.spaceMembershipObservation else { return false }
                    return ids.isEmpty || ids.contains { Spaces.visibleSpaces.contains($0) }
                } ?? false
                if !axQueryCoversWindow {
                    Logger.debug { "liveness #\(wid) verdict=absentButOutOfScope — kept" }
                    return
                }
                // Remember the verdict, or the inventory sweep re-acquires this very wid a beat later:
                // CGS keeps listing it and the app can still hand back an element for it (see
                // `confirmedClosed`).
                confirmedClosed.insert(wid)
                TrackedWindowStateBridge.dispatch(.livenessConfirmedDead(wid: wid))
                return
            }
            Windows.byWindowId[wid]?.rebindAxElement(fresh)
        }
    }
}

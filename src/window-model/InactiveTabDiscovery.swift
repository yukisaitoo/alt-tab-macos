import Cocoa

enum InactiveTabDiscovery {
    // ≤1 inactive-tab brute-force scan per app per 3s, a frequency cap on top of the per-situation budget below.
    private static let tabAdoptThrottler = ThrottlerWithKey(delayInMs: 3000)
    // The last unresolved situation (untracked-tab titles + window count) we scanned for, per app, and how many
    // FRUITLESS attempts it has spent. An inactive tab the brute-force can't resolve would otherwise re-fire the
    // scan on every show forever, so each situation gets a small budget (`InactiveTabScanPolicy`), and the app
    // becomes fully eligible again the moment its window set changes (a tab gets adopted, opened, or closed —
    // any of which moves the count or the titles).
    private static var lastInactiveTabScan = [pid_t: (situation: String, attempts: Int)]()
    // Where each app's last fruitless brute-force sweep stopped (`InactiveTabScanPolicy.nextCursor`). The budget
    // is wall-clock and the AXUIElementID space is UInt64, so one attempt covers a WINDOW of ids, not the
    // space — restarting at 0 makes every retry inspect exactly the ids that had already failed (measured: 31
    // fruitless scans in a row). A productive scan removes the entry, so the next sweep re-anchors.
    private static var inactiveTabScanCursor = [pid_t: AXUIElementID]()

    static func forget(pid: pid_t) {
        lastInactiveTabScan[pid] = nil
        inactiveTabScanCursor[pid] = nil
    }

    /// Discover an app's INACTIVE OS TABS. A tabbed window's inactive tabs are real windows, but they are on no
    /// Space, so the per-Space lists WindowServer-driven discovery reads never hold them — only the focused tab
    /// shows until the user activates another. When an AXTabGroup names tabs we have no window for
    /// (`untrackedTitles`), the inactive tab's accessibility element is still reachable: brute-force the app for
    /// the matching untracked standard windows and adopt them through the normal discovery path. They match by
    /// title, or by window id when `windowIdTabCount` says titles can't name them. Throttled per app, off-main,
    /// bounded.
    ///
    /// The situation and the exclusion set are read INSIDE the throttled block, deliberately. The throttler runs
    /// the leading call now and defers the next one by up to 3s, running the block captured at THAT call — so
    /// values snapshotted out here are up to 3s stale by the time the scan uses them, which meant excluding a
    /// set of tracked wids that no longer matched the model and recording a situation the app had already left.
    /// An attempt should act on, and be recorded against, the facts as they are when it runs.
    static func scan(_ app: Application, _ untrackedTitles: [String], _ requesterWid: CGWindowID,
                     _ windowIdTabCount: Int?) {
        let pid = app.pid
        // `app` is captured explicitly: the throttled block deliberately holds it for up to 3s (see
        // above), so the scheduled block's `[weak app]` only starts mattering once this one is gone.
        tabAdoptThrottler.throttleOrProceed(key: "\(pid)") { [app] in
            let appWindowCount = Windows.list.reduce(0) { $1.application.pid == pid ? $0 + 1 : $0 }
            let situation = "\(untrackedTitles.sorted().joined(separator: "\u{1}"))|\(appWindowCount)"
            let previous = lastInactiveTabScan[pid]
            guard InactiveTabScanPolicy.shouldScan(recordedSituation: previous?.situation,
                                                   attempts: previous?.attempts ?? 0, situation: situation) else { return }
            // Mid Space switch, windows go briefly ordered out and Space-less, so shape is no evidence of a tab yet.
            guard windowIdTabCount == nil || !WindowServerEvents.inSpaceTransition else { return }
            let trackedWids = Set(Windows.list.compactMap { $0.cgWindowId })
            // ANCHOR the sweep near the app's OWN known elements instead of at id 0 (`AxTraversalPolicy.scanStart`).
            // `AXUIElement.id()` reads an element's own id, so a window we already track names the band this
            // app's windows live in.
            let knownIds = Windows.list.filter { $0.application.pid == pid }.compactMap { $0.axUiElement?.id() }
            let startId = AxTraversalPolicy.scanStart(cursor: inactiveTabScanCursor[pid],
                                                          lowestKnownId: knownIds.min())
            // Where this app's other windows sit, so a candidate parked on one of them can be recognised
            // as ITS tab rather than the requester's — see `BruteForceWindowMatch.isPlausibleInactiveTab`.
            //
            // **Asked of the WINDOW SERVER, not of `Windows.list`.** The gate can only reject a candidate
            // parked on another of this app's windows if it KNOWS that window, and at launch this scan
            // routinely runs before the app's second window has been tracked: `others=[]` then waves
            // everything through, and the tabs of a window not yet seen would be adopted as the requester's:
            // two real windows in ONE tab group, the second hidden inside it as a non-representative member.
            //
            // Read from the sweep's own inventory rather than re-asking the OS. The rows are the same
            // decoder's output, so the frames stay in one coordinate space, and after a full sweep the
            // inventory is a SUPERSET of the on-screen list (every app-level surface on every Space). It
            // saves a system-wide `CGWindowListCopyWindowInfo` plus a batched `SLSWindowQueryWindows` per
            // scan, and cold start fires one scan per tabbed app.
            // `visibleSurfaces` answers nil before the first sweep, which is the only state where the
            // inventory could hand back the short list that made `others=[]` dangerous; there the live call
            // is made instead.
            //
            // It can be LONG, though: a row keeps its last-known `visible` bit until a sweep refreshes it, so
            // a window ordered out a moment ago is still in here. That is why each frame travels with its wid
            // — `isPlausibleInactiveTab` needs it to keep a candidate from rejecting itself against its own
            // stale row.
            let surfaces = WindowSurfaceInventory.visibleSurfaces(pid: pid)
            let frames = surfaces.map { rows -> (CGRect?, [(wid: CGWindowID, frame: CGRect)]) in
                // the requester may be off-screen mid-transition, so it is looked up in the whole inventory
                let requester = WindowSurfaceInventory.raw(requesterWid).map { CGRect(origin: $0.bounds.origin, size: .zero) }
                return (requester, rows.filter { $0.wid != requesterWid }
                    .map { (wid: $0.wid, frame: CGRect(origin: $0.bounds.origin, size: .zero)) })
            }
            AxCallScheduler.shared.schedule(key: "pid-\(pid)-tabadopt", context: app.debugId, pid: pid, scan: true) { [weak app] in
                guard let app else { return }
                var adopted = 0
                // nil when the scan swept no ids, so the resume cursor stays where it was
                var nextId: AXUIElementID? = startId
                // The lowest id this sweep found and handed back because it belongs to ANOTHER window of
                // this app. It is a find for that window's own sweep, so the cursor must not step over it
                // (`InactiveTabScanPolicy.nextCursor`).
                var deferredId: AXUIElementID?
                if let tabCount = windowIdTabCount {
                    (adopted, nextId) = adoptByWindowId(app, requesterWid, trackedWids, tabCount, from: startId)
                } else {
                    let (requesterFrame, otherFrames) = frames ?? {
                        let onScreen = WindowServerQuery.query(CGWindow.windows(.optionOnScreenOnly).compactMap { $0.id() })
                        return (onScreen.first { $0.wid == requesterWid }.map { CGRect(origin: $0.bounds.origin, size: .zero) },
                                onScreen.filter { $0.pid == pid && $0.wid != requesterWid && WsWindowState.isVisible($0) }
                                    .map { (wid: $0.wid, frame: CGRect(origin: $0.bounds.origin, size: .zero)) })
                    }()
                    // `isPlausibleInactiveTab` waves everything through when the requester has no frame or the app
                    // has no other windows, so both inputs are logged: without them a green run cannot be told
                    // apart from a gate that is wired up but inert.
                    Logger.debug { "inactive-tab scan pid:\(pid) knownIds=\(knownIds.sorted().prefix(6)) from=\(startId) requester=#\(requesterWid)@\(requesterFrame?.origin.debugDescription ?? "nil") others=\(otherFrames.map { "#\($0.wid)@\($0.frame.origin)" })" }
                    let (found, sweptTo) = AXUIElement.untrackedWindowsByBruteForce(
                        pid, excluding: trackedWids, matching: untrackedTitles, from: startId)
                    nextId = sweptTo
                    for (wid, element, title) in found {
                        guard let raw = WindowServerQuery.query([wid]).first else {
                            Logger.debug { "inactive tab wid:\(wid) '\(title)' has no WindowServer data; skipping" }
                            continue
                        }
                        // An inactive tab is BEHIND the active one, so the WindowServer does not have it on
                        // screen. A candidate it does have on screen is a window in its own right that merely
                        // shares a title with one of this app's tabs — which is not rare at all, because the
                        // titles we match on are tab titles, and two Finder windows browsing the same folder
                        // both have a tab named after it. Adopting one would swallow a real, visible window into
                        // another window's group, where it is no longer drawn (a non-representative member is hidden).
                        //
                        // Title matching cannot tell the two apart (tab titles are not window titles,
                        // and no reliable tab->window mapping exists), so the on-screen bit is what separates
                        // them. A missed adoption is cheap — the next scan retries — while a wrong one hides a
                        // window the user is looking at.
                        guard !WsWindowState.isVisible(raw) else {
                            Logger.debug { "inactive tab candidate wid:\(wid) '\(title)' is ON SCREEN, so it is a window of its own, not a tab of this one; skipping" }
                            continue
                        }
                        guard BruteForceWindowMatch.isPlausibleInactiveTab(
                            candidateWid: wid, candidate: raw.bounds, requester: requesterFrame,
                            otherWindowsOfApp: otherFrames) else {
                            if let elementId = element.id() { deferredId = min(deferredId ?? elementId, elementId) }
                            Logger.debug { "inactive tab candidate wid:\(wid) '\(title)' sits at \(raw.bounds.origin), on another window of this app rather than on #\(requesterWid); it is that window's tab, deferring it to that window's own scan" }
                            continue
                        }
                        Logger.debug { "discovered inactive tab via brute-force: wid:\(wid) '\(title)' at \(raw.bounds.origin) for #\(requesterWid)" }
                        adopted += 1
                        Applications.addDiscoveredWindow(element, raw, app, adoptedAsInactiveTab: true)
                    }
                }
                // Record the OUTCOME, not the intent: a fruitless attempt spends one of the situation's budget,
                // a productive one spends none. Recording after the scan keeps a transient miss (the app's AX
                // tree not ready yet at launch) from exhausting the budget.
                let attempts = InactiveTabScanPolicy.attemptsAfterScan(previousAttempts: previous?.attempts ?? 0,
                    sameSituation: previous?.situation == situation, adopted: adopted)
                let cursor = nextId.map { InactiveTabScanPolicy.nextCursor(adopted: adopted, deferredId: deferredId, sweptTo: $0) }
                if adopted == 0 {
                    Logger.debug { "inactive-tab scan found nothing (attempt \(attempts)/\(InactiveTabScanPolicy.maxAttemptsPerSituation), ids \(startId)..<\(nextId.map { "\($0)" } ?? "\(startId)"), resuming at \(cursor.map { $0.map { "\($0)" } ?? "the anchor" } ?? "the same place"))" }
                }
                DispatchQueue.main.async {
                    lastInactiveTabScan[pid] = (situation, attempts)
                    if let cursor { inactiveTabScanCursor[pid] = cursor }
                }
            }
        }
    }

    /// `scan` for an app whose titles can't name its tabs (`BruteForceWindowMatch.windowIdTabCount`).
    /// The candidates are chosen by shape from the WindowServer (`BruteForceWindowMatch.inactiveTabsByWindowId`),
    /// and the sweep resolves exactly those ids. Returns how many were adopted and where the sweep stopped, nil
    /// when there was nothing to sweep for.
    private static func adoptByWindowId(_ app: Application, _ requesterWid: CGWindowID,
                                        _ trackedWids: Set<CGWindowID>, _ tabCount: Int,
                                        from startId: AXUIElementID) -> (adopted: Int, nextId: AXUIElementID?) {
        let pid = app.pid
        // `.optionAll`, not the per-Space lists the rest of discovery reads: a background tab is on no Space, and
        // this list holds every window the WindowServer has.
        let wids = CGWindow.windows(.optionAll).filter { $0.ownerPID() == pid }.compactMap { $0.id() }
        let rows = WindowServerQuery.query(wids)
        guard let requester = rows.first(where: { $0.wid == requesterWid }) else { return (0, nil) }
        let candidates = BruteForceWindowMatch.inactiveTabsByWindowId(requester: requester, appWindows: rows,
                                                                      tracked: trackedWids, tabCount: tabCount)
        Logger.debug { "inactive-tab scan by window id pid:\(pid) requester=#\(requesterWid)@\(requester.bounds.origin) tabCount=\(tabCount) from=\(startId) candidates=\(candidates)" }
        guard !candidates.isEmpty else { return (0, nil) }
        let (found, nextId) = AXUIElement.windowsByBruteForce(pid, Set(candidates), from: startId)
        var adopted = 0
        for (wid, element) in found {
            guard let raw = rows.first(where: { $0.wid == wid }) else { continue }
            // The sweep checks only the AXWindow role. A candidate admission would reject would count as an
            // adoption here, reset the scan's budget, and stay untracked, so every later scan would find it again.
            guard (try? element.attributes([kAXSubroleAttribute], pid: pid))?.subrole == kAXStandardWindowSubrole else {
                Logger.debug { "inactive tab candidate wid:\(wid) is no standard window; skipping" }
                continue
            }
            Logger.debug { "discovered inactive tab by window id: wid:\(wid) at \(raw.bounds.origin) for #\(requesterWid)" }
            adopted += 1
            Applications.addDiscoveredWindow(element, raw, app, adoptedAsInactiveTab: true)
        }
        return (adopted, nextId)
    }
}

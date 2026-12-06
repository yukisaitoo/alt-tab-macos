import Cocoa

/// The WindowServer event tap: AltTab's source of truth for window lifecycle, geometry and Space
/// membership. Those physical facts come from SkyLight's notify-proc stream — immune to a busy or AX-lying
/// app (e.g. Electron throwing away its AX tree). See `SkyLight.framework.swift` for the underlying calls and
/// `windowserver/` for the pure decision layer (routing, decode). Per-process AX observers own
/// semantic focus and title signals; AX reads still supply discovery attributes and actions.
class WindowServerEvents {
    /// The wids opted in for per-window delivery (mandatory since Sequoia). Order in/out, focus, and the
    /// removal side of the model all depend on it: a wid absent here is one we are deaf to.
    ///
    /// Two things measured on macOS 26.5 shape everything below. Create/destroy (811/804) and the Space
    /// notifications are connection-wide, but only once the connection has opted at least one window in:
    /// with every `SLSRequestNotificationsForWindows` call skipped, not even 811 arrived. And the call
    /// REPLACES this list rather than adding to it, so the request must always carry the whole set and
    /// removing a wid from it is a real unsubscribe (see `requestNotifications` and `pruneSubscriptions`).
    ///
    /// Grown by `subscribe`, which says who subscribes what.
    private static var wsWindows = Set<CGWindowID>()
    private static let ingressLock = NSLock()
    private static var ingress = WsEventIngress()
    private static var ingressDrainScheduled = false

    /// Space switches emit storms of transient animation/snapshot windows. While this holds, the create, order
    /// in/out, move/resize and Space-membership inputs carry `inSpaceTransition` for the reducer to discount;
    /// destroy is never muted.
    private static var spaceTransitionUntil: TimeInterval = 0
    /// Also read by the switcher's show path, which re-reads the topology while this holds — see
    /// `Windows.updatesBeforeShowing`.
    static var inSpaceTransition: Bool { ProcessInfo.processInfo.systemUptime < spaceTransitionUntil }
    /// Debounces the 1329/1401 Space-change burst into one settled handler.
    private static var spaceChangeWorkItem: DispatchWorkItem?

    static func observe() {
        // Register our notify procs on the (AppKit-shared) main connection. The per-window opt-in is NOT seeded
        // here: `SLSGetOnScreenWindowList` sees only the current Space's on-screen windows, which is a subset
        // of what the inventory sweep enumerates a beat later and misses exactly the windows this opt-in is
        // for (hidden ones that come back). `subscribe` owns the set; see it for why the sweep feeds it.
        // Never call `SLSConnectionDispatchNotificationsToMainQueueIfNotMainThread` on the shared connection: it
        // overrides AppKit's own coordinated-notification routing, so AppKit's `activeSpaceChanged:` / appearance
        // handlers run inline on the `_NSEventThread` (whichever thread snarfs the datagram), and they crash doing
        // main-thread-only work. Our `notifyProc` hops to main itself.
        for n in WsEventRouting.Notification.allCases {
            SLSRegisterConnectionNotifyProc(CGS_CONNECTION, notifyProc, n.rawValue, nil)
        }
        Logger.info { "WindowServerEvents: tap installed on cid \(CGS_CONNECTION)" }
        // app activation + hidden state have no WindowServer equivalent (they're AppKit concepts) — NSWorkspace
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            if let app = runningApp(note), let pid = Applications.knownPid(app) {
                Applications.frontmostPid = pid
                let frontmostApp = Applications.findOrCreate(pid)
                TrackedWindowStateBridge.dispatch(.appActivated(pid: pid, now: ProcessInfo.processInfo.systemUptime))
                if let frontmostApp {
                    _ = frontmostApp.addWindowlessWindowIfNeeded()
                    App.checkIfShortcutsShouldBeDisabled(frontmostApp.focusedWindow, frontmostApp)
                }
                // An app the user just went to is worth one more subscription attempt if its earlier ones
                // were refused: it is demonstrably alive and it is the app whose semantics matter next.
                AxObserverRegistry.shared.recover(pid, .processBecameFrontmost)
                DockPreviews.dockMayHaveRebuiltList()
            }
        }
        center.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main) { note in
            if let app = runningApp(note), let pid = Applications.knownPid(app) { applicationVisibilityChanged(pid, hidden: true) }
        }
        center.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main) { note in
            if let app = runningApp(note), let pid = Applications.knownPid(app) { applicationVisibilityChanged(pid, hidden: false) }
        }
    }

    /// Non-capturing C callback, run on whichever thread snarfs the datagram (`observe` says why not main).
    /// The payload pointer is only valid for this call, so extract the integers synchronously, then hop to main
    /// before touching the model.
    private static let notifyProc: CGSConnectionNotifyProc = { event, data, len, _, _ in
        // Stamp the ARRIVAL, not the processing: the hop to main can queue behind our own work (a show, a
        // capture), which stretches the apparent gap between two events the WindowServer emitted in the same
        // instant. Every timing decision downstream — above all how long an activation's raise burst is
        // considered in flight — is only as good as this stamp.
        let at = ProcessInfo.processInfo.systemUptime
        var w0: UInt32 = 0, w8: UInt32 = 0
        var s0: UInt64 = 0
        if let d = data, len >= 4 { memcpy(&w0, d, 4) }
        if let d = data, len >= 8 { memcpy(&s0, d, 8) }
        if let d = data, len >= 12 { memcpy(&w8, d.advanced(by: 8), 4) }
        guard let notification = WsEventRouting.notification(event) else { return }
        enqueue(WsEventIngress.Event(notification: notification, w0: w0, space: s0, widInSpace: w8, at: at))
    }

    /// Serialize every callback through one ordered buffer. A resize drag can emit faster than main can
    /// snapshot and reduce the model; one queued GCD block per notification then turns a finite drag into a
    /// long tail of stale work. The pure buffer keeps the latest geometry report per wid and segment while
    /// semantic edges split segments, so nothing capable of changing focus/lifecycle/order is crossed.
    private static func enqueue(_ event: WsEventIngress.Event) {
        ingressLock.lock()
        ingress.append(event)
        let shouldSchedule = !ingressDrainScheduled
        ingressDrainScheduled = true
        ingressLock.unlock()
        if shouldSchedule { DispatchQueue.main.async { drainIngress() } }
    }

    private static func drainIngress() {
        dispatchPrecondition(condition: .onQueue(.main))
        ingressLock.lock()
        let batch = ingress.drain()
        ingressDrainScheduled = false
        ingressLock.unlock()
        if batch.coalescedGeometryEvents > 0 {
            Logger.debug { "coalesced \(batch.coalescedGeometryEvents) WindowServer geometry events" }
        }
        for event in batch.events {
            handle(event.notification, event.w0, event.space, event.widInSpace, event.at)
        }
    }

    /// The four window-lifecycle cases each tell `MissionControl` to take a look: the overlay that says a
    /// gesture is up is created, ordered in, ordered out and destroyed like any other surface, and that is
    /// the only announcement left on macOS 27 (see `MissionControl`). The look is coalesced there, so every
    /// other app's window doing the same thing costs one throttled window-list read.
    private static func handle(_ n: WsEventRouting.Notification, _ w0: UInt32, _ space: UInt64, _ widInSpace: UInt32,
                              _ at: TimeInterval) {
        switch n {
        case .activeSpaceChanged, .spaceCurrentChanged:
            // The same clock that mutes the transition's window storm also names the burst's LEADING edge:
            // "not already in a transition" is the first 1329/1401 of this switch. That edge gets the cheap
            // half of the reaction (`WindowEventReducer.spaceTransitionStarted`); `route` below debounces
            // the expensive half to the trailing edge.
            let isLeadingEdge = !inSpaceTransition
            spaceTransitionUntil = ProcessInfo.processInfo.systemUptime + 0.5
            if isLeadingEdge { TrackedWindowStateBridge.dispatch(.spaceTransitionStarted) }
        case .windowCreated:
            // Creation bookkeeping lives in the reducer (`.windowCreated`). Window numbers are unique for
            // the login session, so this event must not discard facts already learned for the same surface.
            // Discovery subscribes after it has read the level.
            missionControlSurfaceChanged(w0)
        case .windowDestroyed:
            missionControlSurfaceChanged(w0)
            unsubscribe(w0)
            WindowSurfaceInventory.remove(w0)
        case .windowOrderedIn, .windowOrderedOut:
            missionControlSurfaceChanged(w0)
        default:
            break
        }
        // The raw notification is NOT logged here: the reducer logs the input plus everything it decided as
        // one line (`TrackedWindowStateBridge.dispatch`). A raw 1329/1401 is not itself a reducer input (its
        // inputs are `.spaceTransitionStarted` and `.spaceChangeSettled`), so `route` logs it.
        route(n, w0, space, widInSpace, at)
    }

    /// Our windows cannot be gesture overlays. Invalidating on their own show/hide forces the release path
    /// to synchronously query the window list before handing back the keyboard.
    /// `NSApp.windows` covers creation before inventory admission; unknown owners remain conservative.
    private static func missionControlSurfaceChanged(_ wid: CGWindowID) {
        guard !isOwnWindow(wid), WindowSurfaceInventory.raw(wid)?.pid != getpid() else { return }
        MissionControl.surfacesChanged()
    }

    /// Turn a WindowServer notification into a `ReducerInput` and dispatch it through the reducer, which owns
    /// every decision (`WindowEventReducer.reduce`). Window events key off
    /// `w0` (the wid); Space-membership events (1325/1326) key off `widInSpace`/`space` from the payload.
    /// Runs on main.
    private static func route(_ n: WsEventRouting.Notification, _ w0: CGWindowID, _ space: CGSSpaceID,
                              _ widInSpace: CGWindowID, _ now: TimeInterval) {
        switch n {
        case .windowFocused:
            TrackedWindowStateBridge.dispatch(.windowFocused(wid: w0, now: now))
        case .windowDestroyed:
            TrackedWindowStateBridge.dispatch(.windowDestroyed(wid: w0))
        case .windowMoved, .windowResized:
            TrackedWindowStateBridge.dispatch(.windowMovedOrResized(wid: w0, resized: n == .windowResized,
                inSpaceTransition: inSpaceTransition))
        // Minimize is not its own event: it orders out, like hiding, and the state read tells them apart.
        case .windowOrderedOut:
            TrackedWindowStateBridge.dispatch(.windowOrderedOut(wid: w0, inSpaceTransition: inSpaceTransition))
        case .windowOrderedIn:
            TrackedWindowStateBridge.dispatch(.windowOrderedIn(wid: w0, now: now, inSpaceTransition: inSpaceTransition))
        // The payload carries (spaceId, wid): membership is free, no query.
        case .windowAddedToSpace, .windowRemovedFromSpace:
            guard !isOwnWindow(widInSpace) || Windows.byWindowId[widInSpace] != nil else { return }
            TrackedWindowStateBridge.dispatch(.spaceMembershipChanged(wid: widInSpace, spaceId: space,
                added: n == .windowAddedToSpace, now: now, inSpaceTransition: inSpaceTransition))
        // Possibly untracked: the reducer acquires its AX element and decides whether it is a real window.
        case .windowCreated:
            guard !isOwnWindow(w0) else { return }
            TrackedWindowStateBridge.dispatch(.windowCreated(wid: w0, now: now, inSpaceTransition: inSpaceTransition))
        case .spaceCurrentChanged, .activeSpaceChanged:
            // 1329/1401 fire several times per transition. Debounce, then refresh topology + reconcile once
            // it settles. The half a summon can't wait 250ms for already ran on the leading edge, in `handle`.
            Logger.debug { "WS \(n) space=\(space)" }
            scheduleSpaceChangeHandling()
        }
    }

    /// An untracked window of ours (the switcher panel is never acquired) must not pass for one arriving:
    /// a window being created or joining the visible Space is what the reducer reads as a new tab on its way
    /// (`shouldHoldVisibleThroughDiscovery`), and the switcher panel joins every Space the instant it shows.
    /// The ones AltTab tracks (Settings) still get their Space-membership changes.
    private static func isOwnWindow(_ wid: CGWindowID) -> Bool {
        NSApp.windows.contains { $0.windowNumber == Int(wid) }
    }

    /// 1329/1401 can fire several times during one Space transition; debounce so the topology refresh + UI
    /// reconcile run once, after it settles. The settled reaction (topology refresh + Space re-sync +
    /// fullscreen re-read + shortcut re-check + UI reconcile) is the reducer's `.spaceChangeSettled` branch.
    private static func scheduleSpaceChangeHandling() {
        spaceChangeWorkItem?.cancel()
        let work = DispatchWorkItem { TrackedWindowStateBridge.dispatch(.spaceChangeSettled) }
        spaceChangeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private static func runningApp(_ note: Notification) -> NSRunningApplication? {
        note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }

    private static func applicationVisibilityChanged(_ pid: pid_t, hidden: Bool) {
        guard let app = Applications.list.first(where: { $0.pid == pid }) else { return }
        // Timestamped so a capture can place the hide/unhide against the per-window AX end it races.
        Logger.debug { "appVisibility \(app.runningApplication.bundleIdentifier ?? "?") hidden=\(hidden)" }
        app.isHidden = hidden
        Switcher.refreshOpenUiAfterExternalEvent(Windows.list.filter { $0.application.pid == pid })
    }

    private static func requestNotifications() {
        var list = Array(wsWindows)
        guard !list.isEmpty else { return }
        // The WHOLE set goes out every time, not the delta: the call REPLACES this connection's watch list
        // (measured; see `SLSRequestNotificationsForWindows`).
        SLSRequestNotificationsForWindows(CGS_CONNECTION, &list, Int32(list.count))
        // How many wids we can hear from at all. A window missing from the switcher with no event trail in a
        // capture is either not enumerated or not opted in; this separates the two.
        Logger.debug { "opted in to \(list.count) windows" }
    }

    /// Opt the WindowServer into per-window notifications for a wid. Coalesced so a sweep sends one request.
    ///
    /// The discovery paths (the inventory sweep, `Applications.discoverWindow`) subscribe every wid that passes
    /// `WindowAdmissionResolver.shouldAcquireSemantics` (or is already tracked on attention evidence) before AX
    /// has accepted it, not only the ones we end up tracking: an app that hides its window instead of closing
    /// it (Electron: QQ, WeChat, Notion, Slack) also tears down its a11y tree, so discovery can acquire no
    /// element and rejects the window — and if rejection also meant "unsubscribed", the re-show would be silent
    /// (it emits no `windowCreated`; the per-window events are the ONLY signal it is back) and the window would
    /// stay invisible until the next switcher-show sweep. Subscribing is a WindowServer fact; being
    /// tracked is an AX one. The verdict gate is not a formality: subscribing ahead of it puts every menu,
    /// tooltip and Dock indicator on this connection's per-window stream. The parents in a discovered chain and
    /// every tracked window (`Windows.appendWindow`) are subscribed without it.
    static func subscribe(_ wid: CGWindowID) {
        guard wsWindows.insert(wid).inserted else { return }
        scheduleRequestNotifications()
    }

    /// Drop a wid from the opt-in set. Only for a wid the OS confirmed gone: the destroy event (804), or the
    /// phantom sweep's CGS existence check. Our own model removals never unsubscribe — see `subscribe`.
    /// Dropping the wid is the unsubscribe (see `SLSRequestNotificationsForWindows`). No request is sent from
    /// here: a dead window has nothing left to tell us, and the next real subscribe carries the shortened set.
    static func unsubscribe(_ wid: CGWindowID) {
        wsWindows.remove(wid)
    }

    /// Drop from the dedup set every wid the WindowServer no longer lists, called with the inventory sweep's
    /// all-Space enumeration. `windowDestroyed` is not a reliable eraser (an app that retains its CGWindow
    /// closes a window without one), so without this the set is the size of the session's HISTORY rather than
    /// of its current windows.
    ///
    /// Dropping a wid here is a real unsubscribe, not just bookkeeping: the next request carries the set as
    /// it stands, and the call replaces the watch list. So the enumeration alone must NOT decide — a window
    /// it happens to miss (an inactive tab, an other-Space window CGS omits) would go silently deaf.
    /// Anything still in the model is kept whatever the enumeration says, and so is anything the inventory holds:
    /// called right after `WindowSurfaceInventory.replace`, whose fence keeps a wid upserted while this sweep was
    /// in flight, before AX accepted it. What's left to drop is a wid neither listed, inventoried nor tracked.
    static func pruneSubscriptions(_ alive: Set<CGWindowID>) {
        let before = wsWindows.count
        let tracked = Set(Windows.list.compactMap { $0.cgWindowId })
        wsWindows.formIntersection(alive.union(tracked).union(WindowSurfaceInventory.byWindowId.keys))
        let dropped = before - wsWindows.count
        if dropped > 0 { Logger.debug { "pruned \(dropped) dead subscriptions (\(wsWindows.count) left)" } }
    }

    private static var requestNotificationsPending = false
    /// Coalesce re-requests to once per main-runloop tick — a discovery pass appends many windows at once.
    private static func scheduleRequestNotifications() {
        guard !requestNotificationsPending else { return }
        requestNotificationsPending = true
        DispatchQueue.main.async {
            requestNotificationsPending = false
            requestNotifications()
        }
    }
}

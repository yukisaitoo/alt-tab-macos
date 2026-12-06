import Cocoa

/// Shows `AppWindowsPanel` beside the Dock icon under the pointer. Behaviour: `DockPreviewsPolicySpecs.md`; the
/// decisions are `DockPreviewsPolicy`, the Dock's notification and icon list are `DockEvents`. Main thread.
enum DockPreviews {
    /// What a Dock read found: a running app's item under the pointer.
    private struct DockItem {
        let bundleId: String?
        let url: URL
        let axFrame: CGRect
        let listAxFrame: CGRect
    }

    private static var showWork: DispatchWorkItem?
    /// Uptime of the latest hover notification, until its read comes back.
    private static var hoverStart: TimeInterval?
    private static var hoverGeneration = 0
    private static var shown: DockPreviewsPolicy.Hover?
    private static var shownEdge = DockEdge.bottom
    private static var dismissed: DockPreviewsPolicy.Hover?
    private static var checkTimer: Timer?
    private static var leaveWork: DispatchWorkItem?
    #if DEBUG
    /// Read by the snapshot mode to tell a silent Dock from a logic bug.
    static var hoverNotificationCount = 0
    #endif

    // MARK: - Lifecycle

    /// A Dock was discovered (at launch, or after it restarted).
    static func dockLaunched() {
        guard Preferences.dockPreviews else { return }
        start()
        // `start` just subscribed; only the settle re-check is owed (a relaunched Dock may have no list yet).
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { dockMayHaveRebuiltList() }
    }

    static func applyPreference() {
        if Preferences.dockPreviews { start() } else { stop() }
    }

    /// The Dock rebuilds its icon list on display and Dock-setting changes and on wake, and the old list goes
    /// silent without an error. Called on each of those and on every app activation: a Dock-setting change
    /// ends with the user leaving System Settings, which activates another app. One off-main AX read of the
    /// Dock per call, so nothing runs while the machine is idle.
    ///
    /// `settling`: the Dock may still be building its list when the event arrives (a relaunched Dock has none
    /// yet, a wake or display change can rebuild it a beat later), so check once more after `settleDelay`.
    static func dockMayHaveRebuiltList(settling: Bool = false) {
        guard Preferences.dockPreviews else { return }
        DockEvents.checkHoverSubscription()
        guard settling else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { dockMayHaveRebuiltList() }
    }

    private static let settleDelay = 3.0

    private static func start() {
        DockEvents.subscribeHover()
    }

    private static func stop() {
        showWork?.cancel()
        showWork = nil
        hoverStart = nil
        AppWindowsPanel.hide()
        dismissed = nil
        stopChecking()
    }

    // MARK: - Showing

    static func dockHoverChanged() {
        #if DEBUG
        hoverNotificationCount += 1
        #endif
        guard Preferences.dockPreviews, !SwitcherSession.isActive else { return }
        hoverGeneration += 1
        hoverStart = ProcessInfo.processInfo.systemUptime
        showWork?.cancel()
        let work = DispatchWorkItem { readHoveredItem() }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockPreviewsPolicy.hoverDelay, execute: work)
    }

    private static func readHoveredItem() {
        guard let list = DockEvents.list, let dockPid = DockEvents.dockPid else {
            hoverStart = nil
            return
        }
        let generation = hoverGeneration
        AxCallScheduler.shared.schedule(key: "dock-hover", context: "dock", pid: dockPid) {
            let item = try readItem(list)
            DispatchQueue.main.async { hoverRead(item, generation) }
        }
    }

    /// Off main: IPC with the Dock, and `MissionControl.state()` can block for tens of milliseconds.
    private static func readItem(_ list: AXUIElement) throws -> DockItem? {
        guard MissionControl.state() == .inactive else { return nil }
        let listAttributes = try list.attributes([kAXSelectedChildrenAttribute, kAXPositionAttribute, kAXSizeAttribute])
        guard let element = listAttributes.selectedChildren?.first,
              let listPosition = listAttributes.position, let listSize = listAttributes.size else { return nil }
        let a = try element.attributes([kAXSubroleAttribute, kAXIsApplicationRunningAttribute, kAXURLAttribute, kAXPositionAttribute, kAXSizeAttribute])
        guard a.subrole == kAXApplicationDockItemSubrole, a.appIsRunning == true,
              let url = a.url, let position = a.position, let size = a.size else { return nil }
        return DockItem(bundleId: Bundle(url: url)?.bundleIdentifier, url: url, axFrame: CGRect(origin: position, size: size),
            listAxFrame: CGRect(origin: listPosition, size: listSize))
    }

    private static func hoverRead(_ item: DockItem?, _ generation: Int) {
        let waited = hoverStart.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
        if generation == hoverGeneration { hoverStart = nil }
        // previews can be turned off while the read is in flight
        guard Preferences.dockPreviews, let item, let application = application(for: item),
              !ExceptionMatcher.hidesDockPreview(bundleIdentifier: application.bundleIdentifier ?? item.bundleId, exceptions: Preferences.exceptions) else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let hover = DockPreviewsPolicy.Hover(pid: application.pid,
            icon: DockPreviewsPolicy.cocoaRect(axFrame: item.axFrame, primaryScreenHeight: primaryHeight))
        let outcome = DockPreviewsPolicy.outcome(hoveredPid: hover.pid,
            pointerOnItem: DockPreviewsPolicy.isPointer(NSEvent.mouseLocation, onItem: hover.icon),
            mouseDownAge: mouseDownAge(), waited: waited, buttonHeld: NSEvent.pressedMouseButtons != 0,
            dismissedPid: dismissed?.pid, shownPid: AppWindowsPanel.visiblePid)
        switch outcome {
            case .ignore: return
            case .dismiss:
                dismissed = hover
                startChecking()
            case .show:
                let listFrame = DockPreviewsPolicy.cocoaRect(axFrame: item.listAxFrame, primaryScreenHeight: primaryHeight)
                show(application, hover, listFrame)
        }
    }

    private static func show(_ application: Application, _ hover: DockPreviewsPolicy.Hover, _ listFrame: CGRect) {
        guard let screen = NSScreen.withMouse() ?? NSScreen.main else { return }
        let edge = DockPreviewsPolicy.dockEdge(listFrame: listFrame, screen: screen.frame)
        // a windowless app hides the panel through `panelDidHide`, which must not dismiss the app shown before it
        if shown?.pid != hover.pid { shown = nil }
        AppWindowsPanel.show(application, anchor: .dockItem(item: hover.icon, edge: edge, gap: DockPreviewsPolicy.gap, screen: screen.visibleFrame))
        // `show` refuses while the switcher is open, and lists nothing for an app with no window
        guard AppWindowsPanel.visiblePid == hover.pid else { return }
        shown = hover
        shownEdge = edge
        cancelLeave()
        startChecking()
    }

    private static func application(for item: DockItem) -> Application? {
        let path = item.url.standardizedFileURL.path
        if let application = Applications.list.first(where: { $0.bundleURL?.standardizedFileURL.path == path }) {
            return application
        }
        guard let bundleId = item.bundleId else { return nil }
        return Applications.list.first { $0.bundleIdentifier == bundleId }
    }

    private static func mouseDownAge() -> Double {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .reduce(.infinity, min)
    }

    // MARK: - Hiding

    /// Called by the panel whenever it hides, whatever the reason.
    static func panelDidHide() {
        if let shown { dismissed = shown }
        shown = nil
        cancelLeave()
    }

    private static var isHoverPending: Bool {
        hoverStart.map { ProcessInfo.processInfo.systemUptime - $0 < DockPreviewsPolicy.hoverPendingTimeout } ?? false
    }

    private static func pointerKeepsPanel() -> Bool {
        guard let shown, let panel = AppWindowsPanel.shared else { return false }
        return DockPreviewsPolicy.keepsOpen(pointer: NSEvent.mouseLocation, icon: shown.icon, panel: panel.frame,
            edge: shownEdge, hoverPending: isHoverPending)
    }

    private static func startChecking() {
        guard checkTimer == nil else { return }
        checkTimer = Timer.scheduledTimer(withTimeInterval: DockPreviewsPolicy.checkInterval, repeats: true) { _ in check() }
    }

    private static func stopChecking() {
        checkTimer?.invalidate()
        checkTimer = nil
        cancelLeave()
    }

    private static func cancelLeave() {
        leaveWork?.cancel()
        leaveWork = nil
    }

    private static func check() {
        if let dismissed, !DockPreviewsPolicy.isPointer(NSEvent.mouseLocation, onItem: dismissed.icon) { self.dismissed = nil }
        guard let shown, AppWindowsPanel.visiblePid == shown.pid else {
            if dismissed == nil { stopChecking() }
            return
        }
        if pointerKeepsPanel() {
            cancelLeave()
        } else if leaveWork == nil {
            let work = DispatchWorkItem {
                leaveWork = nil
                if !pointerKeepsPanel() { AppWindowsPanel.hide() }
            }
            leaveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + DockPreviewsPolicy.leaveGrace, execute: work)
        }
    }
}

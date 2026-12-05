import Cocoa

/// The Dock's accessibility notifications: Mission Control states on the Dock itself, and hovers on its icon
/// list for `DockPreviews`.
class DockEvents {
    private static var axObserver: AXObserver?
    /// Set only for a process that passes `isDock`.
    private(set) static var dockPid: pid_t?
    /// The Dock's icon list, once subscribed for hovers. The Dock can rebuild it; `checkHoverSubscription`
    /// notices. Main thread.
    private(set) static var list: AXUIElement?
    private static var listGeneration = 0

    /// Any app can claim the Dock's bundle id; only the real one runs from this SIP-protected path.
    static func isDock(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == "com.apple.dock" && app.bundleURL?.path == "/System/Library/CoreServices/Dock.app"
    }

    static func observe(_ pid: pid_t) {
        dockPid = pid
        list = nil
        // A relaunched Dock gets a new observer; the dead one's source would otherwise stay on the run loop.
        if let old = axObserver {
            CFRunLoopRemoveSource(BackgroundWork.missionControlThread.runLoop, AXObserverGetRunLoopSource(old), .commonModes)
        }
        axObserver = nil
        var created: AXObserver?
        // Fails for a process that is already gone, e.g. a Dock that quit again right after launching.
        guard AXObserverCreate(pid, handleEvent, &created) == .success, let observer = created else {
            Logger.error { "Couldn't observe the Dock (pid \(pid))" }
            return
        }
        axObserver = observer
        // Captured, not shared: a block still queued from before a Dock relaunch pairs its observer with its own Dock.
        let dock = AXUIElementCreateApplication(pid)
        for notification in MissionControlState.allCases {
            AXCallScheduler.shared.schedule(key: "sub-dock-\(notification.rawValue)", context: "dock", pid: pid) {
                if try dock.subscribeToNotification(observer, notification.rawValue, nil) {
                    Logger.debug { "Subscribed to Dock \(notification.rawValue)" }
                }
            }
        }
        CFRunLoopAddSource(BackgroundWork.missionControlThread.runLoop, AXObserverGetRunLoopSource(observer), .commonModes)
        DockPreviews.dockLaunched()
    }

    /// Finds the Dock's icon list and subscribes it to hover changes off main, then records it here. A retry
    /// re-adding the notification gets `notificationAlreadyRegistered`, which counts as success.
    static func subscribeHover() {
        guard let dockPid, let axObserver else { return }
        listGeneration += 1
        let generation = listGeneration
        AXCallScheduler.shared.schedule(key: "dock-hover-sub", context: "dock", pid: dockPid) {
            guard let found = try currentList(dockPid),
                  try found.subscribeToNotification(axObserver, kAXSelectedChildrenChangedNotification) else { return }
            DispatchQueue.main.async {
                guard generation == listGeneration else { return }
                list = found
            }
        }
    }

    /// Subscribes again when the Dock's current list isn't the subscribed one: the Dock rebuilds it (display or
    /// Dock-setting changes, wake), and the old one goes silent without an error.
    static func checkHoverSubscription() {
        guard let dockPid else { return }
        let subscribed = list
        AXCallScheduler.shared.schedule(key: "dock-hover-check", context: "dock", pid: dockPid) {
            let current = try? currentList(dockPid)
            if let current, let subscribed, CFEqual(current, subscribed) { return }
            DispatchQueue.main.async { subscribeHover() }
        }
    }

    /// Off main. Dock → first `AXList` child (the icons; other children are the Dock's own surfaces).
    static func currentList(_ dockPid: pid_t) throws -> AXUIElement? {
        try AXUIElementCreateApplication(dockPid).attributes([kAXChildrenAttribute]).children?
            .first { (try? $0.attributes([kAXRoleAttribute]))?.role == kAXListRole }
    }

    private static let handleEvent: AXObserverCallback = { _, _, notificationName, _ in
        let name = notificationName as String
        if name == kAXSelectedChildrenChangedNotification {
            DispatchQueue.main.async { DockPreviews.dockHoverChanged() }
            return
        }
        Logger.debug { "Dock notification \(name)" }
        guard let state = MissionControlState(rawValue: name) else { return }
        MissionControl.setState(state)
    }
}

import Cocoa

class DockEvents {
    private static var axObserver: AXObserver?
    private static var axUiElement: AXUIElement?
    /// Set only for a process that passes `isDock`.
    private(set) static var dockPid: pid_t?

    /// Any app can claim the Dock's bundle id; only the real one runs from this SIP-protected path.
    static func isDock(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == "com.apple.dock" && app.bundleURL?.path == "/System/Library/CoreServices/Dock.app"
    }

    static func observe(_ pid: pid_t) {
        dockPid = pid
        axUiElement = AXUIElementCreateApplication(pid)
        AXObserverCreate(pid, handleEvent, &axObserver)
        // are we sure we always get a non-nil axObserver?
        for notification in MissionControlState.allCases {
            AXCallScheduler.shared.schedule(key: "sub-dock-\(notification.rawValue)", context: "dock", pid: pid) {
                if try axUiElement!.subscribeToNotification(axObserver!, notification.rawValue, nil) {
                    if notification == MissionControlState.showDesktop {
                        Logger.debug { "Subscribed to Dock" }
                    }
                }
            }
        }
        CFRunLoopAddSource(BackgroundWork.missionControlThread.runLoop, AXObserverGetRunLoopSource(axObserver!), .commonModes)
    }

    private static let handleEvent: AXObserverCallback = { _, _, notificationName, _ in
        Logger.debug { notificationName }
        let state = MissionControlState(rawValue: notificationName as String)!
        MissionControl.setState(state)
    }
}

import Cocoa

class SleepWakeEvents {
    static func observe() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    /// Both notifications land here, so a system wake that also wakes the displays runs this twice.
    // periphery:ignore:parameters notification - NotificationCenter selector signature
    @objc private static func handleWake(_ notification: Notification) {
        Logger.info { "" }
        reEnableAllTaps()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { reEnableAllTaps() }
        AxObserverRegistry.shared.recoverAll(.wake)
        DockPreviews.dockMayHaveRebuiltList(settling: true)
        // A wake can reconfigure the displays and mint new Space ids for external screens (measured on
        // macOS 26: the same monitor came back with its Space renumbered 5253 → 5257). Every window's cached
        // Space membership is stale against that, and the screen + Space filters are judged on it, so
        // re-query rather than wait for the next summon. The unlock that usually follows asks for
        // the same pass; both go through the 1s rescan throttle.
        Applications.manuallyRefreshAllWindows()
    }

    /// System sleep/wake and display sleep/wake both suspend our event taps long enough for macOS to disable
    /// them with kCGEventTapDisabledByTimeout.
    static func reEnableAllTaps() {
        KeyboardEvents.reEnableTapIfNeeded()
        CursorEvents.reEnableTapIfNeeded()
        WindowAttentionEvents.reEnableTapIfNeeded()
    }
}

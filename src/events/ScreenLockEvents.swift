import Cocoa

class ScreenLockEvents {
    // Written on main (notifications + startup). Also read off main by the capture guards on the
    // concurrent screenshotsQueue — a benign Bool read, same as SwitcherSession.isActive
    // in those closures.
    static var isScreenLocked = false

    static func observe() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
        dnc.addObserver(self, selector: #selector(handleUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
        // seed the state in case AltTab (re)starts while already locked, so we don't capture-storm until the first unlock
        isScreenLocked = sessionIsLocked()
    }

    private static func sessionIsLocked() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Any process can post this notification, so the session is asked to confirm, once more a second later in
    /// case it lags. A fake lock would otherwise stop thumbnail captures until the next unlock.
    ///
    /// Unlock stays trusted, which has a cost: a fake one posted while the screen is locked clears
    /// `isScreenLocked` until the next lock, so liveness probes, surface acquisitions and captures run against
    /// the locked screen again (#6021, #6031). Confirming it the same way would instead risk keeping the flag,
    /// and all of that work, off after a REAL unlock if the session flag lags there too, which is unmeasured.
    @objc private static func handleLocked() {
        Logger.info { "" }
        if sessionIsLocked() { isScreenLocked = true; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if sessionIsLocked() { isScreenLocked = true }
        }
    }

    @objc private static func handleUnlocked() {
        Logger.info { "" }
        isScreenLocked = false
        AxObserverRegistry.shared.recoverAll(.unlock)
        // Whatever the OS reported while the screen was dark was measured on apps publishing zero windows;
        // re-enumerate now that they answer again, instead of waiting for the next summon's throttled pass
        // (#6021). Cheap: the same four passes a show already runs, behind the same throttle.
        Applications.manuallyRefreshAllWindows()
        // a locked/idle screen can let macOS disable our event taps (kCGEventTapDisabledByTimeout); re-enable on unlock (#5723)
        SleepWakeEvents.reEnableAllTaps()
    }
}

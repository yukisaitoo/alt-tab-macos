import Cocoa

/// See `StartupRecoverySpecs.md`.
enum StartupRecovery {
    private(set) static var isRecovering = false

    /// A required keyboard or mouse tap that macOS refused although Accessibility is granted.
    static func failed(_ reason: String) {
        precondition(Thread.isMainThread)
        guard !isRecovering else { return }
        isRecovering = true
        Logger.error { "Mandatory input unavailable: \(reason)" }
        App.hideUi()
        DispatchQueue.main.async { askToRetry() }
    }

    /// The new process stops at the permissions window, before any tap is created, so this can't loop.
    static func accessibilityRevoked() {
        precondition(Thread.isMainThread)
        guard !isRecovering else { return }
        isRecovering = true
        Logger.error { "Accessibility permission revoked while AltTab was running; restarting" }
        App.restart()
    }

    private static func askToRetry() {
        guard !App.isTerminating else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("AltTab couldn’t start", comment: "")
        alert.informativeText = NSLocalizedString("AltTab couldn’t access the keyboard or mouse. You can try again or quit AltTab.", comment: "")
        alert.addButton(withTitle: NSLocalizedString("Try again", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Quit AltTab", comment: ""))
        if alert.runModal() == .alertFirstButtonReturn { App.restart() } else { NSApp.terminate(nil) }
    }
}

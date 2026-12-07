import Cocoa

enum ShortcutActions {
    /// The shortcuts the "Shortcuts in switcher" sheet lets the user rebind, with the names it shows, in its order.
    /// They fire only while the switcher is open. The arrow keys do too; they are fixed, so they are not listed.
    static let inSwitcher: [(id: String, label: String)] = [
        ("focusWindowShortcut", NSLocalizedString("Focus selected window", comment: "")),
        ("cancelShortcut", NSLocalizedString("Cancel", comment: "")),
        ("closeWindowShortcut", NSLocalizedString("Close window", comment: "")),
        ("minDeminWindowShortcut", NSLocalizedString("Minimize or restore window", comment: "")),
        ("toggleFullscreenWindowShortcut", NSLocalizedString("Enter or exit fullscreen", comment: "")),
        ("hideShowAppShortcut", NSLocalizedString("Hide or show app", comment: "")),
        ("quitAppShortcut", NSLocalizedString("Quit app", comment: "")),
    ]

    static func execute(_ id: String) {
        switch id {
            case "focusWindowShortcut", "holdShortcut": Switcher.focusTarget()
            case "nextWindowShortcut": Switcher.showUiOrCycleSelection(false)
            case "→": Switcher.cycleSelection(.right)
            case "←": Switcher.cycleSelection(.left)
            case "↑": Switcher.cycleSelection(.up)
            case "↓": Switcher.cycleSelection(.down)
            case "cancelShortcut": Switcher.hideUi()
            case "closeWindowShortcut": onSelectedWindow(closesOneTab: true) { $0.close() }
            case "minDeminWindowShortcut": onSelectedWindow { $0.minDemin() }
            case "toggleFullscreenWindowShortcut": onSelectedWindow { $0.toggleFullscreen() }
            case "hideShowAppShortcut": onSelectedWindow { $0.application.hideOrShow() }
            case "quitAppShortcut": quitSelectedApp()
            default: break
        }
    }

    /// Only a press that would quit or kill needs to know whether macOS restarts the app, and finding out reads
    /// launchd's job files: 36ms for 493 files, measured, so off main. Not through `BackgroundWork.addCommand`:
    /// a hung app's commands hold its slots there for seconds, and a hung app is what the kill is for.
    private static func quitSelectedApp() {
        guard let session = SwitcherSession.current, let app = SwitcherSelection.selectedWindow()?.application else { return }
        let (pid, runningApplication, isARepeat) = (app.pid, app.runningApplication, ShortcutBinding.lastEventIsARepeat)
        let decide = { (isRestartedByMacos: Bool) in
            QuitPolicy.action(isARepeat: isARepeat, isOwnProcess: pid == getpid(), isRestartedByMacos: isRestartedByMacos,
                secondsSinceQuitRequest: session.quitRequest.flatMap { $0.pid == pid ? ProcessInfo.processInfo.systemUptime - $0.at : nil })
        }
        let withoutLookup = decide(false)
        guard withoutLookup == .quit || withoutLookup == .kill else { return quit(withoutLookup, pid, session) }
        DispatchQueue.global(qos: .userInitiated).async {
            let isRestartedByMacos = runningApplication.executableURL.map { launchdRestarts($0.path) } ?? false
            DispatchQueue.main.async {
                guard SwitcherSession.current === session, SwitcherSelection.selectedWindow()?.application.pid == pid else { return }
                quit(decide(isRestartedByMacos), pid, session)
            }
        }
    }

    /// `terminate` and `forceTerminate` return false when the request could not be sent, as for a process that
    /// isn't ours to signal.
    private static func quit(_ action: QuitPolicy.Action, _ pid: pid_t, _ session: SwitcherSession) {
        switch action {
            case .nothing: break
            case .quitOwnProcess: App.shared.terminate(nil)
            case .refuse: NSSound.beep()
            case .quit:
                session.quitRequest = (pid, ProcessInfo.processInfo.systemUptime)
                onSelectedWindow { if !$0.application.runningApplication.terminate() { NSSound.beep() } }
            case .kill: onSelectedWindow { if !$0.application.runningApplication.forceTerminate() { NSSound.beep() } }
        }
    }

    /// Whether one of the user session's launchd job files keeps this program alive; see `QuitPolicy.restartsAfterKill`.
    private static func launchdRestarts(_ executablePath: String) -> Bool {
        ["/System/Library/LaunchAgents", "/Library/LaunchAgents", NSHomeDirectory() + "/Library/LaunchAgents"].contains { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).contains { name in
                guard name.hasSuffix(".plist"), let data = FileManager.default.contents(atPath: folder + "/" + name),
                      let job = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return false }
                return QuitPolicy.restartsAfterKill(job, executablePath: executablePath)
            }
        }
    }

    /// Acting on a tile is a commitment to THAT window, so from here the selection follows it by id rather
    /// than being re-derived as the default pick. Every one of these actions reorders the list under the
    /// open switcher — fullscreen moves the window to its own Space and changes which window is current,
    /// minimize/hide change it too — and the default pick follows the current window, so it would leave the
    /// window the user aimed at (a second F to undo fullscreen hit a different window).
    private static func onSelectedWindow(closesOneTab: Bool = false, _ act: (Window) -> Void) {
        guard let window = SwitcherSelection.selectedWindow() else { return }
        SwitcherSelection.commitToActionTarget(window, closesOneTab: closesOneTab)
        act(window)
    }
}

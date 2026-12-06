import Cocoa

enum ShortcutActions {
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
            default: break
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

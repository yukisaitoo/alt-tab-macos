import Cocoa

enum ShortcutActions {
    static func execute(_ id: String) {
        switch id {
            case "focusWindowShortcut", "holdShortcut": App.focusTarget()
            case "nextWindowShortcut": App.showUiOrCycleSelection(false)
            case "→": App.cycleSelection(.right)
            case "←": App.cycleSelection(.left)
            case "↑": App.cycleSelection(.up)
            case "↓": App.cycleSelection(.down)
            case "cancelShortcut": App.hideUi()
            case "closeWindowShortcut": onSelectedWindow(closesOneTab: true) { $0.close() }
            case "minDeminWindowShortcut": onSelectedWindow { $0.minDemin() }
            case "toggleFullscreenWindowShortcut": onSelectedWindow { $0.toggleFullscreen() }
            case "hideShowAppShortcut": onSelectedWindow { $0.application.hideOrShow() }
            default: break
        }
    }

    /// Acting on a tile is a commitment to THAT window, so from here the selection follows it by id rather
    /// than being re-derived as the default pick. Every one of these actions reorders the list under the
    /// open switcher — fullscreen moves the window to its own Space, minimize/hide move the MRU — and
    /// the default pick means "the second visible window", so it would stay on the SLOT while the window the
    /// user aimed at slid out of it (a second F to undo fullscreen hit a different app's window).
    private static func onSelectedWindow(closesOneTab: Bool = false, _ act: (Window) -> Void) {
        guard let window = Windows.selectedWindow() else { return }
        Windows.commitToActionTarget(window, closesOneTab: closesOneTab)
        act(window)
    }
}

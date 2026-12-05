import Cocoa

/// Routes a changed preference key to its side effect.
class PreferencesEvents {
    private static var initialized = false
    private static let preferencesRequiringUiReset = [
        "appearanceSize",
        "showOnScreen",
        "showTabsAsWindows",
    ]

    static func initialize() {
        guard !initialized else { return }
        initialized = true
        ControlsTab.initializePreferencesDependentState()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            LoginItem.applyCurrentPreference()
        }
    }

    static func preferenceChanged(_ key: String) {
        if !initialized {
            if key == "startAtLogin" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    LoginItem.applyCurrentPreference()
                }
            }
            return
        }
        ControlsTab.preferenceChanged(key)
        switch key {
        case "menubarIconShown": Menubar.menubarIconCallback(nil)
        case "startAtLogin": LoginItem.applyCurrentPreference()
        case "dockPreviews": DockPreviews.applyPreference()
        case let k where preferencesRequiringUiReset.contains(k): App.resetPreferencesDependentComponents()
        default: break
        }
    }
}

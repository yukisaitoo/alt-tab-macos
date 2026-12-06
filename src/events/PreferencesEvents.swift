import Cocoa

/// Routes a changed preference key to its side effect.
class PreferencesEvents {
    private static var initialized = false
    private static let preferencesRequiringUiReset = [
        "appearanceSize",
        "showOnScreen",
    ]

    static func initialize() {
        guard !initialized else { return }
        initialized = true
        ShortcutRegistry.applyPreferences()
        // Delayed to keep its plist write under ~/Library/LaunchAgents off the launch path.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            LoginItem.applyCurrentPreference()
        }
    }

    static func preferenceChanged(_ key: String) {
        if !initialized {
            if key == "startAtLogin" { LoginItem.applyCurrentPreference() }
            return
        }
        ShortcutRegistry.preferenceChanged(key)
        ControlsPage.preferenceChanged(key)
        switch key {
        case "menubarIconShown": Menubar.menubarIconCallback()
        case "startAtLogin": LoginItem.applyCurrentPreference()
        case "dockPreviews": DockPreviews.applyPreference()
        case let k where preferencesRequiringUiReset.contains(k): App.resetPreferencesDependentComponents()
        default: break
        }
    }
}

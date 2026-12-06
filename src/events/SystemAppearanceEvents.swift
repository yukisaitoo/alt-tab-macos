import Cocoa

class SystemAppearanceEvents {
    static func observe() {
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleEvent), name: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil)
    }

    @objc private static func handleEvent(_ notification: Notification) {
        Logger.debug { notification.name.rawValue }
        Logger.info { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") ?? "Light" }
        App.resetPreferencesDependentComponents()
        // the reset gives an open switcher an empty scroll view, and apps redraw in the new appearance
        Switcher.refreshOpenUiAfterExternalEvent(Windows.list)
    }
}

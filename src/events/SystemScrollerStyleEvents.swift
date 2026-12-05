import Cocoa

class SystemScrollerStyleEvents {
    static func observe() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleEvent), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    @objc private static func handleEvent(_ notification: Notification) {
        Logger.debug { notification.name.rawValue }
        Logger.info { TilesView.scrollView.scrollerStyle == .overlay ? "overlay" : "legacy" }
        // AppKit restyles every scroll view after a change in System Settings > Appearance > Show scroll bars
        TilesView.scrollView.scrollerStyle = .overlay
        SettingsWindow.shared?.forceOverlayScrollers()
    }
}

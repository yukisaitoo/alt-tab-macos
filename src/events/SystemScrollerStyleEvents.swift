import Cocoa

class SystemScrollerStyleEvents {
    static func observe() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleEvent), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    @objc private static func handleEvent(_ notification: Notification) {
        Logger.debug { notification.name.rawValue }
        Logger.info { TileGrid.scrollView.scrollerStyle == .overlay ? "overlay" : "legacy" }
        // AppKit restyles every scroll view after a change in System Settings > Appearance > Show scroll bars
        TileGrid.scrollView.scrollerStyle = .overlay
        SettingsWindow.shared?.forceOverlayScrollers()
    }
}

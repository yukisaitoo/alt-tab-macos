import Cocoa

/// The standard macOS About panel. Icon, name, version and copyright come from Info.plist; the credits name the
/// upstream project the fork is built from and the third-party library it ships. Being AppKit's, it doesn't follow
/// `SecondaryWindows.canBecomeKey`, so it could take key focus if left open while the switcher hides.
enum AboutPanel {
    private(set) static var window: NSWindow?
    private static var closeObserver: NSObjectProtocol?

    /// `.version` is blanked: both version keys hold the same number, which would read "11.10.2 (11.10.2)".
    /// Found as the window the first call creates, not as the key window: opened from the menubar, AltTab
    /// only becomes active after this returns, and an inactive app has no key window. AppKit reuses the panel.
    static func show() {
        let before = NSApp.windows
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits(), .version: ""])
        guard window == nil, let panel = NSApp.windows.first(where: { w in !before.contains { $0 === w } }) else { return }
        window = panel
        observeClose(panel)
    }

    /// The panel is AppKit's, so AltTab hides itself from its close notification, as its own windows do in `close()`.
    private static func observeClose(_ panel: NSWindow) {
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { _ in
            panel.hideAppIfLastWindowIsClosed()
        }
    }

    private static func credits() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
        let text = NSMutableAttributedString()
        text.append(link(NSLocalizedString("Based on AltTab", comment: ""), App.repository, base))
        text.append(NSAttributedString(string: "\n\n" + NSLocalizedString("Uses", comment: "followed by a library name") + " ", attributes: base))
        text.append(link("ShortcutRecorder", "https://github.com/Kentzo/ShortcutRecorder", base))
        text.append(NSAttributedString(string: " (", attributes: base))
        text.append(link(NSLocalizedString("CC 4.0 License", comment: ""), "https://github.com/Kentzo/ShortcutRecorder/blob/master/LICENSE.txt", base))
        text.append(NSAttributedString(string: ")", attributes: base))
        return text
    }

    private static func link(_ title: String, _ url: String, _ base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        NSAttributedString(string: title, attributes: base.merging([.link: URL(string: url)!]) { $1 })
    }
}

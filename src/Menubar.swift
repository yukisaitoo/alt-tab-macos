import Cocoa

class Menubar {
    static var statusItem: NSStatusItem? { statusItemLifecycle.item }
    private(set) static var isInitialized = false
    static var menu: NSMenu!
    /// The Screen Recording warning atop the menu: a disabled line, the grant item, a separator.
    private static var permissionCalloutMenuItems = [NSMenuItem]()
    private static let menuDelegate = MenubarMenuDelegate()
    private static let statusItemLifecycle = StatusItemLifecycle(
        create: makeStatusItem, update: loadPreferredIcon, observeRemoval: observeRemovalFromMenubar,
        remove: removeStatusItem, onUserRemoval: {
            Preferences.set("menubarIconShown", "false")
            GeneralTab.menuIconShownToggle?.state = .off
        })

    @discardableResult
    static func addMenuItem(_ title: String, _ action: Selector, _ keyEquivalent: String, _ symbolName: String?, _ color: NSColor? = nil, _ target: AnyObject? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: keyEquivalent)
        item.target = target
        if #available(macOS 26.0, *), let symbolName {
            item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            if let color {
                item.image = item.image?.withSymbolConfiguration(.init(paletteColors: [color]))
            }
        }
        return item
    }

    static func initialize() {
        menu = NSMenu()
        menu.title = App.name // perf: prevent going through expensive code-path within appkit
        menu.delegate = menuDelegate
        addPermissionCallout()
        addMenuItem(NSLocalizedString("Settings", comment: "Menubar option"), #selector(App.showSettingsWindow), "", "gear", nil, App.self)
        addMenuItem(NSLocalizedString("About", comment: "Menubar option"), #selector(App.showAboutWindow), "", "info.circle", nil, App.self)
        menu.addItem(NSMenuItem.separator())
        addMenuItem(String(format: NSLocalizedString("Quit %@", comment: "%@ is AltTab"), App.name), #selector(NSApplication.terminate(_:)), "", nil) // "xmark.rectangle" is not necessary; macos automatically recognizes Quit
        isInitialized = true
        // Apply icon prefs eagerly here, while the status item is still being added to the
        // menubar. Doing it later (from PreferencesEvents.initialize) sets `button.image` after
        // the WindowServer has already laid the menubar out at its imageless default size, then
        // invalidates NSStatusBarContentView mid-FBS-scene-update — `_NSDetectedLayoutRecursion`.
        applyMenubarIconPreferences()
    }

    /// The warning has no action, so the menu shows it disabled.
    private static func addPermissionCallout() {
        let warning = NSMenuItem(title: NSLocalizedString("Thumbnails need Screen Recording", comment: "Menubar warning"), action: nil, keyEquivalent: "")
        if #available(macOS 26.0, *) {
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
        }
        let grant = NSMenuItem(title: NSLocalizedString("Grant permission", comment: "Menubar callout button"), action: #selector(MenubarMenuDelegate.grantScreenRecording), keyEquivalent: "")
        grant.target = menuDelegate
        permissionCalloutMenuItems = [warning, grant, NSMenuItem.separator()]
        permissionCalloutMenuItems.forEach { menu.addItem($0) }
    }

    // Thumbnails need Screen Recording, so the callout shows whenever the permission is missing.
    // Re-evaluated on permission checks and on each menu open.
    static func refreshPermissionCallout() {
        let show = ScreenRecordingPermission.status != .granted
        permissionCalloutMenuItems.forEach { $0.isHidden = !show }
    }

    static func menubarIconCallback(_: NSControl?) {
        // Preference changes can arrive before the menu is initialized.
        guard isInitialized else { return }
        applyMenubarIconPreferences()
    }

    static private func applyMenubarIconPreferences() {
        statusItemLifecycle.setVisible(Preferences.menubarIconShown)
    }

    private static func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = menu
        return item
    }

    private static func removeStatusItem(_ item: NSStatusItem) {
        // A retained hidden item was reported to intercept Apple-menu clicks on macOS 15.8.1
        // (#6142). Remove it from NSStatusBar and release our reference when hiding it.
        NSStatusBar.system.removeStatusItem(item)
    }

    // The user can ⌘-drag the icon off the menubar (enabled by `.removalAllowed`). When that
    // happens, `isVisible` flips true→false and we persist the preference. Observing here in
    // `Menubar` rather than in `GeneralTab` means we react whether or not Settings is open.
    static private func observeRemovalFromMenubar(_ item: NSStatusItem, onRemoval: @escaping () -> Void) -> (() -> Void) {
        item.behavior = .removalAllowed
        let observation = item.observe(\.isVisible, options: [.old, .new]) { _, change in
            if change.oldValue == true && change.newValue == false {
                onRemoval()
            }
        }
        return { observation.invalidate() }
    }

    /// `NSStatusBar.system.thickness`: the status item working area, 22pt on every macOS so far
    /// (the visible menubar is taller since Tahoe, but items stay in a centred 22pt band).
    /// Keep the image's logical size at 22pt so the selection pill stays inside that band.
    /// The vector PDFs render at the screen's backing scale without changing the button's size.
    private static let iconSize = CGFloat(22)

    static private func loadPreferredIcon(_ statusItem: NSStatusItem) {
        let image = NSImage(named: "menubar-0")!
        image.isTemplate = true
        image.size = NSSize(width: iconSize, height: iconSize)
        statusItem.button!.image = image
        statusItem.isVisible = true
        statusItem.button!.imageScaling = .scaleProportionallyUpOrDown
    }
}

private final class MenubarMenuDelegate: NSObject, NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        Menubar.refreshPermissionCallout()
    }

    @objc func grantScreenRecording() {
        PermissionsWindow.grantScreenRecording()
    }
}

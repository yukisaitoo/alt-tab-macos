import Cocoa

/// Classic keyboard shortcuts like copy-and-paste are missing without a MainMenu
/// see https://stackoverflow.com/a/3746058/2249756
/// AltTab is an `LSUIElement`, so this menu bar is never shown: only the items' key equivalents matter, and the
/// menu holds nothing else.
class MainMenu {
    private static var menuItemsWithShortcut = [NSMenuItem: String]()
    private static var toggleState = true

    static func create() {
        let menu = NSMenu(title: "Main Menu")
        menu.addItem(appMenuItem())
        menu.addItem(editMenuItem())
        menu.addItem(windowMenuItem())
        App.shared.mainMenu = menu
        rememberMenuItemsWithShortcut(menu)
    }

    static func toggle(_ enabled: Bool) {
        guard toggleState != enabled else { return }
        toggleState = enabled
        for (item, keyEquivalent) in menuItemsWithShortcut {
            item.keyEquivalent = enabled ? keyEquivalent : ""
        }
    }

    private static func rememberMenuItemsWithShortcut(_ mainMenu: NSMenu) {
        var stack: [NSMenu] = mainMenu.items.compactMap { $0.submenu }
        while let menu = stack.popLast() {
            for item in menu.items {
                if !item.keyEquivalent.isEmpty { menuItemsWithShortcut[item] = item.keyEquivalent }
                if let submenu = item.submenu { stack.append(submenu) }
            }
        }
    }

    // MARK: - Menu builders

    private static func appMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: "AltTab")
        let settings = NSMenuItem(title: "Settings…", action: #selector(App.showSettingsWindow), keyEquivalent: ",")
        settings.target = App.self
        menu.addItem(settings)
        let hide = NSMenuItem(title: "Hide AltTab", action: #selector(App.hideApp), keyEquivalent: "h")
        hide.target = App.self
        menu.addItem(hide)
        return menuBarItem(menu)
    }

    private static func editMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", "undo:", "z"))
        menu.addItem(item("Redo", "redo:", "Z", [.shift, .command]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", "cut:", "x"))
        menu.addItem(item("Copy", "copy:", "c"))
        menu.addItem(item("Paste", "paste:", "v"))
        menu.addItem(item("Paste and Match Style", "pasteAsPlainText:", "V", [.option, .shift, .command]))
        menu.addItem(item("Select All", "selectAll:", "a"))
        return menuBarItem(menu)
    }

    private static func windowMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Close", "performClose:", "w"))
        menu.addItem(item("Minimize", "performMiniaturize:", "m"))
        return menuBarItem(menu)
    }

    // MARK: - Helpers

    private static func menuBarItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: String, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: Selector(action), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}

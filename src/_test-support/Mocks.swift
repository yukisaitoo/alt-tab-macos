import Cocoa
import ShortcutRecorder

class TilesPanel {
    static let shared = TilesPanel()
}

enum ShortcutRegistry {
    // The hold is ⌥ (production defaults to ⌘). As in production, nextWindowShortcut is stored combined with the hold.
    static let defaultShortcuts = [
        "holdShortcut": ShortcutBinding(Shortcut(keyEquivalent: "⌥")!, "holdShortcut", .global, .up),
        "nextWindowShortcut": ShortcutBinding(Shortcut(keyEquivalent: "⌥⇥")!, "nextWindowShortcut", .global, .down),
        "→": ShortcutBinding(Shortcut(keyEquivalent: "→")!, "→", .local, .down),
        "←": ShortcutBinding(Shortcut(keyEquivalent: "←")!, "←", .local, .down),
        "↑": ShortcutBinding(Shortcut(keyEquivalent: "↑")!, "↑", .local, .down),
        "↓": ShortcutBinding(Shortcut(keyEquivalent: "↓")!, "↓", .local, .down),
        "focusWindowShortcut": ShortcutBinding(Shortcut(keyEquivalent: " ")!, "focusWindowShortcut", .local, .down),
        "cancelShortcut": ShortcutBinding(Shortcut(keyEquivalent: "⎋")!, "cancelShortcut", .local, .down),
        "closeWindowShortcut": ShortcutBinding(Shortcut(keyEquivalent: "w")!, "closeWindowShortcut", .local, .down),
        "minDeminWindowShortcut": ShortcutBinding(Shortcut(keyEquivalent: "m")!, "minDeminWindowShortcut", .local, .down),
        "toggleFullscreenWindowShortcut": ShortcutBinding(Shortcut(keyEquivalent: "f")!, "toggleFullscreenWindowShortcut", .local, .down),
        "hideShowAppShortcut": ShortcutBinding(Shortcut(keyEquivalent: "h")!, "hideShowAppShortcut", .local, .down),
        "forceQuitAppShortcut": ShortcutBinding(Shortcut(keyEquivalent: "q")!, "forceQuitAppShortcut", .local, .down),
    ]
    static var shortcuts = defaultShortcuts
}

enum ShortcutActions {
    static var executed: [String] = []

    static func execute(_ id: String) {
        executed.append(id)
        if id == "holdShortcut" {
            SwitcherSession.current = nil
        }
        if id == "nextWindowShortcut", SwitcherSession.current == nil {
            SwitcherSession.current = SwitcherSession()
        }
    }
}

class KeyRepeatTimer {
    static func stopTimerForRepeatingKey(_ shortcutName: String) {
    }
}

class Logger {
    static func debug(_ message: () -> Any?, file: String = #fileID, function: String = #function, line: Int = #line) {}
    static func info(_ message: () -> Any?, file: String = #fileID, function: String = #function, line: Int = #line) {}
    static func warning(_ message: () -> Any?, file: String = #fileID, function: String = #function, line: Int = #line) {}
    static func error(_ message: () -> Any?, file: String = #fileID, function: String = #function, line: Int = #line) {}
}

class Preferences {
    static var shortcutStyle: ShortcutStylePreference = .focusOnRelease
}

enum ShortcutStylePreference {
    case focusOnRelease
    case doNothingOnRelease
}

class ModifierFlags {
    static var current: NSEvent.ModifierFlags = []
}

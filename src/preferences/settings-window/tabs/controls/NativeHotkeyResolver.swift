import Carbon.HIToolbox.Events

/// Minimal data record for one configured shortcut, in the form the native-hotkey classifier needs.
/// Primitive types so this file compiles in the unit-tests target (same trick as `WindowState`).
struct ShortcutSnapshot {
    let modifiers: UInt32   // shortcut.carbonModifierFlags
    let keyCode: UInt32     // shortcut.carbonKeyCode
}

/// Decides which native macOS symbolic hotkeys (⌘⇥ / ⌘⇧⇥) AltTab must disable vs (re-)enable to make
/// room for the configured shortcuts. Rules: `NativeHotkeyResolverSpecs.md`.
enum NativeHotkeyResolver {
    static func resolve(shortcuts: [ShortcutSnapshot], holdShortcutModifiers: UInt32?)
        -> (disable: Set<CGSSymbolicHotKey>, enable: Set<CGSSymbolicHotKey>) {
        var disable = Set<CGSSymbolicHotKey>()
        for s in shortcuts {
            if matchesCommandTab(s) { disable.insert(.commandTab) }
            if matchesCommandShiftTab(s, holdShortcutModifiers) { disable.insert(.commandShiftTab) }
        }
        // binding ⌘⇥ should also suppress the native reverse switcher (⌘⇧⇥)
        if disable.contains(.commandTab) { disable.insert(.commandShiftTab) }
        let enable = Set(CGSSymbolicHotKey.allCases).subtracting(disable)
        return (disable, enable)
    }

    // MARK: - Native-hotkey predicates

    private static func matchesCommandTab(_ s: ShortcutSnapshot) -> Bool {
        s.modifiers == UInt32(cmdKey) && s.keyCode == UInt32(kVK_Tab)
    }

    private static func matchesCommandShiftTab(_ s: ShortcutSnapshot, _ holdShortcutModifiers: UInt32?) -> Bool {
        let hold = holdShortcutModifiers ?? 0
        return s.keyCode == UInt32(kVK_Tab) && (hold | s.modifiers) == (hold | UInt32(cmdKey | shiftKey))
    }
}

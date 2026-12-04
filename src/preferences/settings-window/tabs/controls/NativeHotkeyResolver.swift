import Carbon.HIToolbox.Events

/// Minimal data record for one configured shortcut, in the form the native-hotkey classifier needs.
/// Primitive types so this file compiles in the unit-tests target (same trick as `WindowState`).
struct ShortcutSnapshot: Equatable {
    let modifiers: UInt32   // shortcut.carbonModifierFlags
    let keyCode: UInt32     // shortcut.carbonKeyCode
}

/// Decides which native macOS symbolic hotkeys (⌘⇥ / ⌘⇧⇥) AltTab must disable vs (re-)enable to make
/// room for the configured shortcuts. ⌘` needs no disabling; `CGSSymbolicHotKey` says why. Pure kernel:
/// takes the configured shortcuts plus the hold shortcut's modifier flags (nil when unset),
/// returns disjoint disable/enable sets.
///
/// A single shortcut can match several predicates (⌘⇥ matches `.commandTab` exactly *and*
/// `.commandShiftTab` via `combinedModifiersMatch` when the hold carries ⇧), and it must contribute to
/// all of them. Picking one made the result depend on dictionary iteration order, leaving native ⌘⇥
/// enabled for whole sessions (#5653).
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
        s.keyCode == UInt32(kVK_Tab) && combinedModifiersMatch(s.modifiers, UInt32(cmdKey | shiftKey), holdShortcutModifiers)
    }

    /// True iff the hold-shortcut modifiers turn `modifiers1` and `modifiers2` into the same
    /// effective combo when OR'd in. Takes the hold-shortcut modifiers as an explicit parameter rather
    /// than reading `ControlsTab.shortcuts` globals, which keeps the kernel pure.
    private static func combinedModifiersMatch(_ modifiers1: UInt32, _ modifiers2: UInt32, _ holdShortcutModifiers: UInt32?) -> Bool {
        guard let hold = holdShortcutModifiers else { return false }
        return (hold | modifiers1) == (hold | modifiers2)
    }
}

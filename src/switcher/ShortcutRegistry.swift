import Cocoa
import Carbon.HIToolbox.Events
import ShortcutRecorder

/// The shortcuts AltTab listens for, by id: `holdShortcut`, `nextWindowShortcut`, the in-switcher ones and the arrow
/// keys. Filled from Preferences at launch and on every change, and by the Settings recorders as the user records.
/// The hold and the press are global, registered with Carbon through `KeyboardEvents`; the rest are matched against
/// key events while the switcher is open (`ShortcutDispatch`). The arrow keys are always in the table.
enum ShortcutRegistry {
    static var shortcuts = [String: ShortcutBinding]()

    private static let inSwitcherIds = ShortcutActions.inSwitcher.map { $0.id }
    private static let arrowKeyCodes: Set<KeyCode> = [.leftArrow, .rightArrow, .upArrow, .downArrow]

    static func applyPreferences() {
        apply("holdShortcut")
        inSwitcherIds.forEach { apply($0) }
        registerArrowKeys()
    }

    static func preferenceChanged(_ key: String) {
        guard key == "holdShortcut" || key == "nextWindowShortcut" || inSwitcherIds.contains(key) else { return }
        apply(key)
    }

    /// Re-applying an unchanged shortcut (every recorder replays its callback when it is built, and building the
    /// Controls page replays the Trigger's again) keeps its registration:
    /// removing it first would re-enable native ⌘⇥ for a moment and repeat the Carbon and WindowServer calls.
    static func add(_ triggerPhase: ShortcutTriggerPhase, _ scope: ShortcutScope, _ shortcut: Shortcut, _ id: String) {
        if let old = shortcuts[id], old.scope == scope, old.triggerPhase == triggerPhase,
           old.shortcut.carbonKeyCode == shortcut.carbonKeyCode, old.shortcut.carbonModifierFlags == shortcut.carbonModifierFlags { return }
        let binding = ShortcutBinding(shortcut, id, scope, triggerPhase)
        remove(id)
        shortcuts[id] = binding
        if scope == .global {
            KeyboardEvents.addGlobalShortcut(id, binding.shortcut)
            toggleNativeCommandTabIfNeeded()
        }
        recomputeEscapeAbsorption()
    }

    static func remove(_ id: String) {
        guard let binding = shortcuts[id] else { return }
        if binding.scope == .global {
            KeyboardEvents.removeGlobalShortcut(id, binding.shortcut)
        }
        shortcuts.removeValue(forKey: id)
        if binding.scope == .global {
            toggleNativeCommandTabIfNeeded()
        }
        recomputeEscapeAbsorption()
    }

    /// The press is registered with the hold's modifiers added; every other shortcut as recorded.
    static func combine(_ id: String, _ baseShortcut: Shortcut) -> Shortcut {
        guard id == "nextWindowShortcut", let hold = Preferences.holdShortcut else { return baseShortcut }
        return Shortcut(code: baseShortcut.keyCode, modifierFlags: [hold.modifierFlags, baseShortcut.modifierFlags], characters: baseShortcut.characters, charactersIgnoringModifiers: baseShortcut.charactersIgnoringModifiers)
    }

    /// Clears the saved shortcut and returns the preference key it cleared; the preference change then updates the
    /// registry. The Trigger's hold can't stand alone, so for the hold or the press it is the press
    /// (`nextWindowShortcut`) that is cleared: ⌘+Tab becomes ⌘+(unassigned).
    @discardableResult
    static func unassign(_ id: String) -> String {
        let keyToClear = (id == "holdShortcut" || id == "nextWindowShortcut") ? "nextWindowShortcut" : id
        Preferences.setShortcut(keyToClear, nil)
        return keyToClear
    }

    private static func apply(_ id: String) {
        if id == "holdShortcut" {
            applyHold()
            apply("nextWindowShortcut")
            return
        }
        guard let shortcut = Preferences.shortcut(id).map({ combine(id, $0) }) else { return remove(id) }
        add(.down, id == "nextWindowShortcut" ? .global : .local, shortcut, id)
    }

    private static func applyHold() {
        guard let shortcut = Preferences.holdShortcut else { return remove("holdShortcut") }
        add(.up, .global, shortcut, "holdShortcut")
    }

    /// The shared cghidEventTap absorbs Esc keyDown only when a configured shortcut
    /// binds Escape; otherwise Esc passes through to the active app unchanged.
    private static func recomputeEscapeAbsorption() {
        KeyboardEvents.anyShortcutUsesEscape = shortcuts.values.contains { $0.shortcut.carbonKeyCode == kVK_Escape }
        KeyboardEvents.updateEscapeAbsorptionTap()
    }

    /// Only global shortcuts count; see `NativeHotkeyResolverSpecs.md`.
    private static func toggleNativeCommandTabIfNeeded() {
        let snapshots = shortcuts.values.filter { $0.scope == .global }.map { ShortcutSnapshot(modifiers: $0.shortcut.carbonModifierFlags, keyCode: $0.shortcut.carbonKeyCode) }
        let result = NativeHotkeyResolver.resolve(shortcuts: snapshots, holdShortcutModifiers: shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags)
        setNativeCommandTabEnabled(false, Array(result.disable))
        setNativeCommandTabEnabled(true, Array(result.enable))
    }

    /// The arrows always move the selection. A saved arrow shortcut that fires on the same press would run
    /// alongside them (every matching shortcut runs), so it is unassigned; one with its own modifiers, like ⇧←, stays.
    private static func registerArrowKeys() {
        let hold = shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags.cleaned() ?? 0
        shortcuts.values.filter {
            arrowKeyCodes.contains($0.shortcut.keyCode) && !CustomRecorderControlTestable.arrowKeyIds.contains($0.id)
                && ShortcutModifierResolver.firesWithBareArrow(shortcutModifiers: $0.shortcut.carbonModifierFlags.cleaned(), holdModifiers: hold)
        }.forEach { unassign($0.id) }
        CustomRecorderControlTestable.arrowKeyIds.forEach { add(.down, .local, Shortcut(keyEquivalent: $0)!, $0) }
    }
}

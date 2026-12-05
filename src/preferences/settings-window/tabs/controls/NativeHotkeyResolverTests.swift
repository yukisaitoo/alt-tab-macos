import XCTest
import Carbon.HIToolbox.Events

/// Pins `NativeHotkeyResolver.resolve` against the configurations that historically tripped
/// issue #5653 (intermittent native ⌘⇥ override on launch).
///
/// Groups: A repro case (⌘⇥ + ⌘⇧⇥ with hold ⌘⇧) · B single ⌘⇥ pairing ·
/// C ⌘\` only (nothing to disable) · D ⌥⇥ config, and the hold's part in ⌘⇧⇥ · E empty.
final class NativeHotkeyResolverTests: XCTestCase {
    private func snap(_ mods: Int, _ key: Int) -> ShortcutSnapshot {
        ShortcutSnapshot(modifiers: UInt32(mods), keyCode: UInt32(key))
    }

    // MARK: - A. Issue #5653 — ⌘⇥ + ⌘⇧⇥ with hold ⌘⇧

    /// With both ⌘⇥ and ⌘⇧⇥ bound (and a ⌘⇧ hold), both native
    /// switchers must be disabled — even though the ⌘⇥ snapshot matches *two* native predicates
    /// (`.commandTab` exact, `.commandShiftTab` via combined hold).
    func testCommandTabAndCommandShiftTabBothDisableNativeSwitchers() {
        let result = NativeHotkeyResolver.resolve(
            shortcuts: [snap(cmdKey, kVK_Tab), snap(cmdKey | shiftKey, kVK_Tab)],
            holdShortcutModifiers: UInt32(cmdKey | shiftKey))
        XCTAssertEqual(result.disable, [.commandTab, .commandShiftTab])
        XCTAssertEqual(result.enable, [])
    }

    /// The shortcuts come from a dictionary, so the result must not depend on their order.
    func testResolutionDoesNotDependOnTheShortcutsOrder() {
        let shortcuts = [snap(cmdKey, kVK_Tab), snap(cmdKey | shiftKey, kVK_Tab)]
        let hold = UInt32(cmdKey | shiftKey)
        let forward = NativeHotkeyResolver.resolve(shortcuts: shortcuts, holdShortcutModifiers: hold)
        let reversed = NativeHotkeyResolver.resolve(shortcuts: shortcuts.reversed(), holdShortcutModifiers: hold)
        XCTAssertEqual(forward.disable, reversed.disable)
        XCTAssertEqual(forward.enable, reversed.enable)
    }

    // MARK: - B. Single ⌘⇥ — still pairs with ⌘⇧⇥

    /// With only ⌘⇥ bound, native ⌘⇧⇥ (reverse switcher) must also be disabled so it doesn't fire
    /// when the user presses shift while the switcher is open.
    func testCommandTabAloneAlsoDisablesReverseSwitcher() {
        let result = NativeHotkeyResolver.resolve(
            shortcuts: [snap(cmdKey, kVK_Tab)],
            holdShortcutModifiers: UInt32(cmdKey))
        XCTAssertEqual(result.disable, [.commandTab, .commandShiftTab])
        XCTAssertEqual(result.enable, [])
    }

    // MARK: - C. ⌘` alone — disables nothing

    /// Binding ⌘\` disables no native hotkey: the OS's ⌘` is handled by AppKit inside the front app, which
    /// AltTab's Carbon hotkey already pre-empts, and neither switcher hotkey overlaps it.
    func testCommandKeyAboveTabAloneDisablesNothing() {
        let result = NativeHotkeyResolver.resolve(
            shortcuts: [snap(cmdKey, kVK_ANSI_Grave)],
            holdShortcutModifiers: UInt32(cmdKey))
        XCTAssertEqual(result.disable, [])
        XCTAssertEqual(result.enable, [.commandTab, .commandShiftTab])
    }

    // MARK: - D. ⌥⇥ config — no native switcher overlap

    /// An ⌥⇥ trigger (hold ⌥) doesn't overlap any native command-tab hotkey, so
    /// every native hotkey stays enabled — AltTab coexists with the system's native switcher.
    func testOptionTabDoesNotOverrideNativeSwitchers() {
        let result = NativeHotkeyResolver.resolve(
            shortcuts: [snap(optionKey, kVK_Tab)],
            holdShortcutModifiers: UInt32(optionKey))
        XCTAssertEqual(result.disable, [])
        XCTAssertEqual(result.enable, [.commandTab, .commandShiftTab])
    }

    /// The hold's modifiers count: ⇧⇥ under a ⌘ hold is ⌘⇧⇥, but not ⌘⇥.
    func testHoldModifiersMakeAShortcutMatchCommandShiftTab() {
        let result = NativeHotkeyResolver.resolve(shortcuts: [snap(shiftKey, kVK_Tab)], holdShortcutModifiers: UInt32(cmdKey))
        XCTAssertEqual(result.disable, [.commandShiftTab])
        XCTAssertEqual(result.enable, [.commandTab])
    }

    /// A missing hold adds no modifiers, so an exact ⌘⇧⇥ still matches native ⌘⇧⇥.
    func testExactCommandShiftTabDisablesNativeCommandShiftTabWithoutAHold() {
        let result = NativeHotkeyResolver.resolve(shortcuts: [snap(cmdKey | shiftKey, kVK_Tab)], holdShortcutModifiers: nil)
        XCTAssertEqual(result.disable, [.commandShiftTab])
        XCTAssertEqual(result.enable, [.commandTab])
    }

    // MARK: - E. No shortcuts at all — nothing to override

    /// Defensive: with no shortcuts configured, no native hotkey is disabled.
    func testEmptyConfigReleasesAllNativeHotkeys() {
        let result = NativeHotkeyResolver.resolve(shortcuts: [], holdShortcutModifiers: nil)
        XCTAssertEqual(result.disable, [])
        XCTAssertEqual(result.enable, [.commandTab, .commandShiftTab])
    }
}

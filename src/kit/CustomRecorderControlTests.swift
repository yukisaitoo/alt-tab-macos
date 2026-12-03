import XCTest
import ShortcutRecorder

final class CustomRecorderControlTests: XCTestCase {
    func testIsShortcutAcceptable_accepted() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "⇧⇥")!), .accepted)
        ControlsTab.shortcuts["holdShortcut"] = ATShortcut(Shortcut(keyEquivalent: "⌘⌥")!, "holdShortcut", .global, .up)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌥")!), .accepted)
        ControlsTab.shortcuts = ControlsTab.defaultShortcuts
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌥")!), .accepted)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "w")!), .accepted)
        ControlsTab.shortcuts["closeWindowShortcut"] = nil
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "w")!), .accepted)
        ControlsTab.shortcuts = ControlsTab.defaultShortcuts
    }

    func testIsShortcutAcceptable_modifiersOnlyButContainsKeycode() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⇧")!), .accepted)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘e")!), .modifiersOnlyButContainsKeycode)
    }

    func testIsShortcutAcceptable_conflictWithExistingShortcut() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "q")!), .accepted)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "m")!), .conflictWithExistingShortcut(shortcutAlreadyAssigned: "minDeminWindowShortcut"))
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: "w")!), .conflictWithExistingShortcut(shortcutAlreadyAssigned: "closeWindowShortcut"))
    }

    /// Regression: with the trigger's press unassigned and its ⌃ hold kept, record → as the press.
    /// Under its own hold, → is ambiguous (cycle vs select), so it must be rejected: the conflict has
    /// to be found by combining the arrows with the trigger's OWN hold.
    func testIsShortcutAcceptable_pressConflictsWithLocalShortcutsUnderItsOwnHold() {
        // the press is gone from the registry, the hold remains
        ControlsTab.shortcuts["nextWindowShortcut"] = nil
        defer { ControlsTab.shortcuts = ControlsTab.defaultShortcuts }
        // ⌥ hold
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: "→")!),
            .conflictWithExistingShortcut(shortcutAlreadyAssigned: "→"))
        // ⌃ hold
        ControlsTab.shortcuts["holdShortcut"] = ATShortcut(Shortcut(keyEquivalent: "⌃")!, "holdShortcut", .global, .up)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: "→")!),
            .conflictWithExistingShortcut(shortcutAlreadyAssigned: "→"))
        // same mechanism covers the static locals (Space = focus selected window)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: " ")!),
            .conflictWithExistingShortcut(shortcutAlreadyAssigned: "focusWindowShortcut"))
        // a press that collides with nothing stays accepted
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: "t")!), .accepted)
    }

    func testIsShortcutAcceptable_reservedByMacos() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "⌘⇧")!), .accepted) // ⌘⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "⌘⌃⇧")!), .accepted) // ⌘⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⌥")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⌥⇧")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⇧⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⌥⌃⇧")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⌃⇧⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("cancelShortcut", Shortcut(keyEquivalent: "⌘⇧⎋")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⇧⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("cancelShortcut", Shortcut(keyEquivalent: "⌘⇧⌃⎋")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⇧⌃⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("cancelShortcut", Shortcut(keyEquivalent: "⌘⎋")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⎋
    }

    // Issue #5585: previously, binding holdShortcut to ⌘ was rejected on macOS 26+ because
    // ⌘+cancelShortcut(=⎋) collided with Game Overlay. With the cghid event tap in
    // KeyboardEvents absorbing Esc at HID level (before Game Overlay's hook), we can bind ⌘⎋
    // freely.
    func testIsShortcutAcceptable_cmdHoldShortcutNoLongerBlockedByGameOverlay() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘")!), .accepted)
    }
}

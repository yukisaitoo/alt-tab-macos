import XCTest
import ShortcutRecorder

final class CustomRecorderControlTests: XCTestCase {
    // the registry is shared with other test classes (KeyboardEventsTests)
    override func setUp() {
        ControlsTab.shortcuts = ControlsTab.defaultShortcuts
    }

    override func tearDown() {
        ControlsTab.shortcuts = ControlsTab.defaultShortcuts
    }

    private func set(_ id: String, _ keyEquivalent: String) {
        let scope: ShortcutScope = id == "holdShortcut" || id == "nextWindowShortcut" ? .global : .local
        ControlsTab.shortcuts[id] = ATShortcut(Shortcut(keyEquivalent: keyEquivalent)!, id, scope, id == "holdShortcut" ? .up : .down)
    }

    /// The id an acceptance names, if any.
    private func reportedId(_ acceptance: ShortcutAcceptance) -> String? {
        switch acceptance {
        case .conflictWithExistingShortcut(let s), .reservedByMacos(let s): return s
        default: return nil
        }
    }

    /// Runs the dialog loop on the mock registry. Dialogs take `answers` in turn, then Unassign. An unassign
    /// clears the entry the way `ControlsTab.unassignShortcut` does: either half of the Trigger clears its press.
    private func record(_ id: String, _ keyEquivalent: String, answers: [Bool] = [], unassignTakes: Bool = true)
        -> (accepted: Bool, dialogs: [String], canUnassign: [Bool], unassigned: [String]) {
        var dialogs = [String]()
        var canUnassign = [Bool]()
        var unassigned = [String]()
        let accepted = CustomRecorderControlTestable.acceptAfterUnassigning(id, Shortcut(keyEquivalent: keyEquivalent)!, ask: {
            dialogs.append(self.reportedId($0) ?? "?")
            canUnassign.append($1)
            // a runaway loop then fails the test instead of hanging it
            guard dialogs.count < 10 else { return false }
            return dialogs.count <= answers.count ? answers[dialogs.count - 1] : true
        }, unassign: {
            unassigned.append($0)
            guard unassignTakes else { return }
            ControlsTab.shortcuts[$0 == "holdShortcut" || $0 == "nextWindowShortcut" ? "nextWindowShortcut" : $0] = nil
        })
        return (accepted, dialogs, canUnassign, unassigned)
    }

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
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "⌘⇧")!), .accepted)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("closeWindowShortcut", Shortcut(keyEquivalent: "⌘⌃⇧")!), .accepted)
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⌥")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⌥⇧")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⇧⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘⌥⌃⇧")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⌃⇧⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("cancelShortcut", Shortcut(keyEquivalent: "⌘⇧⎋")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⇧⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("cancelShortcut", Shortcut(keyEquivalent: "⌘⇧⌃⎋")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⇧⌃⎋
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("cancelShortcut", Shortcut(keyEquivalent: "⌘⎋")!), .reservedByMacos(shortcutUsingEscape: "cancelShortcut")) // ⌘⌥⎋
    }

    // #5585: a ⌘ hold is accepted on macOS 26+ although ⌘+cancelShortcut(=⎋) is Game Overlay's: the
    // cghid event tap in KeyboardEvents absorbs Esc at HID level, before Game Overlay's hook.
    func testIsShortcutAcceptable_cmdHoldShortcutIsAcceptedDespiteGameOverlay() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌘")!), .accepted)
    }

    func testHoldChangeReportsChordsItMakesCollide() {
        // ⌥w and ⌃⌥w are distinct, but under a ⌃ hold both are ⌃w
        set("minDeminWindowShortcut", "⌃w")
        XCTAssertEqual(reportedId(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌃")!)), "closeWindowShortcut")
    }

    func testHoldChangeIgnoresChordsThatAlreadyCollided() {
        set("minDeminWindowShortcut", "w")
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌃")!), .accepted)
    }

    func testHoldChangeCollisionBetweenThePressAndALocalReportsTheLocal() {
        set("nextWindowShortcut", "⌥q")
        set("closeWindowShortcut", "⌃q")
        XCTAssertEqual(reportedId(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌃")!)), "closeWindowShortcut")
    }

    func testHoldChangeCollisionBetweenThePressAndAnArrowReportsThePress() {
        set("nextWindowShortcut", "⌥⌃→")
        XCTAssertEqual(reportedId(CustomRecorderControlTestable.isShortcutAcceptable("holdShortcut", Shortcut(keyEquivalent: "⌃")!)), "nextWindowShortcut")
    }

    func testReRecordingThePressUnderItsHoldIsAccepted() {
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: "⇥")!), .accepted)
        // a saved trigger on a Force-Quit chord (⌘⌥ + ⎋, colliding with Cancel too) can still be re-recorded
        set("holdShortcut", "⌘⌥")
        set("nextWindowShortcut", "⌘⌥⎋")
        XCTAssertEqual(CustomRecorderControlTestable.isShortcutAcceptable("nextWindowShortcut", Shortcut(keyEquivalent: "⎋")!), .accepted)
    }

    /// Hold ⌥→⌘⌥ puts Cancel on ⌘⌥⎋ and Close window on ⌘⌥⇧⎋, both Force-Quit chords: one dialog each.
    func testUnassignRechecksUntilEveryProblemIsGone() {
        set("closeWindowShortcut", "⇧⎋")
        let r = record("holdShortcut", "⌘⌥")
        XCTAssertTrue(r.accepted)
        XCTAssertEqual(r.dialogs, ["cancelShortcut", "closeWindowShortcut"])
        XCTAssertEqual(r.unassigned, ["cancelShortcut", "closeWindowShortcut"])
    }

    func testCancellingALaterDialogRefusesTheRecording() {
        set("closeWindowShortcut", "⇧⎋")
        let r = record("holdShortcut", "⌘⌥", answers: [true, false])
        XCTAssertFalse(r.accepted)
        XCTAssertEqual(r.dialogs, ["cancelShortcut", "closeWindowShortcut"])
        XCTAssertEqual(r.unassigned, ["cancelShortcut"])
    }

    /// Close window = ⌘⎋ collides with Cancel (⌘⌥⎋ under the hold). Unassigning Cancel leaves the candidate itself on
    /// a Force-Quit chord, which can only be refused.
    func testConflictThenReservedByTheCandidateEndsInRefusal() {
        set("cancelShortcut", "⌘⎋")
        let r = record("closeWindowShortcut", "⌘⎋")
        XCTAssertFalse(r.accepted)
        XCTAssertEqual(r.dialogs, ["cancelShortcut", "closeWindowShortcut"])
        XCTAssertEqual(r.canUnassign, [true, false])
        XCTAssertEqual(r.unassigned, ["cancelShortcut"])
    }

    func testAnArrowConflictIsRefusedEvenWhenConfirmed() {
        let r = record("nextWindowShortcut", "→")
        XCTAssertFalse(r.accepted)
        XCTAssertEqual(r.dialogs, ["→"])
        XCTAssertEqual(r.canUnassign, [false])
        XCTAssertEqual(r.unassigned, [])
    }

    func testAnUnassignThatDoesNotTakeEndsTheLoop() {
        let r = record("closeWindowShortcut", "m", unassignTakes: false)
        XCTAssertFalse(r.accepted)
        XCTAssertEqual(r.dialogs, ["minDeminWindowShortcut"])
        XCTAssertEqual(r.unassigned, ["minDeminWindowShortcut"])
    }
}

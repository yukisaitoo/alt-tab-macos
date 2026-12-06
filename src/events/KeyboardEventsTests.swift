import Carbon.HIToolbox.Events
import ShortcutRecorder
import XCTest

final class KeyboardEventsTests: XCTestCase {
    private static let option = CarbonModifierFlags(optionKey)
    private static let tabKey = UInt32(kVK_Tab)
    private static let tab = ModifierReleaseLog.Chord(keyCode: tabKey, modifiers: option)

    // alt-down > tab-down > tab-up > alt-up
    func testMostCommonSequence() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(nil, nil, nil, [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
    }

    // physical: alt-down > tab-down > alt-up > tab-up; the alt-up flags event arrives after tab-up, so tab-up infers
    // the release from the live state
    func testSecondMostCommonSequence() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
        handleKeyboardEvent(nil, nil, nil, [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > alt-up > tab-up
    func testSecondMostCommonSequenceVariation() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(nil, nil, nil, [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > (alt-up never lands) > tab-up
    // Under heavy stress macOS may drop events. The key-up handler reads the live modifier state
    // (ModifierFlags.current) and infers the lost release from it.
    func testSequenceWithMissingEventAndWeCanSaveTheDay() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > (alt-up never lands) > tab-up
    // The live modifier state still shows the modifier held, so no release is inferred.
    func testSequenceWithMissingEventAndWeCanNotSaveTheDay() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
    }

    // alt-down > alt-up > nextWindowShortcut-down > nextWindowShortcut-up
    func testOutOfOrderEvents() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        ModifierFlags.current = []
        handleKeyboardEvent(nil, nil, nil, [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        ModifierFlags.current = [.option]
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > tab-up > (alt-up never lands) > tab-down
    // The first pair's release is lost, so its session is still open when the second pair's tab-down
    // arrives. That release must be honoured on the tile the user was looking at, BEFORE the tab-down
    // cycles: honoured after, the focus commits one tile too far, and the alt-tabs after it ping-pong
    // against a window that was never picked, seen live.
    func testLostHoldReleaseIsSettledBeforeTheNextSummonCycles() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered,
                       ["nextWindowShortcut", "holdShortcut", "nextWindowShortcut", "holdShortcut"])
    }

    func testRecordedReleaseSettlesTheSessionOpenedByItsDelayedHotkey() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down,
                            nil, nil, false, true)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "holdShortcut"])
    }

    func testInputLogSeparatesTwoPairs() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogKeepsTwoTabsUnderOneHoldTogether() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogDoesNotClaimAKeyDownFromBeforeRegistrationChanged() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogDoesNotLetALateKeyDownPoisonTheNextGesture() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogIgnoresAutoRepeatsSoAHeldTabDoesNotShiftLaterPairs() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        // a held ⌥⇥: one press, then the OS's repeats, then the release. Carbon fires once and claims once
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        for _ in 0..<5 { ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option], isARepeat: true) }
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        ModifierReleaseLog.record([])
        // two complete pairs delayed behind a stall must each pair with their own release
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogForgetsAKeyDownCarbonNeverReportedSoLaterPairsStayAligned() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        // another app swallowed this ⌥⇥ after our tap saw it: Carbon never reports it
        ModifierReleaseLog.record([.option])
        let dead = try XCTUnwrap(ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option]))
        ModifierReleaseLog.record([])
        ModifierReleaseLog.forgetUnreported(dead)
        // the next ⌥⇥ is still held: its claim must not find the dead press's release
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        ModifierReleaseLog.record([])
        ModifierReleaseLog.record([.option])
        let claimed = try XCTUnwrap(ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option]))
        ModifierReleaseLog.record([])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        // forgetting a key-down Carbon did claim changes nothing
        ModifierReleaseLog.forgetUnreported(claimed)
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogOldExpiryCannotForgetAPressAfterRegistrationChanged() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        let old = try XCTUnwrap(ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option]))
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        ModifierReleaseLog.forgetUnreported(old)
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogDropsAnUnmatchedClaimAtTheGestureReleaseWithCapsLockLit() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option, .capsLock])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        ModifierReleaseLog.record([.capsLock])
        ModifierReleaseLog.record([.option, .capsLock])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option, .capsLock])
        ModifierReleaseLog.record([.capsLock])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testExpiryWaitOverrunByASecondMainStallStartsOver() {
        let deadline: UInt64 = 10_000_000_000
        XCTAssertFalse(ModifierReleaseLog.expiryWasOverrun(deadlineNs: deadline, firedNs: deadline + 100_000_000))
        XCTAssertTrue(ModifierReleaseLog.expiryWasOverrun(deadlineNs: deadline, firedNs: deadline + 1_200_000_000))
    }

    func testInputLogDropsAnUnmatchedClaimAtTheGestureRelease() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        XCTAssertFalse(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
        ModifierReleaseLog.record([])
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogRecordsOnlySwitchingChordsSoTypingCannotEvictADelayedHotkey() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option])
        ModifierReleaseLog.record([])
        // a sentence of capitals while main is stalled: well past the log's capacity if it were recorded
        for _ in 0..<40 {
            ModifierReleaseLog.record([.shift])
            ModifierReleaseLog.recordKeyDown(0, [.shift])
            ModifierReleaseLog.record([])
        }
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    func testInputLogMatchesTheChordWithCapsLockLit() throws {
        ModifierReleaseLog.setSwitchingChord(Self.tab)
        ModifierReleaseLog.record([.option, .capsLock])
        ModifierReleaseLog.recordKeyDown(Self.tabKey, [.option, .capsLock])
        ModifierReleaseLog.record([.capsLock])
        XCTAssertTrue(ModifierReleaseLog.claimRelease(after: Self.tab, holdModifiers: Self.option))
    }

    // alt-down > tab-down > tab-up > w-down > w-up > alt-up
    func testCloseWindowShortcut() throws {
        resetState()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        handleKeyboardEvent(nil, nil, UInt32(kVK_ANSI_W), [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "closeWindowShortcut"])
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "closeWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(nil, nil, nil, [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut", "closeWindowShortcut", "holdShortcut"])
    }

    func testOnReleaseDoNothing() throws {
        resetState()
        Preferences.shortcutStyle = .doNothingOnRelease
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, nil, [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        handleKeyboardEvent(KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
        ModifierFlags.current = []
        handleKeyboardEvent(nil, nil, nil, [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["nextWindowShortcut"])
    }

    private func resetState() {
        SwitcherSession.current = nil
        Preferences.shortcutStyle = .focusOnRelease
        ControlsTab.shortcuts.values.forEach { $0.state = .up }
        ControlsTab.shortcutsActionsTriggered = []
        ModifierReleaseLog.reset()
    }

    // Escape reaches the matcher via the cghid event tap in KeyboardEvents on the real device. These tests
    // exercise the matcher logic that the tap routes into — not the OS event delivery itself.
    func testEscapeFiresCancelShortcutWhileSwitcherActiveWithOptionHeld() throws {
        resetState()
        // Set up: switcher is open, Option still held.
        SwitcherSession.current = SwitcherSession()
        ModifierFlags.current = [.option]
        handleKeyboardEvent(nil, nil, UInt32(kVK_Escape), [.option], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, ["cancelShortcut"])
    }

    func testEscapeDoesNothingWhenSwitcherIsClosed() throws {
        resetState()
        ModifierFlags.current = []
        handleKeyboardEvent(nil, nil, UInt32(kVK_Escape), [], false)
        XCTAssertEqual(ControlsTab.shortcutsActionsTriggered, [])
    }

    func testDismissalDiscardsWindowlessKeysOnlyBetweenBeginAndCancel() throws {
        defer { DismissalInput.cancel() }
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertNil(key.window)
        XCTAssertFalse(DismissalInput.discard(key))
        DismissalInput.begin()
        XCTAssertTrue(DismissalInput.discard(key))
        XCTAssertTrue(DismissalInput.discard(key))
        DismissalInput.cancel()
        XCTAssertFalse(DismissalInput.discard(key))
    }
}

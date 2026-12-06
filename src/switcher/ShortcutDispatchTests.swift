import Carbon.HIToolbox.Events
import ShortcutRecorder
import XCTest

final class ShortcutDispatchTests: XCTestCase {
    // alt-down > tab-down > tab-up > alt-up
    func testMostCommonSequence() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(nil, nil, nil, [], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
    }

    // physical: alt-down > tab-down > alt-up > tab-up; the alt-up flags event arrives after tab-up, so tab-up infers
    // the release from the live state
    func testSecondMostCommonSequence() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
        ShortcutDispatch.handle(nil, nil, nil, [], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > alt-up > tab-up
    func testSecondMostCommonSequenceVariation() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(nil, nil, nil, [], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > (alt-up never lands) > tab-up
    // Under heavy stress macOS may drop events. The key-up handler reads the live modifier state
    // (ModifierFlags.current) and infers the lost release from it.
    func testSequenceWithMissingEventAndWeCanSaveTheDay() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > (alt-up never lands) > tab-up
    // The live modifier state still shows the modifier held, so no release is inferred.
    func testSequenceWithMissingEventAndWeCanNotSaveTheDay() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
    }

    // alt-down > alt-up > nextWindowShortcut-down > nextWindowShortcut-up
    func testOutOfOrderEvents() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ModifierFlags.current = []
        ShortcutDispatch.handle(nil, nil, nil, [], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > tab-up > (alt-up never lands) > tab-down
    // The first pair's release is lost, so its session is still open when the second pair's tab-down
    // arrives. That release must be honoured on the tile the user was looking at, BEFORE the tab-down
    // cycles: honoured after, the focus commits one tile too far, and the alt-tabs after it ping-pong
    // against a window that was never picked, seen live.
    func testLostHoldReleaseIsSettledBeforeTheNextSummonCycles() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed,
                       ["nextWindowShortcut", "holdShortcut", "nextWindowShortcut", "holdShortcut"])
    }

    func testRecordedReleaseSettlesTheSessionOpenedByItsDelayedHotkey() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down,
                            nil, nil, false, true)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "holdShortcut"])
    }

    // alt-down > tab-down > tab-up > w-down > w-up > alt-up
    func testCloseWindowShortcut() throws {
        resetState()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ShortcutDispatch.handle(nil, nil, UInt32(kVK_ANSI_W), [.option], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "closeWindowShortcut"])
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "closeWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(nil, nil, nil, [], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut", "closeWindowShortcut", "holdShortcut"])
    }

    func testOnReleaseDoNothing() throws {
        resetState()
        Preferences.shortcutStyle = .doNothingOnRelease
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, nil, [.option], false)
        XCTAssertEqual(ShortcutActions.executed, [])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .down, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ShortcutDispatch.handle(ShortcutBinding.globalIds["nextWindowShortcut"], .up, nil, nil, false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
        ModifierFlags.current = []
        ShortcutDispatch.handle(nil, nil, nil, [], false)
        XCTAssertEqual(ShortcutActions.executed, ["nextWindowShortcut"])
    }

    private func resetState() {
        SwitcherSession.current = nil
        Preferences.shortcutStyle = .focusOnRelease
        ShortcutRegistry.shortcuts.values.forEach { $0.state = .up }
        ShortcutActions.executed = []
        ModifierReleaseLog.reset()
    }

    // Escape reaches the matcher via the cghid event tap in KeyboardEvents on the real device. These tests
    // exercise the matcher logic that the tap routes into — not the OS event delivery itself.
    func testEscapeFiresCancelShortcutWhileSwitcherActiveWithOptionHeld() throws {
        resetState()
        // Set up: switcher is open, Option still held.
        SwitcherSession.current = SwitcherSession()
        ModifierFlags.current = [.option]
        ShortcutDispatch.handle(nil, nil, UInt32(kVK_Escape), [.option], false)
        XCTAssertEqual(ShortcutActions.executed, ["cancelShortcut"])
    }

    func testEscapeDoesNothingWhenSwitcherIsClosed() throws {
        resetState()
        ModifierFlags.current = []
        ShortcutDispatch.handle(nil, nil, UInt32(kVK_Escape), [], false)
        XCTAssertEqual(ShortcutActions.executed, [])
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

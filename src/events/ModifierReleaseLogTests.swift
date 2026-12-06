import Carbon.HIToolbox.Events
import ShortcutRecorder
import XCTest

final class ModifierReleaseLogTests: XCTestCase {
    private static let option = CarbonModifierFlags(optionKey)
    private static let tabKey = UInt32(kVK_Tab)
    private static let tab = ModifierReleaseLog.Chord(keyCode: tabKey, modifiers: option)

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
}

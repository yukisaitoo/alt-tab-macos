import XCTest

/// Pins the branch order of `ShortcutModifierResolver.matches` (the decision extracted from
/// `ShortcutBinding.modifiersMatch`). Pure data in, `Bool` out — no AppKit, no globals.
///
/// Groups: A holdShortcut ("contains at least") · B nextWindow base-key during a session ·
/// C default exact / exact+hold matching · D arrow-key collisions.
final class ShortcutModifierResolverTests: XCTestCase {

    // Opaque modifier bits — the kernel only compares bits, so real Carbon values aren't needed.
    private static let option: UInt32 = 1 << 0   // the default hold modifier in these scenarios
    private static let command: UInt32 = 1 << 1
    private static let shift: UInt32 = 1 << 2

    /// `matches` with the common defaults spelled out; each test overrides only what it exercises.
    private func match(event: UInt32, shortcut: UInt32, hold: UInt32 = option,
                       isHold: Bool = false, isNextWindow: Bool = false, sessionActive: Bool = false) -> Bool {
        ShortcutModifierResolver.matches(
            eventModifiers: event, shortcutModifiers: shortcut, holdModifiers: hold,
            isHoldShortcut: isHold, isNextWindowShortcut: isNextWindow, sessionActive: sessionActive)
    }

    // MARK: - A. holdShortcut: event contains at least the shortcut's modifiers

    func testHoldShortcutMatchesWhenEventContainsItsModifiers() {
        XCTAssertTrue(match(event: Self.option | Self.command, shortcut: Self.option, isHold: true))
    }

    func testHoldShortcutFailsWhenEventMissingItsModifiers() {
        XCTAssertFalse(match(event: Self.command, shortcut: Self.option, isHold: true))
    }

    // MARK: - B. nextWindowShortcut base key (hold stripped) while a session is active

    func testNextWindowMatchesBaseKeyWithoutHoldDuringSession() {
        // shortcut = ⌥⇥-style (command|option here), hold = option → base = command; bare command matches.
        XCTAssertTrue(match(event: Self.command, shortcut: Self.command | Self.option,
                            isNextWindow: true, sessionActive: true))
    }

    func testNextWindowBaseKeyNotMatchedWithoutSession() {
        // No session → base-key shortcut doesn't apply; falls through to default (no exact / exact+hold).
        XCTAssertFalse(match(event: Self.command, shortcut: Self.command | Self.option,
                             isNextWindow: true, sessionActive: false))
    }

    // MARK: - C. Default matching (exact, or exact + hold)

    func testKeyShortcutMatchesExactModifiers() {
        XCTAssertTrue(match(event: Self.command, shortcut: Self.command))
    }

    func testKeyShortcutMatchesShortcutPlusHold() {
        // e.g. closeWindow = W (no modifiers) triggered as ⌥W: event = hold, shortcut = 0.
        XCTAssertTrue(match(event: Self.option, shortcut: 0))
    }

    func testKeyShortcutFailsWithExtraModifier() {
        XCTAssertFalse(match(event: Self.command | Self.shift, shortcut: Self.command))
    }

    // MARK: - D. Arrow-key collisions

    /// `firesWithBareArrow` must agree with `matches` itself: some press fires both the bare arrow and the
    /// shortcut. Every modifier combination of the shortcut and the hold, as the next-window key or not.
    func testFiresWithBareArrowAgreesWithMatching() {
        let all: [UInt32] = (0..<8).map { UInt32($0) }
        for hold in all { for shortcut in all { for isNext in [false, true] {
            let firesTogether = all.contains { event in
                match(event: event, shortcut: 0, hold: hold, sessionActive: true)
                    && match(event: event, shortcut: shortcut, hold: hold, isNextWindow: isNext, sessionActive: true)
            }
            XCTAssertEqual(ShortcutModifierResolver.firesWithBareArrow(shortcutModifiers: shortcut, holdModifiers: hold),
                           firesTogether, "hold \(hold) shortcut \(shortcut) next \(isNext)")
        } } }
    }

    func testShiftArrowUnderCommandHoldIsKept() {
        XCTAssertFalse(ShortcutModifierResolver.firesWithBareArrow(shortcutModifiers: Self.command | Self.shift, holdModifiers: Self.command))
    }
}

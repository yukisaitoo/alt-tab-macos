import Cocoa
import ShortcutRecorder

/// Pairs delayed Carbon hotkeys with the modifier release that followed their physical key press.
///
/// Carbon delivers registered hotkeys on the main run loop, while the session event tap sees the physical
/// input on its own thread. When main stalls, two complete Alt-Tab gestures can accumulate there and the
/// two sources may drain in either order. Live modifier state cannot separate them: by then it belongs to a
/// later gesture. Nor can Carbon's `EventRef` timestamp them: `GetEventTime` reports dequeue time for a
/// delayed hotkey, not when the key was pressed (measured).
///
/// The passive event tap therefore records just enough source order to answer the exact question Carbon
/// cannot: did the hold modifier go up after THIS shortcut key-down and before the NEXT switch shortcut?
/// It observes keyDown but never handles or suppresses one; the active HID keyDown tap remains disabled
/// outside a switcher session, preserving the input-method isolation (see `KeyboardEvents.escapeEventTap`).
///
/// Invariant: the log holds exactly the key-downs Carbon will report, one per physical press. A claim takes
/// the OLDEST unclaimed key-down, so one entry Carbon never reports shifts every later pairing onto a stale
/// press, and its answer is then about the wrong gesture. These keep the invariant:
/// - Only the registered switching chord is recorded (`setSwitchingChord`). Every other key-down is the
///   user typing, which Carbon never reports; recording it would keep typed key codes in memory and let a
///   burst of it evict the one entry a delayed hotkey needs.
/// - Auto-repeats are not recorded. Carbon stays silent through a held key's repeats (measured: a 3s hold
///   of the shortcut posted 30 repeat key-downs and fired one hotkey; `KeyRepeatTimer` exists because of that).
/// - Registration changes reset the log, so a key-down Carbon could not report is never claimed after
///   re-registration.
/// - A key-down Carbon has still not reported once main has had time to receive it is forgotten
///   (`forgetUnreported`). The tap sees presses Carbon never gets: another app's tap after ours swallowed it,
///   the front app had hotkeys off, or the press stopped the screensaver.
///
/// Carbon can also overtake the tap's key-down callback. A claim made while its modifiers are physically
/// held consumes that late callback instead of leaving it available to poison the next gesture.
enum ModifierReleaseLog {
    struct Chord: Equatable {
        let keyCode: UInt32
        let modifiers: CarbonModifierFlags

        /// Caps Lock is dropped on both sides: a Carbon hotkey fires with it on, while the tap reports it
        /// in the event's flags, and the two chords would otherwise never match while it is lit.
        init(keyCode: UInt32, modifiers: CarbonModifierFlags) {
            self.keyCode = keyCode
            self.modifiers = modifiers.cleaned() & ~UInt32(alphaLock)
        }
    }

    private enum Input {
        case flags(sequence: UInt64, modifiers: CarbonModifierFlags)
        case keyDown(sequence: UInt64, chord: Chord, claimed: Bool)

        var sequence: UInt64 {
            switch self {
                case let .flags(sequence, _), let .keyDown(sequence, _, _): return sequence
            }
        }
    }

    private static let capacity = 64
    private static var inputs = [Input]()
    // Expiry callbacks outlive registration changes, so sequence identities must not be reused.
    private static var sequence: UInt64 = 0
    private static var pendingClaims = 0
    private static var latestModifiers: CarbonModifierFlags = 0
    /// The chord Carbon can report: the registered `nextWindowShortcut`.
    private static var switchingChord: Chord?
    private static let lock = NSLock()

    /// Registration changed. The log is reset with it: a key-down recorded under the previous registration
    /// is one Carbon may never report.
    static func setSwitchingChord(_ chord: Chord?) {
        lock.lock()
        defer { lock.unlock() }
        switchingChord = chord
        resetLocked()
    }

    static func record(_ flags: NSEvent.ModifierFlags) {
        let modifiers = cocoaToCarbonFlags(flags).cleaned()
        lock.lock()
        defer { lock.unlock() }
        latestModifiers = modifiers
        appendLocked(.flags(sequence: nextSequence(), modifiers: modifiers))
        if modifiers == 0 { pendingClaims = 0 }
    }

    /// Returns the sequence of the recorded key-down, nil when nothing was recorded.
    @discardableResult
    static func recordKeyDown(_ keyCode: UInt32, _ flags: NSEvent.ModifierFlags, isARepeat: Bool = false) -> UInt64? {
        guard !isARepeat else { return nil }
        let chord = Chord(keyCode: keyCode, modifiers: cocoaToCarbonFlags(flags))
        lock.lock()
        defer { lock.unlock() }
        guard chord == switchingChord else { return nil }
        if pendingClaims > 0 {
            pendingClaims -= 1
            return nil
        }
        let keySequence = nextSequence()
        appendLocked(.keyDown(sequence: keySequence, chord: chord, claimed: false))
        return keySequence
    }

    /// Drops this key-down if Carbon never claimed it. Its position is not kept as a boundary either: as far
    /// as AltTab's sessions go, that press never happened.
    static func forgetUnreported(_ keySequence: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        inputs.removeAll { input in
            if case let .keyDown(sequence, _, claimed) = input { return !claimed && sequence == keySequence }
            return false
        }
    }

    /// Whether main ran an expiry wait's end more than half a second late. Main then stalled again during the
    /// wait, and a hotkey queued behind that stall may not have been claimed yet, so the wait starts over
    /// rather than forgetting its key-down. The half second is well above the 10% leeway the OS gives a 1s timer.
    static func expiryWasOverrun(deadlineNs: UInt64, firedNs: UInt64) -> Bool {
        firedNs > deadlineNs + 500_000_000
    }

    /// Claims the oldest physical key-down matching this Carbon hotkey. A release after a later switch key
    /// belongs to that later selection, so the search stops at the next recorded key-down, which is always
    /// the switching chord. This is what keeps two Tab taps under one held modifier as one session
    /// while splitting two separate hold+Tab gestures.
    static func claimRelease(after chord: Chord, holdModifiers: CarbonModifierFlags) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let index = inputs.firstIndex(where: { input in
            if case let .keyDown(_, candidate, claimed) = input { return !claimed && candidate == chord }
            return false
        }), case let .keyDown(keySequence, _, _) = inputs[index] else {
            if chord == switchingChord, latestModifiers == (latestModifiers | chord.modifiers) {
                pendingClaims += 1
            }
            return false
        }
        inputs[index] = .keyDown(sequence: keySequence, chord: chord, claimed: true)
        let nextKeySequence = inputs.dropFirst(index + 1).first(where: { input in
            if case .keyDown = input { return true }
            return false
        })?.sequence ?? UInt64.max
        let required = holdModifiers.cleaned()
        return inputs.dropFirst(index + 1).contains { input in
            guard input.sequence < nextKeySequence, case let .flags(_, modifiers) = input else { return false }
            return modifiers != (modifiers | required)
        }
    }

    private static func nextSequence() -> UInt64 {
        sequence &+= 1
        return sequence
    }

    /// Consecutive flags entries fold into one carrying the AND of their modifiers. A claim only asks whether
    /// SOME entry between two key-downs lacked a hold modifier, and a bit is missing from the AND exactly
    /// when it is missing from some entry, so nothing a claim can read changes. It keeps typing during a stall
    /// (two flags changes per capital letter) from growing the log or evicting the one key-down a delayed
    /// hotkey needs.
    private static func appendLocked(_ input: Input) {
        if case let .flags(_, modifiers) = input, case let .flags(sequence, previous)? = inputs.last {
            inputs[inputs.count - 1] = .flags(sequence: sequence, modifiers: previous & modifiers)
            return
        }
        inputs.append(input)
        if inputs.count > capacity { inputs.removeFirst(inputs.count - capacity) }
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        resetLocked()
    }

    private static func resetLocked() {
        inputs.removeAll(keepingCapacity: true)
        pendingClaims = 0
        latestModifiers = 0
    }
}

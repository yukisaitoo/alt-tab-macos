import Cocoa
import ShortcutRecorder

class ATShortcut {
    static var lastEventIsARepeat = false
    let shortcut: Shortcut
    let id: String
    let scope: ShortcutScope
    let triggerPhase: ShortcutTriggerPhase
    var state: ShortcutState = .up

    init(_ shortcut: Shortcut, _ id: String, _ scope: ShortcutScope, _ triggerPhase: ShortcutTriggerPhase) {
        self.shortcut = shortcut
        self.id = id
        self.scope = scope
        self.triggerPhase = triggerPhase
    }

    func matches(_ id: Int?, _ shortcutState: ShortcutState?, _ keyCode: UInt32?, _ modifiers: NSEvent.ModifierFlags?) -> Bool {
        if let id, let shortcutState, let shortcutId = KeyboardEventsTestable.globalShortcutsIds.first(where: { $0.value == id })?.key {
            if shortcutId == self.id {
                state = shortcutState
                if (triggerPhase == .down && state == .down) || (triggerPhase == .up && state == .up) {
                    return true
                }
            }
        }
        if let modifiers {
            let modifiersMatch_ = modifiersMatch(cocoaToCarbonFlags(modifiers))
            let newState: ShortcutState = ((shortcut.keyCode == .none || keyCode == shortcut.carbonKeyCode) && modifiersMatch_) ? .down : .up
            let flipped = state != newState
            state = newState
            // state == down is unambiguous; state == up is hard to match with a particular shortcut, unless it's been flipped
            if (triggerPhase == .down && state == .down) || (triggerPhase == .up && state == .up && flipped) {
                return true
            }
        }
        return false
    }

    private func modifiersMatch(_ modifiers: CarbonModifierFlags) -> Bool {
        let session = SwitcherSession.current
        let holdModifiersCleaned = ControlsTab.shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags.cleaned() ?? 0
        let shortcutModifiersCleaned = shortcut.carbonModifierFlags.cleaned()
        // the decision is `ShortcutModifierResolver`'s
        return ShortcutModifierResolver.matches(
            eventModifiers: modifiers.cleaned(),
            shortcutModifiers: shortcutModifiersCleaned,
            holdModifiers: holdModifiersCleaned,
            isHoldShortcut: id == "holdShortcut",
            isNextWindowShortcut: id == "nextWindowShortcut",
            sessionActive: session != nil)
    }

    func shouldTrigger() -> Bool {
        let session = SwitcherSession.current
        if scope == .global {
            if triggerPhase == .down { return true }
            return session.map { !$0.forceDoNothingOnRelease && Preferences.shortcutStyle == .focusOnRelease } ?? false
        }
        return session != nil
    }

    func executeAction(_ isARepeat: Bool) {
        Logger.debug { self.id }
        ATShortcut.lastEventIsARepeat = isARepeat
        ShortcutActions.execute(id)
    }

    /// keyboard events can be unreliable. They can arrive in the wrong order, or may never arrive
    /// this function acts as a safety net to improve the chances that some keyUp behaviors are enforced
    ///
    /// Keyboard shortcuts come from different sources. As a result, they can arrive in the wrong order (e.g. alt DOWN > alt UP > alt+tab DOWN > alt+tab UP)
    /// The events can be disordered between sources, but not within each source
    /// Another issue is events being dropped by macOS, which we never receive
    /// Knowing this, we handle these edge-cases by double checking if holdShortcut is UP, and if it is, we trigger
    /// the holdShortcut action
    ///
    /// Call it only on the session's own holdShortcut, through `settleLostHoldRelease()`, which runs before and
    /// again after the per-shortcut matching loop on every event while a session is active. Never call it per
    /// shortcut inside that loop, where the dictionary's iteration order decides the outcome: fired after
    /// `nextWindowShortcut` has cycled, the release commits one tile PAST what the user asked for.
    func settleLostRelease(_ recordedHoldRelease: Bool = false) {
        guard let session = SwitcherSession.current, !session.forceDoNothingOnRelease,
              Preferences.shortcutStyle == .focusOnRelease, id == "holdShortcut" else { return }
        let currentModifiers = cocoaToCarbonFlags(ModifierFlags.current)
        let isUpNow = currentModifiers != (currentModifiers | shortcut.carbonModifierFlags)
        // Up now, OR the passive input log paired this Carbon hotkey with a physical release. The second
        // reading survives either main-runloop drain order and cannot mistake a later held modifier for this
        // gesture's state.
        guard isUpNow || recordedHoldRelease else { return }
        if !isUpNow {
            Logger.debug { "settling \(self.id) on the physical release paired with this hotkey" }
        }
        state = .up
        ShortcutActions.execute(id)
    }

    /// ensure timers don't keep running if their shortcut is UP
    func stopRepeatIfUp() {
        if state == .up {
            KeyRepeatTimer.stopTimerForRepeatingKey(id)
        }
    }
}

enum ShortcutTriggerPhase {
    case down
    case up
}

enum ShortcutState {
    case down
    case up
}

enum ShortcutScope {
    case global
    case local
}

typealias CarbonModifierFlags = UInt32

extension CarbonModifierFlags {
    // SRShortcut.carbonModifierFlags ORs NSFunctionKeyMask into F-key shortcuts, so both sides of a comparison keep
    // only the modifiers AltTab supports as such; fn isn't one
    func cleaned() -> Self {
        return self & (UInt32(cmdKey) | UInt32(shiftKey) | UInt32(optionKey) | UInt32(controlKey) | UInt32(alphaLock))
    }
}

import Cocoa
import ShortcutRecorder

class ShortcutBinding {
    /// The ids Carbon reports the two global shortcuts under (`EventHotKeyID.id`).
    static let globalIds = ["nextWindowShortcut": 0, "holdShortcut": 1]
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

    func matches(_ globalId: Int?, _ shortcutState: ShortcutState?, _ keyCode: UInt32?, _ modifiers: NSEvent.ModifierFlags?) -> Bool {
        if let globalId, let shortcutState, let shortcutId = ShortcutBinding.globalIds.first(where: { $0.value == globalId })?.key {
            if shortcutId == self.id {
                state = shortcutState
                if (triggerPhase == .down && state == .down) || (triggerPhase == .up && state == .up) {
                    return true
                }
            }
        }
        if let modifiers {
            let modifiersOk = modifiersMatch(cocoaToCarbonFlags(modifiers))
            let newState: ShortcutState = ((shortcut.keyCode == .none || keyCode == shortcut.carbonKeyCode) && modifiersOk) ? .down : .up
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
        let holdModifiersCleaned = ShortcutRegistry.shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags.cleaned() ?? 0
        let shortcutModifiersCleaned = shortcut.carbonModifierFlags.cleaned()
        return ShortcutModifierResolver.matches(
            eventModifiers: modifiers.cleaned(),
            shortcutModifiers: shortcutModifiersCleaned,
            holdModifiers: holdModifiersCleaned,
            isHoldShortcut: id == "holdShortcut",
            isNextWindowShortcut: id == "nextWindowShortcut",
            sessionActive: SwitcherSession.isActive)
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
        ShortcutBinding.lastEventIsARepeat = isARepeat
        ShortcutActions.execute(id)
    }

    /// Keyboard events come from different sources: they can be reordered between sources, though not within one
    /// (e.g. alt DOWN > alt UP > alt+tab DOWN > alt+tab UP), and macOS can drop some. So this double-checks whether
    /// holdShortcut is up, and if it is, triggers the holdShortcut action.
    ///
    /// Call only through `ShortcutDispatch.settleLostHoldRelease`, which owns the ordering rule.
    func settleLostRelease(_ recordedHoldRelease: Bool) {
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

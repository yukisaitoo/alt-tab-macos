import ShortcutRecorder

/// Turns one keyboard event (a Carbon hotkey, a modifier change, or a key pressed in AltTab's own window) into the
/// shortcut actions it triggers. Rules: `ShortcutDispatchSpecs.md`.
enum ShortcutDispatch {
    @discardableResult
    static func handle(_ globalId: Int?, _ shortcutState: ShortcutState?, _ keyCode: UInt32?,
                       _ modifiers: NSEvent.ModifierFlags?, _ isARepeat: Bool,
                       _ recordedHoldRelease: Bool = false) -> Bool {
        logKeyboardEvent(globalId, shortcutState, keyCode, modifiers, isARepeat)
        let someShortcutTriggered = triggerMatchingShortcuts(globalId, shortcutState, keyCode, modifiers,
                                                              isARepeat, recordedHoldRelease)
        return someShortcutTriggered
    }

    private static func logKeyboardEvent(_ globalId: Int?, _ shortcutState: ShortcutState?, _ keyCode: UInt32?, _ modifiers: NSEvent.ModifierFlags?, _ isARepeat: Bool) {
        if let globalId, let shortcutState {
            Logger.debug {
                let shortcut = ShortcutBinding.globalIds.first { $0.value == globalId }
                return "globalShortcut:\(shortcut?.key ?? "") state:\(shortcutState)"
            }
            return
        }
        Logger.debug {
            let modifiersAsString = modifiers.flatMap { SymbolicModifierFlagsTransformer.shared.transformedValue(NSNumber(value: $0.rawValue)) }
            let keyCodeAsString = keyCode.flatMap { SymbolicKeyCodeTransformer.shared.transformedValue(NSNumber(value: $0)) }
            return "keys:\(modifiersAsString ?? "")\(keyCodeAsString ?? "") isARepeat:\(isARepeat)"
        }
    }

    /// A hold modifier released late, or never delivered at all, leaves the previous session open, and the next
    /// event to arrive is usually the next summon's key-down. Settle that stale session against the tile the
    /// user was looking at BEFORE this event's action can move it: settled after, `nextWindowShortcut` has
    /// already cycled, so the release commits one tile past what was asked and every alt-tab from then on
    /// ping-pongs against a window the user never picked, seen live. Run again after the loop, for a session this
    /// very event opened with the modifier already back up.
    private static func settleLostHoldRelease(_ recordedHoldRelease: Bool = false) {
        guard SwitcherSession.isActive else { return }
        ShortcutRegistry.shortcuts["holdShortcut"]?.settleLostRelease(recordedHoldRelease)
    }

    private static func triggerMatchingShortcuts(_ globalId: Int?, _ shortcutState: ShortcutState?, _ keyCode: UInt32?,
                                                 _ modifiers: NSEvent.ModifierFlags?, _ isARepeat: Bool,
                                                 _ recordedHoldRelease: Bool) -> Bool {
        settleLostHoldRelease()
        var someShortcutTriggered = false
        for shortcut in ShortcutRegistry.shortcuts.values {
            if shortcut.matches(globalId, shortcutState, keyCode, modifiers) && shortcut.shouldTrigger() {
                shortcut.executeAction(isARepeat)
                // pass the hold modifier's up through to the active app, since it saw the down
                if shortcut.id != "holdShortcut" {
                    someShortcutTriggered = true
                }
            }
            shortcut.stopRepeatIfUp()
        }
        settleLostHoldRelease(recordedHoldRelease)
        return someShortcutTriggered
    }
}

/// After dismissal starts, a key still addressed to AltTab belongs to neither its closed switcher nor
/// the target app. Let macOS deliver later keys to whichever window it actually focuses.
enum DismissalInput {
    private static var isDismissing = false

    static func begin() { isDismissing = true }

    static func cancel() { isDismissing = false }

    static func discard(_ event: NSEvent) -> Bool {
        guard isDismissing else { return false }
        if let window = event.window, window !== TilesPanel.shared {
            cancel()
            return false
        }
        Logger.debug { "discarded key during switcher dismissal" }
        return true
    }
}

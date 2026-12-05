import Cocoa
import Carbon.HIToolbox.Events
import ShortcutRecorder

class KeyboardEvents {
    private static let signature = "altt".utf16.reduce(0) { ($0 << 8) + OSType($1) }
    // GetEventMonitorTarget/GetApplicationEventTarget also work, but require Accessibility Permission
    private static let shortcutEventTarget = GetEventDispatcherTarget()
    private static var eventHotKeyRefs = [String: EventHotKeyRef?]()
    private static var hotKeyPressedEventHandler: EventHandlerRef?
    private static var hotKeyReleasedEventHandler: EventHandlerRef?
    private static var globalShortcutsAreDisabled = false
    /// Permanent passive tap on `cgSessionEventTap` + `.listenOnly`. Flags drive hold-shortcut triggering;
    /// key-downs only preserve source order for Carbon hotkeys delayed behind a main-thread stall.
    private static var eventTap: CFMachPort?
    /// `.keyDown` tap on `cghidEventTap` + `.defaultTap`, used only to absorb Esc ahead of macOS 26
    /// Game Overlay (#5585): cghid is the earliest tap point, so absorbing there preempts the overlay's hook on
    /// `⌘⎋`. Enabled only while a switcher session is open and a shortcut binds Esc (`updateEscapeAbsorptionTap`):
    /// an active HID keyDown tap in the path of normal typing breaks third-party IMEs like Vietnamese EVKey (#5766).
    private static var escapeEventTap: CFMachPort?
    // periphery:ignore - holds the monitor token so the handler stays installed
    private static var localEventMonitor: Any?

    /// Set by `ControlsTab` when the configured shortcuts change; gates `escapeEventTap`.
    static var anyShortcutUsesEscape = false

    private static let inputEventHandler: CGEventTapCallBack = { _, type, cgEvent, _ in
        switch type {
        case .flagsChanged:
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(cgEvent.flags.rawValue))
            ModifierReleaseLog.record(modifiers)
            DispatchQueue.main.async {
                handleKeyboardEvent(nil, nil, nil, modifiers, false)
            }
            return Unmanaged.passUnretained(cgEvent)
        case .keyDown:
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(cgEvent.flags.rawValue))
            let keyCode = UInt32(cgEvent.getIntegerValueField(.keyboardEventKeycode))
            let isARepeat = cgEvent.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if let keySequence = ModifierReleaseLog.recordKeyDown(keyCode, modifiers, isARepeat: isARepeat) {
                forgetIfNeverReported(keySequence)
            }
            return Unmanaged.passUnretained(cgEvent)
        case .tapDisabledByUserInput, .tapDisabledByTimeout:
            Logger.info { "input tap \(type == .tapDisabledByTimeout ? "timed out" : "was disabled by user input")" }
            reEnableTapIfNeeded()
            return Unmanaged.passUnretained(cgEvent)
        default:
            return Unmanaged.passUnretained(cgEvent)
        }
    }

    private static let escapeEventHandler: CGEventTapCallBack = { _, type, cgEvent, _ in
        switch type {
        case .keyDown:
            if cgEvent.getIntegerValueField(.keyboardEventKeycode) != Int64(kVK_Escape) ||
                !anyShortcutUsesEscape || !SwitcherSession.isActive {
                return Unmanaged.passUnretained(cgEvent)
            }
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(cgEvent.flags.rawValue))
            let isARepeat = cgEvent.getIntegerValueField(.keyboardEventAutorepeat) != 0
            DispatchQueue.main.async {
                handleKeyboardEvent(nil, nil, UInt32(kVK_Escape), modifiers, isARepeat)
            }
            return nil
        case .tapDisabledByUserInput, .tapDisabledByTimeout:
            // Logged at INFO, naming WHICH cause, because a dead keyboard tap is invisible from the outside:
            // the symptom is "Esc does nothing and the switcher is stuck". `byTimeout` means our own callback
            // was too slow and is the one worth chasing; `byUserInput` is macOS being defensive.
            Logger.info { "\(type == .tapDisabledByTimeout ? "byTimeout" : "byUserInput") wantEscapeTap:\(anyShortcutUsesEscape && SwitcherSession.isActive)" }
            reEnableTapIfNeeded()
            return Unmanaged.passUnretained(cgEvent)
        default:
            return Unmanaged.passUnretained(cgEvent)
        }
    }

    /// Carbon delivers the hotkey on main, so the 1s only starts once main is free: a hotkey delayed behind a
    /// stall is claimed before its key-down is forgotten. A wait that main overran started again for the same
    /// reason (`ModifierReleaseLog.expiryWasOverrun`).
    private static func forgetIfNeverReported(_ keySequence: UInt64) {
        DispatchQueue.main.async {
            let deadline = DispatchTime.now() + 1
            DispatchQueue.main.asyncAfter(deadline: deadline) {
                guard !ModifierReleaseLog.expiryWasOverrun(deadlineNs: deadline.uptimeNanoseconds,
                    firedNs: DispatchTime.now().uptimeNanoseconds) else { return forgetIfNeverReported(keySequence) }
                ModifierReleaseLog.forgetUnreported(keySequence)
            }
        }
    }

    static func addGlobalShortcut(_ controlId: String, _ shortcut: Shortcut) {
        addGlobalHandlerIfNeeded(shortcut)
        // While an excluded app is frontmost, `toggleGlobalShortcuts(false)` registers it on the way out. This also
        // covers launch, where the exclusion check runs before the shortcuts are added.
        if !globalShortcutsAreDisabled { registerHotKeyIfNeeded(controlId, shortcut) }
        ModifierReleaseLog.setSwitchingChord(switchingChord())
    }

    private static func claimRecordedRelease(_ globalId: Int) -> Bool {
        guard globalId == KeyboardEventsTestable.globalShortcutsIds["nextWindowShortcut"], let chord = switchingChord(),
              let hold = ControlsTab.shortcuts["holdShortcut"] else { return false }
        return ModifierReleaseLog.claimRelease(after: chord, holdModifiers: hold.shortcut.carbonModifierFlags)
    }

    private static func switchingChord() -> ModifierReleaseLog.Chord? {
        ControlsTab.shortcuts["nextWindowShortcut"].map { chord($0) }
    }

    private static func chord(_ shortcut: ATShortcut) -> ModifierReleaseLog.Chord {
        ModifierReleaseLog.Chord(keyCode: shortcut.shortcut.carbonKeyCode,
                                 modifiers: shortcut.shortcut.carbonModifierFlags)
    }

    static func removeGlobalShortcut(_ controlId: String, _ shortcut: Shortcut) {
        unregisterHotKeyIfNeeded(controlId, shortcut)
        removeHandlerIfNeeded()
        // `ControlsTab.shortcuts` still lists a shortcut being removed when its unregistration runs
        ModifierReleaseLog.setSwitchingChord(controlId == "nextWindowShortcut" ? nil : switchingChord())
    }

    static func toggleGlobalShortcuts(_ shouldDisable: Bool) {
        guard shouldDisable != globalShortcutsAreDisabled else { return }
        let fn = shouldDisable ? unregisterHotKeyIfNeeded : registerHotKeyIfNeeded
        for shortcutId in KeyboardEventsTestable.globalShortcutsIds.keys {
            if let shortcut = ControlsTab.shortcuts[shortcutId]?.shortcut {
                fn(shortcutId, shortcut)
            }
        }
        Logger.info { "disabled:\(shouldDisable)" }
        globalShortcutsAreDisabled = shouldDisable
        ModifierReleaseLog.reset()
    }

    static func reEnableTapIfNeeded() {
        if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            ModifierReleaseLog.reset()
            Logger.warning { "input tap was disabled; re-enabled" }
        }
        // `updateEscapeAbsorptionTap` covers the Esc tap: it compares `tapIsEnabled` against what it
        // wants, so a tap macOS disabled while the switcher is open is re-enabled by that comparison.
        // On main, like every other caller: run here on the input thread, it could read a session that main
        // is closing and switch the tap back on after dismissal turned it off.
        DispatchQueue.main.async { updateEscapeAbsorptionTap() }
    }

    /// Applies the `escapeEventTap` rule. Idempotent; main thread only, so the session read and the toggle
    /// can't interleave with another caller's; a no-op until `addCgEventTap` creates the tap.
    static func updateEscapeAbsorptionTap() {
        guard let escapeEventTap else { return }
        let shouldEnable = anyShortcutUsesEscape && SwitcherSession.isActive
        if CGEvent.tapIsEnabled(tap: escapeEventTap) != shouldEnable {
            CGEvent.tapEnable(tap: escapeEventTap, enable: shouldEnable)
            // Whether Esc can be heard while the switcher is up is the difference between "press Esc" and
            // "no way out". Cheap: this fires twice per summon.
            Logger.debug { "escape tap enabled:\(shouldEnable) usesEscape:\(anyShortcutUsesEscape) sessionActive:\(SwitcherSession.isActive)" }
        }
    }

    static func addEventHandlers() {
        addLocalMonitorForKeyDownAndKeyUp()
        addCgEventTap()
    }

    private static func unregisterHotKeyIfNeeded(_ controlId: String, _ shortcut: Shortcut) {
        guard shortcut.keyCode != .none, let ref = eventHotKeyRefs[controlId] else { return }
        let key = shortcut.carbonKeyCode
        let mods = shortcut.carbonModifierFlags
        let status = UnregisterEventHotKey(ref)
        if status == noErr {
            Logger.debug { "unregistered \(controlId) keyCode:\(key) modifiers:\(mods)" }
        } else {
            Logger.error { "UnregisterEventHotKey failed for \(controlId) keyCode:\(key) modifiers:\(mods) status:\(status)" }
        }
        eventHotKeyRefs[controlId] = nil
    }

    private static func registerHotKeyIfNeeded(_ controlId: String, _ shortcut: Shortcut) {
        guard !StartupRecovery.isRecovering, shortcut.keyCode != .none,
              let id = KeyboardEventsTestable.globalShortcutsIds[controlId] else { return }
        let hotkeyId = EventHotKeyID(signature: signature, id: UInt32(id))
        let key = shortcut.carbonKeyCode
        let mods = shortcut.carbonModifierFlags
        let options = UInt32(kEventHotKeyNoOptions)
        // A second registration would orphan the first ref, which could then never be unregistered.
        if let stale = eventHotKeyRefs.removeValue(forKey: controlId) ?? nil { UnregisterEventHotKey(stale) }
        var shortcutsReference: EventHotKeyRef?
        let status = RegisterEventHotKey(key, mods, hotkeyId, shortcutEventTarget, options, &shortcutsReference)
        if status == noErr {
            Logger.debug { "registered \(controlId) keyCode:\(key) modifiers:\(mods)" }
        } else {
            Logger.error { "RegisterEventHotKey failed for \(controlId) keyCode:\(key) modifiers:\(mods) status:\(status)" }
        }
        eventHotKeyRefs[controlId] = shortcutsReference
    }

    private static func addLocalMonitorForKeyDownAndKeyUp() {
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { (event: NSEvent) in
            if DismissalInput.discard(event) { return nil }
            let keyCode = event.type == .keyDown ? UInt32(event.keyCode) : nil
            let isARepeat = event.type == .keyDown ? event.isARepeat : false
            let shouldAbsorbEvent = handleKeyboardEvent(nil, nil, keyCode, event.modifierFlags, isARepeat)
            // A key can settle a delayed hold release and close the switcher before this monitor returns it.
            if DismissalInput.discard(event) { return nil }
            return shouldAbsorbEvent ? nil : event
        }
    }

    private static func addCgEventTap() {
        // CGEvent tap creation returns nil without Accessibility permission.
        // SecureInput does not block `.flagsChanged` on either cgSession or cghid taps; `.keyDown` is
        // filtered out at the system level for both.
        eventTap = CGEvent.createRequiredTap(control: "keyboard", tap: .cgSessionEventTap,
            options: .listenOnly,
            eventsOfInterest: [CGEventType.flagsChanged, .keyDown]
                .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) },
            callback: inputEventHandler, runLoop: BackgroundWork.inputEventsThread.runLoop)
        guard eventTap != nil else { return }
        escapeEventTap = CGEvent.createInputTap(tap: .cghidEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            callback: escapeEventHandler)
        guard let escapeEventTap else { StartupRecovery.failed("escape"); return }
        // `tapCreate` returns the tap enabled. Disabled before its source is attached, so it never sees a
        // keystroke outside a session (#5766).
        CGEvent.tapEnable(tap: escapeEventTap, enable: false)
        CFRunLoopAddSource(BackgroundWork.inputEventsThread.runLoop, CFMachPortCreateRunLoopSource(nil, escapeEventTap, 0), .commonModes)
        updateEscapeAbsorptionTap()
    }

    private static func addGlobalHandlerIfNeeded(_ shortcut: Shortcut) {
        guard shortcut.keyCode != .none else { return }
        if hotKeyPressedEventHandler == nil {
            var eventTypes = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed))]
            InstallEventHandler(shortcutEventTarget, { (_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let globalId = Int(id.id)
                handleKeyboardEvent(globalId, .down, nil, nil, false, KeyboardEvents.claimRecordedRelease(globalId))
                return noErr
            }, eventTypes.count, &eventTypes, nil, &hotKeyPressedEventHandler)
        }
        if hotKeyReleasedEventHandler == nil {
            var eventTypes = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyReleased))]
            InstallEventHandler(shortcutEventTarget, { (_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                handleKeyboardEvent(Int(id.id), .up, nil, nil, false)
                return noErr
            }, eventTypes.count, &eventTypes, nil, &hotKeyReleasedEventHandler)
        }
    }

    private static func removeHandlerIfNeeded() {
        let globalShortcuts = ControlsTab.shortcuts.values.filter { $0.scope == .global }
        if let hotKeyPressedEventHandler_ = hotKeyPressedEventHandler, let hotKeyReleasedEventHandler_ = hotKeyReleasedEventHandler,
           (globalShortcuts.allSatisfy { $0.shortcut.keyCode == .none }) {
            RemoveEventHandler(hotKeyPressedEventHandler_)
            hotKeyPressedEventHandler = nil
            RemoveEventHandler(hotKeyReleasedEventHandler_)
            hotKeyReleasedEventHandler = nil
        }
    }
}

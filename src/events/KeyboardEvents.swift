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
    /// Game Overlay (#5585). Created DISABLED; enabled only while a switcher session is open and a
    /// shortcut binds Esc (`updateEscapeAbsorptionTap`). An active HID keyDown tap in the path of normal
    /// typing breaks third-party IMEs like Vietnamese EVKey (#5766).
    private static var escapeEventTap: CFMachPort?
    // periphery:ignore - holds the monitor token so the handler stays installed
    private static var localEventMonitor: Any?

    /// Set by `ControlsTab` when the configured shortcuts change. When true and `SwitcherSession.isActive`,
    /// our `escapeEventTap` absorbs Esc keyDowns and routes them through the matcher. Issue #5585:
    /// this is the only path that beats macOS 26 Game Overlay's hook on `⌘⎋`. Also gates whether
    /// `escapeEventTap` is enabled at all (see `updateEscapeAbsorptionTap`).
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
            // cghid is the earliest tap point; absorbing here preempts macOS 26 Game Overlay's hook on `⌘⎋`.
            if cgEvent.getIntegerValueField(.keyboardEventKeycode) != Int64(kVK_Escape) ||
                !anyShortcutUsesEscape || !SwitcherSession.isActive {
                return Unmanaged.passUnretained(cgEvent)
            }
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(cgEvent.flags.rawValue))
            let isARepeat = cgEvent.getIntegerValueField(.keyboardEventAutorepeat) != 0
            DispatchQueue.main.async {
                handleKeyboardEvent(nil, nil, UInt32(kVK_Escape), modifiers, isARepeat, nil)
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
    /// stall is claimed before its key-down is forgotten.
    private static func forgetIfNeverReported(_ keySequence: UInt64) {
        DispatchQueue.main.async {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { ModifierReleaseLog.forgetUnreported(keySequence) }
        }
    }

    static func addGlobalShortcut(_ controlId: String, _ shortcut: Shortcut) {
        addGlobalHandlerIfNeeded(shortcut)
        registerHotKeyIfNeeded(controlId, shortcut)
        ModifierReleaseLog.setSwitchingChord(switchingChord())
    }

    private static func claimRecordedRelease(_ globalId: Int) -> Bool {
        guard let controlId = KeyboardEventsTestable.globalShortcutsIds.first(where: { $0.value == globalId })?.key,
              controlId == "nextWindowShortcut", let control = ControlsTab.shortcuts[controlId],
              let hold = ControlsTab.shortcuts["holdShortcut"]
        else { return false }
        return ModifierReleaseLog.claimRelease(after: chord(control),
                                               holdModifiers: hold.shortcut.carbonModifierFlags)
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
        if shouldDisable != globalShortcutsAreDisabled {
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
    }

    static func reEnableTapIfNeeded() {
        if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            ModifierReleaseLog.reset()
            Logger.warning { "input tap was disabled; re-enabled" }
        }
        // `updateEscapeAbsorptionTap` covers the Esc tap: it compares `tapIsEnabled` against what it
        // wants, so a tap macOS disabled while the switcher is open is re-enabled by that comparison.
        updateEscapeAbsorptionTap()
    }

    /// Enables `escapeEventTap` only while it can do something useful: a switcher session is open AND
    /// a shortcut binds Esc (#5766, see `escapeEventTap`). Idempotent; safe from any thread; a no-op before
    /// the tap exists (e.g. unit tests that set `SwitcherSession.current` directly).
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
        if shortcut.keyCode != .none {
            let key = shortcut.carbonKeyCode
            let mods = shortcut.carbonModifierFlags
            if let ref = eventHotKeyRefs[controlId] {
                let status = UnregisterEventHotKey(ref)
                if status == noErr {
                    Logger.debug { "unregistered \(controlId) keyCode:\(key) modifiers:\(mods)" }
                } else {
                    Logger.error { "UnregisterEventHotKey failed for \(controlId) keyCode:\(key) modifiers:\(mods) status:\(status)" }
                }
                eventHotKeyRefs[controlId] = nil
            }
        }
    }

    private static func registerHotKeyIfNeeded(_ controlId: String, _ shortcut: Shortcut) {
        guard !StartupRecovery.isRecovering else { return }
        if shortcut.keyCode != .none {
            guard let id = KeyboardEventsTestable.globalShortcutsIds[controlId] else { return }
            let hotkeyId = EventHotKeyID(signature: signature, id: UInt32(id))
            let key = shortcut.carbonKeyCode
            let mods = shortcut.carbonModifierFlags
            let options = UInt32(kEventHotKeyNoOptions)
            var shortcutsReference: EventHotKeyRef?
            let status = RegisterEventHotKey(key, mods, hotkeyId, shortcutEventTarget, options, &shortcutsReference)
            if status == noErr {
                Logger.debug { "registered \(controlId) keyCode:\(key) modifiers:\(mods)" }
            } else {
                Logger.error { "RegisterEventHotKey failed for \(controlId) keyCode:\(key) modifiers:\(mods) status:\(status)" }
            }
            eventHotKeyRefs[controlId] = shortcutsReference
        }
    }

    private static func addLocalMonitorForKeyDownAndKeyUp() {
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { (event: NSEvent) in
            if DismissalInput.discard(event) { return nil }
            let keyCode = event.type == .keyDown ? UInt32(event.keyCode) : nil
            let isARepeat = event.type == .keyDown ? event.isARepeat : false
            let shouldAbsorbEvent = handleKeyboardEvent(nil, nil, keyCode, event.modifierFlags, isARepeat, event)
            // A key can settle a delayed hold release and close the switcher before this monitor returns it.
            if DismissalInput.discard(event) { return nil }
            return shouldAbsorbEvent ? nil : event
        }
    }

    private static func addCgEventTap() {
        // CGEvent tap creation returns nil without Accessibility permission.
        // SecureInput does not block `.flagsChanged` on either cgSession or cghid taps; `.keyDown` is
        // filtered out at the system level for both.
        eventTap = CGEvent.createInputTap(tap: .cgSessionEventTap,
            options: .listenOnly,
            eventsOfInterest: [CGEventType.flagsChanged, .keyDown]
                .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) },
            callback: inputEventHandler)
        guard let eventTap else { StartupRecovery.failed("keyboard"); return }
        addToKeyboardRunLoop(eventTap)
        escapeEventTap = CGEvent.createInputTap(tap: .cghidEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            callback: escapeEventHandler)
        guard let escapeEventTap else { StartupRecovery.failed("escape"); return }
        CGEvent.tapEnable(tap: escapeEventTap, enable: false)
        addToKeyboardRunLoop(escapeEventTap)
        updateEscapeAbsorptionTap()
    }

    private static func addToKeyboardRunLoop(_ tap: CFMachPort) {
        let runLoopSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(BackgroundWork.inputEventsThread.runLoop, runLoopSource, .commonModes)
    }

    private static func addGlobalHandlerIfNeeded(_ shortcut: Shortcut) {
        if shortcut.keyCode != .none && hotKeyPressedEventHandler == nil {
            var eventTypes = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed))]
            InstallEventHandler(shortcutEventTarget, { (_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let globalId = Int(id.id)
                handleKeyboardEvent(globalId, .down, nil, nil, false, nil,
                                    KeyboardEvents.claimRecordedRelease(globalId))
                return noErr
            }, eventTypes.count, &eventTypes, nil, &hotKeyPressedEventHandler)
        }
        if shortcut.keyCode != .none && hotKeyReleasedEventHandler == nil {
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

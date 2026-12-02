import Cocoa
import Carbon.HIToolbox.Events
import ShortcutRecorder

/// Coordinator for the Controls section: the switcher shortcut's trigger, filtering and ordering
/// settings as three tables, plus the global shortcut-registry logic (`shortcuts` dict,
/// `addShortcut` / `removeShortcutIfExists` / `applyShortcutPreference`) and the arrow/vim helper
/// callbacks consumed by other modules.
class ControlsTab {
    // MARK: - Public runtime state consumed by other modules

    /// Runtime model of all bound shortcuts, keyed by their identifier (`holdShortcut`,
    /// `nextWindowShortcut`, `closeWindowShortcut`, arrow keys, etc.). Driven by `applyShortcutPreference`.
    /// Read by KeyboardEvents, KeyRepeatTimer, ATShortcut, TilesView, CustomRecorderControl,
    /// and the conflict detectors.
    static var shortcuts = [String: ATShortcut]()

    /// UI lookup: for any recorder currently displayed in Settings, its (control, label string).
    /// Populated by `LabelAndControl.makeLabelWithRecorder`.
    static var shortcutControls = [String: (CustomRecorderControl, String)]()

    static var arrowKeysCheckbox: NSSwitch!
    static var vimKeysCheckbox: NSSwitch!

    static var shortcutsWhenActiveSheet: ShortcutsWhenActiveSheet!
    static var additionalControlsSheet: AdditionalControlsSheet!

    static let triggerLabel = NSLocalizedString("Trigger", comment: "")
    private static let holdLabel = NSLocalizedString("Hold", comment: "")
    private static let andPressLabel = NSLocalizedString("and press", comment: "")
    private static let selectNextLabel = NSLocalizedString("Select next window", comment: "")
    private static let staticManagedShortcutPreferences = [
        "focusWindowShortcut", "previousWindowShortcut", "cancelShortcut",
        "closeWindowShortcut", "minDeminWindowShortcut", "toggleFullscreenWindowShortcut", "quitAppShortcut", "hideShowAppShortcut",
    ]
    /// Canonical id → localized label for the always-active ("when active") shortcuts. Single source
    /// of truth: `ShortcutsWhenActiveSheet` reads its row titles from here, and `conflictLabel(_:)`
    /// uses it to name a conflicting shortcut without needing its (possibly-unbuilt) sheet control.
    static let staticShortcutLabels = [
        "focusWindowShortcut": NSLocalizedString("Focus selected window", comment: ""),
        "previousWindowShortcut": NSLocalizedString("Select previous window", comment: ""),
        "cancelShortcut": NSLocalizedString("Cancel", comment: ""),
        "closeWindowShortcut": NSLocalizedString("Close window", comment: ""),
        "minDeminWindowShortcut": NSLocalizedString("Minimize/Deminimize window", comment: ""),
        "toggleFullscreenWindowShortcut": NSLocalizedString("Fullscreen/Defullscreen window", comment: ""),
        "quitAppShortcut": NSLocalizedString("Quit app", comment: ""),
        "hideShowAppShortcut": NSLocalizedString("Hide/Show app", comment: ""),
    ]
    private static let arrowKeys = ["←", "→", "↑", "↓"]
    private static let arrowKeyCodes: Set<KeyCode> = [.leftArrow, .rightArrow, .upArrow, .downArrow]
    private static let vimKeyActions = [
        "h": "vimCycleLeft",
        "l": "vimCycleRight",
        "k": "vimCycleUp",
        "j": "vimCycleDown",
    ]

    // MARK: - Initialization / teardown

    static func initializePreferencesDependentState() {
        applyShortcutPreference("holdShortcut")
        staticManagedShortcutPreferences.forEach { applyShortcutPreference($0) }
        applyArrowKeysPreferenceWithoutDialogs()
        applyVimKeysPreferenceWithoutDialogs()
    }

    static func initTab() -> NSView {
        let additionalControlsButton = NSButton(title: NSLocalizedString("Additional controls", comment: ""), target: self, action: #selector(showAdditionalControlsSettings))
        let shortcutsButton = NSButton(title: NSLocalizedString("Shortcuts when active", comment: ""), target: self, action: #selector(showShortcutsSettings))
        let tools = StackView([additionalControlsButton, shortcutsButton], .horizontal)
        let view = TableGroupSetView(originalViews: [makeTriggerTable(), makeFilteringTable(), makeOrderingTable()], toolsViews: [tools],
            padding: 0, bottomPadding: 0, othersAlignment: .leading, toolsAlignment: .trailing)
        initializeShortcutRecorderState()
        return view
    }

    static func cleanup() {
        shortcutsWhenActiveSheet = nil
        additionalControlsSheet = nil
        arrowKeysCheckbox = nil
        vimKeysCheckbox = nil
        shortcutControls.removeAll()
    }

    // MARK: - Tables

    /// "Hold [⌘] and press [⇥]". The press recorder only accepts the hold's modifiers on top.
    private static func makeTriggerTable() -> TableGroupView {
        let hold = LabelAndControl.makeLabelWithRecorder(holdLabel, "holdShortcut", Preferences.holdShortcut, false, labelPosition: .right)[0]
        let next = LabelAndControl.makeLabelWithRecorder(selectNextLabel, "nextWindowShortcut", Preferences.nextWindowShortcut, labelPosition: .right)[0]
        let stack = NSStackView(views: [LabelAndControl.makeLabel(holdLabel), hold, LabelAndControl.makeLabel(andPressLabel), next])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = TableGroupView.spacing
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: triggerLabel, rightViews: [stack]))
        return table
    }

    private static func makeFilteringTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Filtering", comment: ""), width: SettingsWindow.contentWidth)
        let rows: [(String, String, [MacroPreference])] = [
            (NSLocalizedString("Show windows from applications", comment: ""), "appsToShow", AppsToShowPreference.allCases),
            (NSLocalizedString("Show windows from Spaces", comment: ""), "spacesToShow", SpacesToShowPreference.allCases),
            (NSLocalizedString("Show windows from screens", comment: ""), "screensToShow", ScreensToShowPreference.allCases),
            (NSLocalizedString("Show minimized windows", comment: ""), "showMinimizedWindows", ShowHowPreference.allCases),
            (NSLocalizedString("Show hidden windows", comment: ""), "showHiddenWindows", ShowHowPreference.allCases),
            (NSLocalizedString("Show fullscreen windows", comment: ""), "showFullscreenWindows", ShowHowPreference.allCases.filter { $0 != .showAtTheEnd }),
            (NSLocalizedString("Show apps with no open window", comment: ""), "showWindowlessApps", ShowHowPreference.allCases),
        ]
        rows.forEach { table.addRow(TableGroupView.Row(leftTitle: $0.0, rightViews: [LabelAndControl.makeDropdown($0.1, $0.2)])) }
        return table
    }

    private static func makeOrderingTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Ordering & Grouping", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Group apps", comment: ""),
            rightViews: [LabelAndControl.makeDropdown("showAppsOrWindows", GroupAppsPreference.allCases)]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Group tabs", comment: ""),
            rightViews: [LabelAndControl.makeDropdown("showTabsAsWindows", GroupTabsPreference.allCases)]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Order windows by", comment: ""),
            rightViews: [LabelAndControl.makeDropdown("windowOrder", WindowOrderPreference.allCases)]))
        return table
    }

    // MARK: - Preference-change routing

    static func preferenceChanged(_ key: String) {
        switch key {
        case "holdShortcut", "nextWindowShortcut":
            if let control = shortcutControls[key]?.0, control.objectValue != Preferences.shortcut(key) {
                control.objectValue = Preferences.shortcut(key)
            }
            applyShortcutPreference(key)
        case let k where staticManagedShortcutPreferences.contains(k):
            applyShortcutPreference(k)
        case "arrowKeysEnabled" where arrowKeysCheckbox == nil:
            applyArrowKeysPreferenceWithoutDialogs()
        case "vimKeysEnabled" where vimKeysCheckbox == nil:
            applyVimKeysPreferenceWithoutDialogs()
        default:
            break
        }
    }

    static func inputSourceChanged() {
        refreshShortcutControlsDisplay()
    }

    // MARK: - Shortcut registry (global keyboard binding)

    @objc static func showShortcutsSettings() {
        if shortcutsWhenActiveSheet == nil { shortcutsWhenActiveSheet = ShortcutsWhenActiveSheet() }
        SettingsWindow.shared.beginSheet(shortcutsWhenActiveSheet)
    }

    @objc static func showAdditionalControlsSettings() {
        if additionalControlsSheet == nil { additionalControlsSheet = AdditionalControlsSheet() }
        SettingsWindow.shared.beginSheet(additionalControlsSheet)
    }

    private static func addShortcut(_ triggerPhase: ShortcutTriggerPhase, _ scope: ShortcutScope, _ shortcut: Shortcut, _ controlId: String) {
        let atShortcut = ATShortcut(shortcut, controlId, scope, triggerPhase)
        removeShortcutIfExists(controlId)
        shortcuts[controlId] = atShortcut
        if scope == .global {
            KeyboardEvents.addGlobalShortcut(controlId, atShortcut.shortcut)
            ControlsTab.toggleNativeCommandTabIfNeeded()
        }
        recomputeEscapeAbsorption()
    }

    /// Issue #5585. The shared cghidEventTap absorbs Esc keyDown only when a configured shortcut
    /// binds Escape; otherwise Esc passes through to the active app unchanged.
    static func recomputeEscapeAbsorption() {
        KeyboardEvents.anyShortcutUsesEscape = shortcuts.values.contains { $0.shortcut.carbonKeyCode == kVK_Escape }
        KeyboardEvents.updateEscapeAbsorptionTap()
    }

    /// Thin adapter over `NativeHotkeyResolver.resolve` — builds the snapshot inputs from the live
    /// shortcut registry and applies the resolver's verdict via the symbolic-hotkey API. See
    /// `NativeHotkeyResolverSpecs.md` for the kernel's invariants and #5653's root cause.
    static func toggleNativeCommandTabIfNeeded() {
        let snapshots = shortcuts.values.map { ShortcutSnapshot(modifiers: $0.shortcut.carbonModifierFlags, keyCode: $0.shortcut.carbonKeyCode) }
        let holdShortcutModifiers = [shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags].compactMap { $0 }
        let result = NativeHotkeyResolver.resolve(shortcuts: snapshots, holdShortcutModifiers: holdShortcutModifiers)
        setNativeCommandTabEnabled(false, Array(result.disable))
        setNativeCommandTabEnabled(true, Array(result.enable))
    }

    @objc static func shortcutChangedCallback(_ sender: NSControl) {
        let controlId = sender.identifier!.rawValue
        if controlId == "holdShortcut" {
            guard let shortcut = Preferences.shortcut(controlId) else {
                removeShortcutIfExists(controlId)
                return
            }
            addShortcut(.up, .global, shortcut, controlId)
            if let nextWindowShortcut = shortcutControls["nextWindowShortcut"]?.0 {
                nextWindowShortcut.restrictModifiers([(sender as! CustomRecorderControl).objectValue!.modifierFlags])
                shortcutChangedCallback(nextWindowShortcut)
            }
        } else {
            let newShortcut = combineHoldAndNextWindow(controlId, sender)
            if newShortcut == nil {
                removeShortcutIfExists(controlId)
                restrictModifiersOfHoldShortcut(controlId, [])
                (sender as! CustomRecorderControl).objectValue = nil
            } else {
                addShortcut(.down, controlId == "nextWindowShortcut" ? .global : .local, newShortcut!, controlId)
                restrictModifiersOfHoldShortcut(controlId, [(sender as! CustomRecorderControl).objectValue!.modifierFlags])
            }
        }
    }

    private static func restrictModifiersOfHoldShortcut(_ controlId: String, _ modifiers: NSEvent.ModifierFlags) {
        if controlId == "nextWindowShortcut", let holdShortcut = shortcutControls["holdShortcut"]?.0 {
            holdShortcut.restrictModifiers(modifiers)
        }
    }

    static func combineHoldAndNextWindow(_ controlId: String, _ sender: NSControl) -> Shortcut? {
        guard let baseShortcut = (sender as! RecorderControl).objectValue else { return nil }
        if controlId == "nextWindowShortcut" {
            return combineShortcuts(Preferences.holdShortcut, baseShortcut)
        }
        return baseShortcut
    }

    @objc static func arrowKeysEnabledCallback(_ sender: NSControl) {
        if (sender as! NSSwitch).state == .on {
            if isClearArrowKeysSuccessful() {
                arrowKeys.forEach { addShortcut(.down, .local, Shortcut(keyEquivalent: $0)!, $0) }
            } else {
                (sender as! NSSwitch).state = .off
                Preferences.set("arrowKeysEnabled", "false", false)
            }
        } else {
            arrowKeys.forEach { removeShortcutIfExists($0) }
        }
    }

    private static func isClearArrowKeysSuccessful() -> Bool {
        var conflicts = [String: String]()
        shortcuts.forEach {
            guard arrowKeyCodes.contains($1.shortcut.keyCode) else { return }
            guard !arrowKeys.contains($1.id) else { return }
            if let label = conflictLabel($1.id) {
                conflicts[$1.id] = label
            }
        }
        if !conflicts.isEmpty {
            if SettingsWindow.shared == nil || !shouldClearConflictingShortcuts(conflicts.map { $0.value }, NSLocalizedString("Arrow keys already assigned to other actions:\n%@", comment: "")) {
                return false
            }
            conflicts.forEach { unassignShortcut($0.key) }
        }
        return true
    }

    @objc static func vimKeysEnabledCallback(_ sender: NSControl) {
        if (sender as! NSSwitch).state == .on {
            if isClearVimKeysSuccessful() {
                vimKeyActions.forEach { addShortcut(.down, .local, Shortcut(keyEquivalent: $0)!, $1) }
            } else {
                (sender as! NSSwitch).state = .off
                Preferences.remove("vimKeysEnabled")
            }
        } else {
            vimKeyActions.forEach { removeShortcutIfExists($1) }
        }
    }

    private static func isClearVimKeysSuccessful() -> Bool {
        var conflicts = [String: String]()
        shortcuts.forEach {
            let keymap = $1.shortcut.characters
            if keymap != nil && vimKeyActions.keys.contains(keymap!) {
                let control_id = $1.id
                guard !vimKeyActions.values.contains(control_id) else { return }
                if let label = conflictLabel(control_id) {
                    conflicts[control_id] = label
                }
            }
        }
        if !conflicts.isEmpty {
            if SettingsWindow.shared == nil || !shouldClearConflictingShortcuts(conflicts.map { $0.value }, NSLocalizedString("Vim keys already assigned to other actions:\n%@", comment: "")) {
                return false
            }
            conflicts.forEach { unassignShortcut($0.key) }
        }
        return true
    }

    /// Human-readable label for the action bound to `id`, resolved purely from the model — the id plus
    /// `staticShortcutLabels` — NOT from `shortcutControls`, so the conflict dialog can name a shortcut
    /// whose sheet was never built. Returns nil for ids with no known action.
    static func conflictLabel(_ id: String) -> String? {
        if arrowKeys.contains(id) { return NSLocalizedString("Arrow keys", comment: "") }
        if vimKeyActions.values.contains(id) { return NSLocalizedString("Vim keys", comment: "") }
        if id == "holdShortcut" || id == "nextWindowShortcut" { return triggerLabel }
        return staticShortcutLabels[id]
    }

    /// Clear the shortcut bound to `id` and let the normal preference-change pipeline reconcile the
    /// registry and UI. Used by the conflict dialog's "Unassign existing shortcut and continue" for a
    /// shortcut that may not be on screen, so it goes through `Preferences` (cached UserDefaults)
    /// rather than mutating a live recorder. If that recorder happens to be displayed, sync it too.
    ///
    /// The Trigger's hold can't stand alone, so "unassign" clears the "and press" (nextWindowShortcut)
    /// part — e.g. ⌘+Tab becomes ⌘+(unassigned) — whether the conflict was reported against the hold or
    /// the press.
    static func unassignShortcut(_ id: String) {
        let keyToClear = (id == "holdShortcut" || id == "nextWindowShortcut") ? "nextWindowShortcut" : id
        Preferences.setShortcut(keyToClear, nil)
        shortcutControls[keyToClear]?.0.objectValue = nil
    }

    private static func shouldClearConflictingShortcuts(_ conflicts: [String], _ messageFormat: String) -> Bool {
        let list = conflicts.map { "• " + $0 }.joined(separator: "\n")
        return confirmUnassigningConflict(String(format: messageFormat, nonBreaking(list)))
    }

    /// The prompt both conflict detectors raise: unassign whatever holds the shortcut, or cancel
    /// (Esc). `true` means the user chose to unassign. It is a sheet on `window`, which defaults to Settings.
    static func confirmUnassigningConflict(_ informativeText: String, in window: NSWindow? = SettingsWindow.shared) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("Conflicting shortcut", comment: "")
        alert.informativeText = informativeText
        alert.addButton(withTitle: NSLocalizedString("Unassign existing shortcut and continue", comment: "")).setAccessibilityFocused(true)
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "")).keyEquivalent = "\u{1b}"
        return alert.runAttached(to: window) == .alertFirstButtonReturn
    }

    /// An action's name must not be split across lines by the alert's own wrapping.
    static func nonBreaking(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    private static func removeShortcutIfExists(_ controlId: String) {
        if let atShortcut = shortcuts[controlId] {
            if atShortcut.scope == .global {
                KeyboardEvents.removeGlobalShortcut(controlId, atShortcut.shortcut)
            }
            shortcuts.removeValue(forKey: controlId)
            if atShortcut.scope == .global {
                ControlsTab.toggleNativeCommandTabIfNeeded()
            }
            recomputeEscapeAbsorption()
        }
    }

    private static func applyShortcutPreference(_ controlId: String) {
        if controlId == "holdShortcut" {
            applyHoldShortcutPreference()
            applyShortcutPreference("nextWindowShortcut")
            return
        }
        guard let shortcut = combinedShortcut(controlId) else {
            removeShortcutIfExists(controlId)
            restrictModifiersOfHoldShortcut(controlId, [])
            return
        }
        addShortcut(.down, controlId == "nextWindowShortcut" ? .global : .local, shortcut, controlId)
        restrictModifiersOfHoldShortcut(controlId, [shortcut.modifierFlags])
    }

    private static func applyHoldShortcutPreference() {
        guard let shortcut = Preferences.holdShortcut else {
            removeShortcutIfExists("holdShortcut")
            return
        }
        addShortcut(.up, .global, shortcut, "holdShortcut")
    }

    private static func combinedShortcut(_ controlId: String) -> Shortcut? {
        guard let baseShortcut = Preferences.shortcut(controlId) else { return nil }
        if controlId == "nextWindowShortcut" {
            return combineShortcuts(Preferences.holdShortcut, baseShortcut)
        }
        return baseShortcut
    }

    private static func combineShortcuts(_ holdShortcut: Shortcut?, _ baseShortcut: Shortcut) -> Shortcut {
        guard let holdShortcut else { return baseShortcut }
        return Shortcut(code: baseShortcut.keyCode, modifierFlags: [holdShortcut.modifierFlags, baseShortcut.modifierFlags], characters: baseShortcut.characters, charactersIgnoringModifiers: baseShortcut.charactersIgnoringModifiers)
    }

    private static func applyArrowKeysPreferenceWithoutDialogs() {
        guard Preferences.arrowKeysEnabled else {
            arrowKeys.forEach { removeShortcutIfExists($0) }
            return
        }
        if hasArrowKeysConflictWithoutUi() {
            arrowKeys.forEach { removeShortcutIfExists($0) }
            Preferences.set("arrowKeysEnabled", "false", false)
            return
        }
        arrowKeys.forEach { addShortcut(.down, .local, Shortcut(keyEquivalent: $0)!, $0) }
    }

    private static func hasArrowKeysConflictWithoutUi() -> Bool {
        return shortcuts.values.contains {
            guard arrowKeyCodes.contains($0.shortcut.keyCode) else { return false }
            return !arrowKeys.contains($0.id)
        }
    }

    private static func applyVimKeysPreferenceWithoutDialogs() {
        guard Preferences.vimKeysEnabled else {
            vimKeyActions.forEach { removeShortcutIfExists($1) }
            return
        }
        if hasVimKeysConflictWithoutUi() {
            vimKeyActions.forEach { removeShortcutIfExists($1) }
            Preferences.set("vimKeysEnabled", "false", false)
            return
        }
        vimKeyActions.forEach { addShortcut(.down, .local, Shortcut(keyEquivalent: $0)!, $1) }
    }

    private static func hasVimKeysConflictWithoutUi() -> Bool {
        return shortcuts.values.contains {
            if let key = $0.shortcut.characters, vimKeyActions.keys.contains(key) {
                return !vimKeyActions.values.contains($0.id)
            }
            return false
        }
    }

    // MARK: - Recorder lifecycle

    /// Both Trigger recorders exist only once the table is built; replaying their callbacks then applies
    /// the cross-restriction (the press accepts the hold's modifiers) in both directions.
    private static func initializeShortcutRecorderState() {
        ["holdShortcut", "nextWindowShortcut"].forEach { controlId in
            guard let control = shortcutControls[controlId]?.0 else { return }
            control.objectValue = Preferences.shortcut(controlId)
            shortcutChangedCallback(control)
        }
    }

    private static func refreshShortcutControlsDisplay() {
        shortcutControls.values.forEach {
            $0.0.needsDisplay = true
            $0.0.invalidateIntrinsicContentSize()
        }
    }
}


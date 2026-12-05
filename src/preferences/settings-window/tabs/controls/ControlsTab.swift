import Cocoa
import Carbon.HIToolbox.Events
import ShortcutRecorder

/// Coordinator for the Controls section: the switcher shortcut's trigger, filtering and ordering
/// settings as three tables, plus the global shortcut-registry logic (`shortcuts` dict,
/// `addShortcut` / `removeShortcutIfExists` / `applyShortcutPreference`). The arrow keys are always
/// registered while the switcher is open.
class ControlsTab {
    // MARK: - Public runtime state consumed by other modules

    /// Runtime model of all bound shortcuts, keyed by their identifier (`holdShortcut`,
    /// `nextWindowShortcut`, `closeWindowShortcut`, arrow keys, etc.). Driven by `applyShortcutPreference`.
    static var shortcuts = [String: ATShortcut]()

    /// The recorders built in Settings, by their shortcut id. Populated by `LabelAndControl.makeRecorder`.
    static var shortcutControls = [String: CustomRecorderControl]()

    static var shortcutsWhenActiveSheet: ShortcutsWhenActiveSheet!

    private static let triggerLabel = NSLocalizedString("Trigger", comment: "")
    private static let holdLabel = NSLocalizedString("Hold", comment: "")
    private static let andPressLabel = NSLocalizedString("and press", comment: "")
    /// The always-active ("when active") shortcuts with their labels, in the order `ShortcutsWhenActiveSheet` lists
    /// them. `conflictLabel(_:)` names a conflicting one from here, without needing its (possibly unbuilt) sheet.
    static let staticShortcuts: [(id: String, label: String)] = [
        ("focusWindowShortcut", NSLocalizedString("Focus selected window", comment: "")),
        ("cancelShortcut", NSLocalizedString("Cancel", comment: "")),
        ("closeWindowShortcut", NSLocalizedString("Close window", comment: "")),
        ("minDeminWindowShortcut", NSLocalizedString("Minimize/Deminimize window", comment: "")),
        ("toggleFullscreenWindowShortcut", NSLocalizedString("Fullscreen/Defullscreen window", comment: "")),
        ("hideShowAppShortcut", NSLocalizedString("Hide/Show app", comment: "")),
    ]
    private static let staticManagedShortcutPreferences = staticShortcuts.map { $0.id }
    private static let arrowKeys = ["←", "→", "↑", "↓"]
    private static let arrowKeyCodes: Set<KeyCode> = [.leftArrow, .rightArrow, .upArrow, .downArrow]

    // MARK: - Initialization / teardown

    static func initializePreferencesDependentState() {
        applyShortcutPreference("holdShortcut")
        staticManagedShortcutPreferences.forEach { applyShortcutPreference($0) }
        registerArrowKeys()
    }

    static func initTab() -> NSView {
        let shortcutsButton = NSButton(title: NSLocalizedString("Shortcuts when active", comment: ""), target: self, action: #selector(showShortcutsSettings))
        let view = TableGroupSetView(originalViews: [makeTriggerTable(), makeFilteringTable(), makeOrderingTable()], toolsViews: [shortcutsButton],
            padding: 0, bottomPadding: 0, othersAlignment: .leading, toolsAlignment: .trailing)
        initializeShortcutRecorderState()
        return view
    }

    static func cleanup() {
        shortcutsWhenActiveSheet = nil
        shortcutControls.removeAll()
    }

    // MARK: - Tables

    /// "Hold [⌘] and press [⇥]". The press recorder only accepts the hold's modifiers on top.
    private static func makeTriggerTable() -> TableGroupView {
        let hold = LabelAndControl.makeRecorder("holdShortcut", Preferences.holdShortcut, false)
        let next = LabelAndControl.makeRecorder("nextWindowShortcut", Preferences.nextWindowShortcut)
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
            (NSLocalizedString("Show fullscreen windows", comment: ""), "showFullscreenWindows", Preferences.showFullscreenWindowsChoices),
            (NSLocalizedString("Show apps with no open window", comment: ""), "showWindowlessApps", ShowHowPreference.allCases),
        ]
        rows.forEach { table.addRow(TableGroupView.Row(leftTitle: $0.0, rightViews: [LabelAndControl.makeDropdown($0.1, $0.2)])) }
        return table
    }

    private static func makeOrderingTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Ordering & Grouping", comment: ""), width: SettingsWindow.contentWidth)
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
            if let control = shortcutControls[key], control.objectValue != Preferences.shortcut(key) {
                control.objectValue = Preferences.shortcut(key)
            }
            applyShortcutPreference(key)
        case let k where staticManagedShortcutPreferences.contains(k):
            applyShortcutPreference(k)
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

    /// Re-applying an unchanged shortcut (opening the Controls tab replays every recorder) keeps its registration:
    /// removing it first would re-enable native ⌘⇥ for a moment and repeat the Carbon and WindowServer calls.
    private static func addShortcut(_ triggerPhase: ShortcutTriggerPhase, _ scope: ShortcutScope, _ shortcut: Shortcut, _ controlId: String) {
        if let old = shortcuts[controlId], old.scope == scope, old.triggerPhase == triggerPhase,
           old.shortcut.carbonKeyCode == shortcut.carbonKeyCode, old.shortcut.carbonModifierFlags == shortcut.carbonModifierFlags { return }
        let atShortcut = ATShortcut(shortcut, controlId, scope, triggerPhase)
        removeShortcutIfExists(controlId)
        shortcuts[controlId] = atShortcut
        if scope == .global {
            KeyboardEvents.addGlobalShortcut(controlId, atShortcut.shortcut)
            toggleNativeCommandTabIfNeeded()
        }
        recomputeEscapeAbsorption()
    }

    /// Issue #5585. The shared cghidEventTap absorbs Esc keyDown only when a configured shortcut
    /// binds Escape; otherwise Esc passes through to the active app unchanged.
    private static func recomputeEscapeAbsorption() {
        KeyboardEvents.anyShortcutUsesEscape = shortcuts.values.contains { $0.shortcut.carbonKeyCode == kVK_Escape }
        KeyboardEvents.updateEscapeAbsorptionTap()
    }

    /// Thin adapter over `NativeHotkeyResolver.resolve` — builds the snapshot inputs from the live
    /// shortcut registry and applies the resolver's verdict via the symbolic-hotkey API. Only global shortcuts
    /// count; `NativeHotkeyResolverSpecs.md` says why, and #5653's root cause.
    private static func toggleNativeCommandTabIfNeeded() {
        let snapshots = shortcuts.values.filter { $0.scope == .global }.map { ShortcutSnapshot(modifiers: $0.shortcut.carbonModifierFlags, keyCode: $0.shortcut.carbonKeyCode) }
        let result = NativeHotkeyResolver.resolve(shortcuts: snapshots, holdShortcutModifiers: shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags)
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
            if let nextWindowShortcut = shortcutControls["nextWindowShortcut"] {
                nextWindowShortcut.restrictModifiers([(sender as! CustomRecorderControl).objectValue!.modifierFlags])
                shortcutChangedCallback(nextWindowShortcut)
            }
        } else {
            guard let baseShortcut = (sender as! RecorderControl).objectValue else {
                removeShortcutIfExists(controlId)
                restrictModifiersOfHoldShortcut(controlId, [])
                return
            }
            addShortcut(.down, controlId == "nextWindowShortcut" ? .global : .local, combine(controlId, baseShortcut), controlId)
            restrictModifiersOfHoldShortcut(controlId, [baseShortcut.modifierFlags])
        }
    }

    private static func restrictModifiersOfHoldShortcut(_ controlId: String, _ modifiers: NSEvent.ModifierFlags) {
        if controlId == "nextWindowShortcut", let holdShortcut = shortcutControls["holdShortcut"] {
            holdShortcut.restrictModifiers(modifiers)
        }
    }

    /// Human-readable label for the action bound to `id`, resolved purely from the model — the id plus
    /// `staticShortcuts` — NOT from `shortcutControls`, so the conflict dialog can name a shortcut
    /// whose sheet was never built. Returns nil for ids with no known action.
    static func conflictLabel(_ id: String) -> String? {
        if id == "holdShortcut" || id == "nextWindowShortcut" { return triggerLabel }
        return staticShortcuts.first { $0.id == id }?.label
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
        shortcutControls[keyToClear]?.objectValue = nil
    }

    /// The prompt a conflicting recording raises: unassign whatever holds the shortcut, or cancel
    /// (Esc). `true` means the user chose to unassign. It is a sheet on `window`.
    static func confirmUnassigningConflict(_ informativeText: String, in window: NSWindow?) -> Bool {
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
                toggleNativeCommandTabIfNeeded()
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
        Preferences.shortcut(controlId).map { combine(controlId, $0) }
    }

    /// The press is registered with the hold's modifiers added; every other shortcut as recorded.
    private static func combine(_ controlId: String, _ baseShortcut: Shortcut) -> Shortcut {
        controlId == "nextWindowShortcut" ? combineShortcuts(Preferences.holdShortcut, baseShortcut) : baseShortcut
    }

    private static func combineShortcuts(_ holdShortcut: Shortcut?, _ baseShortcut: Shortcut) -> Shortcut {
        guard let holdShortcut else { return baseShortcut }
        return Shortcut(code: baseShortcut.keyCode, modifierFlags: [holdShortcut.modifierFlags, baseShortcut.modifierFlags], characters: baseShortcut.characters, charactersIgnoringModifiers: baseShortcut.charactersIgnoringModifiers)
    }

    /// The arrows always move the selection. A saved arrow shortcut that fires on the same press would run
    /// alongside them (every matching shortcut runs), so it is unassigned; one with its own modifiers, like ⇧←, stays.
    private static func registerArrowKeys() {
        let hold = shortcuts["holdShortcut"]?.shortcut.carbonModifierFlags.cleaned() ?? 0
        shortcuts.values.filter {
            arrowKeyCodes.contains($0.shortcut.keyCode) && !arrowKeys.contains($0.id)
                && ShortcutModifierResolver.firesWithBareArrow(shortcutModifiers: $0.shortcut.carbonModifierFlags.cleaned(), holdModifiers: hold)
        }.forEach { unassignShortcut($0.id) }
        arrowKeys.forEach { addShortcut(.down, .local, Shortcut(keyEquivalent: $0)!, $0) }
    }

    // MARK: - Recorder lifecycle

    /// Both Trigger recorders exist only once the table is built; replaying their callbacks then applies
    /// the cross-restriction (the press accepts the hold's modifiers) in both directions.
    private static func initializeShortcutRecorderState() {
        ["holdShortcut", "nextWindowShortcut"].forEach { controlId in
            guard let control = shortcutControls[controlId] else { return }
            control.objectValue = Preferences.shortcut(controlId)
            shortcutChangedCallback(control)
        }
    }

    private static func refreshShortcutControlsDisplay() {
        shortcutControls.values.forEach {
            $0.needsDisplay = true
            $0.invalidateIntrinsicContentSize()
        }
    }
}


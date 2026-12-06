import Cocoa
import ShortcutRecorder

/// The Controls page of Settings: the switcher shortcut's trigger, filtering and ordering settings as three
/// tables, and the shortcut recorders with their conflict dialog. The shortcuts themselves live in
/// `ShortcutRegistry`.
class ControlsPage {
    /// The recorders built in Settings, by their shortcut id. Populated by `PreferenceControls.makeRecorder`.
    static var shortcutControls = [String: CustomRecorderControl]()

    static var shortcutsWhenActiveSheet: ShortcutsWhenActiveSheet!

    private static let triggerLabel = NSLocalizedString("Trigger", comment: "")
    private static let holdLabel = NSLocalizedString("Hold", comment: "")
    private static let andPressLabel = NSLocalizedString("and press", comment: "")

    // MARK: - Initialization / teardown

    static func makePage() -> NSView {
        let shortcutsButton = NSButton(title: NSLocalizedString("Shortcuts in switcher", comment: ""), target: self, action: #selector(showShortcutsSettings))
        let view = TableGroupSetView(originalViews: [makeTriggerTable(), makeFilteringTable(), makeOrderingTable()], toolsViews: [shortcutsButton],
            othersAlignment: .leading)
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
        let hold = PreferenceControls.makeRecorder("holdShortcut", Preferences.holdShortcut, false)
        let next = PreferenceControls.makeRecorder("nextWindowShortcut", Preferences.nextWindowShortcut)
        let stack = NSStackView(views: [PreferenceControls.makeLabel(holdLabel), hold, PreferenceControls.makeLabel(andPressLabel), next])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = TableGroupView.spacing
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: triggerLabel, rightViews: [stack]))
        return table
    }

    private static func makeFilteringTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Filtering", comment: ""), width: SettingsWindow.contentWidth)
        let rows: [(String, String, [ChoicePreference])] = [
            (NSLocalizedString("Show windows from apps", comment: ""), "appsToShow", AppsToShowPreference.allCases),
            (NSLocalizedString("Show windows from Spaces", comment: ""), "spacesToShow", SpacesToShowPreference.allCases),
            (NSLocalizedString("Show windows from screens", comment: ""), "screensToShow", ScreensToShowPreference.allCases),
            (NSLocalizedString("Show minimized windows", comment: ""), "showMinimizedWindows", ShowHowPreference.allCases),
            (NSLocalizedString("Show hidden windows", comment: ""), "showHiddenWindows", ShowHowPreference.allCases),
            (NSLocalizedString("Show fullscreen windows", comment: ""), "showFullscreenWindows", Preferences.showFullscreenWindowsChoices),
            (NSLocalizedString("Show apps with no open window", comment: ""), "showWindowlessApps", ShowHowPreference.allCases),
        ]
        rows.forEach { table.addRow(TableGroupView.Row(leftTitle: $0.0, rightViews: [PreferenceControls.makeDropdown($0.1, $0.2)])) }
        return table
    }

    private static func makeOrderingTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Ordering", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Order windows by", comment: ""),
            rightViews: [PreferenceControls.makeDropdown("switcherOrder", WindowOrderPreference.allCases)]))
        return table
    }

    // MARK: - Preference-change routing

    /// Brings the Trigger's recorders in line with a saved hold or press. The hold recorder refuses the modifiers
    /// the press is registered with.
    static func preferenceChanged(_ key: String) {
        guard key == "holdShortcut" || key == "nextWindowShortcut" else { return }
        if let control = shortcutControls[key], control.objectValue != Preferences.shortcut(key) {
            control.objectValue = Preferences.shortcut(key)
        }
        let press = Preferences.nextWindowShortcut.map { ShortcutRegistry.combine("nextWindowShortcut", $0) }
        restrictModifiersOfHoldShortcut("nextWindowShortcut", press?.modifierFlags ?? [])
    }

    static func inputSourceChanged() {
        shortcutControls.values.forEach {
            $0.needsDisplay = true
            $0.invalidateIntrinsicContentSize()
        }
    }

    // MARK: - Recorders

    @objc static func showShortcutsSettings() {
        if shortcutsWhenActiveSheet == nil { shortcutsWhenActiveSheet = ShortcutsWhenActiveSheet() }
        SettingsWindow.shared.beginSheet(shortcutsWhenActiveSheet)
    }

    @objc static func shortcutChangedCallback(_ sender: NSControl) {
        let controlId = sender.identifier!.rawValue
        if controlId == "holdShortcut" {
            guard let shortcut = Preferences.shortcut(controlId) else {
                ShortcutRegistry.remove(controlId)
                return
            }
            ShortcutRegistry.add(.up, .global, shortcut, controlId)
            if let nextWindowShortcut = shortcutControls["nextWindowShortcut"] {
                nextWindowShortcut.restrictModifiers([(sender as! CustomRecorderControl).objectValue!.modifierFlags])
                shortcutChangedCallback(nextWindowShortcut)
            }
        } else {
            guard let baseShortcut = (sender as! RecorderControl).objectValue else {
                ShortcutRegistry.remove(controlId)
                restrictModifiersOfHoldShortcut(controlId, [])
                return
            }
            ShortcutRegistry.add(.down, controlId == "nextWindowShortcut" ? .global : .local, ShortcutRegistry.combine(controlId, baseShortcut), controlId)
            restrictModifiersOfHoldShortcut(controlId, [baseShortcut.modifierFlags])
        }
    }

    private static func restrictModifiersOfHoldShortcut(_ controlId: String, _ modifiers: NSEvent.ModifierFlags) {
        if controlId == "nextWindowShortcut", let holdShortcut = shortcutControls["holdShortcut"] {
            holdShortcut.restrictModifiers(modifiers)
        }
    }

    /// Both Trigger recorders exist only once the table is built; replaying their callbacks then applies
    /// the cross-restriction (the press accepts the hold's modifiers) in both directions.
    private static func initializeShortcutRecorderState() {
        ["holdShortcut", "nextWindowShortcut"].forEach { controlId in
            guard let control = shortcutControls[controlId] else { return }
            control.objectValue = Preferences.shortcut(controlId)
            shortcutChangedCallback(control)
        }
    }

    // MARK: - Conflict dialog

    /// Human-readable label for the action bound to `id`, resolved purely from the model — the id plus
    /// `ShortcutActions.inSwitcher` — NOT from `shortcutControls`, so the conflict dialog can name a shortcut
    /// whose sheet was never built. Returns nil for ids with no known action.
    static func conflictLabel(_ id: String) -> String? {
        if id == "holdShortcut" || id == "nextWindowShortcut" { return triggerLabel }
        return ShortcutActions.inSwitcher.first { $0.id == id }?.label
    }

    /// The conflict dialog's "Unassign existing shortcut and continue". The shortcut may not be on screen, so it
    /// is cleared in Preferences (`ShortcutRegistry.unassign`) rather than on a live recorder; a recorder that
    /// happens to be displayed is synced too.
    static func unassignShortcut(_ id: String) {
        shortcutControls[ShortcutRegistry.unassign(id)]?.objectValue = nil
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
}


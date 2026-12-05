import Cocoa
import ShortcutRecorder

class CustomRecorderControl: RecorderControl {
    static let allowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    var clearable = true
    /// The preference key this recorder edits. Derived from `identifier` (set in `init`) so it can never
    /// drift out of sync with the key the write path (`controlWasChanged`) and the conflict detector key off.
    var id: String { identifier!.rawValue }

    convenience init(_ shortcut: Shortcut?, _ clearable: Bool, _ id: String) {
        self.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        self.clearable = clearable
        identifier = NSUserInterfaceItemIdentifier(id)
        delegate = self
        allowsEscapeToCancelRecording = false
        allowsDeleteToClearShortcutAndEndRecording = false
        allowsModifierFlagsOnlyShortcut = true
        restrictModifiers([])
        objectValue = shortcut
        // the accent stroke drawn in `drawBackground` marks recording instead
        focusRingType = .none
        addOrUpdateConstraint(widthAnchor, 100)
    }

    /// A rounded field in system colours instead of ShortcutRecorder's Mojave-era bezel images; the accent
    /// colour marks recording, as a focused text field would. Drawn in the alignment rect: the bezel images left
    /// the margin outside it transparent, and the label is centred on it. The view is flipped.
    override func drawBackground(_ aDirtyRect: NSRect) {
        let i = alignmentRectInsets
        let rect = NSRect(x: i.left, y: i.top, width: bounds.width - i.left - i.right, height: bounds.height - i.top - i.bottom)
        let field = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        let fill: NSColor = isRecording ? .controlAccentColor.withAlphaComponent(0.15) : isMainButtonHighlighted ? .tertiaryLabelColor : .quaternaryLabelColor
        fill.setFill()
        field.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        field.lineWidth = isRecording ? 1 : 0.5
        field.stroke()
    }

    override func drawClearButton(_ aDirtyRect: NSRect) {
        if clearable {
            super.drawClearButton(aDirtyRect)
        }
    }

    override func clearAndEndRecording() {
        if clearable {
            super.clearAndEndRecording()
        }
    }

    /// ShortcutRecorder's Delete action calls `clearAndEndRecording` and reports success, which would tell VoiceOver
    /// an unclearable recorder was cleared.
    override func accessibilityPerformDelete() -> Bool {
        clearable && super.accessibilityPerformDelete()
    }

    // macOS 26 (Tahoe) stopped swallowing exceptions thrown during AppKit's constraint-update
    // pass: it now routes them through `+[NSApplication _crashOnException:]`, turning a thrown
    // NSException into a hard SIGTRAP. `RecorderControl`'s `updateActiveConstraints` /
    // `updateLabelConstraints` can throw when the control is laid out before it's in a window
    // (e.g. the `mainRow.fittingSize` snapshot in `TableGroupView.setMainRow` while building the
    // Settings window): the alignment guide's frame isn't resolved yet, so `updateLabelConstraints`
    // can compute a non-finite label width, and `-[NSLayoutConstraint setConstant:]` rejects NaN
    // with an NSException. We catch it here, one frame below AppKit's crash-on-exception wrapper,
    // so the worst case is a momentarily mis-sized label instead of a crash. Both calls still
    // return normally, so `RecorderControl.updateConstraints` reaches its `[super updateConstraints]`
    // and the pass completes (no relayout loop). Seen via applicationShouldHandleReopen building
    // the Settings window's Controls tab (TableGroupView.setMainRow -> the Trigger row).
    override func updateActiveConstraints() {
        ObjCExceptionCatcher.catching { super.updateActiveConstraints() }
    }

    override func updateLabelConstraints() {
        ObjCExceptionCatcher.catching { super.updateLabelConstraints() }
    }

    func restrictModifiers(_ restrictedModifiers: NSEvent.ModifierFlags) {
        set(allowedModifierFlags: CustomRecorderControl.allowedModifiers.subtracting(restrictedModifiers), requiredModifierFlags: [], allowsEmptyModifierFlags: true)
    }

    /// One dialog for one problem of a recording; `true` means the user chose to unassign. The loop around it is
    /// `CustomRecorderControlTestable.acceptAfterUnassigning`.
    private func askToUnassign(_ acceptance: ShortcutAcceptance, _ canUnassign: Bool) -> Bool {
        switch acceptance {
        case .conflictWithExistingShortcut(let s): return canUnassign ? confirmUnassigningConflict(s) : alertArrowKeysAreReserved()
        case .reservedByMacos(let s): return alertReservedShortcut(s, canUnassign)
        default: return false
        }
    }

    private func confirmUnassigningConflict(_ shortcutAlreadyAssigned: String) -> Bool {
        // `conflictLabel` returns nil only for an id with no known action, which can't happen for a
        // real detected conflict.
        let label = ControlsTab.conflictLabel(shortcutAlreadyAssigned) ?? shortcutAlreadyAssigned
        // Always offer to resolve it, including when editing a Hold: unassigning a conflicting Trigger
        // clears its "and press" part (the hold itself is never the thing unassigned).
        let informativeText = String(format: NSLocalizedString("Shortcut already assigned to: %@", comment: ""),
                                     ControlsTab.nonBreaking(label))
        return ControlsTab.confirmUnassigningConflict(informativeText, in: window)
    }

    private func alertArrowKeysAreReserved() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("Conflicting shortcut", comment: "")
        alert.informativeText = NSLocalizedString("Arrow keys always move the selection in the switcher.", comment: "")
        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
        _ = alert.runAttached(to: window)
        return false
    }

    private func updateShortcut(_ shortcut: Shortcut) {
        objectValue = shortcut
        LabelAndControl.controlWasChanged(self)
        ControlsTab.shortcutChangedCallback(self)
    }

    /// Offers to unassign only another shortcut: when the reserved chord is the one being recorded, there is nothing
    /// to unassign, so the alert has OK alone.
    private func alertReservedShortcut(_ shortcutReservedByMacos: String, _ canUnassign: Bool) -> Bool {
        let label = ControlsTab.conflictLabel(shortcutReservedByMacos) ?? shortcutReservedByMacos
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("Conflicting shortcut", comment: "")
        alert.informativeText = String(format: NSLocalizedString("macOS reserves ⌘⌥⎋, ⌘⌥⇧⎋, and ⌘⌥⇧⌃⎋ for Force Quit and they cannot be unbound. AltTab cannot use them.\n\nYour change would assign one of these to: %@.", comment: ""), label)
        guard canUnassign else {
            alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
            _ = alert.runAttached(to: window)
            return false
        }
        alert.addButton(withTitle: NSLocalizedString("Unassign existing shortcut and continue", comment: ""))
        let cancelButton = alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.setAccessibilityFocused(true)
        return alert.runAttached(to: window) == .alertFirstButtonReturn
    }

    /// Saves what the recorder holds before the recording lands. Returning `true` from `canRecord` then lets the
    /// recorder set `objectValue` and send its action, which saves again and calls `shortcutChangedCallback`
    /// (`LabelAndControl.makeRecorder`).
    private func save() {
        LabelAndControl.controlWasChanged(self)
    }
}

extension CustomRecorderControl: RecorderControlDelegate {
    func recorderControl(_ control: RecorderControl, canRecord shortcut: Shortcut) -> Bool {
        var asked = false
        let accepted = CustomRecorderControlTestable.acceptAfterUnassigning(id, shortcut, ask: { asked = true; return askToUnassign($0, $1) },
                                                                            unassign: ControlsTab.unassignShortcut)
        guard accepted else { return false }
        if asked { updateShortcut(shortcut) } else { save() }
        return true
    }
}

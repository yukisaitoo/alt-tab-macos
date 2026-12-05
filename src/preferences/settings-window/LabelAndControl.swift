import Cocoa
import ShortcutRecorder

class LabelAndControl: NSObject {
    static func makeRecorder(_ rawName: String, _ shortcut: Shortcut?, _ clearable: Bool = true) -> CustomRecorderControl {
        let input = CustomRecorderControl(shortcut, clearable, rawName)
        setupControl(input, rawName, extraAction: { _ in ControlsTab.shortcutChangedCallback(input) })
        ControlsTab.shortcutChangedCallback(input)
        ControlsTab.shortcutControls[rawName] = input
        return input
    }

    /// Setting `state` in code doesn't send the action, so code that flips a switch saves the value itself.
    static func makeSwitch(_ rawName: String) -> NSSwitch {
        let control = NSSwitch()
        control.controlSize = .mini
        control.state = CachedUserDefaults.bool(rawName) ? .on : .off
        setupControl(control, rawName)
        return control
    }

    static func makeDropdown(_ rawName: String, _ macroPreferences: [MacroPreference]) -> NSPopUpButton {
        let popUp = PopupButtonLikeSystemSettings()
        popUp.addItems(withTitles: macroPreferences.map { $0.localizedString })
        popUp.selectItem(at: CachedUserDefaults.intFromMacroPref(rawName, macroPreferences))
        setupControl(popUp, rawName)
        return popUp
    }

    static func makeSegmentedControl(_ rawName: String, _ macroPreferences: [MacroPreference], segmentWidth: CGFloat) -> NSSegmentedControl {
        let button = NSSegmentedControl(labels: macroPreferences.map {
            $0.localizedString
        }, trackingMode: .selectOne, target: nil, action: nil)
        button.translatesAutoresizingMaskIntoConstraints = false
        for (i, preference) in macroPreferences.enumerated() {
            button.setWidth(segmentWidth, forSegment: i)
            var hasImage = false
            if let preference = preference as? SfSymbolMacroPreference {
                button.setImage(segmentImage(preference.symbol, preference.localizedString, button, segmentWidth), forSegment: i)
                hasImage = true
            }
            // When the segment is too narrow to fit its label, AppKit truncates with `…` and gives
            // no other affordance to read the full text. Set a tooltip so hovering reveals it.
            // Skip the tooltip when the label fits cleanly — hovering visible text and seeing it
            // again as a tooltip is annoying noise. The width math is approximate (AppKit doesn't
            // expose the exact text-drawing rect inside a segment): we subtract the typical
            // left+right segment padding plus the symbol image and its gap.
            let label = preference.localizedString
            let textWidth = segmentLabelWidth(label, button)
            let imageWidth: CGFloat = hasImage ? 16 + 4 : 0
            let availableTextWidth = segmentWidth - 12 - imageWidth
            if textWidth > availableTextWidth {
                button.setToolTip(label, forSegment: i)
            }
        }
        button.selectedSegment = CachedUserDefaults.intFromMacroPref(rawName, macroPreferences)
        setupControl(button, rawName)
        button.widthAnchor.constraint(equalToConstant: segmentWidth * CGFloat(macroPreferences.count)).isActive = true
        return button
    }

    /// AppKit draws a segment's image on the leading side of its label, so `spacing.after` goes on the
    /// image's left in right-to-left layouts. The 0.5pt keeps clear of AppKit's truncation threshold.
    private static func segmentImage(_ symbol: Symbols, _ label: String, _ control: NSSegmentedControl, _ segmentWidth: CGFloat) -> NSImage {
        let icon = NSImage.fromSymbol(symbol, pointSize: SegmentSymbol.pointSize, margin: SegmentSymbol.margin)
        let glyphWidth = icon.size.width - 2 * SegmentSymbol.margin
        let availableWidth = segmentWidth - 0.5
        let spacing = SegmentSymbol.spacing(glyphWidth: glyphWidth, labelWidth: segmentLabelWidth(label, control), availableWidth: availableWidth)
        let x = (control.userInterfaceLayoutDirection == .rightToLeft ? spacing.after : spacing.before) - SegmentSymbol.margin
        let image = NSImage(size: NSSize(width: spacing.before + glyphWidth + spacing.after, height: icon.size.height), flipped: false) { _ in
            icon.draw(at: NSPoint(x: x, y: 0), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func segmentLabelWidth(_ label: String, _ control: NSSegmentedControl) -> CGFloat {
        return (label as NSString).size(withAttributes: [.font: control.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
    }

    private static func setupControl(_ control: NSControl, _ rawName: String, extraAction: ActionClosure? = nil) {
        control.identifier = NSUserInterfaceItemIdentifier(rawName)
        control.onAction = {
            controlWasChanged($0)
            extraAction?($0)
        }
    }

    static func controlWasChanged(_ senderControl: NSControl) {
        let key = senderControl.identifier!.rawValue
        if let recorderControl = senderControl as? RecorderControl {
            let oldValue = Preferences.shortcut(key)
            let newValue = recorderControl.objectValue
            if oldValue == nil && newValue == nil { return }
            if let oldValue, let newValue, oldValue.isEqual(newValue) { return }
            Preferences.setShortcut(key, newValue, stringRepresentation: recorderControl.stringValue)
            return
        }
        let newValue = getControlValue(senderControl)
        guard UserDefaults.standard.string(forKey: key) != newValue else { return }
        Preferences.set(key, newValue)
    }

    static func makeLabel(_ labelText: String) -> NSTextField {
        let label = TextField(labelText)
        label.isSelectable = false
        label.usesSingleLineMode = true
        label.alignment = .right
        label.fit()
        return label
    }

    private static func getControlValue(_ control: NSControl) -> String {
        if let control = control as? NSPopUpButton { return String(control.indexOfSelectedItem) }
        if let control = control as? NSSwitch { return String(control.state == .on) }
        if let control = control as? NSSegmentedControl { return String(control.selectedSegment) }
        return control.stringValue
    }
}

import Cocoa

class AppearanceTab: NSObject {
    static let labelSize = NSLocalizedString("Size", comment: "")
    static let labelShowTitles = NSLocalizedString("Show titles", comment: "")
    static let labelShortcutStyle = NSLocalizedString("After keys are released", comment: "")
    static let sizes = AppearanceSizePreference.allCases
    static let shortcutStyles = ShortcutStylePreference.allCases

    static var animationsButton: NSButton!
    static var animationsSheet: AnimationsSheet!

    static func initTab() -> NSView {
        animationsButton = NSButton(title: NSLocalizedString("Animations", comment: ""), target: self, action: #selector(showAnimationsSheet))
        // The sheet is constructed lazily on first show — see `showAnimationsSheet`.
        return makeView()
    }

    static func cleanup() {
        // Don't call .close() — NSWindow's default `isReleasedWhenClosed = true` interacts
        // badly with our manual nil-out and causes double-release. ARC reclaims the sheet
        // when the static ref is nilled.
        animationsButton = nil
        animationsSheet = nil
    }

    private static func makeView() -> NSStackView {
        let appearanceView = makeAppearanceView()
        let multipleScreensView = makeMultipleScreensView()
        // `padding: 0` — `TableGroupSetView` adds 20pt of horizontal inset by default before its
        // inner content stack. The enclosing section (from `SettingsWindow.addSection`) already
        // provides the section's left margin via `contentHorizontalPadding`, so adding another
        // 20pt here pushes the TGV content to `container.leading + 20`, while the section title
        // sits at `container.leading + TableGroupView.padding(10)` — a 10pt visible misalignment
        // between the title and the row content below it.
        let view = TableGroupSetView(originalViews: [appearanceView, multipleScreensView, animationsButton], titleTableGroupSpacing: 15, padding: 0, bottomPadding: 0)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: view.fittingSize.width).isActive = true
        return view
    }

    private static func makeAppearanceView() -> NSView {
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(leftText: AppearanceTab.labelSize,
            rightViews: [makeSegmentedRow("appearanceSize", sizes)])
        table.addRow(leftText: AppearanceTab.labelShowTitles,
            rightViews: LabelAndControl.makeDropdown("showTitles", ShowTitlesPreference.allCases))
        table.addRow(leftText: AppearanceTab.labelShortcutStyle,
            rightViews: [makeSegmentedRow("shortcutStyle", shortcutStyles)])
        return table
    }

    private static func makeSegmentedRow(_ rawName: String, _ cases: [MacroPreference]) -> NSSegmentedControl {
        LabelAndControl.makeSegmentedControl(rawName, cases, segmentWidth: 105)
    }

    private static func makeMultipleScreensView() -> NSView {
        let table = TableGroupView(title: NSLocalizedString("Multiple screens", comment: ""), width: SettingsWindow.contentWidth)
        _ = table.addRow(leftText: NSLocalizedString("Show on", comment: ""),
            rightViews: LabelAndControl.makeDropdown("showOnScreen", ShowOnScreenPreference.allCases))
        return table
    }

    @objc static func showAnimationsSheet() {
        if animationsSheet == nil { animationsSheet = AnimationsSheet() }
        SettingsWindow.shared.beginSheet(animationsSheet)
    }
}

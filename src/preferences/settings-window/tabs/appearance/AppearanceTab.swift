import Cocoa

class AppearanceTab: NSObject {
    static let labelSize = NSLocalizedString("Size", comment: "")
    static let labelShowTitles = NSLocalizedString("Show titles", comment: "")
    static let labelShortcutStyle = NSLocalizedString("After keys are released", comment: "")
    static let sizes = AppearanceSizePreference.allCases
    static let shortcutStyles = ShortcutStylePreference.allCases

    static func initTab() -> NSView {
        makeView()
    }

    private static func makeView() -> NSStackView {
        let appearanceView = makeAppearanceView()
        let multipleScreensView = makeMultipleScreensView()
        // `padding: 0`: the page (`SettingsWindow.addSection`) already provides the horizontal gutter.
        let view = TableGroupSetView(originalViews: [appearanceView, multipleScreensView], titleTableGroupSpacing: 15, padding: 0, bottomPadding: 0)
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

}

import Cocoa

class AppearancePage {
    static func makePage() -> NSView {
        TableGroupSetView(originalViews: [makeAppearanceView(), makeMultipleScreensView()])
    }

    private static func makeAppearanceView() -> NSView {
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Size", comment: ""),
            rightViews: [makeSegmentedControl("appearanceSize", AppearanceSizePreference.allCases)]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Show titles", comment: ""),
            rightViews: [PreferenceControls.makeDropdown("showTitles", ShowTitlesPreference.allCases)]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("After keys are released", comment: ""),
            rightViews: [makeSegmentedControl("shortcutStyle", ShortcutStylePreference.allCases)]))
        return table
    }

    private static func makeSegmentedControl(_ rawName: String, _ cases: [ChoicePreference]) -> NSSegmentedControl {
        PreferenceControls.makeSegmentedControl(rawName, cases, segmentWidth: 105)
    }

    private static func makeMultipleScreensView() -> NSView {
        let table = TableGroupView(title: NSLocalizedString("Multiple screens", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Show on", comment: ""),
            rightViews: [PreferenceControls.makeDropdown("showOnScreen", ShowOnScreenPreference.allCases)]))
        return table
    }
}

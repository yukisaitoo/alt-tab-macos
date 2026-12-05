import Cocoa

class AppearanceTab {
    static func initTab() -> NSView {
        TableGroupSetView(originalViews: [makeAppearanceView(), makeMultipleScreensView()], padding: 0, bottomPadding: 0)
    }

    private static func makeAppearanceView() -> NSView {
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Size", comment: ""),
            rightViews: [makeSegmentedRow("appearanceSize", AppearanceSizePreference.allCases)]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Show titles", comment: ""),
            rightViews: [LabelAndControl.makeDropdown("showTitles", ShowTitlesPreference.allCases)]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("After keys are released", comment: ""),
            rightViews: [makeSegmentedRow("shortcutStyle", ShortcutStylePreference.allCases)]))
        return table
    }

    private static func makeSegmentedRow(_ rawName: String, _ cases: [MacroPreference]) -> NSSegmentedControl {
        LabelAndControl.makeSegmentedControl(rawName, cases, segmentWidth: 105)
    }

    private static func makeMultipleScreensView() -> NSView {
        let table = TableGroupView(title: NSLocalizedString("Multiple screens", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Show on", comment: ""),
            rightViews: [LabelAndControl.makeDropdown("showOnScreen", ShowOnScreenPreference.allCases)]))
        return table
    }
}

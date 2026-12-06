import Cocoa

class ShortcutsWhenActiveSheet: SheetWindow {
    private static let title = NSLocalizedString("Shortcuts in switcher", comment: "")

    override func makeContentView() -> NSView {
        let table = TableGroupView(title: Self.title, width: SheetWindow.width)
        ControlsTab.staticShortcuts.forEach {
            table.addRow(TableGroupView.Row(leftTitle: $0.label, rightViews: [LabelAndControl.makeRecorder($0.id, Preferences.shortcut($0.id))]))
        }
        return table
    }
}

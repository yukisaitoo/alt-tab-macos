import Cocoa

class ShortcutsWhenActiveSheet: SheetWindow {
    private static let title = NSLocalizedString("Shortcuts when active", comment: "")
    // Row titles come from `ControlsTab.staticShortcutLabels` (single source of truth, also used by
    // the conflict dialog to name these actions).
    private static let labelFocus = ControlsTab.staticShortcutLabels["focusWindowShortcut"]!
    private static let labelCancel = ControlsTab.staticShortcutLabels["cancelShortcut"]!
    private static let labelClose = ControlsTab.staticShortcutLabels["closeWindowShortcut"]!
    private static let labelMinDemin = ControlsTab.staticShortcutLabels["minDeminWindowShortcut"]!
    private static let labelFullscreen = ControlsTab.staticShortcutLabels["toggleFullscreenWindowShortcut"]!
    private static let labelHideShow = ControlsTab.staticShortcutLabels["hideShowAppShortcut"]!

    override func makeContentView() -> NSView {
        let focusWindowShortcut = TableGroupView.Row(leftTitle: Self.labelFocus,
            rightViews: [LabelAndControl.makeRecorder("focusWindowShortcut", Preferences.focusWindowShortcut)])
        let cancelShortcut = TableGroupView.Row(leftTitle: Self.labelCancel,
            rightViews: [LabelAndControl.makeRecorder("cancelShortcut", Preferences.cancelShortcut)])
        let closeWindowShortcut = TableGroupView.Row(leftTitle: Self.labelClose,
            rightViews: [LabelAndControl.makeRecorder("closeWindowShortcut", Preferences.closeWindowShortcut)])
        let minDeminWindowShortcut = TableGroupView.Row(leftTitle: Self.labelMinDemin,
            rightViews: [LabelAndControl.makeRecorder("minDeminWindowShortcut", Preferences.minDeminWindowShortcut)])
        let toggleFullscreenWindowShortcut = TableGroupView.Row(leftTitle: Self.labelFullscreen,
            rightViews: [LabelAndControl.makeRecorder("toggleFullscreenWindowShortcut", Preferences.toggleFullscreenWindowShortcut)])
        let hideShowAppShortcut = TableGroupView.Row(leftTitle: Self.labelHideShow,
            rightViews: [LabelAndControl.makeRecorder("hideShowAppShortcut", Preferences.hideShowAppShortcut)])
        let table = TableGroupView(title: Self.title, width: SheetWindow.width)
        table.addRow(focusWindowShortcut)
        table.addRow(cancelShortcut)
        table.addRow(closeWindowShortcut)
        table.addRow(minDeminWindowShortcut)
        table.addRow(toggleFullscreenWindowShortcut)
        table.addRow(hideShowAppShortcut)
        return table
    }
}

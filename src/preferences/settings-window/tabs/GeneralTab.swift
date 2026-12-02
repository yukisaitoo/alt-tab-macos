import Cocoa

class GeneralTab {
    static var menuIconShownToggle: NSSwitch?

    static func initTab() -> NSView {
        let startAtLogin = TableGroupView.Row(leftTitle: NSLocalizedString("Start at login", comment: ""),
            rightViews: [LabelAndControl.makeSwitch("startAtLogin")])
        menuIconShownToggle = LabelAndControl.makeSwitch("menubarIconShown")
        let menubarIcon = TableGroupView.Row(leftTitle: NSLocalizedString("Menubar icon", comment: ""),
            rightViews: [menuIconShownToggle!])
        let captureWindowsInBackground = TableGroupView.Row(leftTitle: NSLocalizedString("Capture windows in the background", comment: ""),
            subTitle: NSLocalizedString("When disabled, avoids the macOS purple screen-recording indicator, and avoids flickers when playing DRM video. Thumbnails will be less up-to-date.", comment: ""),
            rightViews: [LabelAndControl.makeSwitch("captureWindowsInBackground")])
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(startAtLogin)
        table.addRow(menubarIcon)
        table.addRow(captureWindowsInBackground)
        return TableGroupSetView(originalViews: [table, makeDockPreviewsTable(), makeTroubleshootingTable()], padding: 0, bottomPadding: 0)
    }

    private static func makeDockPreviewsTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Dock previews", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Show previews when hovering Dock icons", comment: ""),
            rightViews: [LabelAndControl.makeSwitch("dockPreviews")]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Windows from", comment: ""),
            rightViews: [LabelAndControl.makeDropdown("appWindowsPanelSpaces", AppWindowsPanelSpaces.allCases)]))
        return table
    }

    private static func makeTroubleshootingTable() -> TableGroupView {
        let permissionsButton = NSButton(title: NSLocalizedString("Check", comment: ""), target: nil, action: nil)
        permissionsButton.onAction = { _ in App.showPermissionsWindow() }
        let logsButton = NSButton(title: NSLocalizedString("Show", comment: ""), target: nil, action: nil)
        logsButton.onAction = { _ in App.showDebugLogsWindow() }
        let resetButton = NSButton(title: NSLocalizedString("Reset", comment: ""), target: nil, action: nil)
        resetButton.bezelStyle = .rounded
        resetButton.bezelColor = .systemRed
        resetButton.hasDestructiveAction = true
        resetButton.onAction = { _ in resetPreferences() }
        let table = TableGroupView(title: NSLocalizedString("Troubleshooting", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(leftText: NSLocalizedString("Permissions", comment: ""), rightViews: [permissionsButton])
        table.addRow(leftText: NSLocalizedString("Debug logs", comment: ""), rightViews: [logsButton])
        table.addRow(leftText: NSLocalizedString("All settings", comment: ""), rightViews: [resetButton])
        return table
    }

    static func cleanup() {
        menuIconShownToggle = nil
    }

    @objc static func resetPreferences() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = NSLocalizedString("Reset all settings?", comment: "")
        alert.informativeText = NSLocalizedString("AltTab will restart with its default settings. You can’t undo this.", comment: "")
        let cancelButton = alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        cancelButton.keyEquivalent = "\u{1b}" // Escape
        let resetButton = alert.addButton(withTitle: NSLocalizedString("Reset", comment: ""))
        resetButton.hasDestructiveAction = true
        alert.present(attachedTo: SettingsWindow.shared) {
            guard $0 == .alertSecondButtonReturn else { return }
            Preferences.resetAll()
            App.restart()
        }
    }
}

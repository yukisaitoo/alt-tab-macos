import Cocoa
import Carbon.HIToolbox.Events

class GeneralPage {
    static func makePage() -> NSView {
        let startAtLogin = TableGroupView.Row(leftTitle: NSLocalizedString("Start at login", comment: ""),
            rightViews: [PreferenceControls.makeSwitch("startAtLogin")])
        let menubarIcon = TableGroupView.Row(leftTitle: NSLocalizedString("Menu bar icon", comment: ""),
            rightViews: [PreferenceControls.makeSwitch("menubarIconShown")])
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(startAtLogin)
        table.addRow(menubarIcon)
        return TableGroupSetView(originalViews: [table, makeDockPreviewsTable(), makeTroubleshootingTable()])
    }

    private static func makeDockPreviewsTable() -> TableGroupView {
        let table = TableGroupView(title: NSLocalizedString("Dock previews", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Show previews when hovering Dock icons", comment: ""),
            rightViews: [PreferenceControls.makeSwitch("dockPreviews")]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Windows from", comment: ""),
            rightViews: [PreferenceControls.makeDropdown("appWindowsPanelSpaces", AppWindowsPanelSpaces.allCases)]))
        return table
    }

    private static func makeTroubleshootingTable() -> TableGroupView {
        let permissionsButton = NSButton(title: NSLocalizedString("Check", comment: ""), target: nil, action: nil)
        permissionsButton.onAction = { _ in App.showPermissionsWindow() }
        let logsButton = NSButton(title: NSLocalizedString("Show", comment: ""), target: nil, action: nil)
        logsButton.onAction = { _ in App.showDebugLogsWindow() }
        let resetButton = NSButton(title: NSLocalizedString("Reset", comment: ""), target: nil, action: nil)
        resetButton.bezelColor = .systemRed
        resetButton.hasDestructiveAction = true
        resetButton.onAction = { _ in resetPreferences() }
        let table = TableGroupView(title: NSLocalizedString("Troubleshooting", comment: ""), width: SettingsWindow.contentWidth)
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Permissions", comment: ""), rightViews: [permissionsButton]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("Debug logs", comment: ""), rightViews: [logsButton]))
        table.addRow(TableGroupView.Row(leftTitle: NSLocalizedString("All settings", comment: ""), rightViews: [resetButton]))
        return table
    }

    private static func resetPreferences() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = NSLocalizedString("Reset all settings?", comment: "")
        alert.informativeText = NSLocalizedString("AltTab will restart with its default settings. You can’t undo this.", comment: "")
        // NSAlert gives a button titled Cancel the Escape key even when it is first, which leaves Return with no
        // button, and it answers Escape only through a button holding it. So Cancel takes Return, which makes it
        // the default, and a monitor turns Escape into a Cancel click while the alert is up.
        let cancelButton = alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        cancelButton.keyEquivalent = "\r"
        let resetButton = alert.addButton(withTitle: NSLocalizedString("Reset", comment: ""))
        resetButton.hasDestructiveAction = true
        let escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == kVK_Escape, event.window === alert.window else { return event }
            cancelButton.performClick(nil)
            return nil
        }
        alert.present(attachedTo: SettingsWindow.shared) {
            escapeMonitor.map(NSEvent.removeMonitor)
            guard $0 == .alertSecondButtonReturn else { return }
            Preferences.resetAll()
            App.restart()
        }
    }
}

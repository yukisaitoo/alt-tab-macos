#if DEBUG
import Cocoa

/// `--benchmark snapshot <dir>`: opens the switcher for each shortcut, every Settings section, sheet,
/// shortcut-editor tab, the per-app window panel, the windows the Troubleshooting buttons open and the About window, saves a PNG of each into `<dir>`, logs layout problems, then quits. Lets an agent
/// check UI changes without anyone clicking. Pictures are drawn by the app (`cacheDisplay`), so layer
/// contents such as window thumbnails and blur may come out blank.
enum UiSnapshots {
    private static let settleDelay = 0.8
    private static var steps = [(name: String, run: () -> NSView?)]()
    private static var directory: URL!

    static func start(_ path: String) {
        directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        (0..<Preferences.shortcutCount).forEach { index in
            steps.append(("", { App.showUi(index); return nil }))
            steps.append(("switcher-\(index)", { TilesPanel.shared.contentView }))
            steps.append(("", { App.hideUi(); return nil }))
        }
        addAppWindowsPanelSteps()
        steps.append(("", { App.showSettingsWindow(); return nil }))
        for id in ["appearance", "controls", "general", "exceptions"] {
            steps.append(("settings-\(id)", { SettingsWindow.shared.navigateToSection(id); return SettingsWindow.shared.contentView }))
        }
        addSheet("customize", { AppearanceTab.showCustomizeStyleSheet() }, { AppearanceTab.customizeStyleSheet })
        addSheet("animations", { AppearanceTab.showAnimationsSheet() }, { AppearanceTab.animationsSheet })
        addSheet("shortcuts-when-active", { ControlsTab.showShortcutsSettings() }, { ControlsTab.shortcutsWhenActiveSheet })
        addSheet("additional-controls", { ControlsTab.showAdditionalControlsSettings() }, { ControlsTab.additionalControlsSheet })
        steps.append(("", { SettingsWindow.shared.navigateToSection("controls"); return nil }))
        for segment in 0..<3 {
            steps.append(("editor-tab-\(segment)", { selectEditorTab(segment); return SettingsWindow.shared.contentView }))
        }
        steps.append(("", { selectEditorTab(0); clickSettingsButton(NSLocalizedString("Check", comment: "")); return nil }))
        steps.append(("permissions-window", { PermissionsWindow.shared?.contentView }))
        steps.append(("", { PermissionsWindow.shared?.close(); clickSettingsButton(NSLocalizedString("Show", comment: "")); return nil }))
        steps.append(("debug-logs-window", { DebugLogsWindow.shared?.contentView }))
        steps.append(("", { DebugLogsWindow.shared?.close(); GeneralTab.resetPreferences(); return nil }))
        // answered with the first button, Cancel, so nothing is reset
        steps.append(("reset-confirmation", { SettingsWindow.shared.attachedSheet?.contentView }))
        steps.append(("", {
            if let sheet = SettingsWindow.shared.attachedSheet { SettingsWindow.shared.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
            App.showAboutWindow()
            return nil
        }))
        steps.append(("about", { AboutWindow.shared?.contentView }))
        steps.append(("", { AboutWindow.shared?.close(); App.shared.terminate(nil); return nil }))
        runNext()
    }

    /// The panel for the app with the most windows, in both Space scopes, then a check that summoning the
    /// switcher hides it and that it never becomes a switcher window.
    private static func addAppWindowsPanelSteps() {
        let originalScope = Preferences.appWindowsPanelSpaces
        steps.append(("", { showAppWindowsPanelForBusiestApp(); return nil }))
        steps.append(("app-windows-panel", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", { setAppWindowsPanelScope(.currentSpace); return nil }))
        steps.append(("app-windows-panel-current-space", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", { setAppWindowsPanelScope(originalScope); App.showUi(0); return nil }))
        steps.append(("", { checkAppWindowsPanelHiddenBySwitcher(); App.hideUi(); return nil }))
    }

    private static func showAppWindowsPanelForBusiestApp() {
        let listed = { (app: Application) in
            AppWindowsSelection.select(Windows.list, pid: app.pid, currentSpaceOnly: false, visibleSpaceIds: Spaces.visibleSpaces) { ($0.state, $0.application.state) }.count
        }
        guard let application = Applications.list.max(by: { listed($0) < listed($1) }) else {
            Logger.error { "snapshot: no app with windows for the app windows panel" }
            return
        }
        AppWindowsPanel.show(application, anchor: .centered(screen: NSScreen.screens[0].visibleFrame))
    }

    private static func setAppWindowsPanelScope(_ scope: AppWindowsPanelSpaces) {
        Preferences.set("appWindowsPanelSpaces", scope.indexAsString)
        AppWindowsPanel.refreshIfVisible()
    }

    private static func checkAppWindowsPanelHiddenBySwitcher() {
        guard let panel = AppWindowsPanel.shared else { return }
        if panel.isVisible { Logger.error { "snapshot: app windows panel still visible with the switcher open" } }
        if Windows.list.contains(where: { $0.cgWindowId == CGWindowID(panel.windowNumber) }) {
            Logger.error { "snapshot: app windows panel is listed as a switcher window" }
        }
    }

    private static func addSheet(_ name: String, _ show: @escaping () -> Void, _ sheet: @escaping () -> NSWindow?) {
        steps.append(("", { show(); return nil }))
        steps.append(("sheet-\(name)", { sheet()?.contentView }))
        steps.append(("", { sheet().map { SettingsWindow.shared.endSheet($0) }; return nil }))
    }

    private static func runNext() {
        guard !steps.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) {
            let step = steps.removeFirst()
            if let view = step.run(), !step.name.isEmpty { save(view, step.name) }
            runNext()
        }
    }

    /// Presses a General-section button the way a click would, so its wiring is exercised too.
    private static func clickSettingsButton(_ title: String) {
        SettingsWindow.shared.navigateToSection("general")
        guard let root = SettingsWindow.shared.contentView,
              // plain buttons only: dropdowns are buttons too, and one of them shows "Show"
              let button = find(root, { type(of: $0) == NSButton.self && ($0 as? NSButton)?.title == title }) as? NSButton else {
            Logger.error { "snapshot: Settings button \(title) not found" }
            return
        }
        button.performClick(nil)
    }

    private static func selectEditorTab(_ segment: Int) {
        guard let root = SettingsWindow.shared.contentView,
              let control = find(root, { ($0 as? NSSegmentedControl)?.segmentCount == 3 && ($0 as? NSSegmentedControl)?.label(forSegment: 2) == ShortcutEditor.tabLabelOrdering }) as? NSSegmentedControl else {
            Logger.error { "snapshot: shortcut editor tab control not found" }
            return
        }
        control.selectedSegment = segment
        control.onAction?(control)
    }

    private static func find(_ view: NSView, _ match: (NSView) -> Bool) -> NSView? {
        if match(view) { return view }
        for subview in view.subviews {
            if let found = find(subview, match) { return found }
        }
        return nil
    }

    private static func save(_ view: NSView, _ name: String) {
        // cacheDisplay leaves the window background out and comes out white there, which hides dark-mode
        // text; draw the capture in light mode instead. The switcher draws its own background and theme.
        let window = view.window is TilesPanel ? nil : view.window
        let previousAppearance = window?.appearance
        window?.appearance = NSAppearance(named: .aqua)
        defer { window?.appearance = previousAppearance }
        view.layoutSubtreeIfNeeded()
        reportLayoutProblems(view, name)
        guard view.bounds.width > 0, view.bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            Logger.error { "snapshot: \(name) has an empty view" }
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name + ".png"))
        Logger.info { "snapshot: saved \(name)" }
    }

    private static func reportLayoutProblems(_ view: NSView, _ name: String) {
        guard !view.isHiddenOrHasHiddenAncestor else { return }
        if view.hasAmbiguousLayout {
            // Ambiguity spreads to every descendant; the topmost view is the one to look at
            Logger.warning { "snapshot: \(name): ambiguous layout in \(type(of: view)) \(view.frame)" }
            return
        }
        if view is NSControl, view.frame.width == 0 || view.frame.height == 0 {
            Logger.warning { "snapshot: \(name): zero-size \(type(of: view)) \(view.frame)" }
        }
        view.subviews.forEach { reportLayoutProblems($0, name) }
    }
}
#endif

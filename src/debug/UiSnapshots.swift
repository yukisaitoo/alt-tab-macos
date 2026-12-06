#if DEBUG
import Cocoa
import ScreenCaptureKit

/// `--benchmark snapshot <dir>`: opens the switcher, every Settings section, the Shortcuts in switcher sheet,
/// the Reset confirmation, the per-app window panel, the windows the Troubleshooting buttons open and the About
/// panel, logs layout problems, then quits. Lets an agent check UI changes without anyone clicking. Each step
/// saves two pictures into `<dir>`: `<name>.png`, drawn by the app (`cacheDisplay`, in light mode except the
/// switcher, which follows the system appearance; glass, blur, shadows and some layer contents come out blank),
/// and `<name>-screen.png`, what is really on screen around the window. The switcher and the panel are also
/// shown once in light mode (`-light`) without touching the system setting. Dock previews, when on in Settings,
/// are checked end to end by moving the real pointer over the Dock (posted mouse moves, never clicks); otherwise
/// the pointer is parked near the top of the screen, clear of the centred windows, so it causes no hover effects.
enum UiSnapshots {
    private static let settleDelay = 0.8
    /// Lets the step's last runloop turn commit and the window server composite it before the screen capture.
    private static let screenDelay = 0.25
    private static let screenTimeout = 5.0
    /// Room around the window for its shadow.
    private static let shadowMargin: CGFloat = 30
    private static var steps = [(name: String, run: () -> NSView?)]()
    private static var directory: URL!
    private static var savedPointer: CGPoint?

    static func start(_ path: String) {
        directory = URL(fileURLWithPath: path, isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { Logger.error { "snapshot: can't create \(path): \(error)" } }
        savedPointer = CGEvent(source: nil)?.location
        parkPointer()
        steps.append(("", { App.showUi(); return nil }))
        steps.append(("switcher", { TilesPanel.shared.contentView }))
        // the last shown tile; with "Show apps with no open window: Show at the end" that is a windowless app's
        steps.append(("switcher-last-selected", { selectLastShownWindow(); return TilesPanel.shared.contentView }))
        steps.append(("", { App.hideUi(); return nil }))
        addAppWindowsPanelSteps()
        addLightModeSteps()
        addDockPreviewSteps()
        steps.append(("", { App.showSettingsWindow(); return nil }))
        for id in ["appearance", "controls", "general", "exceptions"] {
            steps.append(("settings-\(id)", { SettingsWindow.shared.navigateToSection(id); return SettingsWindow.shared.contentView }))
        }
        addSheet("shortcuts-when-active", { ControlsTab.showShortcutsSettings() }, { ControlsTab.shortcutsWhenActiveSheet })
        steps.append(("", { clickSettingsButton(NSLocalizedString("Check", comment: "")); return nil }))
        steps.append(("permissions-window", { PermissionsWindow.shared?.contentView }))
        steps.append(("", { PermissionsWindow.shared?.close(); clickSettingsButton(NSLocalizedString("Show", comment: "")); return nil }))
        steps.append(("debug-logs-window", { DebugLogsWindow.shared?.contentView }))
        steps.append(("", { DebugLogsWindow.shared?.close(); clickSettingsButton(NSLocalizedString("Reset", comment: "")); return nil }))
        // answered with the first button, Cancel, so nothing is reset
        steps.append(("reset-confirmation", { SettingsWindow.shared.attachedSheet?.contentView }))
        steps.append(("", {
            if let sheet = SettingsWindow.shared.attachedSheet { SettingsWindow.shared.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
            App.showAboutWindow()
            return nil
        }))
        steps.append(("about", { AboutPanel.window?.contentView }))
        steps.append(("", {
            AboutPanel.window?.close()
            if let savedPointer { movePointer(toCG: savedPointer) }
            App.shared.terminate(nil)
            return nil
        }))
        runNext()
    }

    /// The panel for the app with the most windows, in both Space scopes, then squeezed to one row so its
    /// "+N more" label shows, then a check that summoning the switcher hides it and that it never becomes a
    /// switcher window.
    private static func addAppWindowsPanelSteps() {
        let originalScope = Preferences.appWindowsPanelSpaces
        steps.append(("", { showAppWindowsPanelForBusiestApp(); return nil }))
        steps.append(("app-windows-panel", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", { setAppWindowsPanelScope(.currentSpace); return nil }))
        steps.append(("app-windows-panel-current-space", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", { setAppWindowsPanelScope(originalScope); showAppWindowsPanelForBusiestApp(anchor: oneRowAnchor()); return nil }))
        steps.append(("app-windows-panel-overflow", { checkOneRowPanel(); return AppWindowsPanel.shared?.contentView }))
        steps.append(("", { App.showUi(); return nil }))
        steps.append(("", { checkAppWindowsPanelHiddenBySwitcher(); App.hideUi(); return nil }))
    }

    private static func addLightModeSteps() {
        steps.append(("", { setAppAppearance(.aqua); App.showUi(); return nil }))
        steps.append(("switcher-light", { TilesPanel.shared.contentView }))
        steps.append(("", { App.hideUi(); showAppWindowsPanelForBusiestApp(); return nil }))
        steps.append(("app-windows-panel-light", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", { setAppAppearance(nil); return nil }))
    }

    /// Setting `NSApp.appearance` posts no theme notification, so rebuild what depends on the theme here.
    private static func setAppAppearance(_ name: NSAppearance.Name?) {
        NSApp.appearance = name.flatMap { NSAppearance(named: $0) }
        App.resetPreferencesDependentComponents()
    }

    /// One row tall, and wide enough for one tile plus the "+N more" label: an app whose windows don't fit in one
    /// row shows that label.
    private static func oneRowAnchor() -> AppWindowsPanelAnchor {
        let visible = NSScreen.screens[0].visibleFrame
        let height = AppWindowsPanelLayout.tileHeight + 2 * AppWindowsPanelLayout.gridPadding
        return .centered(screen: CGRect(x: visible.minX, y: visible.midY - height / 2, width: 640, height: height))
    }

    private static func checkOneRowPanel() {
        guard let panel = AppWindowsPanel.shared, panel.isVisible else { return Logger.error { "snapshot: one-row app windows panel not shown" } }
        let cap = AppWindowsPanelLayout.heightMax(anchor: oneRowAnchor())
        if panel.frame.height > cap { Logger.error { "snapshot: one-row app windows panel is \(panel.frame.height)pt tall, over its \(cap)pt" } }
    }

    /// The last entry of the list can be one the filters hide, which the selection refuses without a word.
    private static func selectLastShownWindow() {
        guard let index = Windows.list.lastIndex(where: { $0.shouldShowTheUser }) else {
            return Logger.error { "snapshot: switcher-last-selected has no shown window to select" }
        }
        Windows.updateSelectedAndHoveredWindowIndex(index)
    }

    private static func showAppWindowsPanelForBusiestApp(anchor: AppWindowsPanelAnchor? = nil) {
        let busiest = Applications.list.map { app in
            (app, AppWindowsSelection.select(Windows.list, pid: app.pid, currentSpaceOnly: false, visibleSpaceIds: Spaces.visibleSpaces) { ($0.state, $0.application.state) }.count)
        }.max { $0.1 < $1.1 }
        guard let (application, count) = busiest, count > 0 else {
            Logger.error { "snapshot: no app with windows for the app windows panel" }
            return
        }
        AppWindowsPanel.show(application, anchor: anchor ?? .centered(screen: NSScreen.screens[0].visibleFrame))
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

    // MARK: - Dock previews

    /// A running app's Dock item that has windows to list.
    private struct DockTarget {
        let pid: pid_t
        let bundleId: String
        let name: String
        let element: AXUIElement
    }

    private static var dockList: AXUIElement?
    private static var dockTarget: DockTarget?
    private static var dockNeighbour: DockTarget?
    private static var panelVanished = false

    /// Reveal the Dock, hover an app (Safari if it's there: it runs from a different path than its Dock URL),
    /// check the panel and its place, move to a neighbouring app's icon, into the panel, then away.
    private static func addDockPreviewSteps() {
        // with the setting off nothing subscribes to Dock hovers, so every check would fail
        guard Preferences.dockPreviews else { return Logger.info { "snapshot: Dock previews are off in Settings, Dock checks skipped" } }
        steps.append(("", { pickDockTargets(); revealDock(); return nil }))
        steps.append(("", { hoverDockTarget(); return nil }))
        steps.append(("dock-hover", { checkDockHover() }))
        steps.append(("", { glideToNeighbour(); return nil }))
        steps.append(("", { checkNeighbourThenEnterPanel(); return nil }))
        steps.append(("", { checkOpenThenLeave(); return nil }))
        // one more settle: the panel closes only after a `DockPreviewsRules.checkInterval` tick plus its `leaveGrace`
        steps.append(("", { nil }))
        steps.append(("", { checkClosedAfterLeaving(); return nil }))
    }

    /// Reads the Dock on main, which only this Debug check does.
    private static func pickDockTargets() {
        guard let dockPid = DockEvents.dockPid, let list = try? DockEvents.currentList(dockPid),
              let items = (try? list.attributes([kAXChildrenAttribute]))?.children else {
            Logger.error { "snapshot: Dock icon list not found" }
            return
        }
        dockList = list
        let candidates: [DockTarget] = items.compactMap { element in
            guard let a = try? element.attributes([kAXSubroleAttribute, kAXIsApplicationRunningAttribute, kAXURLAttribute]),
                  a.subrole == kAXApplicationDockItemSubrole, a.appIsRunning == true, let url = a.url,
                  let bundleId = Bundle(url: url)?.bundleIdentifier,
                  let application = Applications.list.first(where: { $0.bundleIdentifier == bundleId }),
                  !AppWindowsSelection.select(Windows.list, pid: application.pid, currentSpaceOnly: Preferences.appWindowsPanelSpaces == .currentSpace,
                      visibleSpaceIds: Spaces.visibleSpaces, state: { ($0.state, $0.application.state) }).isEmpty else { return nil }
            return DockTarget(pid: application.pid, bundleId: bundleId, name: application.localizedName ?? bundleId, element: element)
        }
        guard let index = candidates.firstIndex(where: { $0.bundleId == "com.apple.Safari" }) ?? (candidates.isEmpty ? nil : 0) else {
            Logger.error { "snapshot: no running app with windows in the Dock" }
            return
        }
        dockTarget = candidates[index]
        dockNeighbour = candidates.indices.contains(index + 1) ? candidates[index + 1] : (index > 0 ? candidates[index - 1] : nil)
        Logger.info { "snapshot: Dock target \(candidates[index].name), neighbour \(dockNeighbour?.name ?? "none")" }
    }

    private static func revealDock() {
        guard let target = dockTarget, let icon = axFrame(target.element) else { return }
        DockPreviews.hoverNotificationCount = 0
        let screen = NSScreen.screens[0].frame
        switch expectedDockEdge {
            case .left: movePointer(toCG: CGPoint(x: screen.minX, y: icon.midY))
            case .right: movePointer(toCG: CGPoint(x: screen.maxX - 1, y: icon.midY))
            case .bottom: movePointer(toCG: CGPoint(x: icon.midX, y: screen.maxY - 1))
        }
    }

    private static func hoverDockTarget() {
        guard let target = dockTarget else { return }
        if let list = dockList, let listFrame = axFrame(list), !NSScreen.screens[0].frame.contains(CGPoint(x: listFrame.midX, y: listFrame.midY)) {
            Logger.error { "snapshot: the Dock didn't reveal" }
        }
        guard let icon = axFrame(target.element) else { return }
        glide(toCG: CGPoint(x: icon.midX, y: icon.midY))
    }

    private static func checkDockHover() -> NSView? {
        guard let target = dockTarget, let axIcon = axFrame(target.element) else { return nil }
        if DockPreviews.hoverNotificationCount == 0 { Logger.error { "snapshot: no Dock hover notification arrived" } }
        guard let panel = AppWindowsPanel.shared, AppWindowsPanel.visiblePid == target.pid else {
            Logger.error { "snapshot: no Dock preview for \(target.name)" }
            return nil
        }
        let icon = DockPreviewsRules.cocoaRect(axFrame: axIcon, primaryScreenHeight: NSScreen.screens[0].frame.height)
        let screen = NSScreen.withMouse() ?? NSScreen.screens[0]
        let expected = AppWindowsPanelLayout.panelOrigin(panelSize: panel.frame.size,
            anchor: .dockItem(item: icon, edge: expectedDockEdge, gap: DockPreviewsRules.gap, screen: screen.visibleFrame))
        if abs(panel.frame.minX - expected.x) > 1 || abs(panel.frame.minY - expected.y) > 1 {
            Logger.error { "snapshot: Dock preview at \(panel.frame.origin), expected \(expected) beside icon \(icon)" }
        }
        return panel.contentView
    }

    private static func glideToNeighbour() {
        guard let neighbour = dockNeighbour, let icon = axFrame(neighbour.element) else { return }
        panelVanished = false
        for i in 1...8 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1 * Double(i)) {
                if AppWindowsPanel.visiblePid == nil { panelVanished = true }
            }
        }
        glide(toCG: CGPoint(x: icon.midX, y: icon.midY))
    }

    private static func checkNeighbourThenEnterPanel() {
        if let neighbour = dockNeighbour {
            if panelVanished { Logger.error { "snapshot: Dock preview disappeared while moving to the next icon" } }
            if AppWindowsPanel.visiblePid != neighbour.pid { Logger.error { "snapshot: Dock preview didn't switch to \(neighbour.name)" } }
        }
        guard let panel = AppWindowsPanel.shared, panel.isVisible else { return }
        glide(toCG: cgPoint(CGPoint(x: panel.frame.midX, y: panel.frame.midY)))
    }

    private static func checkOpenThenLeave() {
        guard dockTarget != nil else { return }
        if AppWindowsPanel.visiblePid == nil { Logger.error { "snapshot: Dock preview closed with the pointer inside it" } }
        // away from the panel and the Dock, and clear of hot corners
        let screen = NSScreen.screens[0].visibleFrame
        let panel = AppWindowsPanel.shared?.frame.insetBy(dx: -20, dy: -20) ?? .zero
        let spots = [CGPoint(x: screen.maxX - 150, y: screen.midY), CGPoint(x: screen.midX, y: screen.maxY - 150),
                     CGPoint(x: screen.minX + 150, y: screen.maxY - 150), CGPoint(x: screen.maxX - 150, y: screen.maxY - 150)]
        let away = spots.first { !panel.contains($0) } ?? spots[0]
        movePointer(toCG: cgPoint(away))
    }

    private static func checkClosedAfterLeaving() {
        guard dockTarget != nil else { return }
        if AppWindowsPanel.visiblePid != nil { Logger.error { "snapshot: Dock preview still open after the pointer left" } }
        if let list = dockList, let selected = (try? list.attributes([kAXSelectedChildrenAttribute]))?.selectedChildren, !selected.isEmpty {
            Logger.warning { "snapshot: the Dock still reports a hovered icon after the pointer left" }
        }
        parkPointer()
    }

    private static var expectedDockEdge: DockEdge {
        switch UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") {
            case "left": return .left
            case "right": return .right
            default: return .bottom
        }
    }

    /// Top-left screen coordinates, as accessibility and `CGEvent` use.
    private static func axFrame(_ element: AXUIElement) -> CGRect? {
        guard let a = try? element.attributes([kAXPositionAttribute, kAXSizeAttribute]), let position = a.position, let size = a.size else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func cgPoint(_ cocoa: CGPoint) -> CGPoint {
        CGPoint(x: cocoa.x, y: NSScreen.screens[0].frame.height - cocoa.y)
    }

    private static func parkPointer() {
        movePointer(toCG: CGPoint(x: NSScreen.screens[0].frame.midX, y: 60))
    }

    private static func movePointer(toCG point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// Five moves over 0.2s, so the Dock's tracking sees the pointer travel.
    private static func glide(toCG target: CGPoint) {
        let start = CGEvent(source: nil)?.location ?? target
        for i in 1...5 {
            let t = CGFloat(i) / 5
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04 * Double(i)) {
                movePointer(toCG: CGPoint(x: start.x + (target.x - start.x) * t, y: start.y + (target.y - start.y) * t))
            }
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
            let view = step.run()
            guard !step.name.isEmpty else { runNext(); return }
            guard let view else { Logger.error { "snapshot: \(step.name) has no view" }; runNext(); return }
            save(view, step.name)
            captureScreen(view.window, step.name) { runNext() }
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
        if let error = writePng(rep, name + ".png") { return Logger.error { "snapshot: can't write \(name): \(error)" } }
        Logger.info { "snapshot: saved \(name)" }
    }

    /// The error, or nil once the file is written.
    private static func writePng(_ rep: NSBitmapImageRep, _ fileName: String) -> String? {
        guard let data = rep.representation(using: .png, properties: [:]) else { return "PNG encoding failed" }
        do { try data.write(to: directory.appendingPathComponent(fileName)) } catch { return error.localizedDescription }
        return nil
    }

    /// AltTab's own windows are included: a display filter only leaves out what `excludingWindows` names.
    private static func captureScreen(_ window: NSWindow?, _ name: String, _ done: @escaping () -> Void) {
        guard #available(macOS 14.0, *), let window, let screen = window.screen, let displayId = screen.number() else { done(); return }
        var finished = false
        let finish = { (error: String?) in
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                if let error { Logger.error { "snapshot: screen capture of \(name) failed: \(error)" } }
                done()
            }
        }
        let config = screenCaptureConfiguration(window.frame, screen)
        DispatchQueue.main.asyncAfter(deadline: .now() + screenDelay) {
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
                guard let display = content?.displays.first(where: { $0.displayID == displayId }) else {
                    finish(error?.localizedDescription ?? "display not found")
                    return
                }
                SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: config) { image, error in
                    guard let image else { finish(error?.localizedDescription ?? "no image"); return }
                    finish(writePng(NSBitmapImageRep(cgImage: image), name + "-screen.png"))
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + screenDelay + screenTimeout) { finish("timed out") }
    }

    /// `sourceRect` is in the display's points, with a top-left origin; `width`/`height` are output pixels.
    @available(macOS 14.0, *)
    private static func screenCaptureConfiguration(_ windowFrame: CGRect, _ screen: NSScreen) -> SCStreamConfiguration {
        let area = windowFrame.insetBy(dx: -shadowMargin, dy: -shadowMargin).intersection(screen.frame)
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
        config.width = Int(area.width * screen.backingScaleFactor)
        config.height = Int(area.height * screen.backingScaleFactor)
        config.showsCursor = false
        return config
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

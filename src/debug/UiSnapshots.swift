#if DEBUG
import Carbon.HIToolbox.Events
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
/// Self-checks each log one line, `snapshot: check <name>: ok`, `FAILED <facts>` or `skipped: <reason>`. They
/// hide and unhide the hovered app, fake the Screen Recording status for a moment, and put back every preference
/// they change. Keys are delivered inside AltTab, never posted, and no process is signalled.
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
        steps.append(("", { Switcher.showUi(); return nil }))
        steps.append(("switcher", { TilesPanel.shared.contentView }))
        // the last shown tile; with "Show apps with no open window: Show at the end" that is a windowless app's
        steps.append(("switcher-last-selected", { selectLastShownWindow(); return TilesPanel.shared.contentView }))
        addSwitcherCheckSteps()
        steps.append(("", { Switcher.hideUi(); return nil }))
        addTileContentCheckSteps()
        addAppWindowsPanelSteps()
        addLightModeSteps()
        addDockPreviewSteps()
        steps.append(("", { App.showSettingsWindow(); return nil }))
        for id in ["appearance", "controls", "general", "exceptions"] {
            steps.append(("settings-\(id)", { SettingsWindow.shared.navigateToSection(id); return SettingsWindow.shared.contentView }))
        }
        addSettingsPageCheckSteps()
        addSheet("shortcuts-when-active", { ControlsPage.showShortcutsSettings() }, { ControlsPage.shortcutsWhenActiveSheet })
        steps.append(("", { clickSettingsButton(NSLocalizedString("Check", comment: "")); return nil }))
        steps.append(("permissions-window", { PermissionsWindow.shared?.contentView }))
        steps.append(("", { checkFakedScreenRecordingStatus(); return nil }))
        steps.append(("", { PermissionsWindow.shared?.close(); clickSettingsButton(NSLocalizedString("Show", comment: "")); return nil }))
        steps.append(("debug-logs-window", { DebugLogsWindow.shared?.contentView }))
        steps.append(("", { checkDebugLogsCap(); return nil }))
        steps.append(("", { DebugLogsWindow.shared?.close(); clickSettingsButton(NSLocalizedString("Reset", comment: "")); return nil }))
        // answered with the first button, Cancel, so nothing is reset
        steps.append(("reset-confirmation", { SettingsWindow.shared.attachedSheet?.contentView }))
        addResetDialogKeySteps()
        steps.append(("", {
            if let sheet = SettingsWindow.shared.attachedSheet { SettingsWindow.shared.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
            App.showAboutWindow()
            return nil
        }))
        steps.append(("about", { AboutPanel.window?.contentView }))
        addAboutCheckSteps()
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
        let storedScope = storedPreference("appWindowsPanelSpaces")
        steps.append(("", { showAppWindowsPanelForBusiestApp(); return nil }))
        steps.append(("app-windows-panel", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", { setAppWindowsPanelScope(.currentSpace); return nil }))
        steps.append(("app-windows-panel-current-space", { AppWindowsPanel.shared?.contentView }))
        steps.append(("", {
            restorePreference("appWindowsPanelSpaces", storedScope)
            showAppWindowsPanelForBusiestApp(anchor: oneRowAnchor())
            return nil
        }))
        steps.append(("app-windows-panel-overflow", { checkOneRowPanel(); return AppWindowsPanel.shared?.contentView }))
        steps.append(("", { Switcher.showUi(); return nil }))
        steps.append(("", { checkAppWindowsPanelHiddenBySwitcher(); Switcher.hideUi(); return nil }))
    }

    private static func addLightModeSteps() {
        steps.append(("", { setAppAppearance(.aqua); Switcher.showUi(); return nil }))
        steps.append(("switcher-light", { TilesPanel.shared.contentView }))
        steps.append(("", { Switcher.hideUi(); showAppWindowsPanelForBusiestApp(); return nil }))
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
        guard let panel = AppWindowsPanel.shared, panel.isVisible, let pid = AppWindowsPanel.visiblePid else {
            check("plus-n-more", .skipped("no app windows panel"))
            return Logger.error { "snapshot: one-row app windows panel not shown" }
        }
        let cap = AppWindowsPanelLayout.heightMax(anchor: oneRowAnchor())
        if panel.frame.height > cap { Logger.error { "snapshot: one-row app windows panel is \(panel.frame.height)pt tall, over its \(cap)pt" } }
        checkOverflowLabel(panel, pid)
    }

    private static func checkOverflowLabel(_ panel: AppWindowsPanel, _ pid: pid_t) {
        let listed = AppWindowsSelection.select(Windows.list, pid: pid, currentSpaceOnly: Preferences.appWindowsPanelSpaces == .currentSpace,
            visibleSpaceIds: Spaces.visibleSpaces) { ($0.state, $0.application.state) }.count
        let shown = findAll(panel.contentView!, AppWindowTile.self).count
        guard shown < listed else { return check("plus-n-more", .skipped("the busiest app's \(listed) windows fit one row")) }
        guard let label = findAll(panel.contentView!, NSTextField.self).first(where: { !$0.isHidden && $0.stringValue.hasPrefix("+") }) else {
            return check("plus-n-more", .failed("\(shown) of \(listed) windows shown and no \"+N more\" label"))
        }
        check("plus-n-more", .ok(label.stringValue))
    }

    /// The last entry of the list can be one the filters hide, which the selection refuses without a word.
    private static func selectLastShownWindow() {
        guard let index = Windows.list.lastIndex(where: { $0.shouldShowTheUser }) else {
            return Logger.error { "snapshot: switcher-last-selected has no shown window to select" }
        }
        SwitcherSelection.updateSelectedAndHoveredWindowIndex(index)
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
        guard Preferences.dockPreviews else {
            ["auto-hide-dock", "hidden-app-dims", "fast-sweep"].forEach { check($0, .skipped("Dock previews are off in Settings")) }
            return Logger.info { "snapshot: Dock previews are off in Settings, Dock checks skipped" }
        }
        steps.append(("", { pickDockTargets(); revealDock(); return nil }))
        steps.append(("", { hoverDockTarget(); return nil }))
        steps.append(("dock-hover", { checkDockHover() }))
        steps.append(("", { glideToNeighbour(); return nil }))
        steps.append(("", { checkNeighbourThenEnterPanel(); return nil }))
        // an auto-hiding Dock hides on its own once the pointer is in the panel
        steps.append(("", { nil }))
        steps.append(("", { checkAutoHidingDock(); return nil }))
        steps.append(("", { checkOpenThenLeave(); return nil }))
        // one more settle: the panel closes only after a `DockPreviewsPolicy.checkInterval` tick plus its `leaveGrace`
        steps.append(("", { nil }))
        steps.append(("", { checkClosedAfterLeaving(); return nil }))
        addHiddenAppSteps()
        addFastSweepSteps()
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
        revealDock(at: icon)
    }

    private static func revealDock(at icon: CGRect) {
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
        let icon = DockPreviewsPolicy.cocoaRect(axFrame: axIcon, primaryScreenHeight: NSScreen.screens[0].frame.height)
        let screen = NSScreen.withMouse() ?? NSScreen.screens[0]
        let expected = AppWindowsPanelLayout.panelOrigin(panelSize: panel.frame.size,
            anchor: .dockItem(item: icon, edge: expectedDockEdge, gap: DockPreviewsPolicy.gap, screen: screen.visibleFrame))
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

    // MARK: - Self-check results

    private enum Outcome {
        case ok(String? = nil)
        case failed(String)
        case skipped(String)
    }

    /// One line per check, among the `snapshot:` lines `scripts/snapshot.sh` prints. It drops lines containing
    /// "saved", so no check says that word.
    private static func check(_ name: String, _ outcome: Outcome) {
        switch outcome {
            case .ok(let facts): Logger.info { "snapshot: check \(name): ok\(facts.map { " (\($0))" } ?? "")" }
            case .failed(let facts): Logger.error { "snapshot: check \(name): FAILED \(facts)" }
            case .skipped(let reason): Logger.info { "snapshot: check \(name): skipped: \(reason)" }
        }
    }

    // MARK: - Switcher checks

    private static var shiftWheelStart: (restore: CGPoint, y: CGFloat)?
    private static var hoverTarget: TileView?

    /// On the session the first steps opened. The pointer glides onto a tile and is parked again before the session
    /// ends.
    private static func addSwitcherCheckSteps() {
        steps.append(("", {
            checkButtonsActive()
            checkUpDownCentre()
            startShiftWheel()
            return nil
        }))
        steps.append(("", { checkShiftWheel(); glideOntoUnselectedTile(); return nil }))
        steps.append(("switcher-hover", { checkHover() }))
        steps.append(("", { checkCloseButtonTooltip(); parkPointer(); return nil }))
    }

    /// The tiles this render placed; a filtered-out window's tile has a zero frame.
    private static var shownTiles: [(index: Int, view: TileView)] {
        TileGrid.recycledViews.prefix(Windows.list.count).enumerated().compactMap { $0.element.frame == .zero ? nil : ($0.offset, $0.element) }
    }

    private static func checkButtonsActive() {
        let active = shownTiles.filter { $0.view.buttonsActive }.map { $0.index }
        let selected = SwitcherSession.current?.selectedIndex ?? -1
        check("buttons-active", active == [selected] ? .ok() : .failed("tiles \(active) have coloured buttons, the selected one is \(selected)"))
    }

    /// From the middle tile of a row that has one below it. Down lands on the tile under the start's centre, or
    /// the one whose centre is nearest it.
    private static func checkUpDownCentre() {
        let rows = TileGrid.rows
        guard rows.count >= 2 else { return check("up-down-centre", .skipped("the switcher has one row")) }
        let startRow = (rows.count - 1) / 2
        let start = rows[startRow][rows[startRow].count / 2]
        guard let startIndex = TileGrid.recycledViews.firstIndex(of: start) else { return check("up-down-centre", .failed("the start tile isn't pooled")) }
        SwitcherSelection.updateSelectedAndHoveredWindowIndex(startIndex)
        Switcher.cycleSelection(.down, allowWrap: false)
        let landed = TileGrid.recycledViews[SwitcherSession.current?.selectedIndex ?? startIndex]
        let x = start.frame.midX
        let nextRow = rows[startRow + 1]
        let nearest = nextRow.min { abs($0.frame.midX - x) < abs($1.frame.midX - x) }
        let underStart = nextRow.contains(landed) && landed.frame.minX <= x && x <= landed.frame.maxX
        guard landed === nearest || underStart else {
            return check("up-down-centre", .failed("from x=\(Int(x)) in row \(startRow), landed on x=\(Int(landed.frame.midX)), nearest is x=\(Int(nearest?.frame.midX ?? -1))"))
        }
        check("up-down-centre", .ok())
    }

    /// A mouse wheel with Shift held arrives as a horizontal scroll; the switcher turns it vertical
    /// (`ScrollView.scrollWheel`). It starts mid-range, so either direction moves the content.
    private static func startShiftWheel() {
        shiftWheelStart = nil
        let scrollView: ScrollView = TileGrid.scrollView
        let clip = scrollView.contentView
        let range = (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height
        guard range >= 2 else { return check("shift-wheel", .skipped("no overflow")) }
        guard let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: -3, wheel3: 0) else {
            return check("shift-wheel", .failed("couldn't make a scroll event"))
        }
        cgEvent.flags = .maskShift
        guard let event = NSEvent(cgEvent: cgEvent) else { return check("shift-wheel", .failed("couldn't make a scroll event")) }
        let restore = clip.bounds.origin
        clip.scroll(to: CGPoint(x: restore.x, y: (range / 2).rounded()))
        scrollView.reflectScrolledClipView(clip)
        shiftWheelStart = (restore, clip.bounds.origin.y)
        scrollView.scrollWheel(with: event)
    }

    private static func checkShiftWheel() {
        guard let start = shiftWheelStart else { return }
        let clip = TileGrid.scrollView.contentView
        check("shift-wheel", clip.bounds.origin.y != start.y ? .ok() : .failed("the content stayed at y=\(start.y)"))
        clip.scroll(to: start.restore)
        TileGrid.scrollView.reflectScrolledClipView(clip)
    }

    private static func glideOntoUnselectedTile() {
        let selected = SwitcherSession.current?.selectedIndex
        let visible = TileGrid.scrollView.documentVisibleRect
        hoverTarget = shownTiles.first { $0.index != selected && visible.contains(CGPoint(x: $0.view.frame.midX, y: $0.view.frame.midY)) }?.view
        guard let tile = hoverTarget else { return check("hover-highlight", .skipped("no unselected tile in view")) }
        glide(toCG: cgPoint(inTiles: CGPoint(x: tile.frame.midX, y: tile.frame.midY)))
    }

    private static func checkHover() -> NSView? {
        if let tile = hoverTarget {
            let layer = TileGrid.thumbnailUnderLayer.hoveredLayer
            let expected = tile.highlightFrame.offsetBy(dx: tile.frame.minX, dy: tile.frame.minY)
            check("hover-highlight", !layer.isHidden && layer.frame == expected ? .ok() : .failed("hover layer hidden: \(layer.isHidden), at \(layer.frame), tile at \(expected)"))
        }
        return TilesPanel.shared.contentView
    }

    /// The live window buttons a hover puts over a tile, shown here for the selected tile, then put back where the
    /// hover left them. AppKit draws a tooltip only from its own mouse tracking, which posted moves to an inactive
    /// app's panel don't reliably drive, so the check reads the button's tooltip text instead.
    private static func checkCloseButtonTooltip() {
        guard let tile = SwitcherSession.current.flatMap({ session in shownTiles.first { $0.index == session.selectedIndex } })?.view,
              tile.representedWindow?.offers(.close) == true else { return check("tooltip", .skipped("the selected tile has no close button")) }
        let overlay = TileGrid.thumbnailOverView
        let hovered = overlay.isShowingWindowControls ? overlay.previousTarget : nil
        overlay.showWindowControls(for: tile)
        let button = overlay.windowControlButtons[0]
        let centre = CGPoint(x: tile.frame.minX + tile.buttonsOrigin.x + TrafficLightButton.size / 2, y: tile.frame.minY + tile.buttonsOrigin.y + TrafficLightButton.size / 2)
        let overTile = !button.isHidden && button.frame.contains(centre)
        let tooltip = button.toolTip
        if let hovered { overlay.showWindowControls(for: hovered) } else { overlay.hideWindowControls() }
        check("tooltip", overTile && tooltip == NSLocalizedString("Close window", comment: "") ? .ok()
            : .failed("close button shown over the tile: \(overTile), tooltip \"\(tooltip ?? "")\""))
    }

    /// A point of the tiles' document view, as `CGEvent` places the pointer.
    private static func cgPoint(inTiles point: CGPoint) -> CGPoint {
        let inWindow = TileGrid.scrollView.documentView!.convert(point, to: nil)
        return cgPoint(TilesPanel.shared.convertPoint(toScreen: inWindow))
    }

    // MARK: - Tile content checks

    private static var shadowWindow: (window: Window, previous: CALayerContents?)?

    /// App Name titles on one session; on the next, a tile's first capture, a Hebrew title and wide badges. Each
    /// session ends with a refresh, which gives the tiles their real titles and badges back.
    private static func addTileContentCheckSteps() {
        var savedTitles: String?
        steps.append(("", {
            savedTitles = storedPreference("showTitles")
            Preferences.set("showTitles", ShowTitlesPreference.appName.indexAsString)
            Switcher.showUi()
            return nil
        }))
        steps.append(("", {
            checkAppNameFullTile()
            Switcher.hideUi()
            restorePreference("showTitles", savedTitles)
            return nil
        }))
        steps.append(("", { Switcher.showUi(); return nil }))
        steps.append(("", { startFirstCaptureShadow(); return nil }))
        steps.append(("", { nil }))
        steps.append(("switcher-rtl-badges", {
            checkFirstCaptureShadow()
            checkRightToLeftTitle()
            checkBadgesFit()
            return TilesPanel.shared.contentView
        }))
        steps.append(("", { Switcher.refreshUi(); Switcher.hideUi(); return nil }))
    }

    /// The persisted value, nil when the default applies.
    private static func storedPreference(_ key: String) -> String? {
        UserDefaults.standard.persistentDomain(forName: App.bundleIdentifier)?[key] as? String
    }

    /// Back to the stored value, or to no stored value, so a run leaves nothing behind.
    private static func restorePreference(_ key: String, _ saved: String?) {
        guard let saved else { return Preferences.remove(key) }
        Preferences.set(key, saved)
    }

    /// With App Name titles a windowless app's tile has a title row, so its highlight covers the whole tile.
    private static func checkAppNameFullTile() {
        guard let index = Windows.list.indices.first(where: { Windows.list[$0].isWindowlessApp && Windows.list[$0].shouldShowTheUser }),
              index < TileGrid.recycledViews.count else { return check("app-name-full-tile", .skipped("no windowless app in the switcher")) }
        SwitcherSelection.updateSelectedAndHoveredWindowIndex(index)
        let tile = TileGrid.recycledViews[index]
        let highlight = TileGrid.thumbnailUnderLayer.selectedLayer
        check("app-name-full-tile", !highlight.isHidden && highlight.frame == tile.frame ? .ok() : .failed("highlight \(highlight.frame), tile \(tile.frame)"))
    }

    /// A captured window, the selected one if it can be, loses its capture so its tile draws the placeholder
    /// without a shadow, then gets a fresh capture, which must bring the shadow.
    private static func startFirstCaptureShadow() {
        shadowWindow = nil
        let capturable = { (window: Window) in window.shouldShowTheUser && !window.isWindowlessApp && !window.isMinimized && window.thumbnail != nil }
        guard let window = SwitcherSelection.selectedWindow().flatMap({ capturable($0) ? $0 : nil }) ?? Windows.list.first(where: capturable) else {
            return check("shadow-after-first-capture", .skipped("no captured window in the switcher"))
        }
        let previous = window.thumbnail
        window.thumbnail = nil
        Switcher.refreshUi(true)
        guard !WindowThumbnails.refreshAsync([window], .refreshUiAfterExternalEvent).isEmpty else {
            window.thumbnail = previous
            Switcher.refreshUi(true)
            return check("shadow-after-first-capture", .skipped("the window can't be captured now"))
        }
        shadowWindow = (window, previous)
    }

    private static func checkFirstCaptureShadow() {
        guard let pending = shadowWindow else { return }
        shadowWindow = nil
        let window = pending.window
        // a capture that never lands would leave the later app windows panel pictures without this window's
        defer { if window.thumbnail == nil { window.thumbnail = pending.previous } }
        guard let tile = TileGrid.recycledViews.first(where: { $0.representedWindow === window }) else {
            return check("shadow-after-first-capture", .failed("the window's tile is gone"))
        }
        guard window.thumbnail != nil else { return check("shadow-after-first-capture", .failed("no capture landed within 1.6s")) }
        let shadow = tile.debugThumbnailShadow
        check("shadow-after-first-capture", !shadow.isHidden && shadow.frame == tile.thumbnail.frame ? .ok()
            : .failed("shadow hidden: \(shadow.isHidden), at \(shadow.frame), thumbnail at \(tile.thumbnail.frame)"))
    }

    /// A title in a right-to-left script reads from the right, so its final "?" lands at the left end, next to
    /// the icon. Measured from TextKit's layout of the label's own string and width.
    private static func checkRightToLeftTitle() {
        guard let label = shownTiles.first(where: { !$0.view.label.isHidden })?.view.label else {
            return check("rtl-title", .skipped("no tile shows a title"))
        }
        let current = label.attributedStringValue
        let text = NSAttributedString(string: "מה חדש?", attributes: current.length > 0 ? current.attributes(at: 0, effectiveRange: nil) : [:])
        label.attributedStringValue = text
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let lefts = (0..<text.length).map {
            layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: NSRange(location: $0, length: 1), actualCharacterRange: nil), in: container).minX
        }
        let leftmost = lefts.indices.min { lefts[$0] < lefts[$1] }
        check("rtl-title", leftmost == text.length - 1 ? .ok() : .failed("the leftmost glyph is character \(leftmost ?? -1) of \(text.length), left edges \(lefts.map { Int($0) })"))
    }

    /// Labels wider than "8888" widen the badge, which must hold the whole label and stay on its tile.
    private static func checkBadgesFit() {
        let tiles = shownTiles.map { $0.view }
        guard tiles.count >= 2 else { return check("badge-fits", .skipped("fewer than 2 tiles")) }
        let problems = zip(["WWWW", "👍🏽"], tiles).compactMap { text, tile -> String? in
            tile.updateDockLabelIcon(text)
            let badge = tile.dockLabelIcon
            let needed = badge.debugTextWidthWithPadding
            guard badge.frame.width < needed || !tile.bounds.contains(badge.frame) else { return nil }
            return "\(text): badge \(badge.frame) needs \(needed)pt, tile \(tile.bounds)"
        }
        check("badge-fits", problems.isEmpty ? .ok() : .failed(problems.joined(separator: "; ")))
    }

    // MARK: - Dock preview checks

    private static func checkAutoHidingDock() {
        guard dockTarget != nil else { return check("auto-hide-dock", .skipped("no Dock target")) }
        guard UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") == true else { return check("auto-hide-dock", .skipped("the Dock doesn't auto-hide")) }
        let hid = dockList.flatMap { axFrame($0) }.map { !NSScreen.screens[0].frame.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false
        let dock = hid ? "the Dock hid" : "the Dock stayed revealed"
        check("auto-hide-dock", AppWindowsPanel.visiblePid != nil ? .ok("\(dock), the panel stayed") : .failed("the panel closed with the pointer in it; \(dock)"))
    }

    private static var dockTargetWasHidden = false

    /// The hovered app hidden: its tiles are dimmed like a minimized window's. An app the run hid is shown again
    /// after.
    private static func addHiddenAppSteps() {
        steps.append(("", {
            dockTargetWasHidden = dockTarget.flatMap { target in Applications.list.first { $0.pid == target.pid } }?.isHidden == true
            if !dockTargetWasHidden { dockTarget.flatMap { NSRunningApplication(processIdentifier: $0.pid) }?.hide() }
            return nil
        }))
        steps.append(("", { revealDock(); return nil }))
        steps.append(("", {
            if let icon = dockTarget.flatMap({ axFrame($0.element) }) { glide(toCG: CGPoint(x: icon.midX, y: icon.midY)) }
            return nil
        }))
        steps.append(("", { checkHiddenAppDims(); parkPointer(); AppWindowsPanel.hide(); return nil }))
    }

    private static func checkHiddenAppDims() {
        guard let target = dockTarget else { return check("hidden-app-dims", .skipped("no Dock target")) }
        defer { if !dockTargetWasHidden { NSRunningApplication(processIdentifier: target.pid)?.unhide() } }
        let hidden = Applications.list.first { $0.pid == target.pid }?.isHidden == true
        guard let panel = AppWindowsPanel.shared, AppWindowsPanel.visiblePid == target.pid else {
            return check("hidden-app-dims", .failed("no Dock preview for \(target.name), hidden: \(hidden)"))
        }
        let opacities = findAll(panel.contentView!, AppWindowTile.self).map { $0.debugThumbnailOpacity }
        check("hidden-app-dims", !opacities.isEmpty && opacities.allSatisfy { $0 == NativeLook.dimmedOpacity } ? .ok()
            : .failed("hidden: \(hidden), thumbnail opacities \(opacities), dimmed is \(NativeLook.dimmedOpacity)"))
    }

    /// A quick pass along the Dock, 40ms per icon, must leave no preview of an app the pointer already left.
    private static func addFastSweepSteps() {
        var icons = [CGRect]()
        steps.append(("", {
            icons = sweepIcons()
            if let first = icons.first { revealDock(at: first) }
            return nil
        }))
        steps.append(("", { sweep(icons); return nil }))
        steps.append(("", { nil }))
        steps.append(("", { parkPointer(); AppWindowsPanel.hide(); return nil }))
    }

    /// Up to 8 neighbouring app icons.
    private static func sweepIcons() -> [CGRect] {
        guard let items = dockList.flatMap({ try? $0.attributes([kAXChildrenAttribute]) })?.children else { return [] }
        return Array(items.compactMap { element -> CGRect? in
            guard (try? element.attributes([kAXSubroleAttribute]))?.subrole == kAXApplicationDockItemSubrole else { return nil }
            return axFrame(element)
        }.prefix(8))
    }

    private static func sweep(_ icons: [CGRect]) {
        guard icons.count >= 5 else { return check("fast-sweep", .skipped("fewer than 5 app icons in the Dock")) }
        for (i, icon) in icons.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04 * Double(i)) { movePointer(toCG: CGPoint(x: icon.midX, y: icon.midY)) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04 * Double(icons.count) + 0.8) { checkSweepSettled() }
    }

    /// Icons move under a magnifying Dock, so the app under the pointer is the one the Dock reports as hovered.
    private static func checkSweepSettled() {
        let shown = AppWindowsPanel.visiblePid
        var hovered: pid_t?
        if let element = dockList.flatMap({ try? $0.attributes([kAXSelectedChildrenAttribute]) })?.selectedChildren?.first,
           let url = (try? element.attributes([kAXURLAttribute]))?.url {
            // by bundle id, as `pickDockTargets` does: Safari runs from a different path than its Dock URL
            let bundleId = Bundle(url: url)?.bundleIdentifier
            hovered = Applications.list.first { $0.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path || (bundleId != nil && $0.bundleIdentifier == bundleId) }?.pid
        }
        guard let shown, shown != hovered else { return check("fast-sweep", .ok(shown == nil ? "no preview" : "the hovered app's preview")) }
        check("fast-sweep", .failed("preview of pid \(shown) with \(hovered.map { "pid \($0)" } ?? "no app") under the pointer"))
    }

    // MARK: - Settings checks

    private static var exceptionsTable: NSTableView? {
        SettingsWindow.shared.contentView.flatMap { findAll($0, NSTableView.self).first { !($0.dataSource is SettingsWindow) } }
    }

    private static var bundleIdField: NSTextField? {
        SettingsWindow.shared.contentView.flatMap { findAll($0, NSTextField.self).first { $0.placeholderString == NSLocalizedString("e.g. com.example.app", comment: "") } }
    }

    /// On the Exceptions page the page steps end on, then two other pages; back to Exceptions after, so the
    /// following sheets' screen pictures keep the same page behind them.
    private static func addSettingsPageCheckSteps() {
        steps.append(("", {
            checkExceptionsDivider()
            checkExceptionsKeyboard()
            checkBundleIdField()
            return nil
        }))
        steps.append(("", { checkPageGaps(); SettingsWindow.shared.navigateToSection("exceptions"); return nil }))
    }

    /// Found by structure, the middle of the card's [list | divider | editor] row (`ExceptionsPage.makeListEditorCard`).
    private static func checkExceptionsDivider() {
        let row = SettingsWindow.shared.contentView.map { findAll($0, ClippedCard.self) }?.lazy
            .compactMap { card in card.subviews.lazy.compactMap { $0 as? NSStackView }.first { $0.arrangedSubviews.count == 3 }.map { (card, $0) } }.first
        guard let card = row?.0, let divider = row?.1.arrangedSubviews[1] else {
            return check("divider-height", .failed("the Exceptions card with its list, divider and editor isn't on the page"))
        }
        let height = divider.convert(divider.bounds, to: card).height
        check("divider-height", abs(height - card.bounds.height) < 0.5 ? .ok() : .failed("the divider is \(height)pt tall in a \(card.bounds.height)pt card"))
    }

    /// Down moves the table's selection, and the editor follows it. The selection is put back after.
    private static func checkExceptionsKeyboard() {
        guard let table = exceptionsTable, let field = bundleIdField, let window = table.window else {
            return check("exceptions-keyboard", .failed("the Exceptions table or its Bundle ID field isn't on the page"))
        }
        guard table.numberOfRows >= 2 else { return check("exceptions-keyboard", .skipped("fewer than 2 exceptions")) }
        let original = table.selectedRow
        if original == table.numberOfRows - 1 { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        let before = (row: table.selectedRow, id: field.stringValue)
        if let down = keyEvent(window, "\u{F701}", kVK_DownArrow, [.numericPad, .function]) { table.keyDown(with: down) }
        let after = (row: table.selectedRow, id: field.stringValue)
        table.selectRowIndexes(IndexSet(integer: max(original, 0)), byExtendingSelection: false)
        check("exceptions-keyboard", after.row == before.row + 1 && after.id != before.id ? .ok()
            : .failed("row \(before.row) → \(after.row), Bundle ID \"\(before.id)\" → \"\(after.id)\""))
    }

    /// The field's two refusals: an empty id reverts, another entry's id selects that entry. Neither writes the
    /// preference. The selection is put back after.
    private static func checkBundleIdField() {
        guard let table = exceptionsTable, let field = bundleIdField else {
            return check("bundle-id-field", .failed("the Exceptions table or its Bundle ID field isn't on the page"))
        }
        let ids = Preferences.exceptions.map { $0.bundleIdentifier }
        let row = table.selectedRow
        guard ids.indices.contains(row), let other = ids.indices.first(where: { ids[$0] != ids[row] }) else {
            return check("bundle-id-field", .skipped("fewer than 2 distinct exceptions"))
        }
        let stored = UserDefaults.standard.string(forKey: "exceptions")
        field.stringValue = ""
        field.sendAction(field.action, to: field.target)
        let reverted = field.stringValue == ids[row]
        field.stringValue = ids[other]
        field.sendAction(field.action, to: field.target)
        let selectedOther = table.selectedRow == other
        let unchanged = UserDefaults.standard.string(forKey: "exceptions") == stored
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        check("bundle-id-field", reverted && selectedOther && unchanged ? .ok()
            : .failed("empty id reverted: \(reverted), another entry's id selected it: \(selectedOther), preference unchanged: \(unchanged)"))
    }

    /// The space between consecutive table groups, top to bottom, on each page.
    private static func checkPageGaps() {
        let gaps = ["appearance", "general"].map { id -> [Int] in
            SettingsWindow.shared.navigateToSection(id)
            let groups = findAll(SettingsWindow.shared.contentView!, TableGroupView.self).map { $0.convert($0.bounds, to: nil) }.sorted { $0.maxY > $1.maxY }
            return zip(groups, groups.dropFirst()).map { Int(($0.minY - $1.maxY).rounded()) }
        }
        let facts = "Appearance \(gaps[0])pt, General \(gaps[1])pt"
        check("appearance-vs-general-gaps", Set(gaps.joined()).count == 1 ? .ok(facts) : .failed(facts))
    }

    /// The menubar callout and the permissions window drawn for Screen Recording off, then on, from a faked
    /// status; the real one is put back.
    private static func checkFakedScreenRecordingStatus() {
        let real = ScreenRecordingPermission.status
        defer {
            ScreenRecordingPermission.debugSetStatus(real)
            Menubar.refreshPermissionCallout()
            PermissionsWindow.updatePermissionViews()
        }
        ScreenRecordingPermission.debugSetStatus(.notGranted)
        Menubar.refreshPermissionCallout()
        let items = Menubar.debugPermissionCalloutItems
        let facts = items.map { "\($0.isSeparatorItem ? "separator" : "\"\($0.title)\"") hidden: \($0.isHidden)" }.joined(separator: ", ")
        check("screen-recording-off", !items.isEmpty && !items.contains { $0.isHidden } ? .ok(facts) : .failed(facts.isEmpty ? "no callout items" : facts))
        guard let window = PermissionsWindow.shared, window.isVisible else { return check("permissions-resize", .skipped("the permissions window isn't open")) }
        PermissionsWindow.updatePermissionViews()
        let live = window.frame
        ScreenRecordingPermission.debugSetStatus(.granted)
        PermissionsWindow.updatePermissionViews()
        let granted = window.frame
        check("permissions-resize", live.maxY == granted.maxY && live.height != granted.height ? .ok()
            : .failed("with Screen Recording live \(live), granted \(granted)"))
    }

    /// The window keeps `maxEntries` lines once a trim runs, which waits for `trimSlack` more; so the feed ends
    /// on the line that triggers it.
    private static func checkDebugLogsCap() {
        guard let window = DebugLogsWindow.shared, window.isVisible, let root = window.contentView else {
            return check("debug-logs-cap", .skipped("the Debug Logs window isn't open"))
        }
        // with the Error filter on, the fed debug lines skip the text view; closing the window resets the filter
        if let filter = findAll(root, NSSegmentedControl.self).first {
            filter.selectedSegment = filter.segmentCount - 1
            filter.sendAction(filter.action, to: filter.target)
        }
        let (maxEntries, trimSlack) = DebugLogsWindow.debugLimits
        let count = maxEntries + trimSlack + 1 - window.debugEntries.count
        guard count > maxEntries else { return check("debug-logs-cap", .skipped("over \(trimSlack) lines already in the window")) }
        (0..<count).forEach { window.debugAppend("cap-check line \($0)") }
        let kept = window.debugEntries
        let first = "cap-check line \(count - maxEntries)"
        let last = "cap-check line \(count - 1)"
        check("debug-logs-cap", kept.count == maxEntries && kept.first == first && kept.last == last ? .ok()
            : .failed("\(count) lines fed, \(kept.count) kept, from \"\(kept.first ?? "")\" to \"\(kept.last ?? "")\""))
    }

    // MARK: - Reset dialog keys

    private static var resetKeysBlocked: String?
    private static var resetKeyProblems = [String]()
    private static var settingsBeforeResetKeys: NSDictionary?

    /// Escape, then Return on the dialog opened again: each must answer Cancel, the default button. They go through
    /// `NSApp.sendEvent`, the path of a real key press, so the app's local event monitors see them. Neither is sent
    /// when the Reset button answers one of them, which would reset the settings and restart.
    private static func addResetDialogKeySteps() {
        steps.append(("", { pressEscapeOnResetDialog(); return nil }))
        steps.append(("", {
            endResetDialogIfOpen("Escape")
            if resetKeysBlocked == nil { clickSettingsButton(NSLocalizedString("Reset", comment: "")) }
            return nil
        }))
        steps.append(("", {
            if resetKeysBlocked == nil, let sheet = SettingsWindow.shared.attachedSheet, let enter = keyEvent(sheet, "\r", kVK_Return) { NSApp.sendEvent(enter) }
            return nil
        }))
        // the existing step after this one answers the dialog and opens About in one turn, so it gets a dialog again
        steps.append(("", {
            endResetDialogIfOpen("Return")
            logResetDialogKeys()
            clickSettingsButton(NSLocalizedString("Reset", comment: ""))
            return nil
        }))
    }

    private static func pressEscapeOnResetDialog() {
        resetKeysBlocked = nil
        resetKeyProblems = []
        settingsBeforeResetKeys = settingsSnapshot()
        guard let sheet = SettingsWindow.shared.attachedSheet, let root = sheet.contentView else { resetKeysBlocked = "no reset dialog"; return }
        let buttons = findAll(root, NSButton.self)
        let cancel = buttons.first { $0.title == NSLocalizedString("Cancel", comment: "") }
        guard let reset = buttons.first(where: { $0.title == NSLocalizedString("Reset", comment: "") }) else { resetKeysBlocked = "no Reset button in the dialog"; return }
        guard !["\r", "\u{1b}"].contains(reset.keyEquivalent) else { resetKeysBlocked = "the Reset button answers Return or Escape"; return }
        if cancel?.keyEquivalent != "\r" { resetKeyProblems.append("Cancel isn't the default button") }
        if let escape = keyEvent(sheet, "\u{1b}", kVK_Escape) { NSApp.sendEvent(escape) }
    }

    private static func endResetDialogIfOpen(_ key: String) {
        guard resetKeysBlocked == nil, let sheet = SettingsWindow.shared.attachedSheet else { return }
        resetKeyProblems.append("\(key) left the dialog open")
        SettingsWindow.shared.endSheet(sheet, returnCode: .alertFirstButtonReturn)
    }

    private static func logResetDialogKeys() {
        if let blocked = resetKeysBlocked { return check("reset-dialog-keys", .failed(blocked)) }
        if settingsSnapshot() != settingsBeforeResetKeys { resetKeyProblems.append("the settings changed") }
        check("reset-dialog-keys", resetKeyProblems.isEmpty ? .ok() : .failed(resetKeyProblems.joined(separator: "; ")))
    }

    /// The stored settings without window frames, which AppKit stores as windows move.
    private static func settingsSnapshot() -> NSDictionary {
        NSDictionary(dictionary: (UserDefaults.standard.persistentDomain(forName: App.bundleIdentifier) ?? [:]).filter { !$0.key.hasPrefix("NSWindow Frame") })
    }

    // MARK: - About and ⌘,

    private static var commandCommaProblems = [String]()
    private static var aboutWhileHidden: (window: NSWindow, isNew: Bool)?
    private static var aboutOpenedWhileHidden = false

    /// ⌘, from About, then from Debug Logs, must bring Settings forward. Then About, opened the way the menubar
    /// opens it while AltTab is hidden and closed again, must leave AltTab hidden.
    private static func addAboutCheckSteps() {
        steps.append(("", { commandCommaProblems = []; pressCommandComma(AboutPanel.window, "About"); return nil }))
        steps.append(("", { checkSettingsKey("About"); App.showDebugLogsWindow(); return nil }))
        steps.append(("", { pressCommandComma(DebugLogsWindow.shared, "Debug Logs"); return nil }))
        steps.append(("", {
            checkSettingsKey("Debug Logs")
            check("cmd-comma", commandCommaProblems.isEmpty ? .ok() : .failed(commandCommaProblems.joined(separator: "; ")))
            DebugLogsWindow.shared?.close()
            return nil
        }))
        steps.append(("", {
            SettingsWindow.shared?.close()
            AboutPanel.window?.close()
            App.shared.hide(nil)
            return nil
        }))
        steps.append(("", { openAboutWhileHidden(); return nil }))
        steps.append(("", {
            aboutOpenedWhileHidden = aboutWhileHidden?.window.isVisible == true
            aboutWhileHidden?.window.close()
            return nil
        }))
        steps.append(("", { checkAboutHid(); return nil }))
    }

    /// The About window is whichever one this call puts up, which need not be the one `AboutPanel` holds.
    private static func openAboutWhileHidden() {
        let before = NSApp.windows
        NSApp.sendAction(#selector(App.showAboutWindow), to: App.self as AnyObject, from: nil)
        let new = NSApp.windows.first { w in !before.contains { $0 === w } }
        aboutWhileHidden = (new ?? AboutPanel.window).map { ($0, new != nil && new !== AboutPanel.window) }
    }

    private static func checkAboutHid() {
        let facts = aboutWhileHidden?.isNew == true ? "; AppKit made a new About window, not the one AboutPanel watches for its close" : ""
        guard let about = aboutWhileHidden, aboutOpenedWhileHidden else {
            return check("about-hides", .failed("About didn't show from the hidden state (window found: \(aboutWhileHidden != nil), AltTab hidden: \(NSApp.isHidden))\(facts)"))
        }
        check("about-hides", NSApp.isHidden && !about.window.isVisible ? .ok() : .failed("AltTab still shown after About closed\(facts)"))
    }

    /// The way AppKit routes a key equivalent: the window's views, then the main menu.
    private static func pressCommandComma(_ window: NSWindow?, _ name: String) {
        guard let window, window.isVisible else { return commandCommaProblems.append("\(name) isn't open") }
        if !window.isKeyWindow { commandCommaProblems.append("\(name) wasn't key") }
        guard let event = keyEvent(window, ",", kVK_ANSI_Comma, .command) else { return }
        if !window.performKeyEquivalent(with: event) && NSApp.mainMenu?.performKeyEquivalent(with: event) != true {
            commandCommaProblems.append("nothing took ⌘, in \(name)")
        }
    }

    private static func checkSettingsKey(_ from: String) {
        if SettingsWindow.shared?.isKeyWindow != true { commandCommaProblems.append("Settings isn't key after ⌘, in \(from)") }
    }

    // MARK: - Helpers

    /// A key press made for one of AltTab's windows and delivered inside AltTab, never posted where another app
    /// could receive it.
    private static func keyEvent(_ window: NSWindow, _ characters: String, _ keyCode: Int, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: UInt16(keyCode))
    }

    private static func findAll<T: NSView>(_ view: NSView, _ type: T.Type) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { findAll($0, type) }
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

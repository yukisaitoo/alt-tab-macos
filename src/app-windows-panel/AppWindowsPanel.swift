import Cocoa

/// A floating panel listing one app's windows with live thumbnails (see `AppWindowsPanelSpecs.md`). It never
/// activates AltTab or becomes key, so the app the user is in keeps focus. It is never shown together with the
/// switcher: while a switcher session is open, `CursorEvents` swallows every click outside `TilesPanel`. Hiding
/// when the pointer leaves belongs to its trigger (`DockPreviews`).
final class AppWindowsPanel: NSPanel {
    private(set) static var shared: AppWindowsPanel?
    private let windowsView = AppWindowsView()
    private let repaintCoalescer = RepaintCoalescer()
    private var pid: pid_t?
    private var anchor = AppWindowsPanelAnchor.centered(screen: .zero)
    private var listedWindowIds = Set<CGWindowID>()
    private var clickMonitor: Any?
    /// Bumped on every show and hide, so a fade that finishes late can't act on a panel shown again since.
    private var fadeGeneration = 0
    private static let fadeInDuration = 0.12
    private static let fadeOutDuration = 0.15

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    convenience init() {
        self.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: false)
        applyFloatingPanelChrome()
        collectionBehavior.formUnion([.transient, .fullScreenAuxiliary])
        // above the Dock, below the switcher's `.popUpMenu`
        level = .statusBar
        hasShadow = true
        contentView = windowsView
        windowsView.onFocus = { [weak self] in self?.dismiss() }
    }

    // MARK: - Entry points

    static func show(_ application: Application, anchor: AppWindowsPanelAnchor) {
        guard !SwitcherSession.isActive else { return }
        let panel = shared ?? AppWindowsPanel()
        shared = panel
        panel.present(application, anchor)
    }

    static func hide() {
        shared?.dismiss()
    }

    /// The app the panel is showing, while it is on screen.
    static var visiblePid: pid_t? {
        guard let panel = shared, panel.isVisible else { return nil }
        return panel.pid
    }

    static func refreshIfVisible() {
        guard visiblePid != nil else { return }
        shared?.requestRefresh()
    }

    static func thumbnailDidChange(_ window: Window) {
        guard let pid = visiblePid, window.application.pid == pid else { return }
        shared?.requestRefresh()
    }

    /// Whether a window-event refresh that the switcher would skip while closed should still run. An empty list
    /// comes from events that don't name their windows (a window un-minimized, Spaces re-synced), so it counts.
    static func wantsRefresh(for wids: [CGWindowID]) -> Bool {
        guard visiblePid != nil, let panel = shared else { return false }
        return wids.isEmpty || wids.contains { panel.listedWindowIds.contains($0) }
    }

    // MARK: - Showing and hiding

    private func present(_ application: Application, _ anchor: AppWindowsPanelAnchor) {
        pid = application.pid
        self.anchor = anchor
        let windows = refresh()
        guard self.pid != nil else { return }
        fadeIn()
        installClickMonitor()
        WindowThumbnails.refreshAsync(windows, .refreshUiAfterExternalEvent, force: true)
    }

    private func dismiss() {
        guard pid != nil else { return }
        pid = nil
        listedWindowIds = []
        removeClickMonitor()
        fadeOut()
        DockPreviews.panelDidHide()
    }

    /// Only a panel coming on screen fades in; moving from one Dock icon to the next keeps it up. A panel still
    /// fading out counts as coming on screen again.
    private func fadeIn() {
        fadeGeneration &+= 1
        ignoresMouseEvents = false
        guard !isVisible || alphaValue < 1 else { return }
        if !isVisible {
            alphaValue = 0
            windowsView.resetHover()
        }
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeInDuration
            animator().alphaValue = 1
        }
    }

    /// The images are released once the panel is gone, so tiles don't go blank while it fades.
    private func fadeOut() {
        fadeGeneration &+= 1
        guard Preferences.fadeOutAnimation else {
            orderOut(nil)
            windowsView.releaseImages()
            windowsView.resetHover()
            return
        }
        let generation = fadeGeneration
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.fadeOutDuration
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.fadeGeneration == generation else { return }
            self.orderOut(nil)
            self.windowsView.releaseImages()
            self.windowsView.resetHover()
        })
    }

    private func requestRefresh() {
        repaintCoalescer.request { [weak self] in
            guard let self, self.isVisible else { return }
            self.refresh()
        }
    }

    /// Re-reads the app's windows, redraws, and resizes the panel. Hides it once the app is gone or has no window
    /// left to list.
    @discardableResult
    private func refresh() -> [Window] {
        guard let pid, let application = Applications.list.first(where: { $0.pid == pid }) else {
            dismiss()
            return []
        }
        let windows = AppWindowsSelection.select(Windows.list, pid: pid,
            currentSpaceOnly: Preferences.appWindowsPanelSpaces == .currentSpace,
            visibleSpaceIds: Spaces.visibleSpaces) { ($0.state, $0.application.state) }
        guard !windows.isEmpty else {
            dismiss()
            return []
        }
        listedWindowIds = Set(windows.compactMap { $0.cgWindowId })
        Logger.debug { "app windows panel pid:\(pid) windows:\(windows.map { "\($0.title)\($0.isMinimized ? " (minimized)" : "")\($0.thumbnail == nil ? " (no thumbnail)" : "")" })" }
        let size = windowsView.update(application, windows, widthMax: screenFrame.width * AppWindowsPanelLayout.maxWidthRatio)
        let newFrame = NSRect(origin: AppWindowsPanelLayout.panelOrigin(panelSize: size, anchor: anchor), size: size)
        if frame != newFrame { setFrame(newFrame, display: true) }
        return windows
    }

    private var screenFrame: CGRect {
        switch anchor {
            case .centered(let screen): return screen
            case .dockItem(_, _, _, let screen): return screen
        }
    }

    // MARK: - Dismissal

    /// Clicks in other apps only; clicks in the panel never reach a global monitor.
    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.dismiss()
        }
    }

    private func removeClickMonitor() {
        guard let clickMonitor else { return }
        NSEvent.removeMonitor(clickMonitor)
        self.clickMonitor = nil
    }
}

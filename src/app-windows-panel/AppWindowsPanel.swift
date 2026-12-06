import Cocoa

/// A floating panel listing one app's windows with live thumbnails (see `AppWindowsPanelSpecs.md`). It never
/// activates AltTab or becomes key, so the app the user is in keeps focus. It is never shown together with the
/// switcher: `show` refuses while a switcher session is open, and `Switcher.showUiOrCycleSelection` hides it. Hiding
/// when the pointer leaves belongs to its trigger (`DockPreviews`).
final class AppWindowsPanel: NSPanel {
    private(set) static var shared: AppWindowsPanel?
    private let windowsView = AppWindowsView()
    private let repaintCoalescer = RepaintCoalescer()
    private var pid: pid_t?
    private var anchor = AppWindowsPanelAnchor.centered(screen: .zero)
    private var listedWindowIds = Set<CGWindowID>()
    private var shownWindowIds = Set<CGWindowID>()
    private var clickMonitor: Any?
    /// The windows whose captures the panel waits for before fading in, and the wait's timeout.
    private var awaitedThumbnails = Set<CGWindowID>()
    private var fadeInWork: DispatchWorkItem?
    private var fadeInWaitStart = TimeInterval(0)
    private static let fadeInDuration = 0.12
    private static let captureWaitInMs = 100

    override var canBecomeKey: Bool { false }

    convenience init() {
        self.init(contentRect: .zero, styleMask: .nonactivatingPanel, backing: .buffered, defer: false)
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
        guard let pid = visiblePid, window.application.pid == pid, let panel = shared else { return }
        guard let wid = window.cgWindowId, panel.awaitedThumbnails.remove(wid) != nil else {
            panel.requestRefresh()
            return
        }
        if panel.awaitedThumbnails.isEmpty { panel.fadeInWithFreshThumbnails("capture") }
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
        guard !windows.isEmpty else { return }
        let comingOnScreen = !isVisible || fadeInWork != nil
        if !isVisible { orderFrontInvisible() }
        installClickMonitor()
        let capturedIds = WindowThumbnails.refreshAsync(windows, .refreshUiAfterExternalEvent)
        guard comingOnScreen else { return }
        fadeInAfterCaptures(capturedIds)
    }

    private func dismiss() {
        guard pid != nil else { return }
        pid = nil
        listedWindowIds = []
        shownWindowIds = []
        awaitedThumbnails = []
        fadeInWork?.cancel()
        fadeInWork = nil
        removeClickMonitor()
        orderOut(nil)
        windowsView.releaseImages()
        windowsView.resetHover()
        DockPreviews.panelDidHide()
    }

    /// On screen at once, so `visiblePid` and the hover tracking in `DockPreviews` see it, but invisible until
    /// `fadeIn`.
    private func orderFrontInvisible() {
        alphaValue = 0
        windowsView.resetHover()
        orderFrontRegardless()
    }

    /// Only a panel coming on screen waits and fades in; moving from one Dock icon to the next keeps it up. It
    /// waits for its windows' captures, at most `captureWaitInMs`, for the same reason as the switcher
    /// (`Switcher.revealPanelAfterCapture`): a window that changed since its last capture would open stale, then jump.
    private func fadeInAfterCaptures(_ wids: Set<CGWindowID>) {
        fadeInWork?.cancel()
        awaitedThumbnails = wids
        fadeInWaitStart = ProcessInfo.processInfo.systemUptime
        guard !wids.isEmpty else { return fadeIn("nothing to wait for") }
        let work = DispatchWorkItem { [weak self] in self?.fadeInWithFreshThumbnails("timeout") }
        fadeInWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Self.captureWaitInMs), execute: work)
    }

    /// The captures that landed during the wait skipped the coalesced refresh, so the tiles take them now.
    private func fadeInWithFreshThumbnails(_ reason: String) {
        refresh()
        fadeIn(reason)
    }

    /// `reason` says how the wait for captures ended, for the debug log.
    private func fadeIn(_ reason: String) {
        awaitedThumbnails = []
        fadeInWork?.cancel()
        fadeInWork = nil
        guard isVisible else { return }
        Logger.debug { "fadeIn[reveal] \(reason) after \(Int((ProcessInfo.processInfo.systemUptime - self.fadeInWaitStart) * 1000))ms" }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeInDuration
            animator().alphaValue = 1
        }
    }

    /// A window can move into a slot after the panel opened (one shown before it was closed or minimized), and it
    /// gets captured then.
    private func requestRefresh() {
        repaintCoalescer.request { [weak self] in
            guard let self, self.isVisible else { return }
            let wasShown = self.shownWindowIds
            let newlyShown = self.refresh().filter { !wasShown.contains($0.cgWindowId ?? 0) }
            guard !newlyShown.isEmpty else { return }
            WindowThumbnails.refreshAsync(newlyShown, .refreshUiAfterExternalEvent)
        }
    }

    /// Re-reads the app's windows, redraws, and resizes the panel, and returns the windows it shows. Hides it once
    /// the app is gone or has no window left to list.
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
        // Every listed window, shown or not: closing one that didn't fit changes the "+N more" count.
        listedWindowIds = Set(windows.compactMap { $0.cgWindowId })
        Logger.debug { "app windows panel pid:\(pid) windows:\(windows.map { "\($0.title)\($0.isMinimized ? " (minimized)" : "")\($0.thumbnail == nil ? " (no thumbnail)" : "")" })" }
        let (size, shownCount) = windowsView.update(application, windows,
            widthMax: AppWindowsPanelLayout.widthMax(anchor: anchor), heightMax: AppWindowsPanelLayout.heightMax(anchor: anchor))
        let newFrame = NSRect(origin: AppWindowsPanelLayout.panelOrigin(panelSize: size, anchor: anchor), size: size)
        if frame != newFrame { setFrame(newFrame, display: true) }
        let shown = Array(windows.prefix(shownCount))
        shownWindowIds = Set(shown.compactMap { $0.cgWindowId })
        return shown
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

import Cocoa

/// The switcher's life: summon (build the tile list, show the panel at alpha 0, reveal it once the selected window's
/// capture lands), cycle, repaint while open, and dismiss with or without focusing a window. One `SwitcherSession`
/// exists from summon to dismissal.
enum Switcher {
    private static var isVeryFirstSummon = true
    /// How long the panel waits for the launch inventory when the very first summon arrives before it
    /// (`showUiOrCycleSelection`). One inventory lands ~280ms after it is asked for, measured.
    private static let launchInventoryGraceInMs = 400
    private static let frontCaptureWaitInMs = 100
    private static var delayedDisplayWork: DispatchWorkItem?
    private static let switcherUiRepaintCoalescer = RepaintCoalescer()

    static func showUi() {
        showUiOrCycleSelection(true)
    }

    static func showUiOrCycleSelection(_ forceDoNothingOnRelease: Bool) {
        guard !StartupRecovery.isRecovering else { return }
        MainThreadStall.step()
        if !SwitcherSession.isActive { DismissalInput.cancel() }
        AppWindowsPanel.hide()
        let session = SwitcherSession.current ?? {
            let new = SwitcherSession()
            SwitcherSession.current = new
            KeyboardEvents.updateEscapeAbsorptionTap() // session opened: enable Esc keyDown tap if bound
            return new
        }()
        session.forceDoNothingOnRelease = forceDoNothingOnRelease
        Logger.debug { "isFirstSummon:\(session.isFirstSummon)" }
        if session.isFirstSummon {
            delayedDisplayWork?.cancel()
            delayedDisplayWork = nil
            NSScreen.updatePreferred()
            let isLaunchSummon = isVeryFirstSummon
            if isVeryFirstSummon {
                Windows.endStartupOrderSeeding()
                isVeryFirstSummon = false
            }
            session.isFirstSummon = false
            // Keeps the rebuild invisible; `TilesPanel.reveal()` flips alpha back to 1 once everything is in its
            // final state.
            TilesPanel.shared.alphaValue = 0
            if !Windows.updatesBeforeShowing() { hideUi(); return }
            SwitcherSelection.setInitialSelectedAndHoveredWindowIndex()
            // Discovery lands one window at a time: a nonempty list can still omit the front app (measured:
            // TextEdit arrived 13ms before Finder). Wait for a pending inventory too, capped so an unavailable
            // app cannot hold the first summon forever.
            let awaitingLaunchInventory = isLaunchSummon && (Windows.list.isEmpty || WindowSurfaceInventory.isDiscoveryPending)
            guard awaitingLaunchInventory else { buildUiAndShowPanel(); return }
            Applications.manuallyRefreshAllWindows()
            showPanelAfterLaunchGrace(session)
        } else {
            cycleSelection(.next)
            KeyRepeatTimer.startRepeatingKeyNextWindow()
        }
    }

    private static func showPanelAfterLaunchGrace(_ session: SwitcherSession) {
        let work = DispatchWorkItem { [weak session] in
            guard let session, SwitcherSession.current === session else { return }
            delayedDisplayWork = nil
            buildUiAndShowPanel(true)
        }
        delayedDisplayWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(launchInventoryGraceInMs), execute: work)
    }

    static func buildUiAndShowPanel(_ listChangedSincePress: Bool = false) {
        MainThreadStall.step()
        guard SwitcherSession.isActive else { return }
        // A delayed show renders a list that was filtered at the PRESS. Windows discovered during the delay
        // are appended with `shouldShowTheUser` still at its default `true`, and the repaint that would
        // filter them is coalesced onto a trailing edge, so the first frame can draw a window the filters exclude.
        // Measured on a cold start: three tabs of a 4-tab Finder group were adopted 28ms before the grace
        // expired, and the group opened unfolded as 3 tiles, then folded a beat later.
        if listChangedSincePress, !Windows.updatesBeforeShowing() { hideUi(); return }
        Appearance.update()
        guard SwitcherSession.isActive else { return }
        refreshUi()
        guard let session = SwitcherSession.current else { return }
        TilesPanel.shared.show()
        guard SwitcherSession.current === session else { return }
        // the selected window is the one the user is on, so it goes first in the capture order (`revealPanelAfterCapture`)
        let selected = SwitcherSelection.selectedWindow()
        let captureOrder = selected.map { s in [s] + Windows.list.filter { $0 !== s } } ?? Windows.list
        let capturedIds = WindowThumbnails.refreshAsync(captureOrder, .refreshOnlyThumbnailsAfterShowUi,
            prioritizedIds: TilesView.windowIdsInViewport())
        guard let wid = selected?.cgWindowId, capturedIds.contains(wid) else {
            revealPanel("nothing to wait for")
            return
        }
        revealPanelAfterCapture(of: wid, session)
    }

    /// A window that kept changing while the switcher was closed (a playing video) would open on the frame from
    /// the last summon, then jump to its new capture. The window most likely to be changing is the one the user
    /// is on, which is the selected one when the switcher opens, so the panel waits for its capture, at most
    /// `frontCaptureWaitInMs`: one capture takes ~66ms with 2 in flight (`ActiveWindowCaptures.maxInFlight`),
    /// and the capture order puts this window first unless ScreenCaptureKit doesn't know it yet.
    /// `Window.refreshThumbnail` reveals the panel when the capture lands.
    private static func revealPanelAfterCapture(of wid: CGWindowID, _ session: SwitcherSession) {
        session.awaitedThumbnail = (wid, ProcessInfo.processInfo.systemUptime)
        let work = DispatchWorkItem { [weak session] in
            guard let session, SwitcherSession.current === session else { return }
            revealPanel("timeout")
        }
        delayedDisplayWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(frontCaptureWaitInMs), execute: work)
    }

    static func thumbnailArrived(_ wid: CGWindowID) {
        guard SwitcherSession.current?.awaitedThumbnail?.wid == wid else { return }
        revealPanel("capture")
    }

    /// Once per session, whichever of the capture and the timeout comes first.
    private static func revealPanel(_ reason: String) {
        MainThreadStall.step()
        guard let session = SwitcherSession.current, session.panelShownAt == nil else { return }
        let waitedMs = session.awaitedThumbnail.map { Int((ProcessInfo.processInfo.systemUptime - $0.since) * 1000) } ?? 0
        session.awaitedThumbnail = nil
        delayedDisplayWork?.cancel()
        delayedDisplayWork = nil
        TilesPanel.shared.reveal()
        KeyRepeatTimer.startRepeatingKeyNextWindow()
        Logger.debug { "show[reveal] \(reason) after \(waitedMs)ms" }
        #if DEBUG
        // CoreAnimation cannot commit the first frame until this main-runloop turn ends.
        DispatchQueue.main.async { [weak session] in
            guard let session, SwitcherSession.current === session else { return }
            Logger.debug { "show[firstFrameReady]" }
        }
        #endif
    }

    static func cycleSelection(_ direction: Direction, allowWrap: Bool = true) {
        CursorEvents.resetDeadzone()
        if direction == .up || direction == .down {
            TilesView.navigateUpOrDown(direction, allowWrap: allowWrap)
        } else {
            SwitcherSelection.cycleSelectedWindowIndex(direction.step(), allowWrap: allowWrap)
        }
    }

    static func refreshOpenUiAfterExternalEvent(_ windowsToScreenshot: [Window], immediately: Bool = false) {
        AppWindowsPanel.refreshIfVisible()
        WindowThumbnails.refreshAsync(windowsToScreenshot, .refreshUiAfterExternalEvent)
        let repaint = {
            guard SwitcherSession.isActive else { return }
            if !Windows.updatesBeforeShowing() { hideUi(); return }
            refreshUi(true)
        }
        if immediately { switcherUiRepaintCoalescer.requestImmediately(repaint) }
        else { switcherUiRepaintCoalescer.request(repaint) }
    }

    static func refreshUi(_ preserveScrollPosition: Bool = false) {
        MainThreadStall.step()
        guard SwitcherSession.isActive else { return }
        let preservedScrollOrigin = preserveScrollPosition ? TilesView.currentScrollOrigin() : nil
        SwitcherSelection.updateSelectedWindow()
        SwitcherSelection.logTileDump("refreshUi")
        guard SwitcherSession.isActive else { return }
        TilesPanel.shared.updateContents(preservedScrollOrigin)
        guard SwitcherSession.isActive else { return }
        SwitcherSelection.voiceOverWindow() // at this point TileViews are assigned to the window, and ready
        Applications.refreshBadgesAsync()
    }

    static func focusTarget() {
        guard SwitcherSession.isActive else { return } // already hidden
        let selectedWindow = SwitcherSelection.selectedWindow()
        Logger.info { selectedWindow?.debugId }
        focusSelectedWindow(selectedWindow)
    }

    static func focusSelectedWindow(_ selectedWindow: Window?) {
        MainThreadStall.step()
        let missionControl = MissionControl.state()
        let window = missionControl == .inactive || missionControl == .showDesktop ? selectedWindow : nil
        guard beginHideUi(focusing: window) else { return } // already hidden
        endHideUi()
    }

    static func hideUi() {
        guard beginHideUi() else { return }
        endHideUi()
    }

    /// The part of the dismissal the user can see, with the focus the user is waiting for, so both are out
    /// before any bookkeeping. Returns false when the switcher was already hidden.
    private static func beginHideUi(focusing window: Window? = nil) -> Bool {
        MainThreadStall.step()
        Logger.debug { "active:\(SwitcherSession.isActive)" }
        guard SwitcherSession.current != nil else { return false } // already hidden
        DismissalInput.begin()
        SwitcherSession.current = nil
        // The badge read only runs while a session is open, so once this one closes its quiet period has no
        // next call left to throttle: all it can still do is delay the FIRST read of the next session by up
        // to a second, drawing a badge the app cleared in between.
        Applications.dockBadgeThrottler.reset()
        if let window {
            window.focus(TilesPanel.shared.orderOutOnceFronted())
        } else {
            App.hideTilesPanelWithoutChangingKeyWindow()
        }
        return true
    }

    /// Reset session state now; AppKit cleanup waits until the panel has given the keyboard back.
    private static func endHideUi() {
        MainThreadStall.step()
        ContextMenuEvents.toggle(false)
        TilesPanel.shared.whenOrderedOut(finishHideUi)
    }

    private static func finishHideUi() {
        MainThreadStall.step()
        // Two event-server round trips (`tapIsEnabled`, then `tapEnable`), measured at up to 8ms on
        // macOS 26.6.2. Behind the focus request rather than in front of it: the tap's callback passes Esc
        // through once `SwitcherSession.isActive` is false. The local monitor discards keys still sent here.
        KeyboardEvents.updateEscapeAbsorptionTap() // session closed: stop tapping keyDown
        CursorEvents.toggle(false)
        Tooltips.hideAll()
        MainMenu.toggle(true)
    }
}

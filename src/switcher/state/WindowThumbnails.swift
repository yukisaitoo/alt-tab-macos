import Cocoa

/// Off-main-thread screenshot capture for window thumbnails.
enum WindowThumbnails {
    /// ≤1 background capture of a given focused window per 800ms.
    private static let focusedCaptureThrottler = ThrottlerWithKey(delayInMs: 800)

    /// Capture the just-focused window's thumbnail in the BACKGROUND (switcher closed). When that window later
    /// backgrounds as a new tab takes over, its tile is kept visible (`windowsHeldVisibleForTab`) but a
    /// backgrounded window can't be screenshotted — and with the switcher closed it may never have been
    /// captured — so without this it renders as the app icon through the ~640ms new-tab discovery gap. Grabbing
    /// its thumbnail while it's still frontmost lets that tile show a real screenshot instead. No-op while the
    /// switcher is open (the normal refresh captures then); throttled per wid; obeys the screenshot guards below.
    /// Off when "Capture windows in the background" is off: on macOS 26+ every capture lights the purple
    /// screen-recording indicator, which that setting promises to avoid, so the tile shows the app icon instead.
    static func captureFocusedInBackground(_ window: Window) {
        guard Preferences.captureWindowsInBackground, !SwitcherSession.isActive,
              let wid = window.cgWindowId, wid != CGWindowID(bitPattern: -1) else { return }
        focusedCaptureThrottler.throttleOrProceed(key: "\(wid)") {
            refreshAsync([window], .refreshUiAfterExternalEvent)
        }
    }

    /// The window left the model: drop its throttle slot, which also cancels a pending forced capture of it,
    /// and its partial-frame count.
    static func forgetWindow(_ wid: CGWindowID) {
        focusedCaptureThrottler.removeEntry(withKey: "\(wid)")
        partialFrameRetries[wid] = nil
    }

    /// How many pixels a capture of a window that size should come back with. Shared by the capture request
    /// (which configures ScreenCaptureKit with it) and by `acceptCapture` below, so what we ask for and what
    /// we expect back can't drift apart.
    static func capturePixelSize(_ size: CGSize, _ scaleFactor: CGFloat) -> CGSize? {
        // window.size is the logical size and doesn't change with scaleFactor. We need to correct for this as we need to capture more or less pixels depending on DPI.
        let pixels = CGSize(width: size.width * scaleFactor, height: size.height * scaleFactor)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        // capture screenshots as small as needed for the thumbnails
        let maxSize = TilesPanel.maxPossibleThumbnailSize
        guard maxSize.width > 0, maxSize.height > 0 else { return nil }
        let scale = min(1.0, maxSize.width / pixels.width, maxSize.height / pixels.height)
        return CGSize(width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded())
    }

    /// The backing scale of the screen the window is on; captures are configured in pixels. Main-thread only
    /// (`Screens.all` and `window.screenId` are plain mutable state owned by main).
    static func captureScaleFactor(_ window: Window) -> CGFloat {
        if let screenId = window.screenId, let screen = Screens.all[screenId] {
            return screen.backingScaleFactor
        }
        return NSScreen.preferred.backingScaleFactor
    }

    /// Windows whose restore animation is still running. Nothing captures them until it ends.
    private static var restoringWids = Set<CGWindowID>()
    /// How long the OS takes to draw a window back out of the Dock. Measured on macOS 26 (and unchanged for
    /// as long as the genie has existed): the WindowServer's minimized tag clears ~644ms after the order-in
    /// that starts the animation. Rounded up, since capturing a beat late costs nothing and capturing a beat
    /// early costs the frame.
    private static let restoreAnimationDuration = 0.7

    /// Hold this window's captures until its restore animation is over, then take one.
    /// A window being un-minimized is drawn scaled down for the whole animation, so a capture taken inside it
    /// is a mini window in a transparent frame — and the un-minimize is exactly what triggers a re-capture
    /// (the WindowServer geometry query that follows the order-in), so without this the switcher reliably
    /// replaces a correct thumbnail with that one. `refreshAsync` skips a window while it is in here, which
    /// covers the captures the un-minimize itself sets off AND anything else asking meanwhile (a show, a
    /// neighbouring event); the one capture below stands in for all of them.
    static func deferCaptureUntilRestoreEnds(_ window: Window) {
        guard let wid = window.cgWindowId, !restoringWids.contains(wid) else { return }
        restoringWids.insert(wid)
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreAnimationDuration) { [weak window] in
            restoringWids.remove(wid)
            guard let window else { return }
            // no `force`: this capture obeys the same conditions as the ones it replaces, so with the
            // switcher closed and background captures off it is simply dropped — the next show captures
            // every window anyway
            refreshAsync([window], .refreshUiAfterExternalEvent)
        }
    }

    /// wid → how many partial frames in a row we refused. Cleared as soon as one is accepted, when a retry
    /// isn't sent, and when the window goes away.
    private static var partialFrameRetries = [CGWindowID: Int]()
    private static let maxPartialFrameRetries = 3
    /// long enough to outlast the rest of a restore animation (~0.6s over 3 retries), short enough that a
    /// thumbnail the user is looking at is only briefly stale
    private static let partialFrameRetryDelay = 0.25
    /// captures land a pixel or two off the size we asked for; only a materially smaller frame is partial
    private static let partialFrameRatio = 0.9

    /// The OS can hand us a frame drawn much smaller than the window it is of, because it was still animating
    /// when it drew: un-minimizing is the reported case, where the restore animation is still running when the
    /// capture it triggered is taken, and the tile turns into a mini window floating in transparent pixels.
    /// Compare what came back against what a capture of this window should measure now — the window's CURRENT
    /// size, not the one snapshotted when the request was queued, so a request made off a mid-animation frame
    /// is caught too. Main-thread only (it reads live `Window` state).
    static func isPartialFrame(_ window: Window, _ contents: CALayerContents) -> Bool {
        // Only the ScreenCaptureKit path is judged: there the capture is configured with the exact pixel size
        // we expect back, so a smaller frame is the OS's own admission that it drew a partial one. Below
        // macOS 26 captures go through `CGSHWCaptureWindowList`, which sizes its output itself — there is no
        // exact expectation to compare against, and a wrong one would loop every capture through the retries.
        guard #available(macOS 26.0, *) else { return false }
        guard let size = window.size, let actual = contents.size(),
              let expected = capturePixelSize(size, captureScaleFactor(window))
        else { return false }
        let partial = actual.width < expected.width * partialFrameRatio
            || actual.height < expected.height * partialFrameRatio
        if partial { Logger.debug { "\(window.debugId) partial frame \(actual) expected \(expected)" } }
        return partial
    }

    /// Whether a freshly captured thumbnail is worth showing. A stale-but-correct thumbnail beats a partial
    /// frame, so that one is dropped and another capture asked for a beat later. Bounded by
    /// `maxPartialFrameRetries`, then the frame is taken as-is: "smaller than expected" is a heuristic, and a
    /// tile stuck forever on a stale thumbnail would be worse than one that is briefly off.
    static func acceptCapture(_ window: Window, _ contents: CALayerContents) -> Bool {
        guard let wid = window.cgWindowId else { return true }
        guard isPartialFrame(window, contents) else {
            partialFrameRetries[wid] = nil
            return true
        }
        let retries = partialFrameRetries[wid] ?? 0
        guard retries < maxPartialFrameRetries else {
            Logger.debug { "\(window.debugId) giving up on partial frames after \(retries) retries" }
            partialFrameRetries[wid] = nil
            return true
        }
        partialFrameRetries[wid] = retries + 1
        // no `force`: this re-capture obeys the same conditions the original one did, so a switcher that
        // closed in the meantime (with background captures off) simply drops it
        DispatchQueue.main.asyncAfter(deadline: .now() + partialFrameRetryDelay) { [weak window] in
            guard let window, !refreshAsync([window], .refreshUiAfterExternalEvent).isEmpty else {
                partialFrameRetries[wid] = nil
                return
            }
        }
        return false
    }

    /// Dispatch screenshot requests off the main-thread. On macOS 26+ captures are thumbnail-scale, so idle
    /// RAM stays small and a show doesn't burst full-size captures at the system capture path (#5861).
    /// Returns the wids sent for capture.
    @discardableResult
    static func refreshAsync(_ windows: [Window], _ source: RefreshCausedBy, prioritizedIds: Set<CGWindowID>? = nil, force: Bool = false) -> Set<CGWindowID> {
        guard !windows.isEmpty && ScreenRecordingPermission.status == .granted
               && !ScreenLockEvents.isScreenLocked
               // `force` = the app windows panel capturing the windows it shows: it is on screen like the switcher,
               // so it captures even with background capture off.
               && (Preferences.captureWindowsInBackground || SwitcherSession.isActive || force || AppWindowsPanel.visiblePid != nil) else { return [] }
        // Allowed only because the per-app window panel is open: capture that app alone, not every window.
        let onlyPid = Preferences.captureWindowsInBackground || SwitcherSession.isActive || force ? nil : AppWindowsPanel.visiblePid
        var eligibleWindows = [Window]()
        for window in windows {
            if !window.isWindowlessApp, onlyPid == nil || window.application.pid == onlyPid, let cgWindowId = window.cgWindowId, cgWindowId != CGWindowID(bitPattern: -1),
               // mid-restore-animation the OS draws the window scaled down; `deferCaptureUntilRestoreEnds`
               // takes the one capture that matters once it is over
               !restoringWids.contains(cgWindowId) {
                eligibleWindows.append(window)
            }
        }
        guard !eligibleWindows.isEmpty else { return [] }
        // ScreenCaptureKit's capture path is unreliable before macOS 26: macOS 14 crashes inside Apple's own
        // teardown (-[SCStreamManager serverDidDisconnect], a top crash in 11.3.0) and macOS 15 hits the bugs
        // in #5190 (https://github.com/lwouis/alt-tab-macos/issues/5190). Apple rewrote ScreenCaptureKit's
        // internals for macOS 26, so we only use it there; everything older captures via CGSHWCaptureWindowList.
        if #available(macOS 26.0, *) {
            WindowCaptureScreenshots.oneTimeScreenshots(eligibleWindows, source, prioritizedIds: prioritizedIds)
        } else {
            WindowCaptureScreenshotsPrivateApi.oneTimeScreenshots(eligibleWindows, source, prioritizedIds: prioritizedIds)
        }
        return Set(eligibleWindows.compactMap { $0.cgWindowId })
    }
}

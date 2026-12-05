import Cocoa
import ScreenCaptureKit

enum RefreshCausedBy {
    case refreshOnlyThumbnailsAfterShowUi
    case refreshUiAfterExternalEvent

    /// A thumbnail-only refresh is dropped once its switcher session has ended.
    var isStillWanted: Bool { self != .refreshOnlyThumbnailsAfterShowUi || SwitcherSession.isActive }
}

/// Reached only on macOS 26+: `WindowThumbnails` routes older versions to `WindowCaptureScreenshotsPrivateApi`.
@available(macOS 14.0, *)
class WindowCaptureScreenshots {
    // SCShareableContent.getExcludingDesktopWindows is expensive for the OS; we cache as much as possible.
    // Wrapped in ConcurrentArray because reads and writes happen from different operations on
    // BackgroundWork.screenshotsQueue, which is concurrent (maxConcurrentOperationCount = 8).
    static let cachedSCWindows = ConcurrentArray<SCWindow>()
    private static let shareableContentLock = NSLock()
    private static let maxPendingShareableCaptures = 256
    private static var shareableCaptures = CaptureDiscovery<PendingCapture>(capacity: maxPendingShareableCaptures)
    /// Guarded by `shareableContentLock`.
    private static var unlistedWindows = UnlistedWindows(retryNs: 10_000_000_000)
    private static let discoveryTimeoutSeconds = 5.0

    struct CaptureRequest {
        /// Weak, so a window closed while its capture is queued or waiting for a slot is dropped there.
        weak var window: Window?
        let size: CGSize
        let scaleFactor: CGFloat
        let isFullscreen: Bool
        /// top-left global, like `Window.position`; nil when AX hasn't reported the position
        let frame: CGRect?
        let pid: pid_t
        /// The app's other surfaces, any of which may be a child window drawn into this capture
        /// (`CaptureArea`). Their parent and visibility are re-read at capture time: attaching a child window
        /// posts no event, so the inventory's copy of those fields can be stale.
        let childCandidates: [CGWindowID]
    }

    private struct PendingCapture {
        let request: CaptureRequest
        let source: RefreshCausedBy
        let prioritized: Bool
    }

    /// Thumbnail-scale captures, delivered to `Window.thumbnail`.
    static func oneTimeScreenshots(_ windowsToScreenshot: [Window], _ source: RefreshCausedBy, prioritizedIds: Set<CGWindowID>? = nil) {
        // Snapshot Window state on the main thread before hopping to screenshotsQueue. Windows.byWindowId,
        // Window.size, Window.screenId, Screens.all, and NSScreen.preferred are plain (lock-free) dictionaries
        // and mutable properties touched only on main; reading them from screenshotsQueue (8-way concurrent)
        // races with main-thread mutation and can corrupt the heap.
        // Trade-off: size is fixed at call time, so a window resized between snapshot and capture will be captured
        // at the old size. Acceptable because the next refresh will re-snapshot.
        var requests = [CGWindowID: CaptureRequest]()
        var order = [CGWindowID]()
        let candidatesByPid = childCandidatesByPid(Set(windowsToScreenshot.map { $0.application.pid }))
        for window in windowsToScreenshot {
            guard let wid = window.cgWindowId, let size = window.size else { continue }
            if requests[wid] == nil { order.append(wid) }
            let scaleFactor = WindowThumbnails.captureScaleFactor(window)
            requests[wid] = CaptureRequest(window: window, size: size, scaleFactor: scaleFactor,
                isFullscreen: window.isFullscreen,
                frame: window.position.map { CGRect(origin: $0, size: size) }, pid: window.application.pid,
                childCandidates: candidatesByPid[window.application.pid] ?? [])
        }
        guard !requests.isEmpty else { return }
        let prioritized = prioritizedIds ?? []
        let ordered = CaptureOrder.prioritizedFirst(order) { prioritized.contains($0) }
        BackgroundWork.screenshotsQueue.addOperation {
            guard source.isStillWanted else { return }
            let (cachedWindows, notCachedWindows) = sortCachedAndNotCached(ordered)
            Logger.debug { "cached:\(cachedWindows.map { $0.windowID }) notCached:\(notCachedWindows)" }
            handleCachedWindows(cachedWindows, requests, source, prioritized)
            handleNotCachedWindows(notCachedWindows, requests, source, prioritized)
        }
    }

    /// Switch destinations are parentless roots, so they can't be anyone's child window.
    private static func childCandidatesByPid(_ pids: Set<pid_t>) -> [pid_t: [CGWindowID]] {
        var byPid = [pid_t: [CGWindowID]]()
        for surface in WindowSurfaceInventory.byWindowId.values where pids.contains(surface.pid) && Windows.byWindowId[surface.wid] == nil {
            byPid[surface.pid, default: []].append(surface.wid)
        }
        return byPid
    }

    /// Runs off main: `WindowServerQuery` is a WindowServer round trip.
    private static func captureArea(_ request: CaptureRequest, _ wid: CGWindowID) -> CGRect? {
        guard let frame = request.frame else { return nil }
        guard !request.childCandidates.isEmpty else { return frame }
        return CaptureArea.bounds(frame, wid, request.pid, WindowServerQuery.query(request.childCandidates))
    }

    private static func handleCachedWindows(_ cachedWindows: [SCWindow], _ requests: [CGWindowID: CaptureRequest], _ source: RefreshCausedBy, _ prioritized: Set<CGWindowID>) {
        for cachedWindow in cachedWindows {
            guard let request = requests[cachedWindow.windowID] else { continue }
            oneTimeCapture(cachedWindow, request, source, prioritized.contains(cachedWindow.windowID))
        }
    }

    private static func handleNotCachedWindows(_ notCachedWindows: [CGWindowID], _ requests: [CGWindowID: CaptureRequest], _ source: RefreshCausedBy, _ prioritized: Set<CGWindowID>) {
        guard !notCachedWindows.isEmpty else { return }
        var dropped = 0
        let now = DispatchTime.now().uptimeNanoseconds
        shareableContentLock.lock()
        for wid in notCachedWindows {
            guard let request = requests[wid], !unlistedWindows.contains(wid, nowNs: now) else { continue }
            let key = CaptureDiscoveryKey(wid: wid)
            let next = PendingCapture(request: request, source: source, prioritized: prioritized.contains(wid))
            dropped += shareableCaptures.insert(key, next, prioritized: next.prioritized, merge: merge)
        }
        let generation = shareableCaptures.begin()
        shareableContentLock.unlock()
        if dropped > 0 { Logger.warning { "dropped \(dropped) queued shareable-content captures at the \(maxPendingShareableCaptures)-request cap" } }
        guard let generation else { return }
        refreshShareableContent(generation)
    }

    private static func refreshShareableContent(_ generation: UInt64) {
        let watchdog = DispatchWorkItem {
            if finishShareableContent(generation, nil, nil) {
                Logger.warning { "shareable-content discovery timed out after \(Int(discoveryTimeoutSeconds))s" }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + discoveryTimeoutSeconds, execute: watchdog)
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { shareableContent, error in
            BackgroundWork.screenshotsQueue.addOperation {
                _ = finishShareableContent(generation, shareableContent, error)
                watchdog.cancel()
            }
        }
    }

    /// Timeout and callback race under the same lock. Only the winning generation can replace the cache
    /// or release pending requests; a late OS response cannot interfere with recovery.
    private static func finishShareableContent(_ generation: UInt64, _ content: SCShareableContent?,
                                              _ error: Error?) -> Bool {
        var windowsById = [CGWindowID: SCWindow]()
        if let content, error == nil {
            for window in content.windows { windowsById[window.windowID] = window }
        }
        shareableContentLock.lock()
        guard let pending = shareableCaptures.finish(generation: generation, contains: { windowsById[$0.wid] != nil }) else {
            shareableContentLock.unlock()
            return false
        }
        if let content, error == nil {
            cachedSCWindows.withLock { $0 = content.windows }
            unlistedWindows.note(pending.keys.map { $0.wid }.filter { windowsById[$0] == nil },
                nowNs: DispatchTime.now().uptimeNanoseconds)
        }
        let next = shareableCaptures.begin()
        shareableContentLock.unlock()
        if let next { refreshShareableContent(next) }
        guard content != nil, error == nil else {
            if let error { Logger.error { error } }
            return true
        }
        for (key, capture) in pending.sorted(by: { $0.value.prioritized && !$1.value.prioritized }) {
            guard capture.source.isStillWanted else { continue }
            if let window = windowsById[key.wid] {
                oneTimeCapture(window, capture.request, capture.source, capture.prioritized)
            } else {
                Logger.debug { "wid:\(key.wid) was not found in SCShareableContent windows" }
            }
        }
        return true
    }

    private static func merge(_ previous: PendingCapture, _ next: PendingCapture) -> PendingCapture {
        let source: RefreshCausedBy
        switch (previous.source, next.source) {
            case (.refreshUiAfterExternalEvent, _), (_, .refreshUiAfterExternalEvent):
                source = .refreshUiAfterExternalEvent
            default:
                source = .refreshOnlyThumbnailsAfterShowUi
        }
        return PendingCapture(request: next.request, source: source,
                              prioritized: previous.prioritized || next.prioritized)
    }

    private static func sortCachedAndNotCached(_ windows: [CGWindowID]) -> ([SCWindow], [CGWindowID]) {
        return cachedSCWindows.withLock { cache in
            let byId = Dictionary(cache.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            var cachedWindows = [SCWindow]()
            var notCachedWindows = [CGWindowID]()
            for window in windows {
                if let cachedWindow = byId[window] {
                    cachedWindows.append(cachedWindow)
                } else {
                    notCachedWindows.append(window)
                }
            }
            return (cachedWindows, notCachedWindows)
        }
    }

    private static func oneTimeCapture(_ scWindow: SCWindow, _ request: CaptureRequest, _ source: RefreshCausedBy, _ isPrioritized: Bool) {
        let scaleFactor = request.scaleFactor
        Applications.screenshotThrottler.throttleOrProceed(key: Applications.screenshotThrottleKey(scWindow.windowID), queue: BackgroundWork.screenshotsQueue, priority: isPrioritized ? .high : .normal) {
            guard !ActiveWindowCaptures.isTerminating, !ScreenLockEvents.isScreenLocked, request.window != nil else { return }
            let area = captureArea(request, scWindow.windowID)
            let config = SCStreamConfiguration.forWindow(area?.size ?? request.size, scaleFactor)
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            ActiveWindowCaptures.run { finish in
                guard !ActiveWindowCaptures.isTerminating, !ScreenLockEvents.isScreenLocked, let window = request.window else {
                    finish()
                    return
                }
                guard source.isStillWanted else {
                    finish()
                    return
                }
                // captureSampleBuffer spins up a short-lived capture stream per call; on some macOS 26 machines that
                // churn leaks WindowServer memory until the session is force-logged-out (#5786), and the per-call
                // replayd attribution work can wedge screenshots machine-wide under bursts (#5861). captureScreenshot
                // avoids the churn but fails (SCStreamError -3811) on fullscreen windows whose Space is inactive, so
                // that one case stays on captureSampleBuffer.
                if #available(macOS 26.0, *), !request.isFullscreen {
                    captureScreenshot(filter, config, window, source, area, finish)
                } else {
                    captureSampleBuffer(filter, config, window, source, area, finish)
                }
            }
        }
    }

    @available(macOS 26.0, *)
    private static func captureScreenshot(_ filter: SCContentFilter, _ streamConfig: SCStreamConfiguration, _ window: Window, _ source: RefreshCausedBy, _ area: CGRect?, _ finish: @escaping () -> Void) {
        let config = SCScreenshotConfiguration()
        config.width = streamConfig.width
        config.height = streamConfig.height
        config.showsCursor = false
        config.dynamicRange = .sdr
        SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config) { [weak window] output, error in
            finish()
            guard let window else { return }
            // no captureSampleBuffer fallback: the only known failure is a stale isFullscreen snapshot during a
            // fullscreen transition, and the next refresh re-routes it. Retrying here would silently reintroduce
            // the stream churn this path exists to avoid, and would hide new failure modes from the logs.
            guard let cgImage = output?.sdrImage, error == nil else { Logger.error { "\(window.debugId) noImage:\(output == nil) error:\(error)" }; return }
            deliver(window, source, .cgImage(cgImage), area)
        }
    }

    private static func captureSampleBuffer(_ filter: SCContentFilter, _ config: SCStreamConfiguration, _ window: Window, _ source: RefreshCausedBy, _ area: CGRect?, _ finish: @escaping () -> Void) {
        SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config) { [weak window] sampleBuffer, error in
            finish()
            guard let window else { return }
            guard let sampleBuffer, error == nil else { Logger.error { "\(window.debugId) noSampleBuffer:\(sampleBuffer == nil) error:\(error)" }; return }
            // The status never refuses a frame (WindowCaptureEventsSpecs.md). One saying no frame was generated
            // is logged, so a real capture can show whether refusing it would be safe.
            if let status = sampleBuffer.frameStatus, [.idle, .blank, .suspended].contains(status) {
                Logger.debug { "\(window.debugId) frameStatus:\(status.rawValue) hasImage:\(sampleBuffer.imageBuffer != nil)" }
            }
            guard let pixelBuffer = sampleBuffer.imageBuffer else { Logger.error { "\(window.debugId) no pixelBuffer" }; return }
            deliver(window, source, .pixelBuffer(pixelBuffer), area)
        }
    }

    private static func deliver(_ window: Window, _ source: RefreshCausedBy, _ contents: CALayerContents, _ area: CGRect?) {
        guard source.isStillWanted else { return }
        DispatchQueue.main.async { [weak window] in
            guard let window, source.isStillWanted else { return }
            window.refreshThumbnail(contents, area)
        }
    }
}

class WindowCaptureScreenshotsPrivateApi {
    static func oneTimeScreenshots(_ eligibleWindows: [Window], _ source: RefreshCausedBy, prioritizedIds: Set<CGWindowID>? = nil) {
        let prioritized = prioritizedIds ?? []
        let ordered = CaptureOrder.prioritizedFirst(eligibleWindows) { $0.cgWindowId.map { prioritized.contains($0) } ?? false }
        for window in ordered {
            guard let wid = window.cgWindowId else { continue }
            let isPrioritized = prioritized.contains(wid)
            Applications.screenshotThrottler.throttleOrProceed(key: Applications.screenshotThrottleKey(wid), queue: BackgroundWork.screenshotsQueue, priority: isPrioritized ? .high : .normal) { [weak window] in
                guard source.isStillWanted else { return }
                guard let wid = window?.cgWindowId, let cgImage = oneTimeCapture(wid) else { return }
                guard source.isStillWanted else { return }
                DispatchQueue.main.async { [weak window] in
                    guard source.isStillWanted else { return }
                    window?.refreshThumbnail(.cgImage(cgImage), nil)
                }
            }
        }
    }

    private static func oneTimeCapture(_ wid: CGWindowID) -> CGImage? {
        guard !ActiveWindowCaptures.isTerminating, !ScreenLockEvents.isScreenLocked else { return nil }
        // we use CGSHWCaptureWindowList because it can screenshot minimized windows, which CGWindowListCreateImage can't
        var windowId_ = wid
        var list = [CGImage]()
        ActiveWindowCaptures.runSync {
            guard !ActiveWindowCaptures.isTerminating, !ScreenLockEvents.isScreenLocked else { return }
            list = CGSHWCaptureWindowList(CGS_CONNECTION, &windowId_, 1, [.ignoreGlobalClipShape, .bestResolution, .fullSize]).takeRetainedValue() as! [CGImage]
        }
        return list.first
    }
}

@available(macOS 12.3, *)
extension SCStreamConfiguration {
    static func forWindow(_ size: CGSize, _ scaleFactor: CGFloat) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.setWindowSize(size, scaleFactor)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        return config
    }

    private func setWindowSize(_ size: CGSize, _ scaleFactor: CGFloat) {
        guard let pixels = WindowThumbnails.capturePixelSize(size, scaleFactor) else { return }
        width = Int(pixels.width)
        height = Int(pixels.height)
    }
}

extension CMSampleBuffer {
    /// The frame's `SCStreamFrameInfo.status`; nil when it carries none.
    @available(macOS 12.3, *)
    var frameStatus: SCFrameStatus? {
        let attachments = (CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        return (attachments?[SCStreamFrameInfo.status] as? Int).flatMap { SCFrameStatus(rawValue: $0) }
    }
}

/// **The gate on in-flight window captures**, and the counter `main.swift` drains at quit (macOS pops
/// permission dialogs for a capture still outstanding when the process dies, #5106).
///
/// ScreenCaptureKit requests return before the OS answers, freeing their `screenshotsQueue` slots at once;
/// only this gate bounds their concurrency. Shutdown and capture admission share the counter's lock so
/// a zero count after shutdown begins cannot be followed by a newly admitted capture.
class ActiveWindowCaptures {
    /// replayd serves screenshot requests one at a time, each behind its three permission checks, so a
    /// request beyond the one being served only waits there, where we can no longer drop it. Measured on
    /// macOS 27 (M5, one summon over 43 windows): all captures landed in 2.1s with 1 in flight and in 1.7s
    /// with anything from 2 to 16, while each capture's own latency grew with the cap (66ms at 2, 266ms at
    /// 8, 515ms at 16). 2 keeps replayd busy and leaves the rest of the queue here, where a switcher that
    /// closes drops what was never sent.
    private static let maxInFlight = 2
    private static let maxWaiting = 256
    /// A capture the OS never answers must not hold its slot for the life of the session: #5861 has replayd
    /// wedging machine-wide under bursts, which is exactly when a lost callback is likeliest and exactly when
    /// the remaining slots matter most. Generous, because a slow capture is not a lost one — this is the
    /// pathological case only, and it matches the drain budget `makeSureAllCapturesAreFinished` allows.
    private static let watchdogSeconds = 5.0

    private static let lock = NSLock()
    private static var terminating = false
    /// Slots taken. The watchdog frees a slot whose request the OS never answered.
    private static var inFlight = 0
    /// Requests sent to the OS and not answered yet, which the quit drain waits for (`OutstandingCaptures`).
    /// 30s for one the watchdog freed: six watchdog periods, long enough for a slow answer to still land
    /// inside it, short enough that a capture lost for good stops costing every later quit the 5s drain.
    /// Chosen, not measured.
    private static var outstanding = OutstandingCaptures(abandonedCountsForNs: 30_000_000_000)
    private static var waiting = [(@escaping () -> Void) -> Void]()

    static var isTerminating: Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminating
    }

    static func beginTermination() {
        lock.lock()
        defer { lock.unlock() }
        terminating = true
        waiting.removeAll()
    }

    /// Run `capture` once a slot is free. `capture` receives a `finish` closure it MUST call when the OS
    /// answers; calling it more than once is safe, and calling it late (after the watchdog fired) only marks
    /// the request answered.
    static func run(_ capture: @escaping (@escaping () -> Void) -> Void) {
        lock.lock()
        guard !terminating else {
            lock.unlock()
            return
        }
        guard inFlight < maxInFlight else {
            guard waiting.count < maxWaiting else {
                lock.unlock()
                Logger.warning { "dropped a window capture at the \(maxWaiting)-request waiting cap" }
                return
            }
            waiting.append(capture)
            lock.unlock()
            return
        }
        inFlight += 1
        let id = outstanding.sent()
        lock.unlock()
        start(capture, id)
    }

    /// For the synchronous private-API path: counts, runs, releases. It does not WAIT for a slot and does
    /// not need a watchdog — a blocking call cannot lose its answer, and the 8-wide queue it runs on is
    /// already the bound. Here only so both paths report through one counter at quit.
    static func runSync(_ capture: () -> Void) {
        lock.lock()
        guard !terminating else {
            lock.unlock()
            return
        }
        inFlight += 1
        let id = outstanding.sent()
        lock.unlock()
        capture()
        answered(id)
        release()
    }

    private static func start(_ capture: @escaping (@escaping () -> Void) -> Void, _ id: UInt64) {
        // one-shot: whoever gets there first (the OS callback or the watchdog) releases the slot exactly once
        let done = FinishOnce()
        // Cancelling stops the watchdog block from running; the `asyncAfter` timer still fires at the deadline
        // and is a no-op. `done` also guards a callback racing a watchdog that has already started.
        let watchdog = DispatchWorkItem {
            guard done.claim() else { return }
            Logger.warning { "a window capture never answered after \(Int(watchdogSeconds))s; releasing its slot" }
            lock.lock()
            outstanding.abandon(id, nowNs: DispatchTime.now().uptimeNanoseconds)
            lock.unlock()
            release()
        }
        let finish = {
            watchdog.cancel()
            answered(id)
            if done.claim() { release() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + watchdogSeconds, execute: watchdog)
        capture(finish)
    }

    private static func release() {
        lock.lock()
        inFlight -= 1
        var next: (capture: (@escaping () -> Void) -> Void, id: UInt64)?
        // Nothing queued may start once shutdown began (#5106, see the class header).
        if terminating {
            waiting.removeAll()
        } else if !waiting.isEmpty {
            next = (waiting.removeFirst(), outstanding.sent())
            inFlight += 1
        }
        lock.unlock()
        if let next { start(next.capture, next.id) }
    }

    private static func answered(_ id: UInt64) {
        lock.lock()
        outstanding.answered(id)
        lock.unlock()
    }

    /// Requests the OS hasn't answered yet, including ones the watchdog freed in the last 30s.
    static func outstandingCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return outstanding.count(nowNs: DispatchTime.now().uptimeNanoseconds)
    }

    private class FinishOnce {
        private let lock = NSLock()
        private var claimed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

import Cocoa

/// common, subscriptions
extension AXUIElement {
    // default timeout for AX calls is 6s
    // we reduce to 1s to avoid AX calls blocking threads, thus too many threads getting created to make the next AX calls
    private static let globalMessagingTimeoutInSeconds = Float(1)
    static func setGlobalTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), globalMessagingTimeoutInSeconds)
    }

    /// **A failed call is not an answer.** Anything but `.success` means the OS told us nothing about this
    /// element, and the two failure shapes need different handling, so they get different errors:
    /// `.cannotComplete` is the messaging timeout of a busy app and may succeed later (`AXCallScheduler`
    /// retries it); every other error is permanent for this call (a dead element, an attribute the app does
    /// not implement, an app refusing the API for its own reasons) and retrying only spends the app's budget.
    ///
    /// Neither may be read as a fact. A zero-filled `AXAttributes` for a failed read would come back with a nil
    /// `role`, and `WindowAdmissionResolver` rightly rejects a surface with no window role, so one unanswered
    /// call would remove a live window from the switcher.
    private func throwIfNotSuccess(_ result: AXError) throws -> Void {
        if result == .success { return }
        throw result == .cannotComplete ? AxError.appUnresponsive : AxError.noAnswer
    }

    /// **The only place `AXObserverAddNotification` is called.**
    ///
    /// `subscribeToNotification` below collapses every failure into a Bool or a throw, which suits its
    /// callers and does not suit `AxObserverRegistry`, whose health policy keys on the exact `AXError` (a
    /// per-notification `notificationUnsupported` must not mark the whole observer unhealthy). Both shapes
    /// go through here.
    ///
    /// Measured cost: ~25ms for the FIRST call to a process (the accessibility handshake), and ~0.1ms for
    /// every further registration on the same observer and element. So the total time spent here tracks how
    /// many apps are subscribed, not how many notifications each one takes.
    func addNotification(_ axObserver: AXObserver, _ notification: String,
                         _ refcon: UnsafeMutableRawPointer? = nil) -> AXError {
        AXObserverAddNotification(axObserver, self, notification as CFString, refcon)
    }

    @discardableResult
    func subscribeToNotification(_ axObserver: AXObserver, _ notification: String, _ refcon: UnsafeMutableRawPointer? = nil) throws -> Bool {
        let result = addNotification(axObserver, notification, refcon)
        if result == .success || result == .notificationAlreadyRegistered {
            return true
        }
        if result == .notificationUnsupported || result == .notImplemented {
            // subscription will never succeed
            return false
        }
        // may succeed if retried; only a timeout says the app is busy
        throw result == .cannotComplete ? AxError.appUnresponsive : AxError.retryLater
    }
}

/// Attributes
extension AXUIElement {
    /// our own process's pid, cached. used to spot same-process AX elements (see `onCorrectThread(pid:_:)`).
    static let currentProcessPid = ProcessInfo.processInfo.processIdentifier

    /// The single place the own-process-AX threading rule lives. An AX read on an element in ANOTHER process is
    /// real Mach IPC and runs inline on the caller's (off-main) thread. An AX read on an element in our OWN
    /// process does NO IPC — `AXUIElementCopy*` / `_AXUIElementGetWindow` dispatch straight into AppKit's
    /// accessibility implementation on the CALLING thread (e.g. `-[_NSPopoverWindow accessibilityTitle]`), and
    /// AppKit is main-thread-only, so off-main they race AppKit's teardown of transient windows and trap in
    /// `__CF_IS_OBJC`. So run `body` on the main thread when `pid` is our own process AND we're off-main (a
    /// `main.sync` from the main thread would deadlock); otherwise run it inline. Every pid-aware AX accessor
    /// (`attributes(_:pid:)`, `liveness(pid:)`, `cgWindowId(pid:)`, `WindowElementAcquisition`) funnels here.
    static func onCorrectThread<T>(pid: pid_t, _ body: () throws -> T) rethrows -> T {
        if pid == currentProcessPid, !Thread.isMainThread {
            return try DispatchQueue.main.sync { try body() }
        }
        return try body()
    }

    /// This element's exact AXUIElementID: it anchors a brute-force sweep near an app's windows instead of at
    /// id 0 (`AxTraversalPolicy.scanStart`), and is the tab-group token (`tabGroupObservation`).
    ///
    /// **Private layout.** Reads an undocumented field at offset 0x20 of the private `__AXUIElement` struct: a
    /// CFData whose first 8 bytes are taken as the id. The type and length checks only filter a nil or foreign
    /// CF value; they do not detect a moved layout, so a crash in `CFGetTypeID` or a retain after a macOS
    /// update points here.
    func id() -> AXUIElementID? {
        let pointer = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque()).advanced(by: 0x20)
        guard let cfData = pointer.load(as: CFData?.self), CFGetTypeID(cfData) == CFDataGetTypeID(),
              CFDataGetLength(cfData) >= MemoryLayout<AXUIElementID>.size else { return nil }
        let bytePtr = CFDataGetBytePtr(cfData)
        return bytePtr?.withMemoryRebound(to: AXUIElementID.self, capacity: 1) { $0.pointee }
    }

    /// Private so that only the brute-force loops below, which never run on our own pid, read it unrouted.
    private func cgWindowId() throws -> CGWindowID {
        var id = CGWindowID(0)
        try throwIfNotSuccess(_AXUIElementGetWindow(self, &id))
        return id
    }

    /// pid-aware `cgWindowId()` — routes the own-process read to main. See `onCorrectThread(pid:_:)`.
    func cgWindowId(pid: pid_t) throws -> CGWindowID {
        try Self.onCorrectThread(pid: pid) { try cgWindowId() }
    }

    /// A direct liveness probe for the window behind this element. Returns the raw `AXError` so the caller can
    /// tell a DEAD element (`.invalidUIElement` — the window was closed/destroyed) apart from a merely
    /// UNRESPONSIVE app (`.cannotComplete` — retry later) or a live one (`.success`). Reads `kAXRole`, the
    /// cheapest always-present attribute. Used to catch a close that WindowServer's destroy event (804) reports
    /// late or never — apps like Finder retain the CGWindow for seconds-to-forever after closing the window,
    /// but the AX element dies within ~20ms. Own-process read routed to main (see `onCorrectThread(pid:_:)`).
    func liveness(pid: pid_t) -> AXError {
        Self.onCorrectThread(pid: pid) {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(self, kAXRoleAttribute as CFString, &value)
        }
    }

    func attributes(_ keys: [String]) throws -> AXAttributes {
        var values: CFArray?
        try throwIfNotSuccess(AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &values))
        let array = values as? [CFTypeRef] ?? []
        var result = AXAttributes()
        for (index, key) in keys.enumerated() {
            guard index < array.count else { continue }
            let value = array[index]
            switch key {
            case kAXTitleAttribute: result.title = castSafely(value)
            case kAXRoleAttribute: result.role = castSafely(value)
            case kAXSubroleAttribute: result.subrole = castSafely(value)
            case kAXStatusLabelAttribute: result.statusLabel = castSafely(value)
            case kAXMainAttribute: result.isMain = castSafely(value)
            case kAXIsApplicationRunningAttribute: result.appIsRunning = castSafely(value)
            case kAXURLAttribute: result.url = castSafely(value)
            case kAXFocusedWindowAttribute: result.focusedWindow = castSafely(value)
            case kAXMainWindowAttribute: result.mainWindow = castSafely(value)
            case kAXCloseButtonAttribute: result.closeButton = castSafely(value)
            case kAXMinimizeButtonAttribute: result.minimizeButton = castSafely(value)
            case kAXFullScreenButtonAttribute: result.fullScreenButton = castSafely(value)
            case kAXFullscreenAttribute: result.isFullscreen = castSafely(value)
            case kAXChildrenAttribute: result.children = castSafely(value)
            case kAXSelectedChildrenAttribute: result.selectedChildren = castSafely(value)
            case kAXWindowsAttribute: result.windows = castSafely(value)
            case kAXPositionAttribute: result.position = castSafely(value)
            case kAXSizeAttribute: result.size = castSafely(value)
            default: Logger.error { "key:\(key) value:\(value)" }
            }
        }
        return result
    }

    /// pid-aware variant of `attributes(_:)` — routes the own-process read to main. See `onCorrectThread(pid:_:)`.
    func attributes(_ keys: [String], pid: pid_t) throws -> AXAttributes {
        try Self.onCorrectThread(pid: pid) { try attributes(keys) }
    }

    /// Whether the app would accept a write of `key`; true when it can't say (busy, or no answer), so a stalled
    /// app is not taken at its silence.
    func isSettable(_ key: String, pid: pid_t) -> Bool {
        Self.onCorrectThread(pid: pid) {
            var settable = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(self, key as CFString, &settable) != .success || settable.boolValue
        }
    }

    /// The app's focused window. Call off main: the dedicated element carries the measured 250ms cap, so a wedged
    /// app holds its worker for at most that long.
    static func focusedWindow(pid: pid_t) throws -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        return try app.attributes([kAXFocusedWindowAttribute], pid: pid).focusedWindow
    }

    private func walkChildren(pageSize: Int, pid: pid_t, mayRead: () -> Bool,
                              visit: (AXUIElement) -> Bool?) -> AxChildrenTraversal.Result {
        AxChildrenTraversal.walk(pageSize: pageSize, mayRead: mayRead, count: {
            Self.onCorrectThread(pid: pid) {
                var count: CFIndex = 0
                guard AXUIElementGetAttributeValueCount(self, kAXChildrenAttribute as CFString, &count) == .success,
                      count >= 0 else { return nil }
                return Int(count)
            }
        }, page: { offset, amount in
            Self.onCorrectThread(pid: pid) {
                var values: CFArray?
                guard AXUIElementCopyAttributeValues(self, kAXChildrenAttribute as CFString, offset, amount, &values) == .success,
                      let values else { return nil }
                return Self.onlyElements(values)
            }
        }, visit: visit)
    }

    /// `as?` to a CoreFoundation type is not checked at runtime: it succeeds on any object. The app answering an AX
    /// call chooses what it answers with, so an element's type has to be checked by hand before it is used as one.
    private static func onlyElements(_ value: CFTypeRef) -> [AXUIElement]? {
        guard CFGetTypeID(value) == CFArrayGetTypeID(), let elements = value as? [AXUIElement] else { return nil }
        let isElement: (AXUIElement) -> Bool = { CFGetTypeID($0) == AXUIElementGetTypeID() }
        return elements.allSatisfy(isElement) ? elements : elements.filter(isElement)
    }

    /// Checks CF types by hand: `as?` to a CF type always succeeds, whatever the value really is.
    private func castSafely<T>(_ value: CFTypeRef) -> T? {
        if T.self == AXUIElement.self, CFGetTypeID(value) != AXUIElementGetTypeID() { return nil }
        if T.self == [AXUIElement].self { return Self.onlyElements(value) as? T }
        switch CFGetTypeID(value) {
        case AXValueGetTypeID():
            let axValue = value as! AXValue
            switch AXValueGetType(axValue) {
            case .axError:
                // without .stopOnError, AXUIElementCopyMultipleAttributeValues always returns an array. it contains placeholder values.
                // This makes it very hard to know what's real. For example, if an app has no MainWindow, it will return .axError. If we cast it to AXUIElement, it will succeed, but the object will have its attributes zero'd
                // we have to check for .axError, which we map to nil values
                return nil
            // AXValueGetValue leaves the out-param UNTOUCHED when it fails, so ignoring its Bool would hand back
            // the zero-initialized value as if the OS had said so (seen live: a new Finder tab read back
            // `0x0@0,0` and drew an empty tile). A failed read is unknown, not zero — say nil.
            case .cgSize:
                var size = CGSize.zero
                guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
                return size as? T
            case .cgPoint:
                var point = CGPoint.zero
                guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
                return point as? T
            case let unknownAXValueType:
                Logger.error { unknownAXValueType }
                return nil
            }
        case AXUIElementGetTypeID(): return value as? T
        case CFArrayGetTypeID(): return value as? T
        case CFURLGetTypeID(): return value as? T
        case CFStringGetTypeID(): return value as? T
        case CFBooleanGetTypeID(): return value as? T
        case let unknownCFTypeID:
            Logger.error { unknownCFTypeID }
            return nil
        }
    }

    /// The window elements an app hands us for one batched read, per `PublishedWindows` — `kAXWindows`
    /// (Space-filtered) plus the two window attributes AppKit does NOT put behind that Space filter. Same
    /// single round trip either way, so the other-Space reach costs no IPC. The specs hold the why.
    func windowsIncludingKeyAndMain() throws -> [AXUIElement] {
        let attributes = try attributes(PublishedWindows.attributes)
        return PublishedWindows.merge(windows: attributes.windows, focused: attributes.focusedWindow,
                                      main: attributes.mainWindow)
    }

    /// Build an element per AXUIElementID for `pid` from a remote token (`_AXUIElementCreateWithRemoteToken` —
    /// the only way to reach elements the app omits from `kAXWindows`, including other-Space windows and
    /// inactive OS tabs) and hand it to `inspect`, until `inspect` returns true or the budget elapses.
    /// IPC per id — off the main thread only.
    ///
    /// The AXUIElementID space is `UInt64` and a long-lived app's windows can have high, sparse ids, so a
    /// wall-clock budget (`AxTraversalPolicy`, monotonic `LightweightTimer`), not an id ceiling, is the bound.
    /// A scan therefore covers a window of ids, not the space: it returns the id it stopped at so a caller that
    /// can be RETRIED resumes instead of re-walking the same dead prefix. Measured live: restarting at 0, the
    /// inactive-tab scan ran 31 times and adopted nothing, because a long-lived Finder keeps its window
    /// elements at ids the first 250ms never reaches.
    private static func bruteForceElements(_ pid: pid_t, from startId: AXUIElementID,
                                           _ inspect: (AXUIElement, () -> Bool) -> Bool) -> AXUIElementID {
        // The token layout is on `_AXUIElementCreateWithRemoteToken`. ONE mutable CFData for the whole sweep,
        // with only the id field rewritten in place: this loop runs thousands of iterations inside its 250ms
        // budget, and a fresh `Data` + `CFData` bridge per candidate measured 7.5% of the process's entire
        // malloc/free traffic on a 51s Instruments trace.
        // Safe because the element does NOT alias the token: measured on TextEdit (two AXWindow roots captured
        // from one reused buffer, then 30k further mutations parked on another id) both kept their own wid and
        // role, so `_AXUIElementCreateWithRemoteToken` parses the bytes rather than retaining them.
        guard let remoteToken = CFDataCreateMutable(kCFAllocatorDefault, 20) else { return startId }
        CFDataSetLength(remoteToken, 20)
        guard let bytes = CFDataGetMutableBytePtr(remoteToken) else { return startId }
        memset(bytes, 0, 20)
        var pidField = pid
        memcpy(bytes, &pidField, 4)
        var magic = Int32(0x636f636f)
        memcpy(bytes + 8, &magic, 4)
        let timer = LightweightTimer()
        return AxTraversalPolicy.scan(from: startId, elapsedMs: { timer.elapsedMilliseconds }, candidate: { id in
            var idField = id
            memcpy(bytes + 12, &idField, 8)
            return _AXUIElementCreateWithRemoteToken(remoteToken)?.takeRetainedValue()
        }, inspect: inspect)
    }

    /// Resolve every requested other-Space wid in ONE AXUIElementID traversal. The inventory knows all of a
    /// process's missing wids at once, and a scan per wid would repeat the same id prefix and spend a separate
    /// 250ms budget on every non-window surface. This shares one budget and stops when every requested root is
    /// found. It starts at `from` (`SurfaceAcquisitionPolicy.traversalStart`) and returns the id it stopped at.
    ///
    /// `_AXUIElementGetWindow` on a descendant returns its CONTAINING window's wid too, so a wid match is not
    /// enough. Read the role only for descendants of a requested wid and keep scanning until the `AXWindow`
    /// root.
    static func windowsByBruteForce(_ pid: pid_t, _ wids: Set<CGWindowID>, from startId: AXUIElementID)
        -> (found: [CGWindowID: AXUIElement], nextId: AXUIElementID) {
        guard !wids.isEmpty else { return ([:], startId) }
        var remaining = wids
        var found = [CGWindowID: AXUIElement]()
        found.reserveCapacity(wids.count)
        let nextId = bruteForceElements(pid, from: startId) { candidate, mayStartIpc in
            guard mayStartIpc(), let wid = try? candidate.cgWindowId(), remaining.contains(wid), mayStartIpc()
                else { return false }
            let role = (try? candidate.attributes([kAXRoleAttribute]))?.role
            // The wid gate is `remaining.contains(wid)` above; the kernel only adds the role check here.
            guard BruteForceWindowMatch.isTargetWindowRoot(candidateWid: wid, candidateRole: role, targetWid: wid) else { return false }
            found[wid] = candidate
            remaining.remove(wid)
            return remaining.isEmpty
        }
        return (found, nextId)
    }

    /// Single-wid wrapper over `windowsByBruteForce`, for the event-driven and stale-element repair paths.
    static func windowByBruteForce(_ pid: pid_t, _ wid: CGWindowID) -> AXUIElement? {
        windowsByBruteForce(pid, [wid], from: 0).found[wid]
    }

    /// Find untracked standard windows whose title is one of `titles` — the only way to reach an INACTIVE OS
    /// TAB's window, which is absent from every per-Space CGS list (so normal discovery misses it) yet still reachable
    /// through the remote token. A tracked window's child elements resolve to its (excluded) wid, so they're
    /// skipped before the subrole read; only untracked wids pay for it. Returns each match's wid + element +
    /// title; stops once `titles.count` are found.
    ///
    /// `from` / the returned `nextId` let successive attempts RESUME (see `bruteForceElements`); this scan is
    /// retried per app (`InactiveTabScanPolicy`), and the caller owns the cursor.
    static func untrackedWindowsByBruteForce(_ pid: pid_t, excluding: Set<CGWindowID>, matching titles: [String],
                                             from startId: AXUIElementID)
                                             -> (found: [(CGWindowID, AXUIElement, String)], nextId: AXUIElementID) {
        var seen = Set<CGWindowID>()
        var result = [(CGWindowID, AXUIElement, String)]()
        let titleSet = Set(titles)
        let nextId = bruteForceElements(pid, from: startId) { candidate, mayStartIpc in
            guard mayStartIpc(), let wid = try? candidate.cgWindowId(), wid != 0,
                  !excluding.contains(wid), !seen.contains(wid), mayStartIpc(),
                  let a = try? candidate.attributes([kAXSubroleAttribute, kAXTitleAttribute]),
                  a.subrole == kAXStandardWindowSubrole, let title = a.title, titleSet.contains(title) else { return false }
            seen.insert(wid)
            result.append((wid, candidate, title))
            return result.count >= titles.count
        }
        return (result, nextId)
    }

    private static let tabGroupDirectChildPageSize = 64
    private static let tabButtonPageSize = 128
    private static let tabGroupTraversalBudgetMs: Double = 250

    /// Query the window's AXTabGroup child to detect OS-level tabs. Foreign AX arrays use bounded pages;
    /// an incomplete page, failed child read, or expired traversal is `.unknown`, never `.standalone`, because
    /// silence from a partial tree must not dissolve a group the app did not actually deny.
    ///
    /// **DIRECT children only, deliberately, and fullscreen windows are therefore not read here.** A
    /// fullscreen window's tab bar is reachable — probed at length — but only unevenly: Finder and Script
    /// Editor list the containing AXGroup as a child, Terminal and TextEdit do not (their tab bar lives in a
    /// separate NSToolbarFullScreenWindow that no downward walk reaches, only a coordinate hit-test).
    ///
    /// Do not descend one level: it buys tab reading for SOME apps and not others, and a fullscreen active that
    /// can suddenly read its tabs reaches `matchSiblings`, where nothing stops it claiming a windowed window's
    /// tab (the title matches under Finder's duplicate titles, and `positionsCompatible` waives the frame test
    /// for fullscreen) — a real window hidden. Fullscreen grouping is the geometry path's job: a fullscreen
    /// Space holds one window and its tabs, so the Space invariant plus Space-less-ness already identifies them.
    ///
    /// Returns the tab TITLES and the group's own identity (`TabGroupToken`), which is the `AXTabGroup`
    /// element's `AXUIElementID`. Every window of a group hands out the same one while it is the selected
    /// tab, so the token is a membership fact the titles can only guess at. The BUTTONS are deliberately not kept: they are rebuilt by ordinary tab
    /// operations (Finder rebuilds all of them on one Cmd+T) and each reports the SELECTED window's wid
    /// rather than its own, so a button is neither stable nor self-naming. Measured on Finder, Terminal and
    /// TextEdit.
    func tabGroupObservation(pid: pid_t) -> TabGroupObservation {
        let timer = LightweightTimer()
        let mayRead = { !timer.hasElapsed(milliseconds: Self.tabGroupTraversalBudgetMs) }
        var observation = TabGroupObservation.unknown
        var complete = true
        let result = walkChildren(pageSize: Self.tabGroupDirectChildPageSize, pid: pid, mayRead: mayRead) { child in
            guard let role = try? child.attributes([kAXRoleAttribute], pid: pid).role else {
                complete = false
                return false
            }
            guard role == "AXTabGroup" else { return false }
            var titles = [String]()
            let tabs = child.walkChildren(pageSize: Self.tabButtonPageSize, pid: pid, mayRead: mayRead) { tab in
                guard let attributes = try? tab.attributes([kAXSubroleAttribute, kAXTitleAttribute], pid: pid)
                    else { return nil }
                if attributes.subrole == "AXTabButton" { titles.append(attributes.title ?? "") }
                return false
            }
            if tabs == .complete {
                observation = titles.count >= 2 ? .group(titles: titles, token: child.id()) : .standalone
            }
            return true
        }
        return result == .complete && complete ? .standalone : observation
    }
}

/// Actions
extension AXUIElement {
    /// Raise the window within its app's stack. Returns the raw AXError instead of throwing, so callers can
    /// react to `.invalidUIElement` (a stale element: the app silently rebuilt the window's accessibility node)
    /// by re-resolving and retrying, rather than silently no-opping.
    @discardableResult
    func raiseWindow() -> AXError {
        return AXUIElementPerformAction(self, kAXRaiseAction as CFString)
    }

    func setAttribute(_ key: String, _ value: Any) throws {
        try throwIfNotSuccess(AXUIElementSetAttributeValue(self, key as CFString, value as CFTypeRef))
    }

    func performAction(_ action: String) throws {
        try throwIfNotSuccess(AXUIElementPerformAction(self, action as CFString))
    }
}

/// tests have shown that this ID has a range going from 0 to probably UInt.MAX
/// it starts at 0 for each app, and increments over time, for each new UI element
/// this means that long-lived apps (e.g. Finder) may have high IDs
/// we don't know how high it can go, and if it wraps around
typealias AXUIElementID = UInt64

struct AXAttributes {
    var title: String?
    var role: String?
    var subrole: String?
    var isMain: Bool?
    var children: [AXUIElement]?
    var selectedChildren: [AXUIElement]?
    var focusedWindow: AXUIElement?
    var mainWindow: AXUIElement?
    var closeButton: AXUIElement?
    var minimizeButton: AXUIElement?
    var fullScreenButton: AXUIElement?
    var isFullscreen: Bool?
    var appIsRunning: Bool?
    var url: URL?
    var statusLabel: String?
    var windows: [AXUIElement]?
    var position: CGPoint?
    var size: CGSize?
}

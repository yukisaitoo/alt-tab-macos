import Cocoa

/// Resolve an `AXUIElement` for a WindowServer-discovered wid: one batched read of the app's published windows
/// (`windowsIncludingKeyAndMain`), then the remote-token brute-force for the rest. README.md says why there is
/// no shortcut. Mach IPC; call off the main thread. Impure, so verified at runtime rather than by a triad.
enum WindowElementAcquisition {
    enum Route: Equatable {
        /// cheap: one batched read of the app's published windows, matched by wid
        case currentSpaceViaApplicationWindows
        /// `_AXUIElementCreateWithRemoteToken` enumeration, targeted and cached
        case otherSpaceViaBruteForce
    }

    /// **"Not found" and "could not ask" are different answers**, and one caller condemns a window on the
    /// first (`Applications.removeIfClosedAfterOrderOut`). Collapsed into `nil`, a busy app that fails to
    /// answer `kAXWindows` would look exactly like an app reporting the window gone, and a live window would
    /// be removed from the switcher.
    enum Outcome: Equatable {
        /// the app listed its windows and this wid is among them
        case found(AXUIElement)
        /// the app answered, and this wid is NOT one of its windows: real evidence the window is gone
        case absent
        /// the app's messaging timeout expired: it is busy and may answer later. No evidence either way; the
        /// caller must never condemn.
        case busy
        /// the app refused the read, or the brute-force budget ran out. No evidence either way; the caller must
        /// never condemn.
        case noAnswer
    }

    /// Resolve one inventory pass's complete wid set for a process. The app's published windows are read
    /// once, then every wid they did not cover shares one remote-token traversal and one 250ms budget. Missing
    /// entries are not an absence verdict: the traversal is time-bounded, so the caller retains its existing
    /// retry policy.
    /// Takes the WindowServer rows rather than bare wids so the unresolved log can name each surface's level
    /// and tags: a repeatedly-unresolved surface is triaged by what it IS, and those two fields separate
    /// desktop furniture from a window the sweep is failing to reach.
    ///
    /// Where the traversal starts depends on `attemptsSpent` and on the lowest of `knownIds` and the published
    /// elements' ids (`SurfaceAcquisitionPolicy.traversalStart`).
    static func elements(for rows: [WsRawWindow], pid: pid_t, route: Route, knownIds: [AXUIElementID],
                         attemptsSpent: Int) -> [CGWindowID: AXUIElement] {
        let wids = Set(rows.map { $0.wid })
        guard !wids.isEmpty else { return [:] }
        let app = AXUIElementCreateApplication(pid)
        // The wid match is an AX read too, so it shares the list read's one own-process hop.
        let published = AXUIElement.onCorrectThread(pid: pid) {
            ((try? app.windowsIncludingKeyAndMain()) ?? []).map { ($0, try? $0.cgWindowId(pid: pid)) }
        }
        var found = [CGWindowID: AXUIElement]()
        found.reserveCapacity(wids.count)
        for (element, wid) in published {
            // First wins, like the brute-force merge below. `published` is ordered `kAXWindows` first, so an
            // app that names one wid twice with two different elements keeps its canonical window-list one
            // over the `kAXFocusedWindow` / `kAXMainWindow` ivar read.
            guard let wid, wids.contains(wid), found[wid] == nil else { continue }
            found[wid] = element
        }
        let missing = wids.subtracting(Set(found.keys))
        guard route == .otherSpaceViaBruteForce, pid != AXUIElement.currentProcessPid, !missing.isEmpty else {
            return found
        }
        let startId = SurfaceAcquisitionPolicy.traversalStart(attemptsSpent: attemptsSpent,
            lowestKnownId: (knownIds + published.compactMap { $0.0.id() }).min())
        let swept = AXUIElement.windowsByBruteForce(pid, missing, from: startId)
        found.merge(swept.found) { current, _ in current }
        let unresolved = rows.filter { found[$0.wid] == nil }.sorted { $0.wid < $1.wid }
        if !unresolved.isEmpty {
            Logger.debug { "AX unavailable for physical surfaces (pid:\(pid) "
                + unresolved.map { "wid:\($0.wid) level:\($0.level) tags:0x\(String($0.tags, radix: 16))" }
                    .joined(separator: " ") + " ids \(startId)..<\(swept.nextId))" }
        }
        return found
    }

    static func element(for wid: CGWindowID, pid: pid_t, route: Route) -> AXUIElement? {
        if case let .found(element) = outcome(for: wid, pid: pid, route: route) { return element }
        return nil
    }

    static func outcome(for wid: CGWindowID, pid: pid_t, route: Route) -> Outcome {
        let app = AXUIElementCreateApplication(pid)
        // The app's own answer first: one batched read resolves the wid with no brute-force — the common case,
        // since most newly-discovered windows are on the active Space. The own-process read and its wid match
        // are routed to main (see `onCorrectThread`). The read THROWS when the app did not answer, which is what separates `.absent`
        // from `.busy` and `.noAnswer`.
        var unanswered: Outcome?
        let published = AXUIElement.onCorrectThread(pid: pid) { () -> AXUIElement? in
            do {
                return try app.windowsIncludingKeyAndMain().first { (try? $0.cgWindowId(pid: pid)) == wid }
            } catch AxError.appUnresponsive {
                unanswered = .busy
            } catch {
                unanswered = .noAnswer
            }
            return nil
        }
        if let published { return .found(published) }
        // Other Space, and not the app's key/main window: the only path left is the targeted remote-token
        // brute-force. Skipped for the current-Space-only route and for our own process (it would run AX on
        // self off main, see `onCorrectThread`), so an other-Space window of our own is never found here.
        guard route == .otherSpaceViaBruteForce, pid != AXUIElement.currentProcessPid else {
            return unanswered ?? .absent
        }
        if let result = AXUIElement.windowByBruteForce(pid, wid) { return .found(result) }
        Logger.debug { "AX unavailable for physical surface (pid:\(pid) wid:\(wid))" }
        // The sweep is time-budgeted, so exhausting it is not proof the window is gone either.
        return .noAnswer
    }
}

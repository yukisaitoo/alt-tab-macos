import Foundation

/// Pure timing and budget decisions for throttling, repaint coalescing, AX retries and brute-force scans,
/// unit-testable without real clocks or queues. The owners keep the actual clock reads + queue dispatch; they
/// just branch on these.

/// The coalescing decision for one `throttleOrProceed` call: leading-edge runs immediately; calls within
/// the window collapse to a single trailing run.
enum ThrottleDecision: Equatable {
    case runNow                            // leading edge (or window already elapsed): run now, (re)start the window
    case scheduleTail(remainingNs: UInt64) // within window, no trailing run pending yet: schedule one after `remaining`
    case coalesce                          // within window, a trailing run is already pending: it now runs this call's work instead

    static func decide(lastFireNs: UInt64?, nowNs: UInt64, delayNs: UInt64, tailScheduled: Bool) -> ThrottleDecision {
        // first call ever, or a (practically impossible) backwards clock → treat as a fresh leading edge
        guard let last = lastFireNs, nowNs >= last else { return .runNow }
        let elapsed = nowNs - last
        if elapsed >= delayNs { return .runNow }
        return tailScheduled ? .coalesce : .scheduleTail(remainingNs: delayNs - elapsed)
    }
}

/// One throttle key's state: when it last ran, and the work its pending tail will run.
///
/// **The tail runs the LATEST work offered, never the one that scheduled it.** Callers hand in closures that
/// carry values (`Applications.applyObservedTitle` carries the title an app just announced), so a tail that
/// kept the closure it was scheduled with would apply the second title of a burst and drop the last one,
/// leaving a stale or empty title until something re-read it (#6047).
struct ThrottleSlot<Work> {
    /// Nil until the first run, so the FIRST call is a leading edge rather than one throttled against the
    /// instant the owner happened to be built. Owners are often statics, which Swift builds lazily, i.e. inside
    /// the first call itself, so starting at `now` would make the first call pay the whole delay (the launch
    /// window inventory would wait a full window, and an early summon would draw an empty switcher).
    private(set) var lastFireNs: UInt64?
    private var pending: Work?
    /// Which tail may take the pending work: the one scheduled since the last leading-edge run, reset or tail.
    /// A tail still queued from before one of those finds a newer generation and takes nothing, even when
    /// newer work is pending: running that work then would run it early and break the rate cap.
    private(set) var tailGeneration: UInt64 = 0

    var tailScheduled: Bool { pending != nil }

    /// `.runNow`: the caller runs `work` itself. `.scheduleTail`: the caller schedules one `takeTail` after
    /// `remainingNs`, under the current `tailGeneration`. `.coalesce`: nothing to do, the tail already
    /// scheduled will run `work`.
    ///
    /// A `.runNow` while a tail is still queued (its deadline passed but its queue has not got to it yet)
    /// empties the slot and retires that tail, so it cannot land older work over this one.
    mutating func offer(_ work: Work, nowNs: UInt64, delayNs: UInt64) -> ThrottleDecision {
        let decision = ThrottleDecision.decide(lastFireNs: lastFireNs, nowNs: nowNs, delayNs: delayNs, tailScheduled: tailScheduled)
        switch decision {
            case .runNow:
                lastFireNs = nowNs
                pending = nil
                tailGeneration &+= 1
            case .scheduleTail, .coalesce: pending = work
        }
        return decision
    }

    /// The tail scheduled under `generation` fired: hand back the latest work offered, and restart the window
    /// from now. Nil for a retired tail.
    mutating func takeTail(nowNs: UInt64, generation: UInt64) -> Work? {
        guard generation == tailGeneration, let work = pending else { return nil }
        pending = nil
        lastFireNs = nowNs
        tailGeneration &+= 1
        return work
    }

    /// **Back to never having run**, so the next call is a leading edge again, and the tail already queued
    /// for the old window is retired. For a throttle whose window is only meant to span one episode: a
    /// quiet period carried into the next one delays the first call of that one by up to the whole delay,
    /// with nothing in between for it to have coalesced.
    mutating func reset() {
        lastFireNs = nil
        pending = nil
        tailGeneration &+= 1
    }
}

/// **When the open switcher repaints after an external event** (`App.switcherUiRepaintCoalescer`).
///
/// Trailing edge, not leading: a repaint is scheduled one frame out and everything arriving before it
/// collapses into it. A leading edge paints on the FIRST event of a burst, which is the one moment the
/// model is least settled, and then has to paint again for the rest — measured over 785 requests, the
/// leading edge cost 392 paints where this costs 361, for 200ms of p90 latency instead of
/// 30ms. Bursts are the normal shape here, not the exception: an app with 34 windows quitting emits all
/// 34 `windowDestroyed` within 14ms.
///
/// The quiet period follows the measured paint cost, targeting a fifth of main-thread time until the
/// 200ms ceiling is reached. The ceiling favors fresh UI over that target when a paint exceeds 50ms.
enum RepaintCoalescingPolicy {
    /// One frame at 60Hz, unless a previous paint left a longer quiet period.
    static let leadNs: UInt64 = 16_000_000
    /// Floor and ceiling on the quiet period, whatever the measured cost says.
    static let minQuietNs: UInt64 = 16_000_000
    static let maxQuietNs: UInt64 = 200_000_000
    /// Quiet = 4x the last paint, subject to the floor and ceiling.
    static let quietMultiplier: UInt64 = 4

    /// How long from `now` until the repaint should run, given the floor a previous paint left behind.
    /// Never sooner than one frame, so a burst spread over several runloop turns still merges.
    static func delayNs(nowNs: UInt64, notBeforeNs: UInt64) -> UInt64 {
        let earliest = nowNs &+ leadNs
        guard notBeforeNs > earliest else { return leadNs }
        return notBeforeNs &- nowNs
    }

    /// The quiet period a paint of this cost buys.
    static func quietAfterNs(paintCostNs: UInt64) -> UInt64 {
        min(maxQuietNs, max(minQuietNs, paintCostNs &* quietMultiplier))
    }
}

/// Why an AX call produced no answer, which decides what `AXCallScheduler` does next (`RetryPolicy`). See
/// `AXUIElement.throwIfNotSuccess`.
enum AxError: Error {
    /// `.cannotComplete`: the messaging timeout expired on a busy app. Retried with backoff, and the only
    /// failure that marks the app unresponsive.
    case appUnresponsive
    /// Nothing could be learned now, which says nothing about the app: the screen is locked, a subscription
    /// failed in a way that may pass, or the app refused a read whose answer is still owed (the liveness
    /// second opinion, `Applications.confirmAbsentFromApp`). Retried with backoff; never marks the app
    /// unresponsive.
    case retryLater
    /// any other AX error — a dead element, an unimplemented attribute, an app refusing the API. Permanent
    /// for this call: retrying re-asks a question that cannot be answered, and marking the app unresponsive
    /// for it quarantines a process that is answering fine.
    case noAnswer
}

/// Backoff + give-up policy for retrying an AX call, and what an attempt's outcome does to its app.
enum RetryPolicy {
    static let backoffStepsNs: [UInt64] = [200_000_000, 1_000_000_000, 2_000_000_000, 5_000_000_000] // 200ms, 1s, 2s, 5s…
    static let giveUpAfterNs: UInt64 = 60_000_000_000 // 60s

    enum Step: Equatable {
        /// done with this call; the key's pending request, if any, starts now
        case complete
        case retry(delayNs: UInt64)
        /// the budget ran out with no answer
        case giveUp
    }

    /// retry N uses step N, clamped to the last (so it stays at 5s); negative counts floor to the first step.
    static func backoffDelayNs(retryCount: Int) -> UInt64 {
        backoffStepsNs[min(max(0, retryCount), backoffStepsNs.count - 1)]
    }

    static func shouldGiveUp(elapsedSinceStartNs: UInt64) -> Bool {
        elapsedSinceStartNs >= giveUpAfterNs
    }

    /// What follows one attempt: `failure` is what it threw, nil when it succeeded. `elapsedNs` runs from the
    /// call's first attempt.
    static func step(after failure: Error?, elapsedNs: UInt64, retryCount: Int, hasPending: Bool) -> Step {
        guard let failure else { return .complete }
        if case AxError.noAnswer = failure { return .complete }
        // A newer request for the key replaces the call that failed and starts now, not after the backoff.
        if hasPending { return .complete }
        if shouldGiveUp(elapsedSinceStartNs: elapsedNs) { return .giveUp }
        return .retry(delayNs: backoffDelayNs(retryCount: retryCount))
    }

    /// Whether `failure` moves its app's calls to the quarantine lane until one of them succeeds.
    static func marksUnresponsive(_ failure: Error) -> Bool {
        guard case AxError.appUnresponsive = failure else { return false }
        return true
    }
}

/// **At most `limit` items per owner run at once**; the rest wait in arrival order. The caller parks a
/// closure here instead of blocking a worker on a slot: a blocked operation would occupy the worker it waits
/// for. Used per pid by `AXCallScheduler` and by the window-command lane (`BackgroundWork.addCommand`).
struct InFlightCap<Owner: Hashable, Item> {
    let limit: Int
    private var running = [Owner: Int]()
    private var waiting = [Owner: [Item]]()

    init(limit: Int) {
        self.limit = limit
    }

    /// True: run `item` now, it holds one of the owner's slots. False: it waits until `finished` hands it out.
    mutating func admit(_ item: Item, for owner: Owner) -> Bool {
        let count = running[owner] ?? 0
        guard count < limit else {
            waiting[owner, default: []].append(item)
            return false
        }
        running[owner] = count + 1
        return true
    }

    /// One of the owner's items finished. Returns the next waiting item, which takes over the freed slot.
    mutating func finished(_ owner: Owner) -> Item? {
        if var queue = waiting[owner], !queue.isEmpty {
            let next = queue.removeFirst()
            waiting[owner] = queue.isEmpty ? nil : queue
            return next
        }
        let remaining = (running[owner] ?? 1) - 1
        running[owner] = remaining > 0 ? remaining : nil
        return nil
    }

    /// The owner is gone: forget its slots and drop what waits for them.
    mutating func removeOwner(_ owner: Owner) {
        running[owner] = nil
        waiting[owner] = nil
    }
}

/// **The per-key bookkeeping behind `AXCallScheduler`**, without its lock, queues or clock. A key runs one
/// call at a time and keeps only the latest request behind it. Every call that starts gets a new generation,
/// and an attempt whose generation is no longer its key's is stale: it must not run, and its outcome is
/// ignored. The scheduler holds this behind its lock and submits every `Start` it returns.
struct AxCallBook<Call> {
    struct Start {
        let key: String
        let generation: UInt64
        let call: Call
    }

    private struct Entry {
        let generation: UInt64
        /// the process this generation's call is addressed to, so its exit finds the key
        let pid: pid_t?
        var waitingToRetry = false
        var retryCount = 0
        var pending: (call: Call, pid: pid_t?)?
    }

    private var entries = [String: Entry]()
    private var lastGeneration: UInt64 = 0

    /// A request starts now when its key is idle or only waiting out a backoff; the old call's delayed retry
    /// then finds its generation gone. While an attempt is queued or running, the request becomes the key's
    /// pending call instead, so two calls for one key never run at once (but see `processExited`).
    ///
    /// **A quarantined app keeps its backoff.** `quarantined` says whether `pid` is marked unresponsive. A
    /// request for that same pid then waits as the pending call and replaces the old one at its retry, keeping
    /// the retry count and budget. Starting at once would let a key that is asked on every summon run 1s
    /// timeouts back to back against a wedged app and fill the retry lane.
    mutating func request(_ key: String, _ call: Call, pid: pid_t?, quarantined: Bool = false) -> Start? {
        guard var entry = entries[key], !entry.waitingToRetry || (quarantined && entry.pid == pid) else {
            return start(key, call, pid)
        }
        entry.pending = (call, pid)
        entries[key] = entry
        return nil
    }

    /// The call an attempt runs: its own, or the pending request that replaces it at a retry. Nil for a stale
    /// attempt, which must not run. A retry that runs ends the backoff wait, so a request arriving during it
    /// queues behind it.
    mutating func attemptBegins(_ key: String, _ generation: UInt64, _ call: Call) -> Call? {
        guard var entry = entries[key], entry.generation == generation else { return nil }
        let replacement = entry.waitingToRetry ? entry.pending?.call : nil
        if replacement != nil { entry.pending = nil }
        entry.waitingToRetry = false
        entries[key] = entry
        return replacement ?? call
    }

    /// The finished attempt's retry count, and whether a request behind it may start now: not one for the
    /// same quarantined pid, which waits out the backoff (`request`). `quarantined` says whether the
    /// attempt's pid is marked unresponsive after its outcome. Nil for a stale attempt.
    func attemptEnded(_ key: String, _ generation: UInt64,
                      quarantined: Bool = false) -> (retryCount: Int, hasPending: Bool)? {
        guard let entry = entries[key], entry.generation == generation else { return nil }
        guard let pending = entry.pending else { return (entry.retryCount, false) }
        return (entry.retryCount, !(quarantined && pending.pid == entry.pid))
    }

    mutating func waitToRetry(_ key: String, _ generation: UInt64) {
        guard entries[key]?.generation == generation else { return }
        entries[key]?.waitingToRetry = true
        entries[key]?.retryCount += 1
    }

    /// The call is done for good: its key is released, or its pending request starts.
    mutating func finish(_ key: String, _ generation: UInt64) -> Start? {
        guard let entry = entries[key], entry.generation == generation else { return nil }
        guard let pending = entry.pending else {
            entries[key] = nil
            return nil
        }
        return start(key, pending.call, pending.pid)
    }

    /// Forgets the key even while its call runs, so a request made before that call returns starts beside it.
    /// Accepted: the callers remove the keys of a window or process that ended, which are rarely asked again.
    mutating func remove(key: String) {
        entries[key] = nil
    }

    mutating func remove(withPrefix prefix: String) {
        for key in entries.keys where key.hasPrefix(prefix) {
            entries[key] = nil
        }
    }

    /// **A process exit releases every key addressed to it**, whatever its call is doing. The exit drops the
    /// calls parked on the process's in-flight cap, and nothing else would ever finish their keys: the next
    /// request for one would only become a pending call that never runs (the Dock's fixed keys after a Dock
    /// restart, any per-pid key after pid reuse). A pending request addressed to another process starts now,
    /// even while the dead process's call may still be blocked in it; that call can only fail, and its
    /// outcome is ignored. A pending request addressed to the dead process on another process's key (the
    /// Dock's keys, `badges`) is dropped: it could only run against a dead target.
    mutating func processExited(_ pid: pid_t) -> [Start] {
        var restarts = [Start]()
        for (key, entry) in entries where entry.pid != pid && entry.pending?.pid == pid {
            entries[key]?.pending = nil
        }
        for (key, entry) in entries where entry.pid == pid {
            guard let pending = entry.pending, pending.pid != pid else {
                entries[key] = nil
                continue
            }
            restarts.append(start(key, pending.call, pending.pid))
        }
        return restarts
    }

    private mutating func start(_ key: String, _ call: Call, _ pid: pid_t?) -> Start {
        lastGeneration += 1
        entries[key] = Entry(generation: lastGeneration, pid: pid)
        return Start(key: key, generation: lastGeneration, call: call)
    }
}

/// May we brute-force this app's AX tree for the inactive tabs its AXTabGroup named but we hold no window for
/// (`Applications.discoverInactiveTabs`)? An inactive tab appears in no per-Space CGS list, so this scan is the ONLY way
/// to adopt one — and it is expensive (a full walk of the app's accessibility tree), so it can't simply run on
/// every tab read.
///
/// The gate is per-app and keyed on the SITUATION (the untracked titles plus the app's window count), because
/// that is what says whether anything has changed since we last looked: a tab getting adopted, opened or closed
/// moves the count or the titles. A new situation is always eligible.
///
/// **An attempt that adopted nothing must be RETRYABLE**: the first attempt is often fruitless because the
/// app's AX tree is not ready yet at launch. Measured live with one shot per situation: 82 tab reads named
/// untracked tabs and the scan adopted nothing, while a run where the first attempt happened to land
/// adopted 57. So a situation gets a small number of attempts rather than exactly one. Bounded, because the fruitless case
/// is ORDINARY and not an error: Finder destroys a backgrounded tab's window, so its AXTabGroup routinely names
/// tabs that have no window to find (`testFinderTabsAllUntracked`) and no number of scans will ever resolve
/// them. The cap is what keeps that from re-walking the tree on every show forever.
enum InactiveTabScanPolicy {
    static let maxAttemptsPerSituation = 3

    static func shouldScan(recordedSituation: String?, attempts: Int, situation: String) -> Bool {
        guard recordedSituation == situation else { return true }
        return attempts < maxAttemptsPerSituation
    }

    /// The attempt count to store after a scan: a scan that ADOPTED something made progress, and the situation
    /// it produces is new anyway (the window count moved), so it never needs to spend the budget. Only a
    /// fruitless attempt consumes one.
    static func attemptsAfterScan(previousAttempts: Int, sameSituation: Bool, adopted: Int) -> Int {
        guard adopted == 0 else { return 0 }
        return (sameSituation ? previousAttempts : 0) + 1
    }

    /// Where the NEXT sweep of this app resumes; nil restarts it from the anchor (`AxTraversalPolicy.scanStart`).
    /// An adoption clears it: the window set moved, so the next sweep re-anchors on the windows tracked then,
    /// the adopted tab among them.
    ///
    /// A sweep stops as soon as it has as many title matches as there are untracked tabs, and the caller then
    /// throws away the ones parked on ANOTHER window of the same app — they are that window's tabs, not the
    /// requester's. Those are a find for a different requester, and advancing the cursor past them makes two
    /// tab groups of one app permanently uncrossable: measured on a cold launch with Finder holding two 3-tab
    /// groups, each requester's sweep kept finding only the other's tabs, and six tabs collapsed to the two
    /// that were active.
    ///
    /// So a deferred candidate rewinds the cursor to itself: the very next sweep starts on it, and whichever
    /// requester owns it adopts it. The attempt budget above still bounds the whole thing. Known gap: the
    /// requester's own progress then waits on the owner's adoption, and the budget is per app, so once it is
    /// spent the requester's tabs past the deferred one stay unadopted until the situation changes.
    static func nextCursor(adopted: Int, deferredId: UInt64?, sweptTo: UInt64) -> UInt64? {
        guard adopted == 0 else { return nil }
        guard let deferredId else { return sweptTo }
        return min(deferredId, sweptTo)
    }
}

/// May the inventory sweep spend a brute-force acquisition on this surface AGAIN
/// (`Applications.refreshWindowsViaWindowServer`)? Sibling of `InactiveTabScanPolicy`, same shape and for the
/// same reason: a bounded, situation-keyed budget over a scan that is expensive and routinely fruitless.
///
/// Measured on a 4-window desktop, twelve WindowServer surfaces with no AX element were not windows at all
/// (Dock, Spotlight, Control Center, WallpaperAgent, BetterDisplay, CopyQ, a Chrome surface, PAH_Extension).
/// The inventory shares one wall-clock-capped traversal across all eligible wids of a process, but a
/// repeatedly unresolved set is ordinary and still needs a finite retry budget.
///
/// **Only the inventory SWEEP is gated, never an event.** A surface that changes state (order-in, move, focus,
/// Space join) reaches `Applications.discoverWindow` on its own event, and that path uses the cheap
/// `kAXWindows` route with no brute-force at all. So refusing the sweep cannot make a window undiscoverable;
/// it only stops re-asking a question three attempts have already answered.
///
/// The situation is the owning app's window-set version (`Windows.appWindowSetVersion`), because an app
/// gaining or losing a window is what plausibly makes a previously-unreachable element reachable — an app
/// still building its accessibility tree at launch moves it repeatedly, so a genuinely-slow app keeps
/// getting fresh budget rather than being written off on a startup race.
///
/// A window set is not the only thing that can move, so the caller drops its records outright at the two
/// other moments its verdicts stop meaning anything: the process starts answering accessibility after
/// answering nothing (`Applications.forgetAcquisitionFailures`), and it never records one reached while the
/// screen is locked, where every app publishes zero windows and the sweep would write off the whole machine
/// (#6031).
enum SurfaceAcquisitionPolicy {
    static let maxAttemptsPerSituation = 3

    static func shouldAttempt(recordedSituation: UInt64?, attempts: Int, situation: UInt64) -> Bool {
        guard recordedSituation == situation else { return true }
        return !hasGivenUp(attempts: attempts)
    }

    /// The attempt count to store after a FAILED acquisition. A success records nothing — the caller drops
    /// the entry entirely, because a surface that acquired is a tracked window and the sweep skips it anyway.
    static func attemptsAfterFailure(previousAttempts: Int, sameSituation: Bool) -> Int {
        (sameSituation ? previousAttempts : 0) + 1
    }

    /// Whether the sweep has now DEFINITIVELY given up on a surface, as opposed to merely being between
    /// tries. `shouldAttempt` answers "ask again?"; this answers "will anything ever describe it, at this
    /// arrangement?", which is the question an admission resting on attention alone has been waiting on.
    /// `shouldAttempt` derives from it, so the give-up point is the moment the sweep stops paying for the
    /// surface and a caller cannot act on a verdict the sweep has not reached.
    static func hasGivenUp(attempts: Int) -> Bool {
        attempts >= maxAttemptsPerSituation
    }

    /// Where an inventory traversal starts, by the attempts its window set has already spent. The first and
    /// third walk from id 0: an app's oldest window can sit below every window we know (measured: Firefox's
    /// only window root at id 43 under descendants up to ~14k), and a repeat also catches a tree that was not
    /// ready the first time. The second walks from a margin below the lowest known id
    /// (`AxTraversalPolicy.scanStart`), which reaches a long-lived app's windows past the ids one 250ms walk
    /// from 0 covers. Every range the sweep reached when it always started at 0 is still walked.
    static func traversalStart(attemptsSpent: Int, lowestKnownId: UInt64?) -> UInt64 {
        guard attemptsSpent == 1 else { return 0 }
        return AxTraversalPolicy.scanStart(cursor: nil, lowestKnownId: lowestKnownId)
    }
}

/// Bounds private AXUIElementID traversal by elapsed time, not by an ID ceiling: callers that start at zero
/// must be able to reach high, sparse IDs while time remains. An IPC already in flight may finish after the
/// budget, but no subsequent IPC starts once the deadline has been observed.
enum AxTraversalPolicy {
    static let budgetMs: Double = 250

    /// How far BELOW an app's lowest known element id a sweep starts. Sized against the measured throughput
    /// (~9.7k ids per 250ms budget) so one attempt still covers a good stretch ABOVE the anchor too.
    static let scanMargin: UInt64 = 4000

    /// **Where to begin a brute-force sweep, which is what actually decides whether it finds anything.** The
    /// scan covers a WINDOW of the id space, never the space, and starting at 0 points that window at wherever
    /// the app was hours ago. Measured live: three inactive-tab attempts from 0 covered ids 0..<30000 and
    /// adopted nothing, while Finder's window elements sat at ~31000.
    ///
    /// A window element is minted when its window (or tab) is, so an app's windows cluster in a narrow band,
    /// and a window we already know names that band. Anchor a margin below it (the inactive tabs we are missing
    /// are usually OLDER than the active tab that named them) and the same 250ms lands on them immediately. A
    /// `cursor` from a previous fruitless attempt wins, so retries make progress instead of re-walking what
    /// already failed.
    static func scanStart(cursor: UInt64?, lowestKnownId: UInt64?) -> UInt64 {
        if let cursor { return cursor }
        guard let anchor = lowestKnownId else { return 0 }
        return anchor > scanMargin ? anchor - scanMargin : 0
    }

    static func mayStartIpc(elapsedMs: Double) -> Bool {
        elapsedMs < budgetMs
    }

    /// Only fully inspected ids advance the resume cursor. A deadline refused between two IPCs leaves
    /// that candidate for the next slice.
    static func scan<Candidate>(from startId: UInt64, elapsedMs: @escaping () -> Double,
                                candidate: (UInt64) -> Candidate?,
                                inspect: (Candidate, () -> Bool) -> Bool) -> UInt64 {
        for id in startId..<UInt64.max {
            guard mayStartIpc(elapsedMs: elapsedMs()) else { return id }
            var interrupted = false
            var stop = false
            if let element = candidate(id) {
                stop = inspect(element) {
                    let allowed = mayStartIpc(elapsedMs: elapsedMs())
                    interrupted = interrupted || !allowed
                    return allowed
                }
            }
            guard !interrupted else { return id }
            if stop { return id + 1 }
        }
        return UInt64.max
    }
}

/// The order a capture burst is enqueued in, which is the order thumbnails land: `ActiveWindowCaptures` admits
/// requests first-in first-out, and the OS serves them one at a time.
enum CaptureOrder {
    /// Prioritized items first (the tiles on screen), each group in the order given. Callers pass windows in
    /// tile order, so the window the user was just in is captured first.
    static func prioritizedFirst<T>(_ items: [T], _ isPrioritized: (T) -> Bool) -> [T] {
        items.filter(isPrioritized) + items.filter { !isPrioritized($0) }
    }
}

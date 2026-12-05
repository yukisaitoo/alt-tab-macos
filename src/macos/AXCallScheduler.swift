import Foundation

/// Executor for outgoing AX calls. Two jobs, on purpose nothing else:
///   1. don't explode threads — calls run on bounded pools (a blocked AX call ties a worker for the 1s
///      messaging timeout, and the process has a ~64-thread hard limit).
///   2. don't hang on unresponsive apps — a call that times out is retried with backoff on a quarantine
///      pool, so one beach-balling app can't starve calls to the responsive ones.
///
/// It does not delay calls against a guessed interval. Its per-key in-flight backpressure lets one call run
/// while retaining only the latest pending request, so a slow target naturally admits fewer calls without
/// making a responsive target wait — never two concurrent calls for the same key.
///
/// **Per-key dedup is not enough to keep one app off a whole lane**, because keys are per-window: an app
/// with 12 windows has 12 keys, and one wedged app could hold every worker of a 6-wide lane for the full 1s
/// messaging timeout each, so every OTHER app's reads would wait behind it. `maxInFlightPerPid` bounds that
/// directly; the overflow waits in `slots` instead of on a worker.
class AXCallScheduler {
    static let shared = AXCallScheduler()

    // first-try: event-driven reads · scan: the bursty periodic inventory · retry: quarantine for timed-out
    // apps. Isolated from each other by width AND by QoS; see `init`.
    let axQueryFirstTryQueue: LabeledOperationQueue
    let axQueryScanQueue: LabeledOperationQueue
    let axQueryRetryQueue: LabeledOperationQueue

    /// How many calls to ONE process may be in flight at once, across all lanes. Half the narrowest lane
    /// (6), so a single app can never take more than half of any pool and at least three workers stay
    /// available to everyone else. Not lower: event-driven reads still arrive per window, and serializing a
    /// healthy app's legitimate focus/title/action burst too hard makes discovery visibly slow. Periodic
    /// inventory acquisition is separately grouped into one brute-force traversal per process.
    private static let maxInFlightPerPid = 3

    private let lock = NSLock()
    private var book = AxCallBook<Call>()
    private var unresponsivePids = Set<pid_t>()
    private var slots = InFlightCap<pid_t, () -> Void>(limit: maxInFlightPerPid)

    private struct Call {
        let block: () throws -> Void
        let pid: pid_t?
        let context: String
        let scan: Bool
        let onGiveUp: (() -> Void)?
    }

    /// **The three lanes are separated by QoS, not only by width.** An AX call is a synchronous Mach send,
    /// and macOS donates the caller's QoS to the receiving process for the duration — so the QoS here does
    /// not just order our own workers, it decides how fast the app on the other end answers us. With equal
    /// QoS across the lanes, a bulk scan would ask every app to answer at the same priority as the read a
    /// summon is waiting on.
    private init() {
        // Focus reads and element acquires: the only lane a user is ever waiting on, and the donation is
        // working FOR us here.
        axQueryFirstTryQueue = LabeledOperationQueue("axQueryFirstTry", .userInteractive, 8)
        // The bursty periodic inventory: below the event-read lane on purpose, which is what actually keeps
        // it from starving a summon's reads.
        axQueryScanQueue = LabeledOperationQueue("axQueryScan", .userInitiated, 6)
        // `.utility` because every call on it is a retry on a 200ms-5s backoff, nearly always against an app
        // that has already blown the 1s messaging timeout: nobody is waiting on any one of them, and donating
        // user-interactive to a wedged app only asks it to beach-ball at high priority.
        axQueryRetryQueue = LabeledOperationQueue("axQueryRetry", .utility, 6)
    }

    /// Run an outgoing AX call, retrying with backoff if the app is unresponsive. `scan: true` routes the
    /// first attempt to the isolated scan pool so a bulk re-scan can't starve event-driven reads. No
    /// throttling — coalesce at the call site if the input self-floods. A request on a key in backoff starts
    /// at once rather than behind the old call's delayed retry, unless its app is quarantined
    /// (`AxCallBook.request`).
    ///
    /// `onGiveUp` runs on the worker thread when the call ends with no answer after the whole retry budget.
    /// A call replaced by a newer request on its key, or dropped with its process, never reports.
    func schedule(key: String, context: String = "", pid: pid_t? = nil, scan: Bool = false,
                  onGiveUp: (() -> Void)? = nil, block: @escaping () throws -> Void) {
        let call = Call(block: block, pid: pid, context: context, scan: scan, onGiveUp: onGiveUp)
        lock.lock()
        let quarantined = pid.map { unresponsivePids.contains($0) } ?? false
        let start = book.request(key, call, pid: pid, quarantined: quarantined)
        lock.unlock()
        if let start { submitToQueue(start) }
    }

    func removeEntry(key: String) {
        lock.lock()
        book.remove(key: key)
        lock.unlock()
    }

    func removeEntries(withPrefix prefix: String) {
        lock.lock()
        book.remove(withPrefix: prefix)
        lock.unlock()
    }

    /// The process ended: lift its quarantine, free its slots, and release every key addressed to it
    /// (`AxCallBook.processExited`).
    func processExited(_ pid: pid_t) {
        lock.lock()
        unresponsivePids.remove(pid)
        slots.removeOwner(pid)
        let restarts = book.processExited(pid)
        lock.unlock()
        restarts.forEach(submitToQueue)
    }

    /// An unresponsive app goes to the retry lane whatever the caller asked for, scan work included, so a
    /// beach-balling app cannot clog the scan lane either.
    private func queueForPid(_ pid: pid_t?, scan: Bool) -> LabeledOperationQueue {
        // under the lock: `unresponsivePids` is mutated from worker threads on every call outcome, and an
        // unsynchronized read of a Set being mutated is a crash, not merely a stale answer
        lock.lock()
        let unresponsive = pid.map { unresponsivePids.contains($0) } ?? false
        lock.unlock()
        if unresponsive { return axQueryRetryQueue }
        return scan ? axQueryScanQueue : axQueryFirstTryQueue
    }

    /// Take one of this pid's `maxInFlightPerPid` slots and run `submit`, or park `submit` until a slot frees.
    /// A call with no pid is unattributable and is never capped.
    private func acquireSlot(_ pid: pid_t?, _ submit: @escaping () -> Void) {
        guard let pid else { return submit() }
        lock.lock()
        let admitted = slots.admit(submit, for: pid)
        lock.unlock()
        if admitted { submit() }
    }

    /// Give the slot back and start the next call waiting on it. Called on EVERY exit from an attempt,
    /// including the one that schedules a retry: a key in backoff must not hold a slot for its whole 60s
    /// budget, or one wedged app's retries would occupy the cap permanently and its other windows would
    /// never be read at all.
    private func releaseSlot(_ pid: pid_t?) {
        guard let pid else { return }
        lock.lock()
        let next = slots.finished(pid)
        lock.unlock()
        next?()
    }

    private func submitToQueue(_ start: AxCallBook<Call>.Start) {
        acquireSlot(start.call.pid) { [self] in
            queueForPid(start.call.pid, scan: start.call.scan).addOperation { [self] in
                attemptBlock(start, retryStartTime: DispatchTime.now().uptimeNanoseconds)
            }
        }
    }

    private func attemptBlock(_ start: AxCallBook<Call>.Start, retryStartTime: UInt64) {
        let (key, generation) = (start.key, start.generation)
        lock.lock()
        let current = book.attemptBegins(key, generation, start.call)
        lock.unlock()
        guard let call = current else { return releaseSlot(start.call.pid) }
        var outcome: Error?
        do { try call.block() } catch { outcome = error }
        lock.lock()
        // the pid's quarantine as this outcome leaves it
        let quarantined = call.pid.map { pid in
            outcome.map { RetryPolicy.marksUnresponsive($0) || unresponsivePids.contains(pid) } ?? false
        } ?? false
        guard let state = book.attemptEnded(key, generation, quarantined: quarantined) else {
            lock.unlock()
            return releaseSlot(call.pid)
        }
        if let pid = call.pid {
            if quarantined { unresponsivePids.insert(pid) } else { unresponsivePids.remove(pid) }
        }
        let step = RetryPolicy.step(after: outcome, elapsedNs: DispatchTime.now().uptimeNanoseconds - retryStartTime,
                                    retryCount: state.retryCount, hasPending: state.hasPending)
        guard case let .retry(delayNs) = step else {
            let next = book.finish(key, generation)
            lock.unlock()
            if step == .giveUp {
                Logger.warning {
                    "AX call timed out after \(RetryPolicy.giveUpAfterNs / 1_000_000_000)s. \(key) \(call.context)"
                }
                // **The quarantine is NOT lifted here.** Giving up on one call says nothing about the app except
                // that it spent 60s not answering; clearing the flag would declare a permanently-wedged app healthy
                // every 60s and send its next burst of reads back onto the shared lane, starving every other app.
                // Only a call that SUCCEEDS releases a pid; until then it stays on the quarantine lane, which
                // refuses nothing and costs a recovered app one slow call.
                call.onGiveUp?()
            }
            releaseSlot(call.pid)
            if let next { submitToQueue(next) }
            return
        }
        book.waitToRetry(key, generation)
        lock.unlock()
        Logger.debug { "Retrying AX call in \(delayNs / 1_000_000)ms. \(key) \(call.context)" }
        releaseSlot(call.pid)
        axQueryRetryQueue.addOperationAfter(deadline: .now() + .nanoseconds(Int(delayNs))) { [self] in
            acquireSlot(call.pid) { [self] in
                axQueryRetryQueue.addOperation { [self] in
                    attemptBlock(AxCallBook<Call>.Start(key: key, generation: generation, call: call),
                                 retryStartTime: retryStartTime)
                }
            }
        }
    }
}

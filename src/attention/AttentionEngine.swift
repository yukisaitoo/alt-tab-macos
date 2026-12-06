import Cocoa

/// **The live shell around `AttentionModel`: the one place the running app decides which window the user is
/// looking at.** Main-thread only, like the model it feeds.
///
/// Three channels carry attention evidence (inputs that can put a window in front), and they are the only three:
/// - **the reducer's input stream** (`dispatched`), for an app activation and the `kAXFocusedWindow` reads
///   (the per-app seed, the bounded read on activation, and the read after AltTab's own switch);
/// - **the app's own accessibility observer** (`axSemanticFocus`), settled per process;
/// - **the click channel** (`directedAttention`), the type-13 tap in `WindowAttentionEvents`.
///
/// The reducer's input stream also carries window destroy and confirmed-dead invalidations, and
/// `processStarted`/`processExited` change which facts stay alive; none of these fronts a window.
///
/// A decision that arrives outside the reducer's input stream is committed back into the model here, as
/// `.attentionCommitted`. This owns real-window attention; windowless entries follow confirmed process
/// activations in `WindowEventReducer`. See `AttentionOrderSpecs.md`.
///
/// Deciding is `AttentionModel`'s, translating is `AttentionDriver`'s; what lives here is the impure part:
/// which process generation a pid currently has, the settle timer, and the commit.
class AttentionEngine {
    private static var driver = AttentionDriver()
    private static var generations = [pid_t: UInt64]()
    /// Pids `generation(of:)` gave a generation before their process started here (an app already running at
    /// launch, or one a click named first). Their first `processStarted` adopts it rather than bumping it,
    /// or waiters stamped with it would be dropped as if the process had relaunched.
    private static var lazilyAssigned = Set<pid_t>()

    static var currentUserContext: CurrentUserContext { driver.currentUserContext(context()) }

    struct DispatchOutcome {
        var attention: (wid: CGWindowID, observed: CGWindowID)? = nil
        var readPid: pid_t? = nil
    }

    /// A dispatch just ran. Returns the window the attention model decided to put in front, for the bridge to
    /// apply inside the same dispatch (`TrackedWindowStateBridge.dispatch`).
    @discardableResult
    static func dispatched(_ input: ReducerInput) -> DispatchOutcome {
        if case let .axFocusedWindowRead(pid, wid, viaActivationRead) = input,
           Windows.byWindowId[WindowSurfaceInventory.representativeWid(wid)] == nil {
            withRepresentedWindow(wid, pid: pid, success: { TrackedWindowStateBridge.dispatch(input) }) {
                if viaActivationRead {
                    TrackedWindowStateBridge.dispatch(.axFocusedWindowReadFailed(pid: pid))
                }
            }
            return DispatchOutcome()
        }
        let outcome = driver.decide(input, context: context())
        guard let target = outcome.wid else { return DispatchOutcome(attention: nil, readPid: outcome.readPid) }
        Windows.promoteAttentionEvidence(outcome.observedWid ?? target)
        return DispatchOutcome(attention: (target, outcome.observedWid ?? target), readPid: outcome.readPid)
    }

    /// Commit an attention decision that did not arrive as a reducer input — a click, or an app answering
    /// through its own AX observer.
    private static func commit(_ wid: CGWindowID, observed: CGWindowID?) {
        Windows.promoteAttentionEvidence(observed ?? wid)
        TrackedWindowStateBridge.dispatch(.attentionCommitted(wid: wid, observed: observed ?? wid,
            at: ProcessInfo.processInfo.systemUptime))
    }

    // MARK: process identity

    /// A new process generation. A relaunched pid must NOT inherit the previous process's generation, or a
    /// callback from the dead one would look current to every rule keyed on identity.
    static func processStarted(_ pid: pid_t) {
        guard lazilyAssigned.remove(pid) == nil else { return }
        generations[pid] = (generations[pid] ?? 0) + 1
    }

    static func processExited(_ pid: pid_t) {
        guard let generation = generations[pid] else { return }
        driver.processExited(ProcessGeneration(pid: pid, generation: generation))
    }

    /// The generation the tracking pipeline currently associates with this pid. Lazily assigned, so an app
    /// that was already running when AltTab started has an identity too.
    static func generation(of pid: pid_t) -> UInt64 {
        if let generation = generations[pid] { return generation }
        generations[pid] = 1
        lazilyAssigned.insert(pid)
        return 1
    }

    // MARK: the app's own answer

    /// **An app's answers are settled per process, and only the last one commits** — why, and the cost of
    /// widening the wait, are in `AttentionOrderSpecs.md` (Timing bounds). Each answer arms its own timer;
    /// `AttentionDriver.takeSettled` lets only the latest one through.
    ///
    /// A click is NOT settled: it names its target exactly, and it is the user's own action. Cmd+` reaches
    /// attention only through this accessibility channel and is settled with everything else the app says.
    static func axSemanticFocus(pid: pid_t, wid: CGWindowID) {
        let offer = driver.offerSemantic(pid: pid, wid: wid, context: context())
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay()) {
            guard driver.takeSettled(offer) else { return }
            applySemanticFocus(offer)
        }
    }

    /// Shorter right after user input than for a programmatic raise: `AttentionOrderSpecs.md` (Timing bounds).
    private static func settleDelay() -> TimeInterval {
        let recentInputAge = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? .infinity
        return recentInputAge <= 0.5 ? 0.06 : 0.2
    }

    private static func applySemanticFocus(_ offer: SemanticAttentionOffer) {
        let pid = offer.process.pid
        let wid = offer.wid
        let representativeWid = WindowSurfaceInventory.representativeWid(wid)
        guard Windows.byWindowId[representativeWid] != nil else {
            return withRepresentedWindow(wid, pid: pid, success: { applySemanticFocus(offer) })
        }
        let outcome = driver.decideSemantic(offer, context: context())
        guard let target = outcome.wid else { return }
        commit(target, observed: outcome.observedWid)
    }

    // MARK: the click channel

    /// A click naming its target window (`AttentionSubtype`). It names both the app and the window at once,
    /// so it is the one input that commits immediately, without waiting for the app to speak. Field 40 has
    /// public target-pid semantics; matching it against a tracked window's cached owner makes the private wid
    /// field fail closed without another WindowServer call.
    static func directedAttention(pid: pid_t, wid: CGWindowID) {
        let sequence = driver.stampDirected()
        guard Windows.byWindowId[wid] != nil else {
            return withRepresentedWindow(wid, pid: pid, success: { applyDirectedAttention(pid: pid, wid: wid, sequence) })
        }
        applyDirectedAttention(pid: pid, wid: wid, sequence)
    }

    private static func applyDirectedAttention(pid: pid_t, wid: CGWindowID, _ sequence: IngressSequence) {
        let representativeWid = WindowSurfaceInventory.representativeWid(wid)
        guard let window = Windows.byWindowId[representativeWid], window.application.pid == pid else { return }
        // before deciding: the click is evidence even when the model fronts nothing (`commit` promotes again)
        Windows.promoteAttentionEvidence(wid)
        let outcome = driver.decideDirected(pid: pid, wid: wid, sequence: sequence, context: context())
        guard let target = outcome.wid else { return }
        commit(target, observed: outcome.observedWid)
    }

    private struct RepresentationWaiter {
        let process: ProcessGeneration
        let success: () -> Void
        let failure: () -> Void
    }

    private static var representationWaiters = [CGWindowID: [RepresentationWaiter]]()

    /// Attention can beat discovery by several milliseconds. Hold the decision until the WindowServer row has
    /// a model object, or the reducer would correctly reject an unknown wid and no later event would replay it.
    private static func withRepresentedWindow(_ wid: CGWindowID, pid: pid_t,
                                              success: @escaping () -> Void,
                                              failure: @escaping () -> Void = {}) {
        let knownRepresentative = WindowSurfaceInventory.representativeWid(wid)
        guard Windows.byWindowId[knownRepresentative] == nil else { return success() }
        let process = ProcessGeneration(pid: pid, generation: generation(of: pid))
        let waiter = RepresentationWaiter(process: process, success: success, failure: failure)
        if representationWaiters[wid] != nil {
            representationWaiters[wid]?.append(waiter)
            return
        }
        representationWaiters[wid] = [waiter]
        CgsCallScheduler.run {
            guard let observed = WindowServerQuery.query([wid]).first else {
                return DispatchQueue.main.async {
                    representationWaiters.removeValue(forKey: wid)?.forEach { $0.failure() }
                }
            }
            var rows = [observed]
            if observed.parentWid != 0, let parent = WindowServerQuery.query([observed.parentWid]).first {
                rows.append(parent)
            }
            DispatchQueue.main.async {
                guard let waiters = representationWaiters.removeValue(forKey: wid) else { return }
                let live = waiters.filter { generations[$0.process.pid] == $0.process.generation }
                WindowSurfaceInventory.upsert(rows)
                let matching = live.filter { $0.process.pid == observed.pid }
                live.filter { $0.process.pid != observed.pid }.forEach { $0.failure() }
                guard !matching.isEmpty else { return }
                let representativeWid = WindowSurfaceInventory.representativeWid(wid)
                guard let representative = WindowSurfaceInventory.raw(representativeWid) else {
                    return matching.forEach { $0.failure() }
                }
                if Windows.byWindowId[representativeWid] == nil {
                    guard let app = Applications.findOrCreate(representative.pid, evidence: .attention) else {
                        return matching.forEach { $0.failure() }
                    }
                    // not subscribed here: `Windows.appendWindow` subscribes the surface if admission accepts it
                    guard Windows.findOrCreateCandidate(observed, app) != nil else {
                        return matching.forEach { $0.failure() }
                    }
                    Applications.discoverWindow(representativeWid)
                }
                for waiter in matching { waiter.success() }
            }
        }
    }

    private static func context() -> AttentionDriver.Context {
        AttentionDriver.Context(
            generation: { ProcessGeneration(pid: $0, generation: generation(of: $0)) },
            representativeOf: { wid in
                let physicalRepresentative = WindowSurfaceInventory.representativeWid(wid)
                guard Windows.byWindowId[physicalRepresentative] != nil else { return nil }
                return TabGroups.groupId(of: physicalRepresentative).flatMap { TabGroups.representativeByGroup[$0] }
                    ?? physicalRepresentative
            },
            frontmostPid: { Applications.frontmostPid },
            answerPending: { FocusIntents.shared.isAwaitingAnswer(from: $0) })
    }
}

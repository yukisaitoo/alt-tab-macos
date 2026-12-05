import Foundation
import CoreGraphics

/// An AX semantic answer stamped when it enters the main-thread model, before burst settling or discovery
/// can delay it. The sequence therefore expresses observation order, not timer completion order.
struct SemanticAttentionOffer: Equatable {
    let process: ProcessGeneration
    let wid: CGWindowID
    let sequence: IngressSequence
}

/// **Drives `AttentionModel` from the reducer's input stream.** It holds the model's state and allocates
/// arrival sequences; every decision itself belongs to the pure kernel.
///
/// Its real job is translation, and the translation IS the architecture. The reducer's vocabulary is shaped
/// by where an event came from (the WindowServer, accessibility, `NSWorkspace`). The model's is shaped by
/// what the evidence MEANS: a plain activation names an app and nothing else, an app's answer is a fact about
/// that app rather than a bid for the global front, and the WindowServer's order and focus family maps to
/// nothing at all. Physical lifecycle can erase a dead cached wid but cannot name attention, which is why the
/// mapping below otherwise has a long list of cases that return an empty array.
struct AttentionDriver {
    /// Resolves the facts the model needs but a reducer input does not carry. Closures because the live
    /// answers come from `Applications`/`TabGroups`, and tests supply their own.
    struct Context {
        let generation: (pid_t) -> ProcessGeneration
        /// the wid that stands for this window in the switcher — itself, or its tab group's representative
        let representativeOf: (CGWindowID) -> CGWindowID?
        /// the app that is frontmost RIGHT NOW, from the model rather than from observed transitions
        let frontmostPid: () -> pid_t?
        /// is a `kAXFocusedWindow` answer for this app already on its way, because AltTab asked it to focus a
        /// window and reads back where focus landed (`FocusIntents.isAwaitingAnswer`)
        let answerPending: (pid_t) -> Bool
    }

    /// What the model decided, and the window it decided about before the tab mapping was applied.
    struct Outcome: Equatable {
        /// the window to put in front, or nil when nothing should move
        var wid: CGWindowID?
        /// the window the provider NAMED, before the tab mapping — see `ReducerInput.attentionCommitted`
        var observedWid: CGWindowID?
        /// the one factless activation that needs an off-main `kAXFocusedWindow` read
        var readPid: pid_t?
    }

    private(set) var attention = AttentionModelState()
    private var attentionSequence: UInt64 = 0
    /// When the model asked for a bounded `kAXFocusedWindow` read: its answer carries this sequence, not one
    /// taken on arrival (why: `AttentionModel`, the `.named` case).
    private var readIssuedAt = [ProcessGeneration: IngressSequence]()
    /// Each process's latest AX answer, waiting out its settle timer (`AttentionEngine.axSemanticFocus`).
    /// Per process: one app's burst must not delay another's answer.
    private var pendingSemantic = [pid_t: SemanticAttentionOffer]()

    /// One reducer dispatch, decided.
    mutating func decide(_ input: ReducerInput, context: Context) -> Outcome {
        var result = reduceAttention(translate(input, context))
        let observed = Self.namedWindow(in: input) ?? result.observedWid
        if case let .appActivated(pid, _) = input, let observed, result.wid != nil {
            if let representative = context.representativeOf(observed) {
                result.wid = representative
            } else {
                result = reduceAttention([.windowInvalidated(observed), .frontProcessChanged(context.generation(pid))])
            }
        }
        return Outcome(wid: result.wid, observedWid: observed, readPid: result.readProcess?.pid)
    }

    /// The sequence a click arrived under, taken before it may wait for its window's discovery, so an answer
    /// the app gives meanwhile is still the newer one.
    mutating func stampDirected() -> IngressSequence { nextAttention() }

    /// A click naming its target, under the sequence `stampDirected` gave it. The strongest evidence in the
    /// system and the earliest: it lands before the app has reacted, and it is right even when the app never
    /// reacts at all.
    mutating func decideDirected(pid: pid_t, wid: CGWindowID, sequence: IngressSequence, context: Context) -> Outcome {
        let identity = self.identity(wid, register(pid, context), context)
        let result = reduceAttention([.named(.click, observed: identity.observed,
            representative: identity.representative, sequence)])
        return Outcome(wid: result.wid, observedWid: wid, readPid: nil)
    }

    /// The model's current context with its window resolved through the current tab mapping: the stored
    /// target is the tile that stood for the named window when it was named, and a regroup since may have
    /// handed that role to another tab.
    func currentUserContext(_ context: Context) -> CurrentUserContext {
        let stored = attention.currentUserContext
        guard case let .window(target) = stored, let named = attention.visibleFrontFact?.observed.wid,
              let representative = context.representativeOf(named) else { return stored }
        return .window(WindowIdentity(process: target.process, wid: representative))
    }

    /// Stamp an AX answer at ingress. Settling may delay when it is reduced, but never redates it. It
    /// supersedes whatever this process had pending.
    mutating func offerSemantic(pid: pid_t, wid: CGWindowID, context: Context) -> SemanticAttentionOffer? {
        syncFrontmost(context)
        let offer = SemanticAttentionOffer(process: register(pid, context), wid: wid, sequence: nextAttention())
        pendingSemantic[pid] = offer
        return offer
    }

    /// An offer's settle timer fired. True only if it is still its process's latest answer: a timer armed by
    /// a superseded answer must commit nothing, or a burst commits once per member after all.
    mutating func takeSettled(_ offer: SemanticAttentionOffer) -> Bool {
        guard pendingSemantic[offer.process.pid] == offer else { return false }
        pendingSemantic[offer.process.pid] = nil
        return true
    }

    /// Reduce the already-stamped answer. A click that arrived during the settle interval has a later
    /// sequence and wins even though this method is called last.
    mutating func decideSemantic(_ offer: SemanticAttentionOffer, context: Context) -> Outcome {
        syncFrontmost(context)
        guard context.generation(offer.process.pid) == offer.process else {
            return Outcome(wid: nil, observedWid: offer.wid, readPid: nil)
        }
        let identity = self.identity(offer.wid, offer.process, context)
        let result = reduceAttention([.named(.app, observed: identity.observed,
            representative: identity.representative, offer.sequence)])
        return Outcome(wid: result.wid, observedWid: offer.wid, readPid: nil)
    }

    mutating func processExited(_ generation: ProcessGeneration) {
        readIssuedAt[generation] = nil
        pendingSemantic[generation.pid] = nil
        _ = AttentionModel.reduce(&attention, .processExited(generation))
    }

    /// The window an input NAMED, where it names one. A tab switch arrives as an app naming one of its
    /// background tabs, and that wid is the whole signal — see `ReducerInput.attentionCommitted`.
    private static func namedWindow(in input: ReducerInput) -> CGWindowID? {
        switch input {
        case let .axFocusedWindowRead(_, wid, _): return wid
        default: return nil
        }
    }

    /// The reducer's vocabulary, expressed in the model's.
    private mutating func translate(_ input: ReducerInput, _ context: Context) -> [AttentionModelInput] {
        switch input {
        case let .appActivated(pid, _):
            let process = register(pid, context)
            if context.answerPending(pid) { return [.frontProcessChangedAwaitingAnswer(process)] }
            return [.frontProcessChanged(process)]
        case let .axFocusedWindowRead(pid, wid, viaActivationRead):
            syncFrontmost(context)
            let process = register(pid, context)
            let identity = self.identity(wid, process, context)
            let issued = viaActivationRead ? readIssuedAt.removeValue(forKey: process) : nil
            return [.named(viaActivationRead ? .activationRead : .app, observed: identity.observed,
                representative: identity.representative, issued ?? nextAttention())]
        case let .axFocusedWindowReadFailed(pid):
            let process = register(pid, context)
            // The read will never answer. Clear its in-flight slot, or `reduceAttention` would issue no further
            // reads for this process.
            readIssuedAt[process] = nil
            return [.focusedWindowUnknown(process)]
        case let .windowDestroyed(wid), let .livenessConfirmedDead(wid):
            return [.windowInvalidated(wid)]
        case .windowFocused, .windowOrderedIn, .windowOrderedOut, .windowCreated,
             .windowMovedOrResized, .zOrderRead, .spaceMembershipChanged,
             .spaceTransitionStarted, .spaceChangeSettled, .discoveryLanded, .titleAndTabsRead,
             .windowServerStateRead, .spacesSynced, .cgsWindowListsRead,
             .axElementEnded, .axElementReconciled,
             .holdReleaseCheck, .dragOutCheck, .standaloneTabCheck,
             // filtered earlier, in `AttentionEngine.dispatched`; listed for exhaustiveness
             .attentionCommitted:
            return []
        }
    }

    /// Reduces and reports the last window the model put in front. A `readFocusedWindow` decision is where
    /// the bounded read fires, so its issue sequence is remembered here for the answer to carry back.
    private mutating func reduceAttention(_ inputs: [AttentionModelInput])
        -> (wid: CGWindowID?, observedWid: CGWindowID?, readProcess: ProcessGeneration?) {
        var decisions = [AttentionModelDecision]()
        var readProcess: ProcessGeneration?
        for input in inputs {
            let decision = AttentionModel.reduce(&attention, input)
            if case let .readFocusedWindow(process) = decision {
                if readIssuedAt[process] == nil {
                    readIssuedAt[process] = nextAttention()
                    readProcess = process
                }
            }
            decisions.append(decision)
        }
        let front = decisions.compactMap { decision -> WindowIdentity? in
            guard case let .front(target) = decision else { return nil }
            return target
        }.last
        let observed = front.flatMap { attention.focusedWindow[$0.process]?.observed.wid }
        return (front?.wid, observed, readProcess)
    }

    private mutating func nextAttention() -> IngressSequence {
        attentionSequence += 1
        return IngressSequence(rawValue: attentionSequence)
    }

    /// **Seed the model's idea of the front app from the world, not only from transitions it happened to
    /// witness.** It learns "frontmost" from activations, and an app that was already frontmost when AltTab
    /// started produces none, so without this its answers would be about a process the model does not think
    /// is in front, and Cmd+` inside it would move nothing.
    private mutating func syncFrontmost(_ context: Context) {
        guard let pid = context.frontmostPid() else { return }
        let process = context.generation(pid)
        guard attention.frontProcess != process else { return }
        _ = AttentionModel.reduce(&attention, .processStarted(process))
        _ = AttentionModel.reduce(&attention, .frontProcessChanged(process))
    }

    /// A pid the model has not seen — or has seen under an older generation — is registered before its event
    /// is offered, so it does not answer `staleGeneration` for every app that was already running when AltTab
    /// started.
    private mutating func register(_ pid: pid_t, _ context: Context) -> ProcessGeneration {
        let process = context.generation(pid)
        _ = AttentionModel.reduce(&attention, .processStarted(process))
        return process
    }

    private func identity(_ wid: CGWindowID, _ process: ProcessGeneration,
                          _ context: Context) -> (observed: WindowIdentity, representative: WindowIdentity?) {
        let observed = WindowIdentity(process: process, wid: wid)
        guard let representativeWid = context.representativeOf(wid) else { return (observed, nil) }
        return (observed, WindowIdentity(process: process, wid: representativeWid))
    }
}

import CoreGraphics
import Foundation

/// The pure orchestration reducer: evolves a `TrackedWindowState` in response to one `ReducerInput` and returns the
/// `ReducerEffect`s the shell must execute. This is where the ADAPTER-LAYER decisions live — which kernel
/// runs when, with which model mutations, on which event or async read result — so a recorded debug log
/// replays as a unit test (see `TestReducerRunner`). The DECISION kernels (`TabGroupResolver`,
/// `PhantomWindowDetector`) live elsewhere; the reducer only sequences them and applies their verdicts.
/// `AttentionModel` runs in `AttentionDriver`; its decisions reach the reducer only as `.attentionCommitted`.
///
/// **Replay fidelity is the constraint:** the reducer must read state at the same point in the same sequence
/// the live path would, so a replayed decision sees identical facts to a live one. Anything that re-decides
/// in the shell, or reads the model at a different moment than the reducer does, breaks that and the corpus
/// stops being evidence.
enum WindowEventReducer {

    /// How long a create / Space-join stays the pairing partner of a backgrounding tab. A tab SWITCH is one
    /// user action the OS reports as two UNLINKED notifications — the mint's Space-join and the outgoing
    /// tab's 1326 — so the only thing correlating them is that they arrive close in time. This is that
    /// window. It gates the hold-visible arming, the group-inheritance handover, and their supersede, so all
    /// of them must agree on this one constant. Deliberately generous: the OS can lag
    /// under load, and pairing a beat late is cheaper than missing the pairing (a split group, a stuck tile).
    static let recentPairingWindow: TimeInterval = 0.5

    /// Re-check caps, in ATTEMPTS. The shell re-arms each check on a fixed interval
    /// (`TrackedWindowStateBridge.recheckInterval`, 0.4s), so the wall-clock backstop is `cap × interval`:
    /// hold-release ≈ 20s, drag-out ≈ 3.2s. Kept as counts because the reducer is pure and does not own the
    /// clock — but the two files must be read together, hence the cross-reference. These are BACKSTOPS, not
    /// the mechanism: both checks release on a real signal first (the incoming tab's claim / the joiner's
    /// frame settling). The cap only covers the OS never sending that signal — which happens, and without it
    /// a leaked flag pinned a hold for a whole session.
    static let holdReleaseMaxAttempts = 50
    static let dragOutMaxAttempts = 8

    // MARK: - the reducer entry point

    /// Evolve the state by one input and return the effects to execute. Covers what `WindowServerEvents.route`
    /// and its `handle` dispatch (create bookkeeping, activation, the hold-release / drag-out re-checks); the
    /// shell routes events here and executes the effects, it decides nothing itself.
    static func reduce(_ state: inout TrackedWindowState, _ input: ReducerInput) -> [ReducerEffect] {
        switch input {
        case .windowCreated(let wid, let now, let inSpaceTransition):
            state.carried.moveDiscoveryAt.removeValue(forKey: wid)
            // Space switches emit storms of transient animation/snapshot windows; ignore create/destroy
            // briefly around a Space transition so they aren't mistaken for real windows.
            guard !inSpaceTransition else { return [] }
            // Remember it's brand-new so its first focus event can promote it even if its app has since
            // gone background (cmd-N spam → open AltTab: the burst's 808s land while the app is inactive).
            state.carried.recentlyCreated.insert(wid)
            state.carried.lastWindowCreatedAt = now
            state.carried.lastWindowCreatedWid = wid
            // Discover just this new wid right away (not the throttled full rescan, which made a new window
            // take ~1-2s to appear). If the window is still 0x0 at create time it'll be
            // rejected on size and re-discovered from its first move/resize (see `.windowMovedOrResized`). A
            // window created on another Space (discoverWindow's current-Space acquisition can't reach it) is
            // picked up by the next switcher-show full rescan.
            return [.discoverWindow(wid: wid)]
        case .windowDestroyed(let wid):
            return windowDestroyed(&state, wid: wid)
        case .windowMovedOrResized(let wid, let resized, let inSpaceTransition):
            guard shouldDiscoverAfterGeometry(&state, wid: wid, resized: resized,
                inSpaceTransition: inSpaceTransition) else { return [] }
            return movedResizedOrOrderedIn(&state, wid: wid, orderedIn: false, now: 0, inSpaceTransition: inSpaceTransition)
        case .windowOrderedIn(let wid, let now, let inSpaceTransition):
            state.carried.moveDiscoveryAt.removeValue(forKey: wid)
            return movedResizedOrOrderedIn(&state, wid: wid, orderedIn: true, now: now, inSpaceTransition: inSpaceTransition)
        case .windowOrderedOut(let wid, let inSpaceTransition):
            return windowOrderedOut(&state, wid: wid, inSpaceTransition: inSpaceTransition)
        case .windowFocused(let wid, _):
            state.carried.moveDiscoveryAt.removeValue(forKey: wid)
            return windowFocused(&state, wid: wid)
        case .spaceMembershipChanged(let wid, let spaceId, let added, let now, let inSpaceTransition):
            return spaceMembershipChanged(&state, wid: wid, spaceId: spaceId, added: added, now: now,
                inSpaceTransition: inSpaceTransition)
        case .spaceTransitionStarted:
            state.carried.moveDiscoveryAt.removeAll()
            // The Space-switch reaction's CHEAP half, on the leading edge of the 1329/1401 burst: re-read the
            // Space topology. Everything else waits for the burst to settle, and a summon lands inside that wait
            // routinely — a Space switch and the Cmd+Tab that follows it are one gesture (50ms apart in a
            // reporter's capture, against a 250ms debounce). The split is what the debounce is FOR — the
            // per-window Space membership and the WS state re-query are expensive and would be re-run by every
            // event of the burst, while the topology is one CGS round-trip (0.1ms p50, measured) and is the only
            // part a summon needs. Deliberately NO `.refreshUi`: a repaint fired the instant the Space flips
            // draws the transition's window storm mid-churn, filtered and sorted against facts that are about to
            // change; the repaint is the settled pass's job, 250ms later.
            return [.refreshSpacesTopology]
        case .spaceChangeSettled:
            return spaceChangeSettled(&state)
        case .appActivated(let pid, _):
            return appActivated(&state, pid: pid)
        case .discoveryLanded(let wid, let accepted, let newlyTracked, let adoptedAsInactiveTab,
                              let spaceMembership, let isOrderedIn, let tabGroup):
            return discoveryLanded(&state, wid: wid, accepted: accepted, newlyTracked: newlyTracked,
                adoptedAsInactiveTab: adoptedAsInactiveTab, spaceMembership: spaceMembership,
                isOrderedIn: isOrderedIn, tabGroup: tabGroup)
        case .titleAndTabsRead(let wid, let tabGroup, let reconcileTabs, let changedSoFar):
            return titleAndTabsRead(&state, wid: wid, tabGroup: tabGroup,
                reconcileTabs: reconcileTabs, changedSoFar: changedSoFar)
        case .axFocusedWindowRead:
            return []
        case .axFocusedWindowReadFailed:
            // The app did not answer. `AttentionDriver` records the silence so the read it issued stops
            // being outstanding; nothing about the model changes, because a missing answer is not evidence
            // against whatever the app said last.
            return []
        case .windowServerStateRead(let snapshots):
            return windowServerStateRead(&state, snapshots)
        case .spacesSynced(let windowToSpaces, let queried, let answered, let placedByWindowServer, let topologyChanged):
            return spacesSynced(&state, windowToSpaces: windowToSpaces, queried: queried,
                answered: answered, placedByWindowServer: placedByWindowServer, topologyChanged: topologyChanged)
        case .livenessConfirmedDead(let wid):
            // A CLOSE the OS confirmed twice: the cached element died AND the app no longer lists the wid
            // among its windows (`removeIfClosedAfterOrderOut`, which keeps the window on a stale-ref-only
            // verdict). Logged with its reason so a capture says WHICH path condemned it.
            guard let i = state.windowIndex(wid) else { return [] }
            state.windows[i].lifecycle = .confirmedClosed
            return [.log(state.removalLog(wid, reason: "axElementDead")), .removeWindow(wid)]
                + refrontAfterFocusedWindowBecomesUnavailable(&state, wid: wid)
        case .axElementEnded(let wid):
            guard let i = state.windowIndex(wid) else { return [] }
            state.windows[i].lifecycle = .axElementEnded
            return [.log("lifecycle #\(wid) axElementEnded"), .reconcileAxElementEnd(wid)]
        case .axElementReconciled(let wid, let verdict):
            guard let i = state.windowIndex(wid) else { return [] }
            switch verdict {
            case .replacementFound:
                state.windows[i].lifecycle = .alive
                return [.log("lifecycle #\(wid) replacementFound")]
            case .inconclusive:
                state.windows[i].lifecycle = .replacementPending
                return [.log("lifecycle #\(wid) replacementPending")]
            case .confirmedClosed:
                state.windows[i].lifecycle = .confirmedClosed
                return [.log(state.removalLog(wid, reason: "axDestroyReconciled")), .removeWindow(wid)]
                    + refrontAfterFocusedWindowBecomesUnavailable(&state, wid: wid)
            }
        case .cgsWindowListsRead(let visible, let all, let queried):
            return cgsWindowListsRead(&state, visible: visible, all: all, queried: queried)
        case .zOrderRead(let widsTopFirst):
            let changed = state.seedFocusOrderFromZOrder(widsTopFirst)
            guard !changed.isEmpty else { return [] }
            return [.log("zOrder seed reordered \(changed.count) never-focused window(s)"),
                    .refreshUi(wids: changed, onlyWhileSwitcherOpen: true)]
        case .attentionCommitted(let wid, let observed, let at):
            return attentionCommitted(&state, wid: wid, observed: observed, at: at)
        case .holdReleaseCheck(let wid, let attempt):
            return holdReleaseCheck(&state, wid: wid, attempt: attempt)
        case .dragOutCheck(let wid, let previousRepWid, let attempt):
            return dragOutCheck(&state, wid: wid, previousRepWid: previousRepWid, attempt: attempt)
        case .standaloneTabCheck(let wid, let siblingWid, let attempt):
            return standaloneTabCheck(&state, wid: wid, siblingWid: siblingWid, attempt: attempt)
        }
    }

    // MARK: - WS-event branches

    private static func windowDestroyed(_ state: inout TrackedWindowState, wid: CGWindowID) -> [ReducerEffect] {
        state.carried.moveDiscoveryAt.removeValue(forKey: wid)
        state.carried.pendingFocusPromotion.removeValue(forKey: wid)
        state.carried.recentlyCreated.remove(wid)
        state.carried.pendingHandoverEdge.removeValue(forKey: wid)
        state.carried.pendingSpaceRemoval.removeValue(forKey: wid)
        state.held.remove(wid)
        state.carried.offScreen.remove(wid)
        state.carried.orderedInUntracked.remove(wid)
        state.carried.untrackedJoinedSpace.removeValue(forKey: wid)
        state.carried.transparentRereads.removeValue(forKey: wid)
        // A membership kept for a wid that was never superseded now outlives the drain (see
        // `spaceMembershipChanged`), so a wid created and destroyed without ever being discovered would
        // strand its entry forever. Nothing else drains it.
        state.carried.pendingGroupInheritance.removeValue(forKey: wid)
        state.carried.dropGroupMembership(of: wid)
        if state.window(wid) != nil {
            if let i = state.windowIndex(wid) { state.windows[i].lifecycle = .surfaceEnded }
            return [.log(state.removalLog(wid, reason: "wsDestroyed")),
                    .retireSurface(wid), .removeWindow(wid)]
                + refrontAfterFocusedWindowBecomesUnavailable(&state, wid: wid)
        }
        return []
    }

    /// The phantom edge around a write to `isOrderedIn`. The ordered-in bit is one of the two facts the
    /// verdict is made of (`PhantomWindowDetector`), so flipping it can flip the derived phantom — and a
    /// flip that emits no placeholder effect shows a duplicate tile or no tile at all, which
    /// every OTHER phantom-moving path already guards (`applySpaceMembershipDelta`, `applyWindowSpaces`,
    /// `cgsWindowListsRead`). Call around the write, never instead of it.
    private static func orderedInPhantomEdge(_ state: inout TrackedWindowState, wid: CGWindowID,
                                             _ write: (inout TrackedWindowState, Int) -> Void) -> [ReducerEffect] {
        guard let i = state.windowIndex(wid) else { return [] }
        let before = state.isPhantom(state.windows[i])
        write(&state, i)
        guard state.isPhantom(state.windows[i]) != before, !state.windows[i].isWindowlessApp else { return [] }
        let pid = state.windows[i].pid
        if before { return [.removeWindowlessPlaceholder(pid: pid)] }
        return appHasRealWindow(state, pid: pid) ? [] : [.addWindowlessPlaceholder(pid: pid)]
    }

    /// A rejected popup can move every display frame. Reserve the leading attempt before async
    /// discovery, so both in-flight and completed rejections share the cap. No timer or permanent verdict:
    /// later movement can observe changed semantics; resize and explicit lifecycle/focus signals bypass it.
    private static func shouldDiscoverAfterGeometry(_ state: inout TrackedWindowState, wid: CGWindowID,
                                                    resized: Bool, inSpaceTransition: Bool) -> Bool {
        guard state.window(wid) == nil else { return true }
        guard !inSpaceTransition else { return false }
        if resized {
            state.carried.moveDiscoveryAt.removeValue(forKey: wid)
            return true
        }
        if let previous = state.carried.moveDiscoveryAt[wid], state.now - previous < 1 { return false }
        state.carried.moveDiscoveryAt = state.carried.moveDiscoveryAt.filter { state.now - $0.value < 1 }
        // Some surfaces never emit a destroy. Expiration is lazy; the hard cap also bounds a burst of new wids.
        if state.carried.moveDiscoveryAt.count >= 256,
           let oldest = state.carried.moveDiscoveryAt.min(by: { $0.value < $1.value })?.key {
            state.carried.moveDiscoveryAt.removeValue(forKey: oldest)
        }
        state.carried.moveDiscoveryAt[wid] = state.now
        return true
    }

    /// moved/resized/ordered-in. Tracked → refresh just that window's WindowServer facts (geometry, fullscreen) from
    /// a WS query, NOT an AX read; one active query plus a batched follow-up. An order-in also re-reads the title
    /// (and clears the minimized flag, below) but does NOT reconcile tabs, and neither does an order-out: a window
    /// ordered in or out during a minimize, fullscreen or Space transition reports its AXTabGroup inconsistently, and
    /// a transient empty read would dissolve the group and strand its inactive tabs as phantoms (the fullscreen-tab
    /// disappearance). Untracked → mutable physical or semantic evidence may now make the surface admissible, so
    /// discover it again (moves are rate-limited above). Standard and main windows do not wait for non-zero geometry.
    private static func movedResizedOrOrderedIn(_ state: inout TrackedWindowState, wid: CGWindowID, orderedIn: Bool,
                                                now: TimeInterval, inSpaceTransition: Bool) -> [ReducerEffect] {
        // Consumed here whatever we decide below, and for untracked wids too, so the set stays self-draining
        // and mirrors the WindowServer's own on-screen bit rather than accumulating our interpretation of it.
        if orderedIn { state.carried.offScreen.remove(wid) }
        if orderedIn, state.window(wid) == nil { state.carried.orderedInUntracked.insert(wid) }
        if state.window(wid) != nil {
            var effects: [ReducerEffect] = [.queryWindowServerState(wids: [wid])]
            // An order-in IS the ordered-in bit turning on, so it is recorded here rather than waiting for the
            // batched query the effect above schedules — tab-grouping runs on this pass. Only on the order-in:
            // this function also serves 806/807 move/resize, where `orderedIn: false` means "not an order-in",
            // not "off screen". The 816 clears the bit, in its own branch.
            // The CGS latch goes with it: the bit is the exact fact that beat it, and a latch kept past the
            // order-in would re-phantom the window on its next order-out, which only the CGS pass may do
            // (`testAnOrderInClearsTheLatchSoALaterOrderOutDoesNotRephantom`).
            if orderedIn {
                effects += orderedInPhantomEdge(&state, wid: wid) {
                    $0.windows[$1].isOrderedIn = true
                    $0.windows[$1].cgsPhantomLatch = false
                }
            }
            if orderedIn {
                effects.append(.readTitleAndTabs(wid: wid, readTabs: false))
                // An order-in of a window we believe is MINIMIZED is the un-minimize, and this event is the
                // only timely witness of it. Measured live (macOS 26, Finder and Chrome alike): a Dock
                // restore emits this 815 ~30ms in, while the app keeps answering kAXMinimized=true for
                // ~530ms, and the WindowServer's minimized bit is LATE on the way out too (see
                // `WsWindowSnapshot.isMinimized`). A read landing inside that window writes `true` back, the
                // window sits in the minimized bucket, and with `showMinimizedWindows == .showAtTheEnd` it is
                // stranded at the very back of the list (the reported "the queue flashed and the window
                // appeared"). Restoring through AX instead flips the flag in ~35ms.
                //
                // Deriving it from the event needs no timing at all: a minimized window is off-screen by
                // definition, and the OS never orders one in for any other reason — a Space re-show brings
                // back the Space's ON-screen windows and leaves its minimized ones minimized.
                if let i = state.windowIndex(wid), state.windows[i].isMinimized {
                    state.windows[i].isMinimized = false
                    effects.append(.log("unminimized #\(wid) (ws orderedIn while flagged minimized)"))
                    // inactive tabs mirror their active tab's minimized state, so the group must re-derive
                    effects.append(contentsOf: reconcile(&state))
                    // ...and REPAINT, because the switcher may be open right now: minimizing from the panel
                    // (the "m" shortcut) leaves it open, so the un-minimize that follows has to clear the
                    // minimized indicator on a tile the user is looking at. Nothing else on this event does
                    // it: the WS query queued above ends up a no-op (the frame is unchanged and its late
                    // `isMinimized=true` is rejected once the wid left `offScreen`), the title read reports
                    // no change, and an 815 moves no MRU. So the tile kept the indicator until the panel was
                    // closed and reopened.
                    // No wids to re-capture HERE: the window comes back with the frame and content it had,
                    // and the restore animation is still running, so a capture now grabs a partial frame —
                    // the OS draws the window scaled down mid-animation, which lands in the switcher as a
                    // mini window in a transparent tile. The capture is deferred to the end of the animation
                    // instead, and every capture asked for meanwhile is held back with it.
                    effects.append(.refreshUi(wids: [], onlyWhileSwitcherOpen: true))
                    effects.append(.deferCaptureUntilRestoreEnds(wid: wid))
                }
                // **An 815 is not a raise the user made.** It is emitted for every window of a Space being
                // re-shown, for every window of an app being activated, and for a genuine Cmd+` alike, and
                // measurement found no way to tell them apart from the event: on an in-app raise the app
                // posts `AXFocusedWindowChanged` FIRST and the 815 arrives 0.5-4ms later, so the answer was
                // always going to come from the app. What is left here is the un-minimize bookkeeping above,
                // which is about window STATE rather than about the user's attention.
            }
            return effects
        }
        guard !inSpaceTransition else { return [] }
        // A re-show of a window we do not track YET: the one 815 that can move the order, as a discovery-gap
        // repair (WindowEventReducerFocusSpecs.md). An app that hides its window instead of
        // closing it (WeChat to the tray) has that window removed from the model, keeps the CGWindow, and on
        // reopen the OS re-shows the SAME wid: no create event, no 808, just this order-in. Discovery then
        // takes ~80ms, and if the user alt-tabs inside that gap the window lands at the very BACK of the
        // MRU, behind even the windowless placeholders (Weixin on the last tile). Remember the signal
        // with the time it happened so discovery can place it where it belongs. The frontmost pid is carried
        // along because an untracked wid has no pid: we keep whoever was frontmost at this instant and let
        // discovery confirm the window is that app's.
        if state.carried.pendingFocusPromotion[wid] == nil, let frontmostPid = state.frontmostPid {
            state.carried.pendingFocusPromotion[wid] = .circumstantial(at: now, frontmostPid: frontmostPid)
        }
        return [.discoverWindow(wid: wid)]
    }

    private static func windowOrderedOut(_ state: inout TrackedWindowState, wid: CGWindowID,
                                         inSpaceTransition: Bool) -> [ReducerEffect] {
        // Recorded BEFORE the transition guard below, and for untracked wids too: the order-outs this set
        // exists to remember are exactly the ones a Space switch causes, and they can land on either side
        // of the notification that arms `inSpaceTransition` (measured: the fullscreen-enter 816s came in
        // the same millisecond as the Space notification, the exit's 815s came 519ms BEFORE it). Skipping
        // them here would leave the re-show indistinguishable from a raise, which is the whole point.
        state.carried.offScreen.insert(wid)
        state.carried.orderedInUntracked.remove(wid)
        // Same reason `offScreen` is recorded above the transition guard: the bit describes the WHOLE
        // order-out stream, including the ones a Space switch causes, so it stays true to the
        // WindowServer rather than to our interpretation of it. Tab-grouping READS this bit, so the pass
        // that owns grouping runs on every tracked order-out, flipped or not — leaving the bit changed
        // without reconciling is a state no later input converges from (the harness's fixed-point check
        // catches exactly that). This is the
        // geometry/normalize pass, NOT the AX tab re-read the comment below rules out.
        var orderedOutEffects = [ReducerEffect]()
        if state.windowIndex(wid) != nil {
            orderedOutEffects = orderedInPhantomEdge(&state, wid: wid) { $0.windows[$1].isOrderedIn = false }
            orderedOutEffects += reconcile(&state)
        }
        // A tracked window left the screen: closed, or merely minimized / hidden / moved to another
        // Space. WS's destroy event (804) lags a real close by seconds — or never fires — for apps
        // that retain the CGWindow (Finder), so we can't wait for it; the AX element dies within
        // ~20ms. Probe AX: dead ⇒ closed ⇒ remove now; alive ⇒ just off-screen ⇒ keep. Skip during
        // a Space transition — then an order-out is just the leaving Space's windows going off
        // -screen, not a close, and the post-transition syncSpacesState reconcile covers it.
        guard state.window(wid) != nil, !inSpaceTransition else { return orderedOutEffects }
        // Minimize has no dedicated WS event — it surfaces as an order-out that isn't a close — so ASK
        // the WindowServer what state the window is in now. `WsWindowState.minimizedTag` answers it and
        // sets ~35ms after the minimize, while this order-out arrives ~500ms in (the animation), so the
        // bit is long settled by the time the query runs. Don't read AX `kAXMinimized` instead: it is a
        // call into the window's OWN app, which stalls for exactly as long as that app is busy
        // animating; the window then stays unflagged and the show's phantom pass, seeing it absent from
        // the CGS visible list, latches it and drops it from the switcher entirely.
        // Do NOT reconcile tabs on an order-out (see `movedResizedOrOrderedIn`); order-out never changes
        // tab membership anyway.
        return orderedOutEffects + [.probeWindowLiveness(wid), .queryWindowServerState(wids: [wid]),
                .readTitleAndTabs(wid: wid, readTabs: false)]
    }

    /// **An 808 is not attention.** Measured across twelve scenarios: the WindowServer never names a window
    /// accessibility had not already named, it always names it later, and on an activation it fires once per
    /// on-Space window, which is a set rather than an answer. The order comes from the app itself, through
    /// `AttentionDriver`.
    ///
    /// It stays as evidence that a window EXISTS, which is the one thing it is authoritative about: an 808
    /// for a wid we do not track yet discovers just that window, rather than a whole inventory.
    private static func windowFocused(_ state: inout TrackedWindowState, wid: CGWindowID) -> [ReducerEffect] {
        guard state.window(wid) != nil else { return [.discoverWindow(wid: wid)] }
        state.carried.recentlyCreated.remove(wid)
        return []
    }

    /// The same hold `spaceMembershipChanged` gives a tracked tab leaving its Space, for one that left while
    /// still untracked: its discovery lands in the gap before its replacement's, and without the hold the
    /// window shows no tile until then (`testATabBackgroundedBeforeItsDiscoveryLandsJoinsTheGroup`). A discovery
    /// landing after its replacement is already drawn has no gap left to cover
    /// (`testATabDiscoveredAfterItsReplacementIsDrawnIsNotHeld`).
    private static func holdThroughDiscoveryIfReplaced(_ state: inout TrackedWindowState,
                                                       wid: CGWindowID) -> [ReducerEffect] {
        guard let window = state.window(wid), !anotherTabIsHeld(state, window),
              !TabGroupResolver.hasPresentableReplacement(for: state.tabWindow(window),
                  among: state.windows.filter { $0.pid == window.pid && $0.wid != nil }.map { state.tabWindow($0) }),
              TabGroupResolver.shouldHoldVisibleThroughDiscovery(
                  isTabbed: state.isTabbed(window), becomesSpaceless: true,
                  hadRecentWindowCreate: state.now - state.carried.lastWindowCreatedAt < recentPairingWindow,
                  hadRecentUntrackedSpaceJoin:
                      state.now - state.carried.lastUntrackedVisibleSpaceJoinAt < recentPairingWindow) else { return [] }
        state.held.insert(wid)
        return [.log("hold-visible #\(wid) (removed before discovery)"), .scheduleHoldReleaseCheck(wid: wid, attempt: 0)]
    }

    /// A hold keeps ONE tile through a handover. A Cmd+T burst backgrounds several tabs before any of them is
    /// grouped, and holding each drew one tile per held tab until the group formed
    /// (`testASecondTabBackgroundedBeforeDiscoveryIsNotHeldBesideTheFirst`). Tabs of one window share its size.
    private static func anotherTabIsHeld(_ state: TrackedWindowState, _ window: TrackedWindow) -> Bool {
        guard let size = window.size else { return false }
        return state.held.contains { wid in
            wid != window.wid && state.window(wid).map { $0.pid == window.pid && $0.size == size } ?? false
        }
    }

    /// Closing the window that holds MRU slot 0 hands the front to whoever held slot 1 — which can belong to
    /// a DIFFERENT app than the one still frontmost. macOS never moves focus across apps because a window
    /// closed, so re-front the frontmost app's own next window instead. Without this, a dialog that took slot
    /// 0 while its app's main window's 808 was swallowed as an activation raise leaves the previous app at the
    /// front forever: every alt-tab then lands back on the window the user is already in, and nothing corrects
    /// it (a re-focus of the already-focused window of the already-frontmost app emits neither an activation
    /// nor an 808). Seen with REAPER and its "Insert Multiple Media Items" dialog.
    private static func refrontAfterFocusedWindowBecomesUnavailable(_ state: inout TrackedWindowState,
                                                                    wid: CGWindowID) -> [ReducerEffect] {
        guard let window = state.window(wid), window.lastFocusOrder == 0,
              let pid = state.frontmostPid, window.pid == pid else { return [] }
        let successor = state.windows
            .filter { $0.wid != nil && $0.wid != wid && $0.pid == pid && !$0.isWindowlessApp
                && !$0.isMinimized && !state.isTabbed($0) && !state.isPhantom($0) }
            .min { $0.lastFocusOrder < $1.lastFocusOrder }
        guard let successorWid = successor?.wid else { return [] }
        return applyFocusAndBump(&state, wid: successorWid, at: nil, .structuralRepair)
    }

    /// **An app naming one of its background tabs IS the tab switch.** `AttentionDriver` maps a tab to the tile
    /// that currently stands for its group, because that is where attention lands visually; but the window it
    /// NAMED is the one the app just made active, so the group's representative moves there first. Without
    /// this the switch is invisible: the order gets bumped and the tile keeps showing the tab the user left.
    private static func attentionCommitted(_ state: inout TrackedWindowState, wid: CGWindowID,
                                           observed: CGWindowID, at: TimeInterval) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        var target = wid
        if observed != wid, state.window(observed) != nil,
           let group = state.groups.groupId(of: observed), state.groups.groupId(of: wid) == group {
            effects += state.setGroupRepresentative(observed, reason: "semanticTab").map { .log($0) }
            target = observed
        }
        guard state.window(target) != nil else { return effects }
        effects += inheritHeldGroupAtAttention(&state, target: target)
        effects += applyFocusAndBump(&state, wid: target, at: at, .attentionReducer)
        normalizeGroupVisibility(&state, into: &effects)
        // A detach animation can leave alpha zero cached after the window becomes key. Attention invalidates
        // the in-flight visibility read, so request its replacement without inventing an opaque alpha.
        if state.window(target)?.alpha == 0 {
            effects.append(.queryWindowServerState(wids: [target]))
        }
        return effects
    }

    /// Finder can publish two new fullscreen surfaces for one tab while the WindowServer handover has room
    /// to remember only the latest join. The semantic focus answer names the real destination after its model
    /// object exists but before `discoveryLanded`; use the still-held outgoing representative to settle that
    /// ambiguous physical pair atomically. The hold and shared Space are the in-flight handover proof.
    private static func inheritHeldGroupAtAttention(_ state: inout TrackedWindowState,
                                                    target: CGWindowID) -> [ReducerEffect] {
        guard state.groups.groupId(of: target) == nil, let incoming = state.window(target) else { return [] }
        let incomingSpaces = Set(incoming.spaceIds)
        guard !incomingSpaces.isEmpty,
              let outgoing = state.held.compactMap({ state.window($0) }).filter({ candidate in
                  candidate.wid != target && candidate.pid == incoming.pid
                      && (!incomingSpaces.isDisjoint(with: candidate.spaceIds)
                          || candidate.lastLeftSpaceId.map(incomingSpaces.contains) == true)
              }).min(by: { $0.lastFocusOrder < $1.lastFocusOrder }),
              let outgoingWid = outgoing.wid else { return [] }
        // **The held side must bring tab evidence of its own**, because the hold is not any: it says "kept
        // drawable through a discovery gap", and a window ENTERING FULLSCREEN fits that description by
        // accident — it goes Space-less while the transition mints its own surfaces, so the recent-create arm
        // of `shouldHoldVisibleThroughDiscovery` arms the hold, and the app then answers the activation with
        // the OTHER window it still has on the windowed Space. Same app, held, and naming the Space it just
        // left: every clause above passes, and on the hold alone the merge joined two SEPARATE windows into
        // one. Nothing re-splits an established group, so the window that went fullscreen was hidden for the
        // rest of the session (measured 2026-09-09, two 620x472 windows of one app, the background one sent to
        // fullscreen: `group form ... reason=semanticHandover` 519ms into the transition, and the window read
        // `shown=false tabbed=true` from then on — `testSemanticFocusDoesNotCarryAHeldWindowThatCarriesNoGroup`).
        guard let members = heldTabEvidence(state, outgoing: outgoingWid, target: target) else { return [] }
        let formed = state.formGroup([target] + members, representative: target, reason: "semanticHandover")
        return formed.logs.map { .log($0) }
    }

    /// The two forms that evidence takes. A GROUP the held window already carries is the plain one.
    ///
    /// The other is the MINTED CHAIN, which exists precisely when the group does not yet: a cmd+T burst mints
    /// a wid per tab, each displacing the last before discovery reaches it, and `spaceMembershipChanged` hands
    /// the membership down (`inheritance #a → #b`), so `siblingWids` says nothing for the whole burst. A chain
    /// member adopted early — an AX window-created answer lands mid-burst and attention admits the wid — then
    /// stands as a SECOND TILE until the burst's last mint is discovered and forms the group: a tab visibly
    /// escapes its group (measured live 2026-09-10, 250ms of two tiles during a 5x cmd+T on Finder).
    /// Both wids in ONE chain is the link. Fullscreen never has it: the chain that hold arms carries only the
    /// window going fullscreen, and its key is an UNTRACKED joiner, so the tracked window the app answers with
    /// can be neither.
    private static func heldTabEvidence(_ state: TrackedWindowState, outgoing: CGWindowID,
                                        target: CGWindowID) -> [CGWindowID]? {
        if let members = state.groups.siblingWids(of: outgoing), members.count > 1,
           wearsTheHeldWindowsFrame(state, target, held: outgoing) { return members }
        let linked = state.carried.pendingGroupInheritance.contains { key, members in
            let chain = Set(members + [key])
            return chain.contains(outgoing) && chain.contains(target)
        }
        return linked ? [outgoing] : nil
    }

    /// A tab of the held window wears its width and origin (a tab bar can change the height), or no size yet: a new
    /// tab is published at 0x0. Another window of the app sits at its own frame, and folding it in would hide it for
    /// the session when the held window went fullscreen (`HeldGroupInheritanceTests`). A separate window stacked at
    /// exactly the same frame still passes.
    private static func wearsTheHeldWindowsFrame(_ state: TrackedWindowState, _ target: CGWindowID, held: CGWindowID) -> Bool {
        guard let t = state.window(target), let h = state.window(held) else { return false }
        guard let ts = t.size, ts.width > 0, ts.height > 0, let tp = t.position else { return true }
        guard let hs = h.size, let hp = h.position else { return false }
        return abs(ts.width - hs.width) < 1 && abs(tp.x - hp.x) < 1 && abs(tp.y - hp.y) < 1
    }

    /// **The one place the window order is written.** The pair every focus-bump site fires (focusedWindow +
    /// shortcut re-check — one effect), then the MRU promotion, a repaint, and a capture of at most two
    /// windows. `at` is the time the OS brought the window forward: the input's own `now` wherever the input
    /// carries one, and `state.now` (the time of the input being reduced) for the branches that move the MRU
    /// without an event of their own.
    ///
    /// The captures run with the switcher closed too:
    /// - `wid`, because a tab can only be captured while it is the active one (`WindowCaptureSpecs.md`), and
    ///   it must have a thumbnail by the time a new tab takes its place and its tile is held visible;
    /// - the window that held the front, when this call moved it: the next summon waits for the selected
    ///   tile's capture only (`Switcher.revealPanelAfterCapture`), so without a capture now this window's
    ///   tile opens on pixels from before the user worked in it and swaps once its own capture lands.
    /// Every other window whose rank moved kept its pixels, and the tile order reads no rank
    /// (`WindowOrderResolver`), so they are not captured: a new window starts at the back, and promoting it
    /// moves the rank of every window there is (the cost of a capture: `widsOnVisibleSpaces`).
    ///
    /// `source` says what entitles this call to write, and only two things do: an attention decision, which
    /// is the model saying the user is now looking at this window, and a structural repair, which is not a
    /// claim about the user at all (the front window closed, or a tab group changed which member it draws).
    /// A raw physical event cannot use this as an attention claim. Physical evidence reaches it only through
    /// a narrowly-named structural repair, where the model is preserving a replacement/representative rather
    /// than asserting that an 808, order-in, or activation raise revealed key focus.
    private static func applyFocusAndBump(_ state: inout TrackedWindowState, wid: CGWindowID,
                                          at: TimeInterval?,
                                          _ source: AttentionWriteSource) -> [ReducerEffect] {
        var effects: [ReducerEffect] = [.applyFocus(wid), .log(state.mruBumpLog(wid, source))]
        // Focusing proves the window is real: clear any stale phantom latch NOW rather than waiting for the
        // next show's CGS pass, and drop the placeholder its app grew while it looked windowless.
        if state.clearPhantomOnFocus(wid), let pid = state.window(wid)?.pid {
            effects.append(.removeWindowlessPlaceholder(pid: pid))
        }
        let previousFront = state.windows.first { $0.lastFocusOrder == 0 }?.wid
        let toCapture = state.noteFocus(wid, at: at ?? state.now).filter { $0 == wid || $0 == previousFront }
        effects.append(source == .attentionReducer ? .refreshUiImmediately(wids: toCapture)
            : .refreshUi(wids: toCapture, onlyWhileSwitcherOpen: false))
        return effects
    }

    /// **Record one half of a Space HANDOVER, and pair it with the other if that one just landed.** A window
    /// taking another's place on a Space is the only shape a tab switch has at the WindowServer: 1326 for the
    /// tab going off, 1325 for the tab coming on, same Space, a beat apart. Nothing in the delivery path
    /// orders those two, so each half is remembered per Space and pairs with whichever arrives second.
    /// Recording either order is not handling it: both consumers of an untracked joiner's edge
    /// (`exactUntrackedSuccessor` in the hold branch, `armInheritanceAfterJoin`) also need the outgoing tab
    /// HELD, and leave-first that hold arms only when an 811 create came first (a new tab). Minted switches are
    /// measured join-first; one delivered leave-first would lose its group (known gap in
    /// `TestScenarioSimulatorSpecs.md`; `[newWindow, openTab(0), switchTab(0, tab: 0), show]` with duplicate
    /// titles and no reused tab windows fails if `.swapped` reorders it).
    ///
    /// Deliberately narrow, because a wrong edge is worse than no edge — it would hide a real window rather
    /// than merely fail to group a tab:
    /// - **Same app.** Time-pairing alone crosses wires between apps. Where both wids are tracked the pid is
    ///   available now and is checked now; where one is not, the check moves to consumption, exactly as
    ///   `pendingGroupInheritance` does it.
    /// - **Not during a Space transition**, where a switch emits joins and leaves for many windows at once and
    ///   any pairing between them is invented (the same reason the transition mutes discovery).
    /// - **Within `recentPairingWindow`**, the one clock every other pairing in this file already uses.
    ///
    /// An UNTRACKED half is deferred rather than dropped (`pendingHandoverEdge`). Finder mints a brand-new wid
    /// per tab switch with no create event, so the incoming half of that handover is a wid we have never seen
    /// — the very case with the least other evidence, since a minted tab shares no size cluster with the
    /// frozen siblings it belongs to and fullscreen exposes no AXTabGroup to re-read. Dropping the edge there
    /// would have left the edge working only where geometry already coped.
    private static func recordHandover(_ state: inout TrackedWindowState, wid: CGWindowID, spaceId: UInt64,
                                       added: Bool, now: TimeInterval, inSpaceTransition: Bool) {
        guard !inSpaceTransition else { return }
        // This window's own edge is stale the moment it moves again: joining a Space means it is no longer
        // the one that was replaced, leaving one means it is no longer the incumbent that replaced anybody.
        if let i = state.windowIndex(wid) {
            if added { state.windows[i].replacedByWid = nil } else { state.windows[i].replacedWid = nil }
        }
        let half = TrackedWindowState.SpaceHandoverHalf(wid: wid, at: now)
        let opposite = added ? state.carried.lastSpaceLeave[spaceId] : state.carried.lastSpaceJoin[spaceId]
        if added { state.carried.lastSpaceJoin[spaceId] = half } else { state.carried.lastSpaceLeave[spaceId] = half }
        guard let other = opposite, other.wid != wid, now - other.at < recentPairingWindow else { return }
        let leftWid = added ? other.wid : wid
        let joinedWid = added ? wid : other.wid
        guard let leftIndex = state.windowIndex(leftWid) else {
            // the LEAVING half is untracked: remember the edge for its discovery, if it ever comes
            if state.window(joinedWid) != nil {
                state.carried.pendingHandoverEdge[leftWid] = .init(partnerWid: joinedWid, pendingSideJoined: false)
            }
            return
        }
        guard let joinedIndex = state.windowIndex(joinedWid) else {
            state.carried.pendingHandoverEdge[joinedWid] = .init(partnerWid: leftWid, pendingSideJoined: true)
            return
        }
        guard state.windows[leftIndex].pid == state.windows[joinedIndex].pid else { return }
        state.windows[leftIndex].replacedByWid = joinedWid
        state.windows[joinedIndex].replacedWid = leftWid
    }

    /// Apply a handover edge that was recorded while this wid was still untracked (a minted tab switch). The
    /// pid check that `recordHandover` does inline for two tracked windows happens HERE instead, because the
    /// pid is what we were missing: a time pairing between two apps is a coincidence, and this is the first
    /// moment it can be told from a handover.
    /// Returns the wid this window REPLACED, when that is what the edge said — the caller uses it to group
    /// the pair. Only from this one-shot application, never from the stored `replacedWid`: the edge is paired
    /// within `recentPairingWindow` and consumed exactly once here, so it is fresh by construction, whereas
    /// the stored field lives until the window rejoins a Space and can be arbitrarily old.
    @discardableResult
    private static func applyPendingHandoverEdge(_ state: inout TrackedWindowState, wid: CGWindowID) -> CGWindowID? {
        guard let pending = state.carried.pendingHandoverEdge.removeValue(forKey: wid),
              let mine = state.windowIndex(wid), let theirs = state.windowIndex(pending.partnerWid),
              state.windows[mine].pid == state.windows[theirs].pid else { return nil }
        if pending.pendingSideJoined {
            state.windows[mine].replacedWid = pending.partnerWid
            state.windows[theirs].replacedByWid = wid
            return pending.partnerWid
        }
        state.windows[mine].replacedByWid = pending.partnerWid
        state.windows[theirs].replacedWid = wid
        return nil
    }

    /// 1325/1326 carry (spaceId, wid) in the payload, so update just that window's spaceIds — no CGS
    /// re-query / full rescan. See the comments inline; this is `route`'s Space-membership branch.
    private static func spaceMembershipChanged(_ state: inout TrackedWindowState, wid: CGWindowID, spaceId: UInt64,
                                               added: Bool, now: TimeInterval,
                                               inSpaceTransition: Bool) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        recordHandover(&state, wid: wid, spaceId: spaceId, added: added, now: now,
                       inSpaceTransition: inSpaceTransition)
        guard let window = state.window(wid) else {
            return added ? untrackedWindowJoinedSpace(&state, wid: wid, spaceId: spaceId, now: now, inSpaceTransition: inSpaceTransition)
                : untrackedWindowLeftSpace(&state, wid: wid, spaceId: spaceId, now: now)
        }
        let isTabbedBefore = state.isTabbed(window)
        effects.append(.log("\(added ? "added" : "removed") tracked#\(wid) space=\(spaceId) isTabbed=\(isTabbedBefore) sp\(window.spaceIds)"))
        // Remember WHICH Space it just left (and forget it once it joins one again). This is the only fact
        // that later distinguishes "a tab that backgrounded inside the window on Space A" from "a brand-new
        // tab of the window on Space B" — by then both are simply Space-less, same app, same size, unlinked,
        // and geometry handed the first to the second (`testRepresentativeDoesNotBorrowASpaceItJustLeft`,
        // `testFullscreenTabBackgroundingIsNotStolenByAnotherFullscreenWindow`). Kept on the window rather than
        // in a pending set because it must survive until the tab is claimed, which can be many events later.
        if let i = state.windowIndex(wid) {
            state.windows[i].lastLeftSpaceId = added ? nil : spaceId
        }
        if !added {
            effects.append(contentsOf: holdVisibleThroughNewTabDiscovery(&state, window: window, wid: wid, spaceId: spaceId,
                now: now, isTabbedBefore: isTabbedBefore))
        }
        // The Space swap is the physical fallback for selecting a tab representative (1325 for the tab
        // coming on-screen, 1326 for the one leaving). The app-level AX observer normally names the same tab,
        // but it may be delayed or absent while the WindowServer state is already visible. Repair the group's
        // representative here when an inactive tab joins the front app's Space; an eventual AX answer is
        // idempotent.
        // Read `isTabbed` BEFORE reconcile flips it, and bump OUTSIDE the delta guard, so the bump does not
        // depend on what `applySpaceMembershipDelta` reports for a tab whose spaceIds were backfilled from
        // its active sibling.
        // `isTabbed` is not the only way to be a background tab: a tab we ADOPTED but never managed to GROUP
        // is one too. Two Finder tabs of one window share a title and keep a stale frame while backgrounded,
        // so the AX-title match names nothing and geometry sees different positions — the tab sits tracked,
        // Space-less and ordered-out, linked to no one. Switching to it then failed this gate, no bump was
        // written, and the group (formed a beat later, once the tab was on-screen and readable) re-elected
        // the tab the user had just LEFT as the one it draws. Space-less and not ordered-in is what
        // "background tab" means physically, so take that as the second arm.
        let wasOffScreenTab = !window.isOrderedIn && window.spaceIds.isEmpty && state.visibleSpaces.contains(spaceId)
        let inactiveTabBecameActive = added && (isTabbedBefore || wasOffScreenTab)
            && (state.apps[window.pid]?.isActive ?? false)
        let delta = state.applySpaceMembershipDelta(wid, spaceId: spaceId, added: added)
        if delta.changed {
            effects.append(.updateScreenId(wid))
            if delta.unphantomedRealWindow { effects.append(.removeWindowlessPlaceholder(pid: window.pid)) }
            // switching a fullscreen window's tabs swaps which one holds the Space — regroup so the
            // newly-backgrounded tab stays shown instead of being flagged phantom
            effects.append(contentsOf: reconcile(&state))
            effects.append(.refreshUi(wids: [wid], onlyWhileSwitcherOpen: true))
        }
        // A window that just went Space-less is a freshly-backgrounded tab: re-read its on-screen same-app
        // sibling's AXTabGroup NOW so that sibling claims it as an inactive tab, instead of leaving it
        // shown as a separate 2nd tile until the next switcher show (creation-race flash / stuck tile).
        if !added, state.window(wid)?.spaceIds.isEmpty == true, !inSpaceTransition {
            effects.append(contentsOf: reconcileTabsForAppEffects(state, pid: window.pid))
        }
        // AX liveness cannot reap the minted wids that accumulate in a group: Finder mints a new wid per
        // fullscreen tab switch, and the old ones stay AX-ALIVE and reachable, which is exactly how
        // `discoverInactiveTabs` adopts inactive tabs (in a capture, the wids that pile up are then
        // `discovered ... adoptedTab`). In fullscreen there is no readable AXTabGroup either, so stale minted
        // wids (alive, same size, same fullscreen Space) are indistinguishable from current background tabs.
        if inactiveTabBecameActive {
            effects.append(contentsOf: makeActiveTabRepresentative(&state, wid: wid, pid: window.pid, now: now))
        }
        return effects
    }

    /// A wid that is not tracked yet joined a Space.
    private static func untrackedWindowJoinedSpace(_ state: inout TrackedWindowState, wid: CGWindowID, spaceId: UInt64, now: TimeInterval,
                                                   inSpaceTransition: Bool) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        // cancels a removal remembered by `untrackedWindowLeftSpace`
        state.carried.pendingSpaceRemoval.removeValue(forKey: wid)
        // An UNtracked window joining the CURRENT Space is being brought forward. In fullscreen,
        // switching to a background tab re-discovers it (fullscreen background tabs drop out of
        // tracking) — and since it arrives via a Space-add, not a create, it isn't fronted and
        // landed at the BACK of the MRU (the switched-to tile appearing "on the right", then
        // jumping left once a focus pass re-sorted it). Flag it so discovery fronts it the
        // moment it's added, like a focus would. It is also the REPLACEMENT SIGNAL for a
        // Finder-style tab switch (a brand-new wid, no create event) — the outgoing tab's 1326
        // lands a beat later and must be held through the discovery gap.
        state.carried.untrackedJoinedSpace[wid] = spaceId
        state.carried.lastUntrackedSpaceJoinWid = wid
        state.carried.lastUntrackedSpaceJoinAt = now
        armInheritanceAfterJoin(&state, joiner: wid)
        if state.visibleSpaces.contains(spaceId) {
            state.carried.pendingFocusPromotion[wid] = .asserted
            state.carried.lastUntrackedVisibleSpaceJoinAt = now
            state.carried.lastUntrackedVisibleSpaceJoinWid = wid
            // Discover it NOW, not at the next summon's full scan. A fullscreen tab switch to a
            // REUSED background wid emits ONLY this Space-join — no create (811), no focus (808) —
            // so nothing else schedules its discovery, and until it's tracked the group keeps
            // showing the HELD outgoing tab: the switcher shows the PREVIOUS tab on open and only
            // catches up when the next scan lands, seconds later (the "switched to Movies, opened
            // the switcher, it showed the old tab" report — the tab had joined 5s earlier but stayed
            // undiscovered). This is the 1325 analogue of the 808 path above, which already
            // discovers an untracked focused wid. A join onto a VISIBLE Space means the window is on
            // the current Space, reachable by the current-Space acquisition. Idempotent (discovery
            // no-ops if already tracked); skipped mid Space-transition, where joins are animation
            // noise, not a switch.
            if !inSpaceTransition {
                effects.append(.discoverWindow(wid: wid))
            }
        }
        effects.append(.log("added untracked#\(wid) space=\(spaceId)"))
        return effects
    }

    /// A wid that is not tracked yet left a Space.
    private static func untrackedWindowLeftSpace(_ state: inout TrackedWindowState, wid: CGWindowID, spaceId: UInt64, now: TimeInterval) -> [ReducerEffect] {
        // Untracked wid → remember a removal so discovery can honor the empty Space (a rapid-burst
        // background tab whose remove fires before it's tracked); a later add cancels it. Then
        // the missed delta no longer strands the tab shown-as-separate until the next show.
        state.carried.pendingSpaceRemoval[wid] = spaceId
        // An UNTRACKED window leaving its Space was superseded before discovery ever reached it —
        // a burst of tabs outruns discovery, so each Cmd-T's window is created, added, and removed
        // within ~300ms while we never see it. Its creation flag must die with it. Nothing else
        // drains it: discovery never appends it, focus never lands on it, and 804 "lags a real
        // close by seconds — or never fires — for apps that retain the CGWindow (Finder)". Without
        // this drain a burst leaks a wid into `recentlyCreated` FOREVER.
        // ...but ONLY if it was superseded, not if it merely MOVED. A window going fullscreen joins
        // its new Space and then leaves the old one, so the leave arrives for a Space it is no longer
        // on — draining there killed the promotion of a brand-new fullscreen tab (it never got
        // fronted) and the group it was due to inherit. Compare against the Space it last joined.
        let movedElsewhere = state.carried.untrackedJoinedSpace[wid].map { $0 != spaceId } ?? false
        guard !movedElsewhere else { return [.log("removed untracked#\(wid) space=\(spaceId) (moved, kept pending)")] }
        state.carried.untrackedJoinedSpace.removeValue(forKey: wid)
        state.carried.recentlyCreated.remove(wid)
        // ...and the handover edge it was holding: it names a wid that never became a window.
        state.carried.pendingHandoverEdge.removeValue(forKey: wid)
        // Same staleness for `pendingFocusPromotion`: a tab that joined the visible Space untracked
        // (a switch/fullscreen re-front) armed its promotion, but if it BACKGROUNDS before discovery
        // ever adopts it (superseded by the next switch or an opened tab), that promotion is now
        // STALE — the wid is no longer the active tab. Left armed, it fires when the wid is later
        // adopted as a BACKGROUND tab, wrongly fronting it and making it the group's representative
        // over the real active (found by the generative simulator: newWindow → openTab → switchTab →
        // openTab → show hid the active behind the superseded tab). Drain it here, with the creation
        // flag — the promotion only survives to a genuine discovery-while-still-active.
        state.carried.pendingFocusPromotion.removeValue(forKey: wid)
        return handOnGroupInheritance(&state, wid: wid, spaceId: spaceId, now: now)
            + [.log("removed untracked#\(wid) space=\(spaceId)")]
    }

    /// The MEMBERSHIP this wid was going to claim is different: it must be HANDED ON, not dropped,
    /// when the wid was SUPERSEDED by another brand-new one rather than simply abandoned. Finder
    /// mints a wid per switch, so a quick second switch (or a new tab) supersedes the first mint
    /// before discovery reaches it, and the group that mint was carrying died with it: the whole
    /// pre-swap generation was left as its OWN group, one real window became TWO, and the orphan's
    /// representative stood as a permanent SECOND TILE — held, therefore exempt from the phantom
    /// rule, so only the 20s safety cap ended it live
    /// (`testSupersededMintedTabDoesNotStrandALiveBackgroundTabInAnOrphanGroup`,
    /// `testATabDiscoveredAfterItsReplacementIsDrawnIsNotHeld`).
    /// Do NOT reach for the two obvious alternatives. Releasing the HOLD instead gives a vanish, or
    /// a wholly phantom window, and cannot work: while the generation is split off as its own
    /// group, nothing tells "a redundant orphan" from "this window's only group". Keeping the
    /// generation in ONE group is what makes the stale wids derive `isTabbed` and hide by
    /// themselves, with no phantom-rule exception at all. Dropping the membership without handing
    /// it on is what SPLITS the generation in the first place.
    /// The successor is whichever replacement signal just fired — a minted wid announcing itself on
    /// the same Space (a switch), or a WS create (a new tab) — most recent first. `wid` rides along
    /// in the handed-on set, which folds it in if it is discovered before the successor; otherwise it
    /// waits in `pendingGroupMembership` with the members it had, to join their group at its own
    /// discovery. The pairing is by TIME, so it can cross wires between apps, or name a separate
    /// window of the same app; both are caught at consumption, where the pid and the landing are
    /// finally known.
    /// With NO successor the wid was not superseded at all and the membership simply STAYS with it:
    /// the commonest way to arrive here is a Space TRANSITION, where the active tab drops its Space
    /// for the length of the animation and rejoins when it settles (the app cannot know a transition
    /// has begun, so nothing distinguishes that leave at event time). Draining there stranded the
    /// window's whole group while its own active was still in flight — one real window, two tiles
    /// (`testActiveTabKeepsItsPendingGroupAcrossASpaceTransition`).
    private static func handOnGroupInheritance(_ state: inout TrackedWindowState, wid: CGWindowID, spaceId: UInt64, now: TimeInterval) -> [ReducerEffect] {
        guard let carried = state.carried.pendingGroupInheritance[wid] else { return [] }
        let joiner = state.carried.lastUntrackedSpaceJoinWid.flatMap {
            $0 != wid && now - state.carried.lastUntrackedSpaceJoinAt < recentPairingWindow
                && state.carried.untrackedJoinedSpace[$0] == spaceId && state.window($0) == nil
                ? ($0, state.carried.lastUntrackedSpaceJoinAt) : nil
        }
        let created = state.carried.lastWindowCreatedWid.flatMap {
            $0 != wid && now - state.carried.lastWindowCreatedAt < recentPairingWindow && state.window($0) == nil
                ? ($0, state.carried.lastWindowCreatedAt) : nil
        }
        guard let successor = [joiner, created].compactMap({ $0 }).max(by: { $0.1 < $1.1 })?.0 else { return [] }
        state.carried.pendingGroupInheritance.removeValue(forKey: wid)
        state.carried.pendingGroupInheritance[successor] = carried + [wid]
        state.carried.pendingGroupMembership[wid] = carried
        return [.log("inheritance #\(wid) → #\(successor) members=\(carried)")]
    }

    /// Hold a backgrounding tab visible through the new-tab discovery gap (the kernel decides; see
    /// `shouldHoldVisibleThroughDiscovery`). The derived `isPhantom` keeps a held wid non-phantom, so
    /// it shows its last thumbnail until the incoming tab's claim folds it in — a clean one-tile swap.
    private static func holdVisibleThroughNewTabDiscovery(_ state: inout TrackedWindowState, window: TrackedWindow,
                                                          wid: CGWindowID, spaceId: UInt64, now: TimeInterval,
                                                          isTabbedBefore: Bool) -> [ReducerEffect] {
        guard TabGroupResolver.shouldHoldVisibleThroughDiscovery(
            isTabbed: isTabbedBefore,
            becomesSpaceless: window.spaceIds.filter({ $0 != spaceId }).isEmpty,
            hadRecentWindowCreate: now - state.carried.lastWindowCreatedAt < recentPairingWindow,
            hadRecentUntrackedSpaceJoin: now - state.carried.lastUntrackedVisibleSpaceJoinAt < recentPairingWindow) else { return [] }
        state.held.insert(wid)
        armInheritanceAtLeave(&state, wid: wid, spaceId: spaceId, now: now)
        // Released by re-checks, not a fixed delay: see `.holdReleaseCheck`.
        return [.log("hold-visible #\(wid) space=\(spaceId) (recent create)"), .scheduleHoldReleaseCheck(wid: wid, attempt: 0)]
    }

    /// If the untracked tab that replaces this one already joined (its handover edge names this wid),
    /// record this group for it to inherit at discovery. Without it a minted switch loses the group
    /// entirely — the new tab shares no size cluster with the frozen siblings it should join, and
    /// fullscreen exposes no AXTabGroup to re-read — so the window shows two tiles, one for the new
    /// active and one for the orphaned old group
    /// (`testFullscreenHandoverInheritsItsGroupWhileVisibleSpacesAreStale`). When the joiner arrives
    /// after this leave, `armInheritanceAfterJoin` arms the same inheritance.
    /// During a Space transition `recordHandover` records no edge, so the fallback pairs by time: an
    /// untracked wid that joined this same Space a moment ago
    /// (`testMintedTabSwitchDuringASpaceTransitionInheritsTheGroup`). Same Space only, or a tab joining
    /// one window's fullscreen Space pairs with an unrelated window's representative leaving the windowed
    /// Space (`testMintedTabPairingIgnoresARepresentativeLeavingAnotherSpace`).
    private static func armInheritanceAtLeave(_ state: inout TrackedWindowState, wid: CGWindowID, spaceId: UInt64, now: TimeInterval) {
        let members = state.groups.siblingWids(of: wid) ?? [wid]
        if let joiner = exactUntrackedSuccessor(of: wid, in: state) {
            state.carried.pendingGroupInheritance[joiner] = members
        } else if now - state.carried.lastUntrackedVisibleSpaceJoinAt < recentPairingWindow,
           let joiner = state.carried.lastUntrackedVisibleSpaceJoinWid, joiner != wid,
           state.carried.untrackedJoinedSpace[joiner] == spaceId, state.window(joiner) == nil {
            state.carried.pendingGroupInheritance[joiner] = members
        }
    }

    /// Joining a Space puts the window ON-SCREEN: it is now its group's ACTIVE tab (a tab switch —
    /// the common case) or it was dragged out to stand alone. A switch is a REPRESENTATIVE move,
    /// nothing more: membership is unchanged, so mutate exactly that — one atomic swap, the old
    /// rep derives tabbed and hides, the incoming shows. Leaving the group and waiting ~800ms for an
    /// AX read to re-derive membership oscillates the open switcher through several layouts per switch
    /// (`testReusedTabSwitchIsOneAtomicRepresentativeSwap`). A drag-out is indistinguishable at event time —
    /// the dragged tab starts at the parent's frame — so it is confirmed asynchronously by frame
    /// divergence (`.dragOutCheck`) and taken out of the group then.
    private static func makeActiveTabRepresentative(_ state: inout TrackedWindowState, wid: CGWindowID, pid: pid_t,
                                                    now: TimeInterval) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        let previousRepWid = state.groups.groupId(of: wid)
            .flatMap { state.groups.representativeByGroup[$0] }
        effects.append(contentsOf: state.setGroupRepresentative(wid, reason: "joinedSpace").map { .log($0) })
        // Hand the incoming tab what it needs to be DRAWN as the group's tile — above all the outgoing
        // tab's pixels, until its own capture lands. This path does not always reach `reconcile`, and
        // without the borrow the tile falls back to the app ICON for a beat (`TileView` draws it whenever
        // `thumbnail == nil`): the "screenshot → app icon → screenshot" flicker in its reused-wid form.
        if let gid = state.groups.groupId(of: wid), let members = state.groups.membersByGroup[gid] {
            showAsGroupRepresentative(&state, repWid: wid, memberWids: members, into: &effects)
        }
        if let previousRepWid, previousRepWid != wid {
            // Refresh both frames from the WindowServer before the first verdict: a background tab
            // gets no geometry events, so the joiner's stored position is stale for a beat after a
            // switch (~215ms) and a stale frame reads as a drag-out
            // (`testDragOutVerdictReadsAStaleFrameAsADragOut`).
            effects.append(.queryWindowServerState(wids: [wid, previousRepWid]))
            effects.append(.scheduleDragOutCheck(wid: wid, previousRepWid: previousRepWid, attempt: 0))
        }
        effects.append(contentsOf: applyFocusAndBump(&state, wid: wid, at: now, .structuralRepair))
        // Converge the former group's membership: on a tab SWITCH the new active re-matches its
        // siblings; on a drag-out the former active's `toUntabWids` clears the now-standalone window's
        // stale link.
        effects.append(contentsOf: reconcileTabsForAppEffects(state, pid: pid))
        return effects
    }

    /// When several untracked joiners name `wid`, the largest wid: an arbitrary pick, but the same in every
    /// process, so a replay agrees with the live run (Dictionary order is seeded per process).
    private static func exactUntrackedSuccessor(of wid: CGWindowID, in state: TrackedWindowState) -> CGWindowID? {
        state.carried.pendingHandoverEdge.filter { joiner, edge in
            edge.pendingSideJoined && edge.partnerWid == wid && state.window(joiner) == nil
        }.keys.max()
    }

    /// The leave-first half of a tab handover, for a NEW tab only: the outgoing representative is already
    /// held when the untracked successor joins only if its 811 create armed the hold, and the exact handover
    /// edge names the group it must inherit. A minted switch delivered leave-first arms no hold, so this never
    /// fires for it (see `recordHandover`). The
    /// join-first half is `armInheritanceAtLeave`. The hold is the freshness gate; unlike a
    /// fullscreen flag it is present on both sides of the transition and is not mirrored between tabs.
    private static func armInheritanceAfterJoin(_ state: inout TrackedWindowState, joiner: CGWindowID) {
        guard let edge = state.carried.pendingHandoverEdge[joiner], edge.pendingSideJoined,
              state.held.contains(edge.partnerWid) else { return }
        state.carried.pendingGroupInheritance[joiner] = state.groups.siblingWids(of: edge.partnerWid) ?? [edge.partnerWid]
    }

    /// Re-read the AXTabGroup of an app's ON-SCREEN (non-tabbed, Space-holding) windows right when a
    /// Space-membership event signals a tab change, so the tab state reconciles NOW instead of waiting for
    /// the next switcher show. Converging BETWEEN shows is load-bearing: a tab change the user makes while
    /// the switcher is closed must not be discovered only once they summon it.
    /// FULLSCREEN windows are skipped: AX exposes no AXTabGroup for them, so the read yields no titles and
    /// the update no-ops — pure IPC for nothing, in exactly the case that generates the most Space events.
    /// Their grouping is geometry's job, which needs no AX at all.
    private static func reconcileTabsForAppEffects(_ state: TrackedWindowState, pid: pid_t) -> [ReducerEffect] {
        state.windows.filter { w in
            w.pid == pid && !state.isTabbed(w) && !w.spaceIds.isEmpty && !w.isWindowlessApp
                && !w.isFullscreen && w.wid != nil
        }.map { .readTitleAndTabs(wid: $0.wid!, readTabs: true) }
    }

    /// The Space-switch reaction, once the 1329/1401 burst settles: refresh the
    /// Space topology + per-window membership (cached for the switcher's hot path), re-read
    /// fullscreen for the current Space (the Safari full-screen-video window emits no resize/move event),
    /// re-check shortcut disabling for the focused window, and reconcile any open switcher.
    private static func spaceChangeSettled(_ state: inout TrackedWindowState) -> [ReducerEffect] {
        let trackedWids = state.windows.filter { !$0.isWindowlessApp }.compactMap { $0.wid }
        return [.refreshSpacesTopologyAndSync,
                .queryWindowServerState(wids: trackedWids),
                .checkShortcutsForFocusedWindow,
                .refreshUi(wids: widsOnVisibleSpaces(state), onlyWhileSwitcherOpen: false)]
    }

    /// The windows a Space switch gives a reason to recapture: the ones on a Space now on screen. Every
    /// capture costs the OS three signature validations in its permission service (~39ms of its CPU per
    /// capture, measured on macOS 27), and recapturing every window on every switch is enough on a busy
    /// desktop to exhaust that service and make macOS ask for Screen Recording again. Windows
    /// elsewhere keep their thumbnail until they are focused or the switcher opens, which recaptures them all.
    /// `visibleSpaces` is already current (the leading edge re-read it); membership is read before this pass's
    /// own sync lands, which is fine since a Space switch does not move windows between Spaces.
    private static func widsOnVisibleSpaces(_ state: TrackedWindowState) -> [CGWindowID] {
        state.windows.filter { $0.spaceIds.contains { state.visibleSpaces.contains($0) } }.compactMap { $0.wid }
    }

    /// An app became frontmost (NSWorkspace — no WS equivalent). It names an app and nothing else: the 808s
    /// macOS emits alongside it fire once per on-Space window, which is a set rather than an answer, so which
    /// window the user landed on can only come from the app. `AttentionModel` reuses that app's last answer,
    /// or requests one bounded `kAXFocusedWindow` read when it has no answer yet — unless an answer is
    /// already on its way because AltTab asked this app for the switch, and then it waits for that one.
    private static func appActivated(_ state: inout TrackedWindowState, pid: pid_t) -> [ReducerEffect] {
        state.frontmostPid = pid
        guard let changed = state.noteWindowlessFocus(pid, at: state.now) else { return [] }
        return [.log("mru windowless pid=\(pid) by=activation"),
                .refreshUi(wids: changed, onlyWhileSwitcherOpen: true)]
    }

    // MARK: - async read results landing

    /// **A window admitted before its discovery landed has never had its Space observed.** Exact attention
    /// (`Windows.findOrCreateCandidate`) tracks a window from its WindowServer row alone, so this landing is
    /// not `newlyTracked` and the newly-tracked branch never records the membership it just read. Left
    /// `.unavailable`, a close the app confirms is read as out of the query's scope and the window is kept
    /// until the WindowServer retires its surface, which a macOS 26 Finder delays past 30s
    /// (`testAWindowAdmittedOnAttentionLearnsItsSpaceWhenDiscoveryLands`).
    private static func recordFirstSpaceMembership(_ state: inout TrackedWindowState, wid: CGWindowID, pid: pid_t,
                                                   spaceMembership: SpaceMembershipObservation,
                                                   isOrderedIn: Bool) -> [ReducerEffect] {
        guard let i = state.windowIndex(wid), state.windows[i].spaceMembershipObservation == .unavailable,
              let queried = spaceMembership.spaceIds else { return [] }
        state.windows[i].spaceMembershipObservation = spaceMembership
        guard !queried.isEmpty || !isOrderedIn else { return [] }
        let r = state.applyWindowSpaces(wid, spaceIds: queried)
        return [.updateScreenId(wid)] + (r.unphantomedRealWindow ? [.removeWindowlessPlaceholder(pid: pid)] : [])
    }

    /// **A window attention admitted still holds what its wid gathered while untracked.** Exact attention
    /// (`Windows.findOrCreateCandidate`) tracks a window outside any landing, so its first landing is not
    /// `newlyTracked`, yet the handover edge, inherited membership, promotion, creation flag and order-in
    /// recorded for the untracked wid are still keyed on it (Finder Cmd+T: the app names the minted tab
    /// before discovery reaches it). That landing consumes them as a newly tracked one does, except for the
    /// MRU bumps: attention placed the window when it happened
    /// (`testAnAttentionAdmittedTabConsumesItsHandoverWhenDiscoveryLands`).
    private static func holdsUntrackedState(_ state: TrackedWindowState, wid: CGWindowID) -> Bool {
        state.carried.pendingHandoverEdge[wid] != nil || state.carried.pendingGroupInheritance[wid] != nil
            || state.carried.pendingFocusPromotion[wid] != nil || state.carried.recentlyCreated.contains(wid)
            || state.carried.orderedInUntracked.contains(wid)
    }

    /// The apply-side of `Applications.addDiscoveredWindow`, after the shell acquired/discriminated the
    /// window and applied its raw AX/WS attributes. Decisions owned here: the pending-removal consume, the
    /// MRU promotion, the Space override for background tabs, the tab-state
    /// update with the newly-CREATED gate, the reconcile, the adopted-tab convergence, the re-render.
    private static func discoveryLanded(_ state: inout TrackedWindowState, wid: CGWindowID, accepted: Bool,
                                        newlyTracked: Bool, adoptedAsInactiveTab: Bool,
                                        spaceMembership: SpaceMembershipObservation, isOrderedIn: Bool,
                                        tabGroup: TabGroupObservation) -> [ReducerEffect] {
        if accepted { state.carried.moveDiscoveryAt.removeValue(forKey: wid) }
        let queriedSpaceIds = spaceMembership.spaceIds
        let tabTitles = tabGroup.titles
        let tabGroupToken = tabGroup.token
        // A not-yet-admitted wid the OS has just CREATED is not a dead wid. A custom AXWindow root can be
        // published without enough geometry or semantics to admit it, then become admissible on its first
        // move/resize. Everything below CONSUMES this wid's pending state, so a latent landing must not spend
        // it on a discovery that never happened.
        //
        // It is the handover edge that pays. Opening the first tab in a Terminal window: the create, then the
        // 1325/1326 pair records the edge naming the tab it replaced; a latent landing 8ms later would eat it,
        // and the real landing 211ms after that would inherit nothing. The new tab would then form no group,
        // and neither of the other two paths can fill in: the tab bar grows the window (1017×610 against the
        // outgoing tab's 1017×565) so geometry has no cluster, and Terminal composes tab titles unlike window
        // titles so `matchSiblings` names nobody — two tiles for one window, until the hold hits its 20s cap.
        // Nothing else drains on this path (destroy, and the untracked-Space leave
        // that marks a supersede, both still do), so deferring to the real landing loses no anti-leak cover.
        guard accepted || !state.carried.recentlyCreated.contains(wid) else { return [] }
        // Consume the pending-removal marker up-front, so a surface rejected by admission can't
        // leave it dangling — the set stays self-draining. `pendingSpaceRemoval` remembers a
        // removed-from-Space event that arrived while the window was still untracked (a rapid-burst
        // background tab).
        // Consuming it also decides whether it still MEANS anything: if the window has since been placed on
        // a DIFFERENT Space than the one it left, it didn't background — it moved (fullscreen). Only a
        // removal the query agrees with (nothing, or the same Space it left, which the per-window CGS query
        // reports stale right after backgrounding) says "background tab".
        state.carried.untrackedJoinedSpace.removeValue(forKey: wid)
        let removedFromSpaceWhileUntracked = state.carried.pendingSpaceRemoval.removeValue(forKey: wid)
        let wasRemovedFromSpaceWhileUntracked = removedFromSpaceWhileUntracked.map { left in
            guard let queriedSpaceIds else { return false }
            return queriedSpaceIds.isEmpty || queriedSpaceIds == [left]
        } ?? false
        // ...and the same self-draining logic for the maps the HANDOVER fills. A wid admission currently
        // rejects is not becoming a destination, and `accepted: false` is the only moment we learn that for
        // certain: the other drains all hang off events that may never come. Finder's 804 "lags a real close
        // by seconds — or never fires" for apps that retain the CGWindow, and a wid that joined a NON-visible
        // Space is never even scheduled for discovery, so without this the entries wait forever.
        // `pendingSpaceRemoval` above is drained on this exact path for the same reason.
        //
        // It is more than tidiness for `pendingHandoverEdge`, because consumption is NOT time-bounded:
        // `applyPendingHandoverEdge` pairs within `recentPairingWindow` but applies whenever its wid is
        // finally discovered, so a leaked entry could later dress a window in a stale `replacedWid` — which
        // `dragOutVerdict` reads as a settled verdict ("replaced someone ⇒ a switch; stop checking").
        if !accepted {
            state.carried.pendingHandoverEdge.removeValue(forKey: wid)
            state.carried.pendingGroupInheritance.removeValue(forKey: wid)
            state.carried.dropGroupMembership(of: wid)
            state.carried.orderedInUntracked.remove(wid)
        }
        guard accepted, let window = state.window(wid) else { return [] }
        recordTabObservation(&state, wid: wid, observation: tabGroup)
        var effects = [ReducerEffect]()
        // "Newly TRACKED" (`newlyTracked`) is not "newly CREATED": at launch every window is newly tracked.
        // Only a WindowServer create event means the user just made this window. Read BEFORE the promotion
        // below consumes the flag.
        let wasJustCreated = state.carried.recentlyCreated.contains(wid)
        var consumesUntrackedState = newlyTracked || holdsUntrackedState(state, wid: wid)
        // The shell wrote the WindowServer's minimized tag onto the window, and a Dock restore clears it only
        // when its animation ends (~644ms, `WsWindowState.isMinimized`), long after the discovery its order-in
        // asked for (~80ms). An order-in since says the window is not minimized, the OS never orders a
        // minimized window in: one seen while the wid was untracked, or the ordered-in bit of a window already
        // tracked when it lands (admitted by attention, or kept on WindowServer evidence and re-acquired), which the
        // shell's write left alone (`testATrackedOrderInSurvivesAStaleLanding`).
        let orderedInWhileUntracked = state.carried.orderedInUntracked.remove(wid) != nil
        var clearedStaleMinimized = false
        if let i = state.windowIndex(wid), state.windows[i].isMinimized,
           orderedInWhileUntracked || (!newlyTracked && state.windows[i].isOrderedIn) {
            state.windows[i].isMinimized = false
            clearedStaleMinimized = true
        }
        // A window attention admitted that has left its Space since was superseded while its landing was in
        // flight. Its leave went through the tracked branch of `spaceMembershipChanged`, which drains none of
        // this, so it is dropped here rather than handing a background tab its handover. `lastLeftSpaceId`
        // and not the Space alone: attention admits a window whose row is not on screen yet with no Space.
        if !newlyTracked, consumesUntrackedState, window.lastLeftSpaceId != nil,
           window.spaceIds.isEmpty || window.spaceIsBorrowed {
            state.carried.pendingHandoverEdge.removeValue(forKey: wid)
            state.carried.pendingGroupInheritance.removeValue(forKey: wid)
            state.carried.pendingFocusPromotion.removeValue(forKey: wid)
            state.carried.recentlyCreated.remove(wid)
            consumesUntrackedState = false
        }
        let justCreated = consumesUntrackedState && wasJustCreated
        if consumesUntrackedState {
            applyPromotionEarnedWhileUntracked(&state, wid: wid, pid: window.pid, newlyTracked: newlyTracked,
                justCreated: justCreated, into: &effects)
        }
        if newlyTracked {
            seedNewlyTrackedFacts(&state, wid: wid, pid: window.pid, spaceMembership: spaceMembership, isOrderedIn: isOrderedIn,
                adoptedAsInactiveTab: adoptedAsInactiveTab, wasRemovedFromSpaceWhileUntracked: wasRemovedFromSpaceWhileUntracked,
                into: &effects)
        } else if !adoptedAsInactiveTab {
            effects.append(contentsOf: recordFirstSpaceMembership(&state, wid: wid, pid: window.pid,
                spaceMembership: spaceMembership, isOrderedIn: isOrderedIn))
        }
        // A window created at 0x0 and sized a millisecond later: the resize reached us while the wid was still
        // untracked, and no later event re-reads the frame, so the window kept 0x0 and its capture never
        // matched (`testADiscoveryWithNoFrameAsksTheWindowServerForOne`).
        if let i = state.windowIndex(wid), !(state.windows[i].size.map { $0.width > 0 && $0.height > 0 } ?? false) {
            effects.append(.queryWindowServerState(wids: [wid]))
        }
        var tabStateChanged = false
        if tabTitles != nil || state.groups.siblingWids(of: wid) != nil {
            // A window the user JUST CREATED which carries an AXTabGroup is a new tab that took over its
            // group, so `matchSiblings` may claim the previous active tab even before its "removed from
            // Space" event lands — grouping the pair atomically so the old tab never flashes as a 2nd tile.
            // It must be newly CREATED, not merely newly tracked (the "void" trap — see above).
            let r = updateTabState(&state, activeWid: wid, siblingTitles: tabTitles, tabGroupToken: tabGroupToken,
                activeIsNewlyDiscovered: justCreated)
            effects.append(contentsOf: r.effects)
            tabStateChanged = r.changed
        }
        if consumesUntrackedState {
            inheritGroupOnArrival(&state, wid: wid, pid: window.pid, newlyTracked: newlyTracked, into: &effects)
        }
        joinPeersGroupAfterSupersededMint(&state, wid: wid, pid: window.pid, consumesUntrackedState: consumesUntrackedState,
            adoptedAsInactiveTab: adoptedAsInactiveTab, into: &effects)
        if newlyTracked, justCreated, !adoptedAsInactiveTab {
            frontJustCreatedTab(&state, wid: wid, into: &effects)
        }
        // A newly-discovered tab (e.g. switching to a fullscreen window's other tab) joins its fullscreen
        // sibling's group here, so it's grouped before the next show rather than during it. Pass the wid:
        // in fullscreen AX can't name the tabs, and a brand-new tab is often momentarily Space-less —
        // indistinguishable from a background tab by facts alone — so this is what tells geometry which
        // member just took over (else it picks the OLD tab and the switcher shows the previous one).
        // EXCEPT an adopted INACTIVE tab: `newlyDiscovered` means "the brand-new ACTIVE tab that just took
        // over", and an adopted inactive tab is the opposite — a known BACKGROUND tab back-filled into
        // tracking. Passing it would make geometry elect the Space-less adopted tab as the group's visible and
        // backfill its empty Space onto every real member, wiping the genuine fullscreen active's Space, so
        // the whole group goes phantom → zero tiles until the next CGS read
        // (`testAdoptedInactiveTabDoesNotWipeTheFullscreenActivesSpace`).
        if consumesUntrackedState || clearedStaleMinimized {
            effects.append(contentsOf: reconcile(&state,
                newlyDiscovered: !newlyTracked || adoptedAsInactiveTab || wasRemovedFromSpaceWhileUntracked
                    ? nil : wid))
        }
        // Converge the group NOW: the adopted tab is Space-less, so re-reading its app's on-screen actives
        // lets their AXTabGroup claim it immediately, instead of it sitting phantom-hidden until the next
        // show's review.
        if newlyTracked && adoptedAsInactiveTab {
            effects.append(contentsOf: reconcileTabsForAppEffects(state, pid: window.pid))
        }
        if newlyTracked {
            let w = state.window(wid)
            effects.append(.log("discovered new#\(wid) app=\(state.apps[window.pid]?.state.localizedName ?? "?") axTitles=\(tabTitles ?? []) isTabbed=\(w.map { state.isTabbed($0) } ?? false) siblings=\(state.groups.siblingWids(of: wid) ?? []) sp\(w?.spaceIds ?? []) pendingRemoval=\(wasRemovedFromSpaceWhileUntracked)\(adoptedAsInactiveTab ? " adoptedTab" : "")"))
            effects.append(.refreshUi(wids: [wid], onlyWhileSwitcherOpen: false))
        } else if tabStateChanged || consumesUntrackedState || clearedStaleMinimized {
            effects.append(.refreshUi(wids: [wid], onlyWhileSwitcherOpen: true))
        }
        return effects
    }

    /// Apply the promotion this window earned while it was still UNTRACKED, whichever path recorded
    /// it (`pendingFocusPromotion`: a visible-Space join, or an in-app raise that outran the async
    /// discovery). Consumed here, so it happens exactly once.
    ///
    /// A CIRCUMSTANTIAL promotion is applied at the time the signal happened, not now: discovery is
    /// async, so the user may already have focused something else in between, and fronting the window
    /// then would steal a front they have left (the switcher would offer the window they are already
    /// in). `noteFocus` slots it behind anything focused since. It must also prove the window belongs
    /// to the app that was frontmost when it appeared.
    ///
    /// **A minted tab arriving is a group repair, not the user going anywhere.** A tab SWITCH in a
    /// fullscreen group mints a brand-new wid with no create event and no focus event, so the only
    /// way the group's representative can follow the user's switch is for the promotion recorded at
    /// the Space-join to be applied here, when the wid finally becomes a window. It is a structural
    /// repair by definition: membership already changed, and this only settles which member is drawn.
    ///
    /// A window merely being BORN is not promoted (see the `.asserted` case below).
    private static func applyPromotionEarnedWhileUntracked(_ state: inout TrackedWindowState, wid: CGWindowID, pid: pid_t,
                                                           newlyTracked: Bool, justCreated: Bool,
                                                           into effects: inout [ReducerEffect]) {
        // A handover edge recorded while this wid was still untracked — the minted half of a tab switch —
        // can only be applied now, and the pid it was missing is finally readable. BEFORE the promotion
        // below, which asks whether this window took another's place.
        // The wid this window replaced, if its handover edge was applied on THIS arrival (see
        // `applyPendingHandoverEdge`). Fresh by construction, unlike the stored `replacedWid`.
        let replacedOnArrival = applyPendingHandoverEdge(&state, wid: wid)
        // Did this window arrive in another's place? Either half of the tab handover says so: the edge
        // names the wid it replaced, and `pendingGroupInheritance` carries the membership it is about to
        // inherit. Both are armed only by a tab taking over.
        let tookAnothersPlace = replacedOnArrival != nil || state.carried.pendingGroupInheritance[wid] != nil
        // Only for a newly tracked window. One attention admitted was already placed by attention at the
        // time it happened, and the user may have moved on since, so a late bump would steal that front
        // (`testALateLandingOfAnAttentionAdmittedTabDoesNotRetakeTheFront`).
        let promotion = state.carried.pendingFocusPromotion.removeValue(forKey: wid)
        let promotedTab: TimeInterval? = {
            guard newlyTracked else { return nil }
            switch promotion {
            // The assertion is armed by a join of the visible Space. For a REUSED wid, arriving with no
            // create event, that can only be saying "the user switched to me". A window being BORN joins
            // that same Space though, and fronting every birth would front windows whatever the user was
            // doing (twenty background windows at once; a launch finishing after the user had moved on).
            // So a created wid keeps the promotion only when it took another window's place, which is
            // what a new tab does and what a new window does not. A created tab that forms its group
            // later is bumped by the `justCreated` branch below instead. The app's own focused-window
            // notification names a new window when it really did take keys; the price is that a window
            // that never took keys has no attention record, so it sorts behind every window the user has
            // ever focused.
            case .asserted: return justCreated && !tookAnothersPlace ? nil : state.now
            case let .circumstantial(at, frontmostPid): return frontmostPid == pid ? at : nil
            case nil: return nil
            }
        }()
        state.carried.recentlyCreated.remove(wid)
        if let at = promotedTab {
            effects.append(contentsOf: applyFocusAndBump(&state, wid: wid, at: at, .structuralRepair))
            // The minted tab inherits the outgoing one's pixels, or the tile draws the app icon until its
            // own capture lands (`checkNoIconFlash`).
            if let gid = state.groups.groupId(of: wid), let members = state.groups.membersByGroup[gid] {
                showAsGroupRepresentative(&state, repWid: wid, memberWids: members, into: &effects)
            }
        }
    }

    /// What a newly tracked window starts with: its ordered-in bit and its Spaces.
    private static func seedNewlyTrackedFacts(_ state: inout TrackedWindowState, wid: CGWindowID, pid: pid_t,
                                              spaceMembership: SpaceMembershipObservation, isOrderedIn: Bool,
                                              adoptedAsInactiveTab: Bool, wasRemovedFromSpaceWhileUntracked: Bool,
                                              into effects: inout [ReducerEffect]) {
        let queriedSpaceIds = spaceMembership.spaceIds
        // Seed the ordered-in bit from the same WindowServer row this discovery was discriminated on.
        // Without it the bit is false for every window that was already open when AltTab launched — no
        // order event ever fires for those — so tab-grouping's "an on-screen window is nobody's
        // background tab" rule would be unarmed exactly at cold start, which is when a whole desktop of
        // same-frame windows is discovered at once. Forced false for a tab we already know is in the
        // background, like its Space below, and for a window the WindowServer ordered out after that row
        // was read. A Space removal can precede the per-window order-out subscription at startup;
        // either event invalidates the snapshot (`testATabBackgroundedBeforeItsDiscoveryLandsJoinsTheGroup`).
        if let i = state.windowIndex(wid) {
            state.windows[i].isOrderedIn = isOrderedIn && !adoptedAsInactiveTab
                && !wasRemovedFromSpaceWhileUntracked
                && !state.carried.offScreen.contains(wid)
            state.windows[i].spaceMembershipObservation = spaceMembership
        }
        // Override Window.init's current-Space default with the real Space resolved off-main (new
        // windows only; existing ones stay live via events / spacesSynced).
        if wasRemovedFromSpaceWhileUntracked || adoptedAsInactiveTab {
            // A background tab, whose membership is NO Space. Force it: discovery queried its Space
            // off-main, possibly before the removal this pass already holds, and an adopted tab was never
            // queried. Holding a Space would keep it looking like a separate on-screen window; the empty
            // is what lets it be claimed/grouped (a rapid tab burst, and a cold-start ghost flood).
            let r = state.applyWindowSpaces(wid, spaceIds: [])
            effects.append(.updateScreenId(wid))
            if r.unphantomedRealWindow { effects.append(.removeWindowlessPlaceholder(pid: pid)) }
            if wasRemovedFromSpaceWhileUntracked, !adoptedAsInactiveTab {
                effects.append(contentsOf: holdThroughDiscoveryIfReplaced(&state, wid: wid))
            }
        } else if let queriedSpaceIds, !queriedSpaceIds.isEmpty || !isOrderedIn {
            let r = state.applyWindowSpaces(wid, spaceIds: queriedSpaceIds)
            effects.append(.updateScreenId(wid))
            if r.unphantomedRealWindow { effects.append(.removeWindowlessPlaceholder(pid: pid)) }
        }
    }

    /// The group the window this one replaced left for it (`pendingGroupInheritance`): formed around it, with it as
    /// the representative.
    private static func inheritGroupOnArrival(_ state: inout TrackedWindowState, wid: CGWindowID, pid: pid_t, newlyTracked: Bool,
                                              into effects: inout [ReducerEffect]) {
        guard let inherited = state.carried.pendingGroupInheritance.removeValue(forKey: wid) else { return }
        // Same app only. Every way this is armed pairs a joiner whose pid is not known yet with a departure
        // (the handover edge, the time fallback, a superseded mint's hand-on), and a wrong pairing would
        // merge two windows into one group; here the pid is finally known
        // (`testPendingHandoverIsDroppedWhenTheDiscoveredWidBelongsToAnotherApp`).
        let members = inherited.filter { state.window($0).map { $0.pid == pid } ?? false }
        if !members.isEmpty {
            // **The handover claims a REPRESENTATIVE, not a membership**, and `formGroup` is exact-set, so
            // forming from the inherited set ALONE ejects whatever a better-informed signal already put in
            // the group. That set is what `replaced` had when it left, which is a floor, not the answer:
            // when the app's own AXTabGroup titles land in the same pass and group this wid with MORE of
            // its tabs, they are the stronger claim about who is in the group. Measured live: a tab opened
            // while the cold scan was still running formed the right 4-tab group from `axTitles`, and the
            // handover split it back into [new, replaced] plus the two it evicted — one window, two tiles.
            // Union, so neither side can shrink the other. When the two agree, `form` takes its same-set
            // fast path and only moves the representative.
            let alreadyGrouped = state.groups.siblingWids(of: wid) ?? []
            let formed = state.formGroup([wid] + members + alreadyGrouped, representative: wid,
                reason: "mintedTabSwitch")
            effects.append(contentsOf: formed.logs.map { .log($0) })
            // Refresh the frames, exactly as the TRACKED half of this handover does on `joinedSpace`.
            // This wid was discovered by the brute-force AX scan while it was still a background tab, so
            // the position it arrived with is the one it wore THERE — and the order-in that moved it onto
            // its parent's frame fired before we ever subscribed to its notifications, so no geometry
            // event will ever correct it: clicking a background window's tab brings that window to the
            // front while the minted tab still sits at the other window's cascade position, a frame every
            // geometry rule below then reasons from.
            effects.append(.queryWindowServerState(wids: [wid] + members))
            // ...and give it the standing to KEEP that. A mint arrives with no focus history at all, and
            // `normalizeGroupVisibility` re-elects by recency on the very next pass — handing the group
            // straight back to a background tab that does have some, whose missing thumbnail then draws
            // as an app icon. Naming it representative without this is undone before anything is shown.
            // Structural: the window did not change, only which wid stands for it. A window attention
            // admitted already has that history (see `promotedTab`).
            if newlyTracked {
                effects.append(contentsOf: applyFocusAndBump(&state, wid: wid, at: state.now,
                    .structuralRepair))
            }
            if let gid = state.groups.groupId(of: wid), let all = state.groups.membersByGroup[gid] {
                showAsGroupRepresentative(&state, repWid: wid, memberWids: all, into: &effects)
            }
        }
    }

    /// **A superseded mint is a tab of the window it was superseded in**, so it joins that window's group when
    /// it is finally discovered, usually adopted as a background tab. Nothing else would link it: it arrives
    /// with no token, and the AX title read finds its title already accounted for by the retired wid it
    /// replaced, which carries the same title and stays a member
    /// (`testSupersededMintJoinsItsGroupWhenAdoptedAfterANewTab`,
    /// `testSupersededMintJoinsItsGroupWhenAdoptedAfterAnotherMintedSwitch`).
    /// The group is found through the members the window had at the supersede, not through the successor,
    /// which may since have closed (`testSupersededMintStillJoinsItsWindowAfterItsSuccessorCloses`) or left
    /// for another window (`testSupersededMintDoesNotFollowItsSuccessorIntoAnotherWindow`). The entry is
    /// spent on the mint's first landing, and joins only while every fact still agrees:
    /// - the mint lands as a background tab (adopted as one, or Space-less, ordered out and not fullscreen),
    ///   not on screen in its own right: the supersede is paired by time, so its successor can be a separate
    ///   window of the same app (`testSupersededMintThatLandsOnScreenDoesNotJoinItsSuccessorsGroup`). A
    ///   fullscreen mint that is not adopted is left to geometry, which groups same-size Space-less tabs;
    /// - its own landing put it in no group: `formGroup` is exact-set, so joining would move it out of one;
    /// - a peer of the same app is still in a group;
    /// - the landing consumes untracked state, so `discoveryLanded`'s `reconcile` and re-render run after it.
    private static func joinPeersGroupAfterSupersededMint(_ state: inout TrackedWindowState, wid: CGWindowID, pid: pid_t,
                                                          consumesUntrackedState: Bool, adoptedAsInactiveTab: Bool,
                                                          into effects: inout [ReducerEffect]) {
        if let peers = state.carried.pendingGroupMembership.removeValue(forKey: wid), consumesUntrackedState,
           let landed = state.window(wid),
           adoptedAsInactiveTab || (landed.spaceIds.isEmpty && !landed.isOrderedIn && !landed.isFullscreen),
           state.groups.groupId(of: wid) == nil,
           let peer = peers.first(where: { state.window($0)?.pid == pid && state.groups.groupId(of: $0) != nil }),
           let gid = state.groups.groupId(of: peer),
           let members = state.groups.membersByGroup[gid], let rep = state.groups.representativeByGroup[gid] {
            let formed = state.formGroup(members + [wid], representative: rep, reason: "supersededMint")
            effects.append(contentsOf: formed.logs.map { .log($0) })
        }
    }

    /// **A tab that was just CREATED takes over its group.** Which member a group draws is decided by
    /// focus recency, and a brand-new tab has none, so without this the group keeps drawing the tab the
    /// new one displaced — while the newcomer holds the Space, which the replay harness flags outright
    /// ("holds a GENUINE Space yet is claimed as a tab"). This is a structural repair and not a claim
    /// about the user: the group's active member changed, and this only records which one it is.
    ///
    /// BEFORE `reconcile`, which elects the representative: after it, the election has already run on the
    /// old recency and the pass is no longer a fixed point.
    private static func frontJustCreatedTab(_ state: inout TrackedWindowState, wid: CGWindowID, into effects: inout [ReducerEffect]) {
        guard let gid = state.groups.groupId(of: wid), state.window(wid)?.spaceIds.isEmpty == false else { return }
        effects.append(contentsOf: applyFocusAndBump(&state, wid: wid, at: state.now, .structuralRepair))
        // Hand it the outgoing tab's pixels in the same pass, or the tile draws the app icon for a beat
        // while its own capture lands — the flash `checkNoIconFlash` exists to catch.
        if let members = state.groups.membersByGroup[gid] {
            showAsGroupRepresentative(&state, repWid: wid, memberWids: members, into: &effects)
        }
    }

    /// The apply-side of `Applications.refreshWindowTitleAndTabs` (the shell already wrote title/main and
    /// reports whether they changed): the tab reconcile and the re-render decision. Minimized is NOT here —
    /// it comes from the WindowServer query, which cannot be blocked by the window's own app.
    private static func titleAndTabsRead(_ state: inout TrackedWindowState, wid: CGWindowID,
                                         tabGroup: TabGroupObservation, reconcileTabs: Bool,
                                         changedSoFar: Bool) -> [ReducerEffect] {
        guard state.window(wid) != nil else { return [] }
        var effects = [ReducerEffect]()
        var changed = changedSoFar
        // only when the caller actually read tabs — an order-out skips the kAXChildren read, so its nil says
        // nothing about the window's tab group
        var tabCountMoved = false
        if reconcileTabs { tabCountMoved = recordTabObservation(&state, wid: wid, observation: tabGroup) }
        let tabTitles = tabGroup.titles
        let tabGroupToken = tabGroup.token
        if reconcileTabs, tabTitles != nil || state.groups.siblingWids(of: wid) != nil {
            let r = updateTabState(&state, activeWid: wid, siblingTitles: tabTitles, tabGroupToken: tabGroupToken)
            effects.append(contentsOf: r.effects)
            // ...or the COUNT moved, even when nothing else did. The count is a fact only this read supplies
            // and only geometry consumes (`TabGroupResolver.tabCountAccountsForEveryMember`), and it lands
            // AFTER the events that last ran geometry: measured on a Merge All Windows (live
            // 2026-07-30), the tabs' three 1326s reconciled at 19:40:50.477 while `tabCount` was still 0, and
            // the read that set it to 4 landed at 19:40:50.488 — eleven milliseconds too late, with nothing
            // left to re-ask. `updateTabState` reports `changed: false` there (it matched nobody: same title,
            // four different positions), so the group never formed for as long as the window lived.
            if r.changed || tabCountMoved {
                changed = true
                // Membership moved, so the DERIVED per-member facts must be re-derived — above all the
                // fullscreen mirror, which is copied from each group's active tab: a tab that moved into another
                // group takes that group's flag, and one left in no group has its own re-read. Without it the
                // state is not a reconcile fixed point (`testTitleReadThatChangesMembershipLeavesAFixedPoint`).
                effects.append(contentsOf: reconcile(&state))
            }
        }
        // EVERY completed standalone answer arms the confirmation, not just the first one to follow a group
        // answer. An inactive tab reads standalone permanently (only the selected tab exposes a bar at all),
        // so a tab that was displaced and only then dragged out has already been recorded standalone by the
        // read that followed the displacement, and gating on that edge dropped the read that reported the
        // real tear-out: live on 2026-09-17, Finder kept all three windows in one group and the escaped one
        // never got its tile (`testStandaloneAnswerSplitsEvenWhenTheWindowWasAlreadyRecordedStandalone`).
        // `standaloneSplitSibling` is the gate instead, and an inactive tab
        // does not pass it: it is ordered OUT.
        if reconcileTabs, tabGroup == .standalone, state.groups.groupId(of: wid) != nil {
            let siblingWid = standaloneSplitSibling(state, wid: wid)
            effects.append(.log("standalone #\(wid) peer=\(siblingWid.map { "#\($0)" } ?? "none") "
                + "members=[\(standaloneSplitFacts(state, wid: wid))]"))
            if let siblingWid {
                effects.append(.scheduleStandaloneTabCheck(wid: wid, siblingWid: siblingWid, attempt: 0))
            }
        }
        if changed { effects.append(.refreshUi(wids: [wid], onlyWhileSwitcherOpen: true)) }
        return effects
    }

    /// The physical facts each member of the group carries, for the line above. "No peer" and "a peer, and
    /// the frames still matched" are different findings and a capture cannot otherwise tell them apart.
    private static func standaloneSplitFacts(_ state: TrackedWindowState, wid: CGWindowID) -> String {
        (state.groups.siblingWids(of: wid) ?? []).sorted().map { member -> String in
            guard let w = state.window(member) else { return "#\(member)gone" }
            let spaces = w.spaceMembershipObservation.spaceIds.map { "\($0)" } ?? "nil"
            return "#\(member)\(w.isOrderedIn ? "in" : "out")\(w.spaceIsBorrowed ? "borrowed" : "")sp\(spaces)"
        }.joined(separator: " ")
    }

    /// Physical presence is read off `spaceMembershipObservation`, and NOT off `spaceIsBorrowed`. The
    /// observation is CGS's own answer for this wid and nothing else writes it; `spaceIsBorrowed` is our
    /// annotation, and every pass that keeps a group coherent re-applies it to the members
    /// (`inferTabGroupsByGeometry`, `normalizeGroupVisibility`, `updateTabState`, `applyWindowSpaces`). So a
    /// window that has just escaped a group still wears the flag while CGS places it on a Space in its own
    /// right: measured 2026-09-17, a torn-out Finder window read `in borrowed sp[1]` and the split declined itself on its own group's
    /// bookkeeping. An inactive tab is still excluded, by the two facts that are really its own: it is
    /// ordered OUT, and CGS places it on no Space at all.
    private static func standaloneSplitSibling(_ state: TrackedWindowState, wid: CGWindowID) -> CGWindowID? {
        guard let window = state.window(wid), window.isOrderedIn,
              let spaces = window.spaceMembershipObservation.spaceIds, !spaces.isEmpty,
              let siblings = state.groups.siblingWids(of: wid) else { return nil }
        return siblings.sorted().first { siblingWid in
            guard siblingWid != wid, let sibling = state.window(siblingWid), sibling.isOrderedIn,
                  let siblingSpaces = sibling.spaceMembershipObservation.spaceIds else { return false }
            return siblingSpaces.contains { spaces.contains($0) }
        }
    }

    /// 4 re-reads at `recheckInterval` (0.4s): longer than any window animation measured.
    static let transparentRereadLimit = 4

    /// A batched WS state query landed (the apply-side of `Applications.updateWindowStatesViaWindowServer`):
    /// write the WindowServer-owned facts (geometry, GENUINE fullscreen — so the mirror marker clears), then
    /// regroup — a window entering/leaving fullscreen forms or dissolves a fullscreen tab group. Re-capture
    /// only on-screen windows: a window that just ordered out can't be screenshotted (a capture grabs a
    /// torn-down/blank "skeleton"), so keep its last on-screen frame and just refresh the layout.
    private static func windowServerStateRead(_ state: inout TrackedWindowState, _ snapshots: [WsWindowSnapshot]) -> [ReducerEffect] {
        var changedAny = false
        var toCapture = [CGWindowID]()
        var focusRepairs = [ReducerEffect]()
        // Returned whether or not anything changed: a window still transparent on its re-read changed nothing.
        var rereads = [CGWindowID]()
        for snap in snapshots {
            guard let i = state.windowIndex(snap.wid) else { continue }
            // **Refuse only the stale PAIR, not every `false`.** On a Dock restore the WindowServer's bits
            // settle when the animation ends (~644ms, measured), later than the 815 that already put the
            // window back on screen: the snapshot then says minimized AND off-screen together, both stale.
            // The minimized write below already refuses its half; believing the other half undid the
            // order-in, and since `PhantomWindowDetector` reads this bit that did not merely delay a tab
            // decision, it flagged the restored window phantom and hid it
            // (`testAStaleMinimizedSnapshotAfterADockRestoreKeepsTheOnScreenBit`).
            //
            // Narrow on purpose. A plain `isVisible: false` with no minimized claim is the query doing the
            // job only it can do — correcting a window whose order-OUT we never saw — and that must still
            // land (`testTheWindowServerQueryResyncsTheOnScreenBit`).
            let staleRestorePair = !snap.isVisible && snap.isMinimized
                && !state.carried.offScreen.contains(snap.wid)
            // A mirrored flag confirmed by the answer still changes: it becomes genuine, which grouping reads.
            var changed = state.windows[i].position != snap.position || state.windows[i].size != snap.size
                || state.windows[i].isFullscreen != snap.isFullscreen || state.windows[i].isFullscreenMirrored
                || (state.windows[i].isOrderedIn != snap.isVisible && !staleRestorePair)
            state.windows[i].position = snap.position
            state.windows[i].size = snap.size
            state.windows[i].isFullscreen = snap.isFullscreen
            state.windows[i].isFullscreenMirrored = false
            let wasPhantom = state.isPhantom(state.windows[i])
            // The ordered-in bit, straight from the same snapshot. Tab-grouping reads it to refuse folding a
            // window the WindowServer still shows on screen (see `TrackedWindow.isOrderedIn`); it is not a
            // visibility decision of ours, so it is written from the snapshot except for the stale
            // minimized+off-screen pair above.
            if !staleRestorePair { state.windows[i].isOrderedIn = snap.isVisible }
            // Alpha, from the same snapshot and for the same reason: it is a fact the WindowServer reports,
            // not a decision of ours, and `PhantomWindowDetector` needs it stated rather than inferred.
            if state.windows[i].alpha != snap.alpha {
                state.windows[i].alpha = snap.alpha
                changed = true
            }
            // On screen and fully transparent is how a window looks for the length of an animation: Finder
            // fades the window a tab is dragged out of, and no event reports the fade ending. Read once, the
            // value stayed, and the torn-out window was hidden as a phantom (macOS 27.0.1, 2026-10-05). An
            // invisible reminder window stays transparent, so the re-reads are bounded.
            if snap.isVisible, snap.alpha == 0 {
                let done = state.carried.transparentRereads[snap.wid, default: 0]
                if done < transparentRereadLimit {
                    state.carried.transparentRereads[snap.wid] = done + 1
                    rereads.append(snap.wid)
                }
            } else {
                state.carried.transparentRereads[snap.wid] = nil
            }
            // Both writes above feed the phantom verdict, so the derived flag can flip here — and a flip with
            // no placeholder effect leaves a stale placeholder beside the window, or the app with no tile.
            if state.isPhantom(state.windows[i]) != wasPhantom, !state.windows[i].isWindowlessApp {
                let pid = state.windows[i].pid
                if wasPhantom {
                    focusRepairs.append(.removeWindowlessPlaceholder(pid: pid))
                } else if !appHasRealWindow(state, pid: pid) {
                    focusRepairs.append(.addWindowlessPlaceholder(pid: pid))
                }
                changed = true
            }
            // Minimized comes from this query, not from an AX read into the window's own app.
            // The bit is prompt on the way IN (~35ms) but LATE on the way OUT — on a Dock restore it only
            // clears when the animation ends, ~644ms after the order-in that already put the window back on
            // screen. So a `true` is believed only while the WindowServer still says the window is off
            // screen; once it has come back, `movedResizedOrOrderedIn` has already ruled and this query is
            // reporting the state it is replacing. A `false` is always believed — that direction is never
            // stale, so no un-minimize can be missed here.
            if state.windows[i].isMinimized != snap.isMinimized,
               !snap.isMinimized || state.carried.offScreen.contains(snap.wid) {
                state.windows[i].isMinimized = snap.isMinimized
                changed = true
                if snap.isMinimized {
                    focusRepairs += refrontAfterFocusedWindowBecomesUnavailable(&state, wid: snap.wid)
                }
            }
            if changed {
                changedAny = true
                if snap.isVisible { toCapture.append(snap.wid) }
            }
        }
        let later: [ReducerEffect] = rereads.isEmpty ? [] : [.queryWindowServerStateLater(wids: rereads)]
        guard changedAny else { return later }
        var effects = focusRepairs + reconcile(&state) + later
        effects.append(.refreshUi(wids: toCapture, onlyWhileSwitcherOpen: true))
        return effects
    }

    /// The off-main Spaces re-query landed (the apply-side of `Applications.syncSpacesState`): backfill the
    /// Space membership from every completed scoped answer, then regroup if anything moved.
    ///
    /// Windows outside `queried` are skipped unless the all-Space enumeration positively names them. A wid
    /// inside `queried` but outside `answered` is skipped too: the direct query failed, which is not the same
    /// fact as a completed `[]`. Flattening either silence into empty asserted the strong phantom signal about
    /// a window for which CGS had supplied no answer.
    ///
    /// UNLESS the map places it anyway, in which case we hold an answer and it would be daft to drop it. The
    /// map is NOT built from `queried`: `Spaces.query` enumerates every Space and takes whatever windows CGS
    /// lists (the same call the summon's discovery sweep reads), so a window appended mid-flight usually IS in
    /// it, and it is the fresher fact — a discovery whose own per-window query came back empty leaves the
    /// window on `Window.init`'s current-Space GUESS, which is wrong the moment the window is on another
    /// Space. Only SILENCE is ambiguous; an answer is an answer whoever it was asked for.
    private static func spacesSynced(_ state: inout TrackedWindowState, windowToSpaces: [CGWindowID: [UInt64]],
                                     queried: Set<CGWindowID>, answered: Set<CGWindowID>,
                                     placedByWindowServer: Set<CGWindowID>,
                                     topologyChanged: Bool) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        var changed = topologyChanged
        for w in state.windows {
            guard let wid = w.wid else { continue }
            let ids = windowToSpaces[wid]
            let scopedAnswer = queried.contains(wid) && answered.contains(wid)
            let positiveEnumeration = ids?.isEmpty == false
            guard scopedAnswer || positiveEnumeration else { continue }
            // Two OS reads disagree: CGS named no Space for this wid, the WindowServer says it is on one.
            // An empty CGS answer is also what a wid it has never heard of returns, so on its own it cannot
            // carry the weight the strong phantom signal puts on it. Keep the last membership CGS itself
            // reported — stale at worst, and the window stays reachable instead of disappearing with no way
            // back. The wids the WindowServer does NOT know fall through and are wiped;
            // those are the corpses, and `discardDeadPhantomWindows` removes them outright.
            if ids?.isEmpty == true, placedByWindowServer.contains(wid) {
                effects.append(.log("spacesSync keepPlaced #\(wid) sp\(w.spaceIds) (WindowServer places it, CGS named none)"))
                continue
            }
            guard let ids else { continue }
            let r = state.applyWindowSpaces(wid, spaceIds: ids)
            effects.append(.updateScreenId(wid))
            if r.unphantomedRealWindow { effects.append(.removeWindowlessPlaceholder(pid: w.pid)) }
            if r.changed { changed = true }
        }
        guard changed else { return effects }
        effects.append(contentsOf: reconcile(&state))
        effects.append(.refreshUi(wids: [], onlyWhileSwitcherOpen: true))
        return effects
    }

    /// The phantom-detection pass (the apply-side of `Applications.refreshWindowsViaWindowServer`): the CGS verdict
    /// per window via the kernel, latched; re-render only windows whose DERIVED phantom actually flipped
    /// (a verdict absorbed by the hold / group-member exemptions doesn't re-render anything).
    private static func cgsWindowListsRead(_ state: inout TrackedWindowState, visible: Set<CGWindowID>,
                                           all: Set<CGWindowID>, queried: Set<CGWindowID>) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        var changed = [CGWindowID]()
        for i in state.windows.indices {
            guard let wid = state.windows[i].wid, wid != CGWindowID(bitPattern: -1),
                  queried.contains(wid) || all.contains(wid) else { continue }
            // No focus exemption: CGS keeps a reopened Electron window tagged invisible for seconds after it
            // is on screen and focused, and the ordered-in bit resolves that case on a fact instead of
            // on "but the user is looking at it".
            let verdict = PhantomWindowDetector.cgsVerdict(state.windowState(state.windows[i]),
                state.appState(state.windows[i].pid),
                inVisibleList: visible.contains(wid),
                inAllList: all.contains(wid),
                isOrderedIn: state.windows[i].isOrderedIn,
                alpha: state.windows[i].alpha,
                visibleSpaceIds: state.visibleSpaces)
            let before = state.isPhantom(state.windows[i])
            state.windows[i].cgsPhantomLatch = verdict
            if state.isPhantom(state.windows[i]) != before {
                effects.append(.log("PhantomDetect flip \(state.windows[i].id) isPhantom=\(state.isPhantom(state.windows[i])) (inVisible=\(visible.contains(wid)) inAll=\(all.contains(wid)) isMinimized=\(state.windows[i].isMinimized) isTabbed=\(state.isTabbed(state.windows[i])) spaceIds=\(state.windows[i].spaceIds))"))
                // Un-phantoming here must drop the app's windowless placeholder, exactly as the Space paths
                // do (`applySpaceMembershipDelta` / `applyWindowSpaces`): the placeholder is added while the
                // app's only window looks phantom, and CGS-list detection is the path that clears Slack's
                // verdict — without this the app would keep BOTH a real tile and a windowless one, permanently.
                if before, !state.windows[i].isWindowlessApp {
                    effects.append(.removeWindowlessPlaceholder(pid: state.windows[i].pid))
                }
                // ...and the OPPOSITE edge: an app whose last real window turns phantom needs its placeholder
                // NOW. The shell's per-app sweep runs in the same block but BEFORE these verdicts are applied,
                // so it judges "does this app still have a real window?" against the previous latch, and the
                // app would have no tile whatsoever until the NEXT sweep (closing Slack's window would show three
                // different switchers in three consecutive summons: open window / nothing at all / closed-app icon).
                if !before, !state.windows[i].isWindowlessApp, !appHasRealWindow(state, pid: state.windows[i].pid) {
                    effects.append(.addWindowlessPlaceholder(pid: state.windows[i].pid))
                }
                changed.append(wid)
            }
        }
        if !changed.isEmpty {
            effects.append(.refreshUi(wids: changed, onlyWhileSwitcherOpen: false))
        }
        return effects
    }

    /// Whether the app still has a real window to show — the predicate
    /// `Application.addWindowlessWindowIfNeeded` re-checks in the shell, so the two agree on when an app is
    /// "windowless": every non-phantom window counts, including a minimized one and a hidden background tab.
    private static func appHasRealWindow(_ state: TrackedWindowState, pid: pid_t) -> Bool {
        state.windows.contains { $0.pid == pid && !$0.isWindowlessApp && !state.isPhantom($0) }
    }

    // MARK: - timer checks

    /// Re-check whether to release a held tab (`TabGroupResolver.shouldReleaseHold` owns the decision; the
    /// shell owns the 0.4s timer). Discovery latency is unbounded (a busy machine can take seconds to size the
    /// new window), so the hold is re-checked rather than given a fixed delay: it lasts as long as a discovery is
    /// actually pending, up to the `holdReleaseMaxAttempts` backstop.
    private static func holdReleaseCheck(_ state: inout TrackedWindowState, wid: CGWindowID, attempt: Int) -> [ReducerEffect] {
        guard state.held.contains(wid) else { return [] }
        guard let window = state.window(wid) else {
            state.held.remove(wid)
            return []
        }
        let sameApp = state.windows.filter { $0.pid == window.pid && $0.wid != nil }
        guard TabGroupResolver.shouldReleaseHold(isTabbed: state.isTabbed(window),
                hasPresentableReplacement: TabGroupResolver.hasPresentableReplacement(
                    for: state.tabWindow(window), among: sameApp.map { state.tabWindow($0) }),
                attemptsExhausted: attempt >= holdReleaseMaxAttempts) else {
            return [.scheduleHoldReleaseCheck(wid: wid, attempt: attempt + 1)]
        }
        state.held.remove(wid)
        // Claimed by the incoming tab ⇒ already a hidden background tab, nothing to redraw.
        guard !state.isTabbed(window) else { return [] }
        return [.refreshUi(wids: [wid], onlyWhileSwitcherOpen: true)]
    }

    /// A group member that joined a Space is optimistically its group's new active tab (see
    /// `spaceMembershipChanged`); this confirms or refutes the drag-out alternative once the joiner's frame
    /// settles — the kernel decides (`dragOutVerdict`), the shell owns the timer. Undecided (frame not yet
    /// known — a new window is 0×0 for a beat — or the same frame inside the pairing window) ⇒ re-check, up
    /// to a small cap; on the cap the switch interpretation stands (safe: a real drag-out's next frames keep
    /// diverging and the user sees a correct tile either way once its own window shows).
    private static func dragOutCheck(_ state: inout TrackedWindowState, wid: CGWindowID, previousRepWid: CGWindowID,
                                     attempt: Int) -> [ReducerEffect] {
        guard let window = state.window(wid), let prevRep = state.window(previousRepWid),
              let gid = state.groups.groupId(of: wid), state.groups.groupId(of: previousRepWid) == gid else { return [] }
        // Attempt 0 already fires `recheckInterval` (0.4s) after the join, and each retry adds another — so
        // from the FIRST retry we are past `recentPairingWindow` (0.5s) and the absence of a paired leave has
        // stopped meaning "still in flight" and started meaning "there isn't one". Attempt 0 itself lands
        // just inside that window, so it must not conclude from silence.
        switch TabGroupResolver.dragOutVerdict(joiner: state.tabWindow(window),
                                               previousRepresentative: state.tabWindow(prevRep),
                                               groupMembers: Set(state.groups.membersByGroup[gid] ?? []),
                                               pairingWindowElapsed: attempt > 0) {
        case .some(true):
            var effects: [ReducerEffect] = [.log("dragOut confirmed #\(wid) left the group of #\(previousRepWid)")]
            effects.append(contentsOf: state.removeFromGroup(wid, reason: "dragOut").map { .log($0) })
            effects.append(.refreshUi(wids: [wid, previousRepWid], onlyWhileSwitcherOpen: true))
            return effects
        case .some(false):
            return []  // same frame ⇒ a tab switch, as assumed
        case .none:
            return attempt < dragOutMaxAttempts ? [.scheduleDragOutCheck(wid: wid, previousRepWid: previousRepWid, attempt: attempt + 1)] : []
        }
    }

    /// A completed `standalone` AX answer is still not enough to dissolve a group: live tab switches expose
    /// that answer transiently. A real active-tab tear-out supplies two independent physical facts after it
    /// settles, though: the escaped window and the remaining group's active window are both ordered in on
    /// the same directly-observed Space, at different frames. Re-query WindowServer across a timer boundary,
    /// then act only if the AX answer and both physical facts still agree.
    private static func standaloneTabCheck(_ state: inout TrackedWindowState, wid: CGWindowID,
                                           siblingWid: CGWindowID, attempt: Int) -> [ReducerEffect] {
        guard let window = state.window(wid), let sibling = state.window(siblingWid),
              let gid = state.groups.groupId(of: wid), state.groups.groupId(of: siblingWid) == gid,
              window.tabGroupObservation == .standalone else { return [] }
        if attempt == 0 {
            return [.queryWindowServerState(wids: [wid, siblingWid]),
                    .scheduleStandaloneTabCheck(wid: wid, siblingWid: siblingWid, attempt: 1)]
        }
        guard window.isOrderedIn, sibling.isOrderedIn,
              let spaces = window.spaceMembershipObservation.spaceIds, !spaces.isEmpty,
              let siblingSpaces = sibling.spaceMembershipObservation.spaceIds,
              siblingSpaces.contains(where: { spaces.contains($0) }),
              !state.tabWindow(window).isFullscreen, !state.tabWindow(sibling).isFullscreen,
              let size = window.size, let position = window.position,
              let siblingSize = sibling.size, let siblingPosition = sibling.position else { return [] }
        guard size != siblingSize || position != siblingPosition else { return [] }
        var effects: [ReducerEffect] = [.log("standalone split confirmed #\(wid) from group peer #\(siblingWid)")]
        effects.append(contentsOf: state.removeFromGroup(wid, reason: "standaloneSplit").map { .log($0) })
        if let i = state.windowIndex(wid) { state.windows[i].tabCount = 0 }
        effects.append(contentsOf: reconcile(&state))
        effects.append(.refreshUi(wids: [wid, siblingWid], onlyWhileSwitcherOpen: true))
        return effects
    }

    // MARK: - reconcile

    /// Re-derive the tab state AX can't keep live, in order:
    /// 1. `inferTabGroupsByGeometry` — link siblings AX can't name (a tab switch; anything fullscreen).
    /// 2. `normalizeGroupVisibility` — each group shows exactly ONE tile, and members that left are unlinked.
    /// 3. `mirrorActiveTabStateToInactiveTabs` — push the visible tab's fullscreen/minimized onto its tabs, and
    ///    ask the WindowServer about a window left in no group still wearing a copied fullscreen flag.
    /// All three read only geometry/Space/fullscreen facts that change on WindowServer events, so this runs
    /// from those reactive handlers — NOT from the synchronous show path, where mutating the model mid-render
    /// reorders tiles (UI jump). By the time the switcher opens the model is already grouped. Cheap and
    /// idempotent: each step no-ops when there's nothing to do.
    /// `newlyDiscovered`: the wid this pass just discovered, if any — the only reliable way to know which
    /// same-frame member is the brand-new active tab (see `TabGroupResolver.geometryGroups`).
    static func reconcile(_ state: inout TrackedWindowState, newlyDiscovered: CGWindowID? = nil) -> [ReducerEffect] {
        var effects = [ReducerEffect]()
        inferTabGroupsByGeometry(&state, newlyDiscovered: newlyDiscovered, into: &effects)
        normalizeGroupVisibility(&state, into: &effects)
        effects += mirrorActiveTabStateToInactiveTabs(&state)
        return effects
    }

    /// Link tab siblings AX can't reconcile in time, from geometry. AX tab titles are read by
    /// `updateTabState`. A tab switch arrives as Space-membership events, which do queue an AX tab read for
    /// the app's on-screen windows (`reconcileTabsForAppEffects`), but that read lands asynchronously and never
    /// helps a fullscreen window (it exposes no readable AXTabGroup). Until then the newly-backgrounded tab is
    /// Space-less (CGS lists no background tab on any Space) with a stale `isTabbed`, the phantom rule hides
    /// it, and it reappears only when a read lands: the "pop-in". So geometry links already-tracked siblings
    /// in the meantime.
    ///
    /// The grouping decision (which windows form a group, by app + size + Space-less-ness) is the pure
    /// `TabGroupResolver.geometryGroups`; geometry itself discovers nothing (background tabs are adopted by
    /// `discoverInactiveTabs`): here we link windows already tracked, set the visible tab as the group's active one,
    /// and backfill each background tab's Space from it — handing off to the normal machinery (the
    /// `isTabbed` phantom exemption, "show every tab").
    private static func inferTabGroupsByGeometry(_ state: inout TrackedWindowState, newlyDiscovered: CGWindowID?,
                                                 into effects: inout [ReducerEffect]) {
        let candidates = state.windows.filter { !$0.isWindowlessApp && !$0.isMinimized && $0.wid != nil && $0.size != nil }
        guard candidates.count > 1 else { return }
        let candidateWids = Set(candidates.compactMap { $0.wid })
        for group in TabGroupResolver.geometryGroups(candidates.map { state.tabWindow($0) }, newlyDiscovered: newlyDiscovered) {
            guard candidateWids.contains(group.visibleWid) else { continue }
            // **Geometry may not take a member away from a group that already has its own visible tab.**
            // Position is the only fact separating two same-size windows, and it is not always that window's
            // own: a capture measured a background tab of one Finder window reporting the ORIGIN of the other
            // — not a stale frame of its own, a frame that was never its. Geometry then put it in the wrong
            // partition, and the membership union pulled its whole group across: six windows in one group
            // under a representative declaring three tabs, five of them undrawn
            // (`testGeometryDoesNotAnnexAnotherWindowsGroupThroughOneClaimedTab`).
            //
            // A window whose established group still has an on-screen representative is spoken for by
            // evidence geometry does not have — the AX tab titles of that representative's own AXTabGroup —
            // so a frame is not enough to move it. Ungrouped members, and members of the representative's
            // own group, are untouched: that is every case geometry legitimately decides.
            let background = group.backgroundWids.filter { wid in
                guard candidateWids.contains(wid) else { return false }
                guard let existing = state.groups.groupId(of: wid),
                      existing != state.groups.groupId(of: group.visibleWid),
                      let rep = state.groups.representativeByGroup[existing], rep != wid,
                      let repWindow = state.window(rep), !repWindow.spaceIds.isEmpty else { return true }
                return false
            }
            guard !background.isEmpty else { continue }
            // Geometry's view is PARTIAL: its candidates exclude minimized / size-less windows, so a member
            // it can't see is NOT evidence of departure (absence of a signal, not a signal of absence —
            // unlike the AX-titles path, whose kept-rule accounts for every member). Union the geometry
            // group with the existing memberships of its members, so re-linking a subset never drops the
            // unseen rest of the group. A link to a window shown at another frame is not followed
            // (`TabGroupResolver.isShownElsewhere`).
            var wids = [group.visibleWid] + background
            let visibleTab = state.window(group.visibleWid).map { state.tabWindow($0) }
            for w in wids {
                for m in state.groups.siblingWids(of: w) ?? [] where !wids.contains(m) {
                    if let visibleTab, let member = state.window(m),
                       TabGroupResolver.isShownElsewhere(state.tabWindow(member), than: visibleTab) { continue }
                    wids.append(m)
                }
            }
            let formed = state.formGroup(wids, representative: group.visibleWid, reason: "geometry",
                                         countOnly: group.confirmedByTabCountOnly)
            effects.append(contentsOf: formed.logs.map { .log($0) })
            // The tab the user just SWITCHED TO is the member geometry elected as visible from the
            // `newlyDiscovered` signal. A fullscreen window's switch to a REUSED background wid can reach
            // physical discovery with no promotion attached (the wid was untracked when it joined the Space,
            // so the `joinedSpace` bump and `pendingFocusPromotion` never armed for it), and `.track` lands it
            // at the BACK of the MRU. Left un-bumped, `normalizeGroupVisibility`'s
            // focus-order representative pick keeps a still-tracked sibling that was focused more recently
            // (the outgoing tab, or a background tab) as the tile, so the switcher shows the WRONG tab until
            // that stale sibling is ordered out on the next close ("switched to Movies, opened the switcher,
            // it didn't update; reopening fixed it"). Bump it here, at discovery, exactly as
            // `groupRepresentative`'s contract assumes ("the new tab is bumped at discovery"). Idempotent:
            // if the AX attention answer already fronted it, `noteFocus` no-ops.
            if group.visibleWid == newlyDiscovered {
                effects.append(.log("bumpElectedVisible #\(group.visibleWid) (newlyDiscovered took over group)"))
                effects += applyFocusAndBump(&state, wid: group.visibleWid, at: state.now, .structuralRepair)
            }
            guard let visible = state.window(group.visibleWid) else { continue }
            for wid in background {
                guard let i = state.windowIndex(wid) else { continue }
                state.windows[i].borrowSpaces(of: visible)
            }
            effects.append(.log("geometryGroup \(state.apps[visible.pid]?.state.localizedName ?? "?") visible#\(group.visibleWid) sp\(visible.spaceIds) background=\(background)"))
        }
    }

    /// Enforce the invariant that a tab group shows EXACTLY ONE tile — its current active tab — and drop
    /// members that have left it. As tabs are created/switched there is an async gap between the old active
    /// backgrounding (1326 → Space-less → phantom → hidden) and the new active being discovered, in which a
    /// group can momentarily have ZERO visible members (the app-icon placeholder pops in) or TWO. Both flash
    /// the group's tile. So per group: keep one representative visible, hide the rest, unlink the departed.
    /// Iterates the registry's groups directly — a standalone window (in no group) is never affected.
    /// (Sorted by gid for replay determinism; groups are disjoint, so order carries no semantics.)
    private static func normalizeGroupVisibility(_ state: inout TrackedWindowState, into effects: inout [ReducerEffect]) {
        // iterate a snapshot: the registry mutates (shrink/dissolve) as departed members are removed
        for (_, wids) in state.groups.membersByGroup.sorted(by: { $0.key < $1.key }) {
            let members = wids.compactMap { state.window($0) }
            guard members.count > 1 else { continue }
            // Which member this group shows — the kernel decides. Members share one registry entry, so their
            // links agree and the kernel returns non-nil; the unwrap is for the Optional return.
            guard let repWid = TabGroupResolver.groupRepresentative(members.map { state.tabWindow($0) }),
                  let rep = members.first(where: { $0.wid == repWid }) else { continue }
            // Members that LEFT the group (a tab dragged out of a FULLSCREEN window onto its own new
            // fullscreen Space, still carrying the stale membership). Decided by the kernel — see
            // `membersThatLeftGroup` for why this is fullscreen-only. Removing them shows them as the
            // separate windows they are; without this the group hid every extracted window but one.
            let left = TabGroupResolver.membersThatLeftGroup(
                visible: state.tabWindow(rep), members: members.map { state.tabWindow($0) })
            for wid in left {
                effects.append(contentsOf: state.removeFromGroup(wid, reason: "leftFullscreenGroup").map { .log($0) })
            }
            let remaining = wids.filter { !left.contains($0) }
            effects.append(contentsOf: state.setGroupRepresentative(repWid, reason: "normalize").map { .log($0) })
            showAsGroupRepresentative(&state, repWid: repWid, memberWids: remaining, into: &effects)
            // Members linked by AX titles or the handover get the representative's Space too, marked borrowed
            // (`testClickingAnotherWindowWhileATabIsHeldKeepsItSeparate`). See TabGroupResolverSpecs.md
            // § "Every member of a group carries its Space".
            if let repSpaces = state.window(repWid)?.spaceIds, !repSpaces.isEmpty {
                for wid in remaining where wid != repWid {
                    guard let i = state.windowIndex(wid), state.windows[i].spaceIds.isEmpty else { continue }
                    state.windows[i].spaceIds = repSpaces
                    state.windows[i].spaceIndexes = repSpaces.compactMap { state.spaceIndexById[$0] }
                    state.windows[i].isOnAllSpaces = repSpaces.count > 1
                    state.windows[i].spaceIsBorrowed = true
                    effects.append(.updateScreenId(wid))
                }
            }
        }
    }

    /// Make the representative presentable as the tile its group shows (its `isTabbed` already derives to
    /// false from being the representative). Two facts that would blank the tile mid-transition are borrowed
    /// from its siblings (all tabs of one window, so the facts are interchangeable):
    /// - a Space, when it lost its own while backgrounding — else Space-based display (which Space number the
    ///   tile shows, screen attribution) is wrong for the discovery gap;
    /// - a thumbnail, when it's freshly active and its own capture hasn't landed — else the tile flashes the
    ///   app icon (`TileView` renders the icon exactly when `thumbnail == nil`). The pixels move in the shell
    ///   (`ReducerEffect.copyThumbnail`); the state only tracks that a thumbnail now exists.
    /// The CGS phantom latch is dropped: a verdict taken while this tab was mid-transition must not outlive
    /// the group (the derived group-member exemption covers it only while it stays grouped).
    /// `memberWids`: the group's current members, the only sources it borrows from.
    private static func showAsGroupRepresentative(_ state: inout TrackedWindowState, repWid: CGWindowID,
                                                  memberWids: [CGWindowID], into effects: inout [ReducerEffect]) {
        guard let ri = state.windowIndex(repWid) else { return }
        // Never borrow a Space that CONTRADICTS the representative's own history. Requiring a genuine source
        // would be too strict: every tab of a windowed window carries a borrowed Space, and a borrowed source on
        // the Space just left is right (`testRepresentativeBorrowsABorrowedSpaceItJustLeft`). What actually
        // distinguishes the bad case is staleness: a background tab kept the borrowed Space of the window's
        // PRE-fullscreen life, and when the fullscreen representative briefly went Space-less it borrowed that
        // back, landing
        // the group on a Space it had just left. `lastLeftSpaceId` says which Space that was, so a source
        // offering a different one is stale by definition (`testRepresentativeDoesNotBorrowASpaceItJustLeft`).
        if state.windows[ri].spaceIds.isEmpty,
           let src = memberWids.compactMap({ state.window($0) }).first(where: { m in
               !m.spaceIds.isEmpty
                   && (state.windows[ri].lastLeftSpaceId.map { m.spaceIds.contains($0) } ?? true)
           }),
           src.wid != repWid {
            state.windows[ri].borrowSpaces(of: src)
        }
        state.windows[ri].cgsPhantomLatch = false
        if !state.windows[ri].hasThumbnail,
           let src = memberWids.compactMap({ state.window($0) }).first(where: { $0.hasThumbnail }),
           let srcWid = src.wid {
            state.windows[ri].hasThumbnail = true
            effects.append(.copyThumbnail(from: srcWid, to: repWid))
        }
    }

    /// Inactive tabs share their parent window's frame, so an inactive tab is fullscreen/minimized exactly
    /// when its active sibling is. A background tab gets no WindowServer geometry event of its own (only the
    /// visible tab does) and its `isFullscreen` is never read from AX, so those flags would otherwise stay
    /// stale (a fullscreened window's inactive tabs kept showing as non-fullscreen). Mirror the active
    /// sibling onto every inactive tab — the same idea as the spaceIds propagation.
    /// The copy reaches only tabs, so a window left in no group still wearing a copied flag is asked about once:
    /// only the WindowServer knows whether it is fullscreen on its own. Its value is kept until an answer lands
    /// (one dropped by a newer event of the window is not asked again; that event's own query, if any, answers),
    /// because closing the active tab of a fullscreen window leaves a window that really is fullscreen
    /// (`testAWindowLeftInNoGroupWithAMirroredFullscreenFlagIsAskedOnce`).
    private static func mirrorActiveTabStateToInactiveTabs(_ state: inout TrackedWindowState) -> [ReducerEffect] {
        var ungroupedMirrored = Set<CGWindowID>()
        for i in state.windows.indices {
            guard state.isTabbed(state.windows[i]) else {
                if state.windows[i].isFullscreenMirrored, let wid = state.windows[i].wid,
                   state.groups.groupId(of: wid) == nil { ungroupedMirrored.insert(wid) }
                continue
            }
            guard let active = state.activeTabSibling(of: state.windows[i]) else { continue }
            // MARK the mirror: this is a display/filter fact, not OS evidence (see
            // `TrackedWindow.isFullscreenMirrored`).
            if state.windows[i].isFullscreen != active.isFullscreen {
                state.windows[i].isFullscreen = active.isFullscreen
                state.windows[i].isFullscreenMirrored = active.isFullscreen
            }
            state.windows[i].isMinimized = active.isMinimized
        }
        let unasked = ungroupedMirrored.subtracting(state.carried.fullscreenRechecksAsked)
        state.carried.fullscreenRechecksAsked = ungroupedMirrored
        return unasked.isEmpty ? [] : [.queryWindowServerState(wids: unasked.sorted())]
    }

    // MARK: - updateTabState

    /// Store the AXTabGroup's button count from a read, the half of it that is never in doubt (the per-tab
    /// TITLES are what an app can compose differently). Retiring it needs care for exactly the reason
    /// the nil-titles policy exists: an active tab reports NO AXTabGroup transiently while tabs are created
    /// or switched, so a nil read alone can't mean "no longer tabbed". A nil read of a window that is ALSO in
    /// no group can, though: the group is only ever dissolved by a positive signal, so by then the window
    /// really is standalone and the stale count must go, or it would keep the geometry gate open for a window
    /// whose tabs are gone.
    /// Returns whether the stored count actually MOVED — a fact geometry has never seen, and the only thing
    /// that can open its tab-count confirmation (`TabGroupResolver.tabCountAccountsForEveryMember`). Callers
    /// reconcile on it (see `titleAndTabsRead` for the merge that formed no group because of the 11ms gap),
    /// except a discovery landing that consumes no untracked state (WindowEventReducerDiscoverySpecs.md).
    @discardableResult
    private static func recordTabObservation(_ state: inout TrackedWindowState, wid: CGWindowID,
                                             observation: TabGroupObservation) -> Bool {
        guard let i = state.windowIndex(wid) else { return false }
        let before = state.windows[i].tabCount
        if observation != .unknown { state.windows[i].tabGroupObservation = observation }
        if let titles = observation.titles, titles.count > 1 {
            state.windows[i].tabCount = titles.count
        } else if observation == .standalone, state.groups.groupId(of: wid) == nil {
            state.windows[i].tabCount = 0
        }
        return state.windows[i].tabCount != before
    }

    /// Update tab state for a window and its siblings using AX-discovered tab titles.
    /// Resolves titles to WIDs (via `TabGroupResolver.matchSiblings`), propagates space info from active to
    /// inactive tabs, and clears stale state on windows no longer in the group.
    /// Returns whether any window's tab state or space changed, plus the effects (inactive-tab discovery,
    /// log lines).
    private static func updateTabState(_ state: inout TrackedWindowState, activeWid: CGWindowID,
                                       siblingTitles: [String]?, tabGroupToken: TabGroupToken?,
                                       activeIsNewlyDiscovered: Bool = false) -> (changed: Bool, effects: [ReducerEffect]) {
        var effects = [ReducerEffect]()
        var changed = false
        guard let titles = siblingTitles else {
            // The active tab reported no AXTabGroup. NEVER dissolve on that: a nil read is ALSO returned
            // transiently while tabs are being created or switched — an active Terminal tab mid-animation
            // exposes no AXTabGroup for a beat — and dissolving on it tears apart a live group: both tabs
            // flash as separate windows, and siblings un-tabbed with still-stale `spaceIds` can no longer be
            // matched as inactive tabs (indistinguishable from a genuine new same-title window, cf.
            // `testOnScreenWindowNeverClaimedAsTab`), so the group never reforms (the 2-tile flash and stuck
            // extra tiles of the 2026-07-14 capture). A group shrinks only on a POSITIVE signal — a window
            // removed (`removeFromGroup` on 804 / order-out) or a tear-out confirmed by `dragOutCheck` /
            // `standaloneTabCheck`. Any member that genuinely left is also dropped by the next read that DOES
            // return titles (`form` is exact-set).
            let siblings = state.groups.siblingWids(of: activeWid) ?? []
            effects.append(.log("updateState active#\(activeWid) nilTitles keptGroup siblings=\(siblings)"))
            return (changed, effects)
        }
        guard let active = state.window(activeWid) else { return (changed, effects) }
        let pid = active.pid
        // BEFORE the projection, so this read's own token is what the kernel compares against. Recorded on
        // every read that names a tab group, which is how membership accrues: each tab hands out the same
        // element as it becomes selected, so the group learns its members from the user simply using them.
        state.groups.recordToken(tabGroupToken, for: activeWid)
        let sameApp = state.windows.filter { $0.pid == pid && $0.wid != nil }
        let match = TabGroupResolver.matchSiblings(active: state.tabWindow(active), axTitles: titles,
            sameAppWindows: sameApp.map { state.tabWindow($0) }, activeIsNewlyDiscovered: activeIsNewlyDiscovered)
        // AX named two or more tabs and not ONE window could be matched to any of them. That says nothing
        // about this window having left its group; it says the titles aren't comparable to window titles at
        // all (an app composing the two differently, where even the prefix fallback misses), or that
        // every sibling is still untracked. Same rule as the nil-titles path above: a group shrinks only on a
        // POSITIVE signal. Without this the read DISSOLVED the group geometry had just formed, geometry
        // re-formed it on the next WindowServer event, and the pair churned between one tile and two for as
        // long as the window lived.
        let titlesNamedNothing = titles.count > 1 && match.matchedWids.isEmpty
        // Some AXTabGroup titles had no tracked window: these are INACTIVE tabs, whose window is in no per-Space CGS
        // list so normal discovery never finds them — that's why a tabbed window shows only its focused tab
        // until you click another. The inactive tab's accessibility element is still reachable, so discover
        // it from there.
        if !match.untrackedTitles.isEmpty {
            effects.append(.discoverInactiveTabs(pid: pid, untrackedTitles: match.untrackedTitles, requesterWid: activeWid,
                windowIdTabCount: BruteForceWindowMatch.windowIdTabCount(activeTitle: active.title, axTitles: titles)))
        }
        // A group of ONE is not a group. With nothing matched, this window's other tabs simply aren't tracked
        // yet (they're in `untrackedTitles`, being discovered right now), so a self-only membership states
        // nothing about any other window — yet a group membership is precisely what geometry reads as "this
        // is an AX-CONFIRMED tab cluster". Writing one handed that confirmation to whatever same-size window
        // geometry happened to cluster this one with, and an unrelated Finder window annexed it (a capture:
        // `geometryGroup visible#74625 background=[74626]`, 74626 being a real window mid new-tab;
        // `testWindowLinkedOnlyToItselfConfirmsNoTabCluster`). The
        // registry can't hold a group of one, and this active leaves any group it was in.
        if match.siblingWids.count > 1 {
            // FOCUS — not read order — decides which member the group shows. This read usually comes from the
            // group's current active tab, but AX reads are queued and can land right after the user switched
            // to another member (`testStaleReadNeitherEjectsNorDisplacesTheFocusedMember`): making the reader
            // the representative displaced the real active. The
            // kernel picks from the pre-mutation facts; nil (members' links still disagree, e.g. a brand-new
            // group mid-formation) falls back to the reader.
            let memberSnapshots = match.siblingWids.compactMap { state.window($0) }.map { state.tabWindow($0) }
            let repWid = TabGroupResolver.groupRepresentative(memberSnapshots) ?? activeWid
            // form() is exact-set: windows in the active's old group that the match no longer names are
            // ungrouped by it (that IS the `toUntabWids` cleanup); the loop below covers the edge where a
            // toUntab window sits in a group the active isn't in.
            // A read whose matches the stability rule alone kept names nobody (Terminal's titles), so it
            // leaves a count-only group count-only (`TabGroupsTable.countOnlyGroups`).
            let countOnly = !match.namedBySomething
                && state.groups.groupId(of: activeWid).map { state.groups.countOnlyGroups.contains($0) } == true
            let formed = state.formGroup(match.siblingWids, representative: repWid, reason: "axTitles",
                                         countOnly: countOnly)
            effects.append(contentsOf: formed.logs.map { .log($0) })
            if formed.changed { changed = true }
        } else if !titlesNamedNothing, state.groups.groupId(of: activeWid) != nil {
            effects.append(contentsOf: state.removeFromGroup(activeWid, reason: "axTitlesSolo").map { .log($0) })
            changed = true
        }
        let activeNow = state.window(activeWid) ?? active
        for wid in match.matchedWids {
            guard let i = state.windowIndex(wid) else { continue }
            if state.windows[i].spaceIds != activeNow.spaceIds { changed = true }
            state.windows[i].borrowSpaces(of: activeNow)
        }
        for wid in match.toUntabWids where !titlesNamedNothing {
            if state.groups.groupId(of: wid) != nil {
                effects.append(contentsOf: state.removeFromGroup(wid, reason: "axUntab").map { .log($0) })
                changed = true
            }
        }
        effects.append(.log("updateState active#\(activeWid)\(activeIsNewlyDiscovered ? " NEW" : "") tok=\(tabGroupToken.map(String.init) ?? "-") titles=\(titles) matched=\(match.matchedWids) untracked=\(match.untrackedTitles) untab=\(match.toUntabWids)\(titlesNamedNothing ? " namedNothing keptGroup" : "") changed=\(changed)"))
        return (changed, effects)
    }
}

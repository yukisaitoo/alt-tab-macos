import CoreGraphics
import Foundation

/// Drives the pure `WindowEventReducer` from an initial `TrackedWindowState` through a sequence of steps, so an
/// adapter-layer regression becomes a failing unit test instead of a live session. After each step
/// (`checkInvariants` says which) it checks the cross-cutting invariants: a claimed group shows a tile, no cross-frame
/// group, the focused window shown, no on-Space window claimed, Space-less strays hidden, focus picks the
/// representative, and reconcile is at a fixed point. `TestScenarioSimulator` is its main caller.
///
/// The runner stands in for the IO shell: `removeWindow` is applied via a pure twin; async requests (AX
/// reads, WS queries) are recorded — the caller supplies their results as later inputs; timer effects are
/// recorded as pending and fired by explicit timer-input steps (`holdReleaseCheck` / `dragOutCheck` /
/// `standaloneTabCheck`), so the caller picks every ordering (races are data here). The windowless placeholder is NOT modelled: live, the
/// shell appends one to `Windows.list` (taking an MRU slot) when an app's last real window is removed or
/// turns phantom, and the runner's list and `lastFocusOrder` ranks diverge from live after that.
/// Attention is shell-side too: `AttentionEngine` decides which window an activation, an AX focus answer or a
/// click names and commits it as `.attentionCommitted`, so a replay that wants the MRU to move feeds that input
/// itself.
final class TestReducerRunner {
    /// One step of a replay: a reducer input, or a shell action the reducer doesn't own (each case says which).
    enum Step {
        case input(ReducerInput)
        /// the shell appended a discovered window (`findOrCreate`/`appendWindow`, which precedes its
        /// `discoveryLanded` input; assigns `lastFocusOrder` like `Windows.appendWindow`)
        case track(TrackedWindow)
        /// an app's AppKit active flag changing
        case setAppActive(pid: pid_t, isActive: Bool)
        /// the shell's frontmost-app pid changing
        case setFrontmost(pid: pid_t?)
        /// ambient Space topology the reducer reads but doesn't own (a fullscreen transition / Space switch)
        case setSpaces(visible: [UInt64], index: (UInt64, Int))
        /// A window capture landed: the shell now has pixels for this wid. Modelled because the tile falls
        /// back to the app ICON whenever `thumbnail == nil`, so a tile handed to a window whose capture
        /// hasn't landed visibly flashes — which is a defect the user sees even when the tile itself never
        /// disappears.
        case thumbnailCaptured(wid: CGWindowID)
        /// The reducer always sees its windows in MRU order (`TrackedWindowStateBridge.snapshot` sorts them,
        /// whatever order the switcher displays). NOT cosmetic — several reducer
        /// rules are order-sensitive first-wins (`applyWindowSpaces`' sibling backfill walks the list in
        /// order; `matchSiblings` claims the first compatible candidate), so which member of a group comes
        /// first decides outcomes. Live: after switching tabs the new representative sits at index 0, AHEAD
        /// of its own background tabs.
        case sortByMru
    }

    /// Wids the OS is currently moving between Spaces. Such a window is genuinely absent from every Space
    /// for the duration, so it IS hidden — correctly — and invariant 3 (the focused window is never hidden)
    /// must not read that as a defect. The driver keeps this in step with
    /// `TestInteractionModel.windowsInSpaceTransition`; a replay fixture that never sets it leaves every
    /// window subject to the invariants.
    var widsInSpaceTransition = Set<CGWindowID>()

    private(set) var state: TrackedWindowState
    /// timer effects the reducer scheduled and no fired step has consumed yet
    private(set) var pendingTimers = [ReducerEffect]()
    /// every async OS request the reducer made (AX reads / WS queries / discoveries), in order — trace +
    /// assertions; nothing drains it
    private(set) var requests = [ReducerEffect]()
    /// every log fact the reduction emitted, tagged with its step index — the replay's own recording
    private(set) var trace = [String]()
    /// invariant violations, tagged with the step that caused them; empty = a clean replay
    private(set) var violations = [String]()
    /// every `.refreshUi` the reduction asked for, in order. Recorded because it is the reducer's ONLY way
    /// to repaint a switcher that is ALREADY OPEN, so a state flip that emits none is a defect the user
    /// sees: the tile keeps the stale value until the panel is closed and reopened (the un-minimize case).
    private(set) var refreshes = [(wids: [CGWindowID], onlyWhileSwitcherOpen: Bool)]()
    /// every window whose captures the reduction asked to hold until its restore animation ends, in order
    private(set) var deferredCaptures = [CGWindowID]()
    private var stepIndex = 0
    /// stands in for the shell's `systemUptime` stamp (see `.input`)
    private var clock: TimeInterval = 1
    private let tick: TimeInterval = 0.001

    init(initial: TrackedWindowState) {
        state = initial
        checkInvariants(context: "initial")
    }

    /// Run all steps; returns self for chaining into assertions.
    @discardableResult
    func run(_ steps: [Step]) -> TestReducerRunner {
        for step in steps { perform(step) }
        return self
    }

    func perform(_ step: Step) {
        stepIndex += 1
        switch step {
        case .track(var window):
            // `Windows.appendWindow`: the new window enters at the back of the MRU; the reducer's
            // `.discoveryLanded` promotion fronts it if it was freshly created / focused while untracked.
            // A bare track is NOT reconciled yet (the app appends, then its `.discoveryLanded` reconciles) —
            // so the per-frame invariants apply but CONVERGENCE does not (reconcile legitimately has pending
            // work until the following input runs it).
            window.lastFocusOrder = state.windows.count
            state.windows.append(window)
            checkInvariants(context: "track \(window.id)", checkConvergence: false)
        case .setAppActive(let pid, let isActive):
            var app = state.apps[pid] ?? TrackedApp(state: ApplicationState(
                pid: pid, bundleIdentifier: nil, localizedName: nil, isHidden: false))
            app.isActive = isActive
            state.apps[pid] = app
            checkInvariants(context: "setAppActive \(pid)=\(isActive)", checkConvergence: false)
        case .setFrontmost(let pid):
            state.frontmostPid = pid
            checkInvariants(context: "setFrontmost \(pid.map(String.init) ?? "nil")", checkConvergence: false)
        case .setSpaces(let visible, let index):
            state.visibleSpaces = visible
            state.spaceIndexById[index.0] = index.1
        case .thumbnailCaptured(let wid):
            if let i = state.windowIndex(wid) { state.windows[i].hasThumbnail = true }
        case .sortByMru:
            state.windows.sort { $0.lastFocusOrder < $1.lastFocusOrder }
            checkInvariants(context: "sortByMru", checkConvergence: false)
        case .input(let input):
            // What the shell stamps on every dispatch (`TrackedWindowState.now`): replayed, not read from a
            // clock. An input that carries its own `now` sets it; anything else advances by a tick. Always
            // above zero, since zero is "never focused" and could not move the MRU.
            clock = max(clock + tick, inputTime(input) ?? 0)
            state.now = clock
            let effects = WindowEventReducer.reduce(&state, input)
            consumeFiredTimer(input)
            for effect in effects { apply(effect) }
            // A Space JOIN may be the first half of a swap: its paired 1326 lands a millisecond later, and in
            // between two members legitimately hold the same Space, which reconcile would settle differently
            // on a second pass. Demanding a fixed point there reports the pair itself as churn. Every other
            // input — including the 1326 that completes the swap, and every read — is still checked, and the
            // join's own check stays owed until a driver that knows no leave follows asks for it
            // (`checkConvergenceOwedByJoin`).
            var isSpaceJoin = false
            if case .spaceMembershipChanged(_, _, let added, _, _) = input { isSpaceJoin = added }
            let context = String(describing: input)
            checkInvariants(context: context, checkConvergence: !isSpaceJoin)
            joinOwingConvergence = isSpaceJoin ? context : nil
        }
    }

    /// The last input, when it was a Space JOIN whose fixed-point check `perform` skipped.
    private var joinOwingConvergence: String?

    /// Run the fixed-point check the last Space JOIN skipped, for a driver that knows its paired leave is not
    /// still to come (`TestScenarioSimulator` calls it at the end of every unit).
    func checkConvergenceOwedByJoin() {
        guard let context = joinOwingConvergence else { return }
        joinOwingConvergence = nil
        checkReconcileHasConverged(context + " (no leave followed)")
    }

    /// The model-affecting effects get pure twins of what the shell does; requests and timers are recorded.
    private func apply(_ effect: ReducerEffect) {
        switch effect {
        case .removeWindow(let wid):
            removeWindowTwin(wid)
        case .scheduleHoldReleaseCheck, .scheduleDragOutCheck, .scheduleStandaloneTabCheck:
            pendingTimers.append(effect)
        case .discoverWindow, .probeWindowLiveness, .readTitleAndTabs, .queryWindowServerState, .queryWindowServerStateLater,
             .discoverInactiveTabs, .reconcileAxElementEnd,
             .refreshSpacesTopology, .refreshSpacesTopologyAndSync:
            requests.append(effect)
        case .log(let line):
            trace.append("[\(stepIndex)] \(line)")
        case .refreshUi(let wids, let onlyWhileSwitcherOpen):
            refreshes.append((wids, onlyWhileSwitcherOpen))
        case .refreshUiImmediately(let wids):
            refreshes.append((wids, false))
        case .deferCaptureUntilRestoreEnds(let wid):
            deferredCaptures.append(wid)
        case .removeWindowlessPlaceholder, .addWindowlessPlaceholder:
            break  // live, these change `Windows.list` and its MRU ranks; not modelled (see the type's doc)
        case .copyThumbnail, .applyFocus, .updateScreenId, .checkShortcutsForFocusedWindow, .retireSurface:
            break  // display/AppKit-side; no model content beyond what the reducer already wrote
        case .readFocusedWindowOnActivation:
            break  // never returned by `reduce`: the bridge adds it from the attention outcome
        }
    }

    /// The model half of `Windows.removeWindows`, for one wid: drop it from the list, close the MRU gap,
    /// drain its pending-set entries, shrink its group.
    private func removeWindowTwin(_ wid: CGWindowID) {
        guard let i = state.windowIndex(wid) else { return }
        let order = state.windows[i].lastFocusOrder
        state.windows.remove(at: i)
        for j in state.windows.indices where state.windows[j].lastFocusOrder > order {
            state.windows[j].lastFocusOrder -= 1
        }
        state.carried.pendingFocusPromotion.removeValue(forKey: wid)
        state.carried.recentlyCreated.remove(wid)
        state.carried.pendingSpaceRemoval.removeValue(forKey: wid)
        state.held.remove(wid)
        state.carried.pendingHandoverEdge.removeValue(forKey: wid)
        state.carried.pendingGroupInheritance.removeValue(forKey: wid)
        state.carried.dropGroupMembership(of: wid)
        for line in state.removeFromGroup(wid, reason: "windowRemoved") { trace.append("[\(stepIndex)] \(line)") }
    }

    /// A fired timer input consumes its pending entry (attempt-agnostic: the reducer re-schedules with
    /// attempt+1, which `apply` re-records).
    private func consumeFiredTimer(_ input: ReducerInput) {
        switch input {
        case .holdReleaseCheck(let wid, _):
            if let i = pendingTimers.firstIndex(where: {
                if case .scheduleHoldReleaseCheck(let w, _) = $0 { return w == wid } else { return false }
            }) { pendingTimers.remove(at: i) }
        case .dragOutCheck(let wid, _, _):
            if let i = pendingTimers.firstIndex(where: {
                if case .scheduleDragOutCheck(let w, _, _) = $0 { return w == wid } else { return false }
            }) { pendingTimers.remove(at: i) }
        case .standaloneTabCheck(let wid, _, _):
            if let i = pendingTimers.firstIndex(where: {
                if case .scheduleStandaloneTabCheck(let w, _, _) = $0 { return w == wid } else { return false }
            }) { pendingTimers.remove(at: i) }
        default:
            break
        }
    }

    /// The `now` an input carries, where it carries one — the truest stamp for that step's clock.
    private func inputTime(_ input: ReducerInput) -> TimeInterval? {
        switch input {
        case .windowCreated(_, let now, _), .windowOrderedIn(_, let now, _),
             .windowFocused(_, let now), .appActivated(_, let now),
             .spaceMembershipChanged(_, _, _, let now, _), .attentionCommitted(_, _, let now):
            return now
        default:
            return nil
        }
    }

    // MARK: - invariants (checked after each step)

    /// Is this window a tile the switcher would show? The replay-level notion: not an inactive tab, not
    /// phantom. (User filters — minimized/hidden-app placement, Space filters — are display preferences
    /// outside this harness's scope.)
    private func isDisplayed(_ w: TrackedWindow) -> Bool {
        !state.isTabbed(w) && !state.isPhantom(w)
    }

    private func violation(_ context: String, _ message: String) {
        violations.append("step \(stepIndex) (\(context)): \(message)")
    }

    /// The per-frame invariants run after every step except `.setSpaces` and `.thumbnailCaptured`, which change
    /// nothing they read; convergence only after a reducer `.input` settled the model (a bare shell step leaves
    /// reconcile legitimately pending — see `.track`).
    private func checkInvariants(context: String, checkConvergence: Bool = true) {
        checkClaimedGroupShowsATile(context)
        checkNoGroupSpansDistinctFrames(context)
        checkFocusedWindowNeverHidden(context)
        checkRealOnSpaceWindowNeverClaimed(context)
        checkSpacelessUngroupedHidden(context)
        checkRepresentativeFollowsFocus(context)
        if checkConvergence { checkReconcileHasConverged(context) }
    }

    /// A normalized, group-id-independent fingerprint of everything `reconcile` reads or writes — the group
    /// PARTITION (each group as its sorted member set + representative, the whole thing sorted) plus the
    /// per-window facts reconcile mutates. Two states with the same fingerprint are the same as far as tab
    /// detection is concerned, regardless of the `nextGroupId` counter.
    private func reconcileFingerprint(_ s: TrackedWindowState) -> String {
        let groups = s.groups.membersByGroup.values.map { wids -> String in
            let gid = s.groups.groupId(of: wids.first ?? 0)
            let rep = gid.flatMap { s.groups.representativeByGroup[$0] } ?? 0
            return "{\(wids.sorted().map(String.init).joined(separator: ","))}=\(rep)"
        }.sorted().joined(separator: " ")
        let windows = s.windows.sorted { ($0.wid ?? 0) < ($1.wid ?? 0) }.map { w in
            "\(w.wid ?? 0):sp\(w.spaceIds.sorted())b\(w.spaceIsBorrowed ? 1 : 0)f\(w.isFullscreen ? 1 : 0)m\(w.isFullscreenMirrored ? 1 : 0)"
        }.joined(separator: " ")
        return "G[\(groups)] W[\(windows)]"
    }

    /// Invariant 7, convergence (the rule is in TestReducerRunnerSpecs.md). No per-frame invariant can see a
    /// reducer that never settles, since each frame is valid, so this fingerprints the state, runs one more
    /// `reconcile` on a copy, and requires the fingerprint to be unchanged.
    private func checkReconcileHasConverged(_ context: String) {
        let before = reconcileFingerprint(state)
        var copy = state
        _ = WindowEventReducer.reconcile(&copy)
        let after = reconcileFingerprint(copy)
        if before != after {
            violation(context, "reconcile is NOT at a fixed point (not idempotent):\n    before: \(before)\n    after:  \(after)")
        }
    }

    /// A group with a claim to the screen shows a tile: its representative is a tracked member. At most one
    /// member ever derives untabbed (`TabGroupsTable.isTabbed`), so two tiles cannot arise here, and a group
    /// with no claim falls to its members' own phantom verdicts (`TrackedWindow.isPhantom`), which this does
    /// not re-check.
    private func checkClaimedGroupShowsATile(_ context: String) {
        for (gid, wids) in state.groups.membersByGroup.sorted(by: { $0.key < $1.key }) {
            let members = wids.compactMap { state.window($0) }
            guard !members.isEmpty, !members.contains(where: { isDisplayed($0) }),
                  state.groups.hasScreenClaim(gid, held: state.held, spaceIdsOf: { state.window($0)?.spaceIds })
            else { continue }
            violation(context, "group g\(gid) has a screen claim but shows ZERO tiles (members \(wids))")
        }
    }

    /// Invariant 2, frame agreement (the rules and their measured reasons are in TestReducerRunnerSpecs.md):
    /// the FULL frame for a guessed group, only the WIDTH for one the OS proved (`tabCount > 1`). Skipped: a
    /// held member, a pending drag-out or standalone-tab verdict, an unrenderable frame (the OS publishes a new
    /// tab at 0×0 and sizes it later), and the whole group when any member is GENUINELY fullscreen, because a
    /// MIRRORED tab (`tabWindow`'s `isFullscreen` masked to false) is one of the frozen tabs too, so a
    /// per-member exemption is not enough.
    private func checkNoGroupSpansDistinctFrames(_ context: String) {
        for (gid, wids) in state.groups.membersByGroup.sorted(by: { $0.key < $1.key }) {
            let members = wids.compactMap { state.window($0) }
            if members.contains(where: { $0.wid.map { state.held.contains($0) } ?? false }) { continue }
            if members.contains(where: { state.tabWindow($0).isFullscreen }) { continue }
            if wids.contains(where: { wid in pendingTimers.contains {
                if case .scheduleDragOutCheck(let w, _, _) = $0 { return w == wid } else { return false }
            } }) { continue }
            if wids.contains(where: { wid in pendingTimers.contains {
                if case .scheduleStandaloneTabCheck(let w, _, _) = $0 { return w == wid } else { return false }
            } }) { continue }
            // The OS confirmed a tab group here, so this membership is evidence rather than a guess.
            let osConfirmedTabs = members.contains { $0.tabCount > 1 }
            let frames = members.compactMap { w -> String? in
                guard let s = w.size, let p = w.position,
                      s.width > 0, s.height > 0 else { return nil }
                return osConfirmedTabs
                    ? "\(Int(s.width.rounded()))w"
                    : "\(Int(s.width.rounded()))x\(Int(s.height.rounded()))@\(Int(p.x.rounded())),\(Int(p.y.rounded()))"
            }
            if Set(frames).count > 1 {
                violation(context, "group g\(gid) spans distinct \(osConfirmedTabs ? "widths" : "frames") "
                    + "\(Set(frames).sorted()) (members \(wids))")
            }
        }
    }

    /// The focused window is never hidden: the window ranked first in focus order, when it belongs to the
    /// frontmost, active app, must be shown (a focused window can never be a background tab). While another
    /// app's window still ranks first, before the attention commit lands, nothing is checked.
    private func checkFocusedWindowNeverHidden(_ context: String) {
        guard let focused = state.windows.first(where: { $0.lastFocusOrder == 0 }),
              !(focused.wid.map { widsInSpaceTransition.contains($0) } ?? false),
              let pid = state.frontmostPid, focused.pid == pid,
              state.apps[pid]?.isActive == true,
              !focused.isWindowlessApp, !focused.isMinimized,
              state.apps[pid]?.state.isHidden != true else { return }
        if !isDisplayed(focused) {
            violation(context, "focused window \(focused.id) is hidden (isTabbed=\(state.isTabbed(focused)) isPhantom=\(state.isPhantom(focused)))")
        }
    }

    /// A real on-Space window is never claimed as a tab: tabbed ⇒ its Space is empty, borrowed, or the hold
    /// says it's mid-swap. Two sanctioned transitional shapes are exempt: a window creation in flight — the
    /// count-driven atomic claim DELIBERATELY claims the old active whose 1326 hasn't landed (the creation
    /// race, `terminalNewTab*`) — and a rep swap with an in-flight drag-out or standalone-split verdict,
    /// where two members temporarily carry genuine on-screen evidence.
    private func checkRealOnSpaceWindowNeverClaimed(_ context: String) {
        guard state.carried.recentlyCreated.isEmpty else { return }
        for w in state.windows where state.isTabbed(w) {
            guard let wid = w.wid else { continue }
            if pendingTimers.contains(where: {
                if case .scheduleDragOutCheck(_, let prev, _) = $0 { return prev == wid } else { return false }
            }) { continue }
            if pendingTimers.contains(where: {
                if case .scheduleStandaloneTabCheck(let w, let sibling, _) = $0 {
                    return w == wid || sibling == wid
                } else { return false }
            }) { continue }
            if !w.spaceIds.isEmpty && !w.spaceIsBorrowed && !state.held.contains(wid) {
                violation(context, "window \(w.id) holds a GENUINE Space \(w.spaceIds) yet is claimed as a tab")
            }
        }
    }

    /// A Space-less, ungrouped, unheld window is hidden (phantom) — e.g. a cold-start ghost flood arriving
    /// visible, or an orphan standing as a stray tile.
    private func checkSpacelessUngroupedHidden(_ context: String) {
        for w in state.windows {
            guard let wid = w.wid, w.spaceIds.isEmpty, !w.isWindowlessApp, !w.isMinimized,
                  state.apps[w.pid]?.state.isHidden != true,
                  state.groups.groupId(of: wid) == nil, !state.held.contains(wid) else { continue }
            if !state.isPhantom(w) {
                violation(context, "Space-less ungrouped window \(w.id) is not hidden")
            }
        }
    }

    /// The group representative is the most recently focused presentable member — focus is authoritative;
    /// anything else is read-order-sensitive.
    private func checkRepresentativeFollowsFocus(_ context: String) {
        for (gid, wids) in state.groups.membersByGroup.sorted(by: { $0.key < $1.key }) {
            let members = wids.compactMap { state.window($0) }
            guard let expected = TabGroupResolver.groupRepresentative(members.map { state.tabWindow($0) }),
                  let actual = state.groups.representativeByGroup[gid] else { continue }
            if expected != actual {
                violation(context, "group g\(gid) representative is #\(actual), focus says #\(expected)")
            }
        }
    }
}

extension TrackedWindowState {
    /// The window at the front of the MRU, i.e. the one the model currently calls "where the user is".
    var mruFrontWid: CGWindowID? { windows.first { $0.lastFocusOrder == 0 }?.wid }
}

/// The shared `TrackedWindow` fixture for the reducer tests: an ordinary visible window with a thumbnail.
func trackedWindow(_ wid: CGWindowID, _ pid: pid_t, _ title: String? = nil, order: Int, isMinimized: Bool = false,
                   spaceIds: [UInt64] = [1], spaceIndexes: [Int] = [1],
                   size: CGSize? = CGSize(width: 800, height: 600), position: CGPoint? = CGPoint(x: 10, y: 10),
                   cgsPhantomLatch: Bool = false, isOrderedIn: Bool = false, creationOrder: Int? = nil) -> TrackedWindow {
    TrackedWindow(id: "wid-\(wid)", wid: wid, pid: pid, title: title ?? "w\(wid)", size: size, position: position,
        spaceIds: spaceIds, spaceIndexes: spaceIndexes, isMinimized: isMinimized, cgsPhantomLatch: cgsPhantomLatch,
        isOrderedIn: isOrderedIn, lastFocusOrder: order, creationOrder: creationOrder ?? Int(wid), hasThumbnail: true)
}

/// Test shorthand: a COMPLETED Space answer, and nil titles meaning no tab read (`.unknown`).
extension ReducerInput {
    static func discoveryLanded(wid: CGWindowID, accepted: Bool, newlyTracked: Bool,
                                adoptedAsInactiveTab: Bool, queriedSpaceIds: [UInt64], isOrderedIn: Bool,
                                tabTitles: [String]?, tabGroupToken: TabGroupToken?) -> Self {
        .discoveryLanded(wid: wid, accepted: accepted, newlyTracked: newlyTracked,
            adoptedAsInactiveTab: adoptedAsInactiveTab, spaceMembership: .known(queriedSpaceIds),
            isOrderedIn: isOrderedIn, tabGroup: tabObservation(tabTitles, tabGroupToken))
    }

    static func titleAndTabsRead(wid: CGWindowID, tabTitles: [String]?, tabGroupToken: TabGroupToken?,
                                 reconcileTabs: Bool, changedSoFar: Bool) -> Self {
        .titleAndTabsRead(wid: wid, tabGroup: tabObservation(tabTitles, tabGroupToken), reconcileTabs: reconcileTabs,
            changedSoFar: changedSoFar)
    }

    private static func tabObservation(_ titles: [String]?, _ token: TabGroupToken?) -> TabGroupObservation {
        titles.map { TabGroupObservation.group(titles: $0, token: token) } ?? .unknown
    }
}

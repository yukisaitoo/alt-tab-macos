import CoreGraphics
import Foundation

/// A named sequence of user actions — a `TestScenario` IS a test. The simulator runs it (through
/// `TestInteractionModel` + `TestReducerRunner`) and, in `fuzzFailure`, RE-runs it under several event ORDERINGS.
typealias TestScenario = [TestUserAction]

/// Drives a `TestScenario`: asks `TestInteractionModel` for each action's OS events, feeds them to the
/// reducer via `TestReducerRunner`, and checks the GROUND-TRUTH property no raw-`TrackedWindowState`
/// invariant can — **N real windows ⇒ N tiles**, each shown by its own active tab, no group spanning two
/// windows. `fuzzFailure` replays the scenario under multiple orderings of the async read landings (the
/// interleaving), so one written scenario exercises many races — the churn class lives there.
final class TestScenarioSimulator {
    /// How a scenario's async read UNITS (per action, esp. a `show`'s reads) are ordered as they land — the
    /// fuzz axis (same actions, different event races). Kept to IMMEDIATE orderings: each action's reads land
    /// before the next action. Cross-action lateness is the separate, bounded `LateRead` axis.
    enum Ordering: CaseIterable {
        case inOrder            // forward — the baseline (reads land promptly, in sequence)
        case reversed           // reverse landing order
        case settleFirst        // the Space re-query + phantom pass land BEFORE the discovery/title reads
        func order(_ units: [[TestReducerRunner.Step]]) -> [[TestReducerRunner.Step]] {
            switch self {
            case .inOrder: return units
            case .reversed: return units.reversed()
            case .settleFirst: return units.filter(Self.isSettleRead) + units.filter { !Self.isSettleRead($0) }
            }
        }
        /// Picked by content, not position: `show` appends its thumbnail unit after these two.
        private static func isSettleRead(_ unit: [TestReducerRunner.Step]) -> Bool {
            unit.contains { step in
                guard case .input(let i) = step else { return false }
                if case .spacesSynced = i { return true }
                if case .cgsWindowListsRead = i { return true }
                return false
            }
        }
    }

    /// The SECOND fuzz axis: which half of a Space HANDOVER arrives first. A tab switch is one window leaving
    /// a Space (1326) and another joining it (1325), and those are two separate WindowServer datagrams. Our
    /// notify proc runs on whichever thread snarfs each one and then hops to main
    /// (`WindowServerEvents.notifyProc`), so nothing in the delivery path pins their relative order. Every
    /// handover captured so far arrived JOIN-first (`RealWorldScenariosTests.fullscreenTabSwitchEvents`, the
    /// per-window probe in `TestInteractionModel.openTab`); a leave-first one has not been captured, so this
    /// axis rests on the delivery path alone, and a `.swapped`-only failure needs the model ruled out first.
    /// The model emits every handover join-first; this axis replays it leave-first, so a rule that quietly
    /// depends on the pair arriving one way round fails here rather than in the field.
    ///
    /// Except a MINTED switch, which stays join-first: every capture of one is join-first, and the reducer
    /// supports leave-first only where a create armed the outgoing tab's hold, which a minted switch has none
    /// of (the known gap in `TestScenarioSimulatorSpecs.md`). Pinned by
    /// `testSwappedHandoverKeepsAMintedSwitchJoinFirst`.
    ///
    /// A HANDOVER is defined narrowly, and the definition is the whole design: **a JOIN, and the first LATER
    /// leave of a DIFFERENT wid from the SAME Space**. That is one window taking another's place on a Space,
    /// which is the only thing a tab switch can look like from the WindowServer. The join MOVES to right
    /// after its leave rather than trading slots with it, so every wid keeps its own events in order: the
    /// outgoing tab's measured 816→1326 and a new tab's guaranteed create→join. Other membership shapes are
    /// deliberately left alone:
    /// - the SAME wid leaving one Space and joining another is a window MOVING (entering fullscreen), not a
    ///   handover. Swapping it makes the window transiently Space-less, which fails every fullscreen
    ///   transition falsely.
    /// - the create→leave order of a new tab, which IS guaranteed (the new tab is what backgrounds the old,
    ///   so its 811 precedes the old tab's 1326, `RealWorldScenariosTests`). Permuting a guaranteed order
    ///   manufactures races the OS never delivers, and each one costs a triage.
    enum HandoverOrder: CaseIterable {
        case asEmitted
        case swapped
        func order(_ events: TestInteractionModel.ActionEvents) -> [TestReducerRunner.Step] {
            let steps = events.ordered
            guard self == .swapped, !events.isMintedHandover else { return steps }
            var joinAfterLeave = [Int: Int]()
            for (i, step) in steps.enumerated() {
                guard let a = membership(step), a.added else { continue }
                let leave = steps.indices[(i + 1)...].first { j in
                    guard joinAfterLeave[j] == nil, let b = membership(steps[j]) else { return false }
                    return !b.added && b.spaceId == a.spaceId && b.wid != a.wid
                }
                if let leave { joinAfterLeave[leave] = i }
            }
            let moved = Set(joinAfterLeave.values)
            var out = [TestReducerRunner.Step]()
            for (k, step) in steps.enumerated() where !moved.contains(k) {
                out.append(step)
                if let join = joinAfterLeave[k] { out.append(steps[join]) }
            }
            // The TIMESTAMPS stay in delivery order and only the events move: `now` is stamped at DELIVERY
            // (`WindowServerEvents.route` reads the clock when it handles the datagram), not when the
            // WindowServer emitted it. Carrying each event's own `now` along with it would hand the reducer a
            // clock that runs backwards, and the recency windows it drives (`hadRecentWindowCreate`, the
            // minted-tab pairing) would be measured against a negative interval.
            var stamps = steps.compactMap { membership($0)?.now }.makeIterator()
            return out.map { step in membership(step).map { rebuilt($0, now: stamps.next()!) } ?? step }
        }
        private func rebuilt(_ m: (wid: CGWindowID, spaceId: UInt64, added: Bool, now: TimeInterval,
                                   inSpaceTransition: Bool), now: TimeInterval) -> TestReducerRunner.Step {
            .input(.spaceMembershipChanged(wid: m.wid, spaceId: m.spaceId, added: m.added, now: now,
                                           inSpaceTransition: m.inSpaceTransition))
        }
        private func membership(_ step: TestReducerRunner.Step)
                -> (wid: CGWindowID, spaceId: UInt64, added: Bool, now: TimeInterval, inSpaceTransition: Bool)? {
            guard case .input(let input) = step,
                  case .spaceMembershipChanged(let wid, let spaceId, let added, let now, let inTransition) = input
            else { return nil }
            return (wid, spaceId, added, now, inTransition)
        }
    }

    /// The THIRD axis: an ordinary AX read landing LATE — after the user has already done the next thing.
    /// Live, a queued titles read was captured landing ~800ms after the click that superseded it, and treating
    /// the reader as the current active ejected the REAL active from its own group.
    ///
    /// BOUNDED to the TITLES read, one action deep. A blunt "defer every read to the next show" is unfaithful
    /// (a discovery lands in ~ms, not many actions later) and fails most scenarios falsely. The titles read is
    /// the one genuinely queued behind `AXCallScheduler`.
    enum LateRead: CaseIterable {
        case prompt
        case titlesOneActionLate
        func isTitleRead(_ unit: [TestReducerRunner.Step]) -> Bool {
            unit.contains { step in
                if case .input(let i) = step, case .titleAndTabsRead = i { return true }
                return false
            }
        }
    }

    private(set) var model: TestInteractionModel
    let runner: TestReducerRunner
    private let ordering: Ordering
    private let handoverOrder: HandoverOrder
    private let lateRead: LateRead
    /// title-read units held back from an earlier action, landing at the end of this one
    private var deferredReads = [[TestReducerRunner.Step]]()
    /// A Space transition from the previous action, settling during THIS one (by window identity — the wid
    /// it settles onto is decided when it fires).
    private var settling = [Int]()

    /// `preexisting` is the COLD-START condition: windows that already existed when AltTab launched, seeded
    /// into the world without emitting a single event. Every other scenario starts from nothing and watches
    /// every window from birth, which is the one condition under which any history-based detector looks
    /// perfect — the real world hands us a Finder window that has had six tabs since before we were running.
    init(ordering: Ordering = .inOrder, handoverOrder: HandoverOrder = .asEmitted,
         lateRead: LateRead = .prompt, duplicateTitles: Bool = false, reusesTabWindows: Bool = true,
         tabBarResizesWindow: Bool = false, composedWindowTitles: Bool = false,
         preexisting: [TestInteractionModel.PreexistingWindow] = []) {
        self.ordering = ordering
        self.handoverOrder = handoverOrder
        self.lateRead = lateRead
        model = TestInteractionModel(duplicateTitles: duplicateTitles, reusesTabWindows: reusesTabWindows,
                                     tabBarResizesWindow: tabBarResizesWindow,
                                     composedWindowTitles: composedWindowTitles)
        model.seed(preexisting)
        var s = TrackedWindowState()
        s.visibleSpaces = [model.windowedSpace]
        s.spaceIndexById = [model.windowedSpace: 1]
        // A pre-existing fullscreen window's Space is part of the topology AltTab reads at launch, even
        // though no transition of ours ever created it.
        for w in model.world where w.isFullscreen { s.spaceIndexById[w.space] = 2 }
        runner = TestReducerRunner(initial: s)
    }

    /// Perform one action, in this order: its ordered (synchronous) steps; its read units in the ordering; the
    /// title reads the previous action held back (`LateRead`); then the settles of transitions earlier actions
    /// started. Settles stay out of the ordering on purpose — a slow transition SETTLING closes the gap by
    /// definition, and landing it earlier would model a transition that ended before it ended. Everything this
    /// action reads therefore lands inside the gap: summon the switcher mid-Space-switch and its reads all see
    /// the transitioning window as Space-less.
    func perform(_ action: TestUserAction) {
        let events = model.apply(action)
        run(unit: handoverOrder.order(events))
        var units = ordering.order(events.readUnits)
        var holdBack = [[TestReducerRunner.Step]]()
        if lateRead == .titlesOneActionLate {
            holdBack = units.filter { lateRead.isTitleRead($0) }
            units = units.filter { !lateRead.isTitleRead($0) }
        }
        for unit in units { run(unit: unit) }
        // reads held back by the PREVIOUS action land now, against a model the user has moved on from
        let overdue = deferredReads
        deferredReads = holdBack
        for unit in overdue { run(unit: unit) }
        // settle the transitions queued by EARLIER actions (not one started by this one — it straddles the
        // next action, which is the whole point of the deferral)
        let due = settling
        settling = []
        for id in due { run(unit: model.spaceTransitionSettleSteps(for: id)) }
        if let started = events.settlingWindow { settling.append(started) }
    }

    /// A unit is ATOMIC to the vanish check. Its steps model ONE thing the app does in one dispatch — a
    /// discovery is a `.track` plus its `.discoveryLanded`, and between those two the new window is appended
    /// but not yet grouped, so mid-unit every new tab looks like a second tile. That is an artifact of how
    /// the model spells a read out, not a state the app is ever in.
    ///
    /// A unit also never ends mid-handover: both halves of a swap are in one action's ordered unit. So a
    /// Space JOIN still owing its fixed-point check at the unit's end has no leave left to pair with (a
    /// transition's settle, or the second half of a `.swapped` handover), and is checked here.
    private func run(unit: [TestReducerRunner.Step]) {
        runner.widsInSpaceTransition = model.windowsInSpaceTransition
        for s in unit { runner.perform(s) }
        runner.checkConvergenceOwedByJoin()
        lastUnit = unit
        checkNothingVanished()
        checkNoIconFlash()
    }
    /// Formatted only for a failure message: the sweep runs thousands of units and fails on few.
    private var lastUnit: [TestReducerRunner.Step]?
    private var lastUnitDescription: String {
        lastUnit.map { $0.map { "\($0)" }.joined(separator: " | ") } ?? "(initial)"
    }

    /// **A tile may never vanish.** Checked after every UNIT, because the bugs this catches are TRANSIENTS —
    /// the tile came back a beat later, so the settled state at the end of the scenario looks perfect (live,
    /// a group's tile disappeared for ~800ms–1s mid-switch). Deliberately weaker than the
    /// end-of-run property: it does NOT demand that the ACTIVE tab be the one shown, because mid-switch the
    /// outgoing tab is legitimately held as the visible one — it demands only that SOME tile stands for the
    /// window. A window AltTab has never tracked doesn't count (it can't show what it hasn't discovered), nor
    /// does one the OS is currently moving between Spaces.
    private func checkNothingVanished() {
        guard vanishFailures.isEmpty else { return }
        let transitioning = model.windowsInSpaceTransition
        for w in model.world where !transitioning.contains(w.activeWid) {
            let known = w.allWids.filter { runner.state.window($0) != nil }
            guard !known.isEmpty else { continue }
            let shown = known.filter { wid in
                guard let mw = runner.state.window(wid) else { return false }
                return !runner.state.isTabbed(mw) && !runner.state.isPhantom(mw)
            }
            if shown.count == 1 {
                everShown.insert(w.identity)
                continue
            }
            // A window that has NEVER had a tile is not vanishing — it is still being discovered. At cold
            // start the launch pass tracks a window's members in whatever order its AX reads land, and
            // landing a background tab first leaves the window tracked-but-not-yet-showable for a beat.
            // Reading that as a vanish would blame the app for a tile it has not had the chance to draw yet.
            // Only the ZERO case is gated: a window showing TWO tiles is a defect whenever it happens.
            if shown.isEmpty && !everShown.contains(w.identity) { continue }
            vanishFailures.append("window #\(w.identity) (\(w.tabs.count) tab(s), fullscreen=\(w.isFullscreen)) "
                + "showed \(shown.count) tiles \(shown) (tracked wids \(known)) — a tile must never vanish or "
                + "double, even for a beat — right after: \(lastUnitDescription.prefix(150))\n" + debugState())
            return   // first vanish only: everything after it is downstream noise
        }
    }
    private var vanishFailures = [String]()
    /// Windows that have had a tile at least once — what makes "vanish" mean something. See above.
    private var everShown = Set<Int>()

    /// **A tile never falls back to the app icon once the window had pixels.** `TileView` draws the app icon
    /// exactly when `thumbnail == nil`, so a window whose tile is handed to a wid with no capture yet FLASHES
    /// — screenshot, icon, screenshot — even though the tile itself never disappears. That is a distinct
    /// defect from the vanish, invisible to every other check here. Only counts once some wid of the window
    /// HAS been captured: before that there is legitimately nothing to draw.
    private func checkNoIconFlash() {
        guard iconFlashFailures.isEmpty else { return }
        for w in model.world {
            let mine = w.allWids.compactMap { runner.state.window($0) }
            guard mine.contains(where: { $0.hasThumbnail }) else { continue }
            let shown = mine.filter { !runner.state.isTabbed($0) && !runner.state.isPhantom($0) }
            for tile in shown where !tile.hasThumbnail {
                iconFlashFailures.append("window #\(w.identity) shows wid \(tile.wid ?? 0) with NO thumbnail "
                    + "while a sibling still has one — the tile flashes the app icon; the incoming wid should "
                    + "inherit the outgoing one's pixels — right after: \(lastUnitDescription.prefix(120))")
                return
            }
        }
    }
    private var iconFlashFailures = [String]()

    /// Run a whole scenario, then drain anything the last action deferred — ground truth is a STEADY-state
    /// property, so the scenario must be allowed to settle before it is checked.
    @discardableResult
    func run(_ scenario: TestScenario) -> TestScenarioSimulator {
        for action in scenario { perform(action) }
        for id in settling { run(unit: model.spaceTransitionSettleSteps(for: id)) }
        settling = []
        // a held-back read still has to land: ground truth is a SETTLED property, and a read in flight at the
        // end of the scenario would be judged as though the app had chosen never to apply it
        for unit in deferredReads { run(unit: unit) }
        deferredReads = []
        return self
    }

    // MARK: - ground truth (checked at steady state, after a `show` settles)

    /// Failures = the runner's per-frame + convergence invariants, plus the ground-truth count property.
    ///
    /// `requireCompleteGroups` adds the third property: every tracked tab of one window is in ONE group with
    /// the others. Off by default because the tile count — the property the user actually sees — is satisfied
    /// either way: an un-grouped background tab is Space-less, therefore phantom, therefore hidden, so a
    /// window whose tabs were never linked still shows exactly one tile and passes. That makes the count
    /// property BLIND to whether tab detection worked at all, which is fine for the churn scenarios (they
    /// exist to catch tiles vanishing) and not fine for the cold-start ones (they exist to ask whether the
    /// groups were ever learned). It is also what "Group tabs: separate window for each tab" renders from,
    /// so a group that never forms is a user-visible defect there even when the default mode looks perfect.
    func groundTruthFailures(requireCompleteGroups: Bool = false) -> [String] {
        var failures = runner.violations + vanishFailures + iconFlashFailures
        for w in model.world {
            let ownWids = Set(w.allWids)
            let shown = runner.state.windows.filter { mw in
                mw.wid.map { ownWids.contains($0) } ?? false
                    && !runner.state.isTabbed(mw) && !runner.state.isPhantom(mw)
            }.compactMap { $0.wid }
            if shown != [w.activeWid] {
                failures.append("window #\(w.identity) (pid \(w.pid), \(w.tabs.count) tab(s), \(w.staleWids.count) stale, fullscreen=\(w.isFullscreen)) shows \(shown), must be exactly [\(w.activeWid)] (its active tab)")
            }
        }
        for (gid, wids) in runner.state.groups.membersByGroup {
            let identities = Set(wids.compactMap { wid in model.world.first { $0.allWids.contains(wid) }?.identity })
            if identities.count > 1 {
                failures.append("group g\(gid) spans \(identities.count) real windows \(identities.sorted()) — a group must be tabs of ONE window")
            }
        }
        if requireCompleteGroups {
            // LIVE tabs only: a stale wid left over from a minted switch is a corpse the OS still hands back,
            // and whether it stays linked to the group it belonged to is bookkeeping, not something the user
            // can see.
            for w in model.world where w.tabs.count > 1 {
                let tracked = w.tabs.map { $0.wid }.filter { runner.state.window($0) != nil }
                guard tracked.count > 1 else { continue }
                let gids = Set(tracked.map { runner.state.groups.groupId(of: $0) })
                if gids.count > 1 || gids.first == .some(nil) {
                    failures.append("window #\(w.identity) (\(w.tabs.count) tab(s), fullscreen=\(w.isFullscreen)) has "
                        + "its tracked tabs \(tracked) in groups \(tracked.map { runner.state.groups.groupId(of: $0) }) "
                        + "— every tab of one window belongs in ONE group")
                }
            }
        }
        if !failures.isEmpty { failures.append(debugState()) }
        return failures
    }

    private func debugState() -> String {
        let groups = runner.state.groups.membersByGroup.map { gid, wids in
            "g\(gid)=\(wids.sorted())rep\(runner.state.groups.representativeByGroup[gid] ?? 0)"
        }.sorted().joined(separator: " ")
        let wins = runner.state.windows.sorted { ($0.wid ?? 0) < ($1.wid ?? 0) }.map { w -> String in
            let wid = w.wid ?? 0
            return "\(wid)\(runner.state.isTabbed(w) ? "t" : "")\(runner.state.isPhantom(w) ? "p" : "")\(w.isFullscreen ? "f" : "")sp\(w.spaceIds)"
        }.joined(separator: " ")
        let truth = model.world.map { "#\($0.identity):tabs\($0.tabs.map { $0.wid })act\($0.activeWid)fs\($0.isFullscreen)sp\($0.space)" }.joined(separator: " ")
        return "  MODEL groups[\(groups)] wins[\(wins)]\n  TRUTH [\(truth)]"
    }

    // MARK: - running a scenario under ALL orderings (the fuzz)

    /// Run `scenario` under every combination of the three axes — `Ordering` × `HandoverOrder` × `LateRead` —
    /// and return the first that breaks, or nil if all stay correct. One written scenario → many event
    /// interleavings.
    static func fuzzFailure(_ scenario: TestScenario, duplicateTitles: Bool = false,
                            reusesTabWindows: Bool = true, tabBarResizesWindow: Bool = false,
                            composedWindowTitles: Bool = false,
                            preexisting: [TestInteractionModel.PreexistingWindow] = [],
                            requireCompleteGroups: Bool = false)
            -> (ordering: Ordering, handover: HandoverOrder, late: LateRead, failures: [String])? {
        for ordering in Ordering.allCases {
            for handover in HandoverOrder.allCases {
                for late in LateRead.allCases {
                    let sim = TestScenarioSimulator(ordering: ordering, handoverOrder: handover, lateRead: late,
                                                    duplicateTitles: duplicateTitles,
                                                    reusesTabWindows: reusesTabWindows,
                                                    tabBarResizesWindow: tabBarResizesWindow,
                                                    composedWindowTitles: composedWindowTitles,
                                                    preexisting: preexisting)
                    sim.run(scenario)
                    let failures = sim.groundTruthFailures(requireCompleteGroups: requireCompleteGroups)
                    if !failures.isEmpty { return (ordering, handover, late, failures) }
                }
            }
        }
        return nil
    }
}

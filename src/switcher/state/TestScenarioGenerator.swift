import CoreGraphics
import Foundation

/// Generates random-but-VALID `TestScenario`s and shrinks any failing one to a minimal repro.
///
/// The hand-written scenarios cover the races we already thought of; this covers the ones we didn't.
///
/// Determinism is the whole design. A seeded LCG means seed N always yields the same scenario, so the suite
/// runs a FIXED set of seeds as an ordinary regression test — no flake, no "it failed on CI once". The
/// shrinker exists because a 30-action failure teaches nothing: delta-debug drops actions while the failure
/// survives, and what's left is usually 4–6 actions you can read.
struct TestScenarioGenerator {
    /// The knobs a scenario runs under. Generated alongside the actions, because OS behaviour is part of the
    /// input space: Finder's duplicate titles and its reuse-vs-mint switch decide which races are reachable.
    struct Config: Equatable {
        var duplicateTitles: Bool
        var reusesTabWindows: Bool
        /// The tab bar grows the window, so a window's two tabs report different sizes. See
        /// `TestInteractionModel.tabBarResizesWindow` — swept because #5785 is invisible without it.
        var tabBarResizesWindow: Bool
        /// Window titles composed from more than the tab title, so titles match NOTHING (not merely
        /// collide, which is `duplicateTitles`). See `TestInteractionModel.composedWindowTitles`.
        var composedWindowTitles: Bool
        var description: String {
            "duplicateTitles: \(duplicateTitles), reusesTabWindows: \(reusesTabWindows), "
                + "tabBarResizesWindow: \(tabBarResizesWindow), composedWindowTitles: \(composedWindowTitles)"
        }
    }

    /// Deterministic LCG (Knuth MMIX constants). `Foundation.random` is seedable only via global state, and a
    /// generative test that can't be replayed exactly is worse than none.
    private struct Rng {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(1, bound)))
        }
        mutating func bool() -> Bool { next(2) == 0 }
    }

    /// Build one scenario. Only VALID actions are emitted — an action naming a window or tab that doesn't
    /// exist yet is a no-op in the model, and a scenario full of no-ops tests nothing and shrinks badly.
    /// `length` is a target: actions stop being added once it is reached, and the last action's Space hop
    /// and the closing show can add up to two more.
    static func scenario(seed: UInt64, length: Int = 14) -> (TestScenario, Config) {
        var rng = Rng(seed: seed)
        let config = Config(duplicateTitles: rng.bool(), reusesTabWindows: rng.bool(),
                            tabBarResizesWindow: rng.bool(), composedWindowTitles: rng.bool())
        var actions = TestScenario()
        var tabsPerWindow = [Int]()        // created order → tab count
        var activeTab = [Int]()            // created order → its active tab; a switch to it is a model no-op
        var fullscreen = Set<Int>()
        // Which Space we are looking at: nil = the shared windowed one, else the fullscreen window we are in.
        // It decides REACHABILITY, and getting that wrong generates scenarios a user cannot perform — you
        // cannot click a tab in a window sitting on another Space, and such scenarios fail for reasons the
        // app is not responsible for.
        var onSpaceOf: Int? = nil
        // Minimized windows, by created order. A minimized window is off screen, so you cannot click its
        // tabs, fullscreen it or navigate to it — the only thing you can do is bring it back. Tracking this
        // keeps those actions out of the stream instead of emitting model no-ops.
        var minimized = Set<Int>()
        // always start with a window, else the first actions are all no-ops
        actions.append(.newWindow(pid: 1))
        tabsPerWindow.append(1)
        activeTab.append(0)
        func reach(_ w: Int) {
            let target: Int? = fullscreen.contains(w) ? w : nil
            guard target != onSpaceOf else { return }
            actions.append(.switchToSpace(window: w))   // clicking a window on another Space goes there first
            onSpaceOf = target
        }
        while actions.count < length {
            let w = rng.next(tabsPerWindow.count)
            switch rng.next(8) {
            case 0:
                actions.append(.newWindow(pid: pid_t(1 + rng.next(2))))   // 2 apps: cross-app clusters
                tabsPerWindow.append(1)
                activeTab.append(0)
                onSpaceOf = nil                        // a new window opens on the windowed Space
            case 1 where !minimized.contains(w):
                reach(w)
                actions.append(.openTab(window: w))
                activeTab[w] = tabsPerWindow[w]        // the new tab is appended and takes over
                tabsPerWindow[w] += 1
            case 2 where tabsPerWindow[w] > 1 && !minimized.contains(w):
                reach(w)
                activeTab[w] = (activeTab[w] + 1 + rng.next(tabsPerWindow[w] - 1)) % tabsPerWindow[w]
                actions.append(.switchTab(window: w, tab: activeTab[w]))
            case 3 where !fullscreen.contains(w) && !minimized.contains(w):
                reach(w)
                actions.append(.enterFullscreen(window: w))
                fullscreen.insert(w)
                onSpaceOf = w
            case 4 where !minimized.contains(w):
                actions.append(.switchToSpace(window: w))
                onSpaceOf = fullscreen.contains(w) ? w : nil
            // A fullscreen window has no minimize — the yellow button is gone and the Dock shows no tile for
            // it — so only windowed ones, and only from the Space they are on.
            case 5 where !minimized.contains(w) && !fullscreen.contains(w) && onSpaceOf == nil:
                actions.append(.minimize(window: w))
                minimized.insert(w)
            // The Dock is reachable from anywhere, but restoring a windowed window puts you back on the
            // windowed Space, so only generate it from there rather than model that hop twice.
            case 6 where minimized.contains(w) && onSpaceOf == nil:
                actions.append(.restoreFromDock(window: w))
                minimized.remove(w)
            default:
                actions.append(.show)
            }
        }
        // end on a show: the ground-truth property is about what the switcher displays
        if actions.last != .show { actions.append(.show) }
        return (actions, config)
    }

    /// Run one scenario under every ordering; nil if it stays correct.
    static func failure(_ scenario: TestScenario, _ c: Config)
            -> (ordering: TestScenarioSimulator.Ordering, handover: TestScenarioSimulator.HandoverOrder,
                late: TestScenarioSimulator.LateRead, failures: [String])? {
        TestScenarioSimulator.fuzzFailure(scenario, duplicateTitles: c.duplicateTitles,
                                          reusesTabWindows: c.reusesTabWindows,
                                          tabBarResizesWindow: c.tabBarResizesWindow,
                                          composedWindowTitles: c.composedWindowTitles)
    }

    /// Can a user actually PERFORM this sequence? `shrink` drops actions blindly, and a candidate the generator
    /// could not have produced "fails" for something the app is not responsible for: dropping an inserted
    /// `switchToSpace` leaves a click on a window sitting on another Space, and dropping a `newWindow`
    /// renumbers every later window. So each action must pass the same rule `scenario(seed:)` applies to it.
    /// An action naming a window that was never created is a model no-op and constrains nothing.
    static func isReachable(_ scenario: TestScenario) -> Bool {
        var windowCount = 0
        var fullscreen = Set<Int>()
        var minimized = Set<Int>()
        var onSpaceOf: Int? = nil
        for action in scenario {
            if case .newWindow = action { windowCount += 1; onSpaceOf = nil }
            guard let w = action.window, w < windowCount else { continue }
            let isFullscreen = fullscreen.contains(w), isMinimized = minimized.contains(w)
            let onItsSpace = !isMinimized && (isFullscreen ? w : nil) == onSpaceOf
            switch action {
            case .openTab, .switchTab:
                guard onItsSpace else { return false }
            case .enterFullscreen:
                guard onItsSpace && !isFullscreen else { return false }
                fullscreen.insert(w); onSpaceOf = w
            case .switchToSpace:
                guard !isMinimized else { return false }
                onSpaceOf = isFullscreen ? w : nil
            case .minimize:
                guard onItsSpace && !isFullscreen else { return false }
                minimized.insert(w)
            case .restoreFromDock:
                guard isMinimized && onSpaceOf == nil else { return false }
                minimized.remove(w)
            case .newWindow, .show: break
            }
        }
        return true
    }

    /// Delta-debug: repeatedly try dropping each action, keeping any drop that PRESERVES a failure. Compares
    /// only that it still fails, not how — a smaller scenario often trips the same bug through a shorter
    /// path, which is exactly what we want to read.
    static func shrink(_ scenario: TestScenario, _ c: Config) -> TestScenario {
        var best = scenario
        var improved = true
        while improved, best.count > 1 {
            improved = false
            // Never drop a TRAILING `show`. The end-of-run property is about a SETTLED state, and a `show` is
            // what settles one — it carries the discovery of any tab minted by a switch. Dropping it yields
            // "failures" that are just scenarios judged mid-flight.
            let droppable = best.last == .show ? best.indices.dropLast() : best.indices[...]
            for i in droppable {
                var candidate = best
                candidate.remove(at: i)
                if isReachable(candidate), failure(candidate, c) != nil {
                    best = candidate
                    improved = true
                    break
                }
            }
        }
        return best
    }

    /// Seeds whose scenarios currently FAIL, so the sweep can stay green while they are triaged one at a
    /// time. This list is the backlog, and it is meant to SHRINK — never add to it to make a red build pass
    /// without first reading the repro and writing down what it is. Each is reproducible on demand:
    /// `TestScenarioGenerator.scenario(seed:)` then `shrink`. CHANGING THE GENERATOR RESHUFFLES WHICH SEED
    /// PRODUCES WHAT, so this list must be recomputed after any edit to `scenario(seed:)` — it names
    /// scenarios, not bugs.
    ///
    /// The committed sweep is kept small (`testGeneratedScenariosStayCorrect`) because each scenario runs
    /// under every interleaving, and the wall-clock budget is better spent on orderings than on seeds: every
    /// bug this generator has found lived in a race, not in an exotic action sequence.
    ///
    /// When a seed does land here and the cause is in `matchSiblings`, resist bolting on another guard: it is
    /// pinned by several tests and deserves a considered change. In particular, widening the title path to the
    /// full `settledOnAnotherWindowsSpace` rule the geometry path uses breaks
    /// `testTitleReadThatChangesMembershipLeavesAFixedPoint`. The narrow version that did land is
    /// `belongsToAWindowOnAnotherSpace`.
    ///
    /// Current entry, untriaged; it fails under `.prompt`, so it is not a late-read race:
    /// - `94` — `[newWindow, openTab, switchTab, openTab, minimize, show]`: a 3-tab window shows TWO tiles.
    static let knownFailingSeeds: Set<UInt64> = [94]

    private struct SweptFailure {
        let rank: Int                  // position in the swept seeds, so the report picks the same one every run
        let seed: UInt64
        let scenario: TestScenario
        let config: Config
    }

    /// Sweep `seeds`; returns the LOWEST-seed failure, already shrunk, rendered as a ready-to-paste scenario.
    ///
    /// Seeds are independent and the kernel is pure, so the sweep fans out across the cores. It is by far the
    /// suite's slowest test, and on an M2 (4+4 cores) it dropped from 8.8s to 2.2s in Debug, taking the whole
    /// suite from 11.2s to 4.6s. Reporting stays deterministic because the LOWEST seed wins rather than
    /// whichever core lands first, and only that one is shrunk.
    static func sweepFailure(seeds: Range<UInt64>, length: Int = 14) -> String? {
        let swept = seeds.filter { !knownFailingSeeds.contains($0) }
        let lock = NSLock()
        var lowest: SweptFailure? = nil
        DispatchQueue.concurrentPerform(iterations: swept.count) { rank in
            lock.lock()
            let outranked = lowest.map { $0.rank < rank } ?? false
            lock.unlock()
            guard !outranked else { return }
            let (scenario, config) = self.scenario(seed: swept[rank], length: length)
            guard failure(scenario, config) != nil else { return }
            lock.lock()
            if lowest.map({ rank < $0.rank }) ?? true {
                lowest = SweptFailure(rank: rank, seed: swept[rank], scenario: scenario, config: config)
            }
            lock.unlock()
        }
        guard let found = lowest else { return nil }
        let minimal = shrink(found.scenario, found.config)
        // `shrink` keeps only failing candidates, so the shrunk scenario still fails; it is labelled with the
        // ordering it fails under, which need not be the original's
        guard let (ordering, handover, late, failures) = failure(minimal, found.config) else {
            return "seed \(found.seed) (\(found.config.description)) failed, but its shrunk scenario passes"
        }
        return """
            seed \(found.seed) (\(found.config.description)) shrunk to \(minimal.count) action(s) from \(found.scenario.count), \
            which breaks under ordering .\(ordering) handover .\(handover) lateRead .\(late):
              [\(minimal.map { $0.description }.joined(separator: ", "))]
              \(failures.joined(separator: "\n  "))
            """
    }
}

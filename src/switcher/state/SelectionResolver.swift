import Foundation

/// One window as seen by the selection kernel — just the fields selection logic needs.
/// Decouples the pure decision from the `Window` AppKit class so this is unit-testable.
struct SelectionWindow: Equatable {
    let id: String
    let visible: Bool
    let lastFocusOrder: Int
    let isMinimized: Bool
    let isWindowlessApp: Bool
    /// This window was NOT in the list when the shortcut was pressed. It belongs wherever the model puts it
    /// (the drawn list must show the truth, so a window created and focused behind the switcher takes tile
    /// 0), but it was not among the windows the user was choosing between, so the default pick steps over it.
    ///
    /// Presence at the summon, NOT "gained focus since": a tab group re-electing a different member of ITSELF
    /// as the drawn one is a focus change with no newcomer, and stepping over it slides the pick a tile
    /// further every time.
    ///
    /// Being a newcomer is not on its own a reason to step over it — see `defaultPickIndexAsOfSummon`,
    /// which only does so for the ones that lengthened the list rather than replaced a window that left it.
    var appearedAfterSummon = false
}

/// Snapshot of everything the kernel needs to pick the next selection. No globals, no AppKit.
struct SelectionInputs: Equatable {
    let list: [SelectionWindow]
    let selectedIndex: Int
    let selectedTarget: String?
    /// True iff `Preferences.windowOrder != .recentlyFocused` AND `Applications.frontmostPid != nil`. Gates
    /// the lowest-`lastFocusOrder` initial pick, used for every other window order (recently created,
    /// alphabetical, Space).
    let useLastFocusedRule: Bool
    /// How many windows were VISIBLE when the shortcut was pressed. Compared against the visible count now,
    /// it says how many of the newcomers actually lengthened the list — see `defaultPickIndexAsOfSummon`.
    let visibleCountAtSummon: Int
    /// True once the user moved the selection themselves. Until then `selectedTarget` is merely where the
    /// DEFAULT landed, not a commitment to that window — see `SwitcherSession.userPickedSelection`.
    let userPickedSelection: Bool
    /// Is the window the user is looking at among the drawn tiles? Why the default pick needs it is in
    /// `defaultPickIndexAsOfSummon`; how the shell answers it is `currentWindowIsDrawn(_ evidence:)`.
    /// Defaults to `true`: the ordinary case.
    var currentWindowIsDrawn = true
    var removalFallback: SelectionRemovalFallback? = nil
}

/// Who inherits the selection if the window a shortcut action was aimed at leaves the list, recorded at the
/// press. When the frontmost app's window closes, the app focuses another of its windows, and that focus bump
/// can reach us before or after the removal. Following ids through both orders lands on different windows,
/// so the heir is decided from the model list as it stood when the user pressed the key.
struct SelectionRemovalFallback: Equatable {
    let target: String
    /// Hidden tab siblings first (after closing one tab, the same window stays, drawn by another tab), then
    /// the visible windows after the target, then the ones before it, nearest first.
    let candidates: [String]
}

/// One window of the frontmost app, seen the way "is the window the user is looking at drawn?" needs it.
struct FrontmostAppWindow: Equatable {
    let visible: Bool
    let isWindowlessApp: Bool
    let isPhantom: Bool
    let isMinimized: Bool
}

enum CurrentWindowDrawEvidence: Equatable {
    case exactWindow(isDrawn: Bool)
    case application([FrontmostAppWindow])
    case unknown
}

/// What the kernel recommends. Wrapper translates this into side effects (highlight redraws,
/// scroll-to-visible, thumbnail preview, etc.).
enum SelectionDecision: Equatable {
    /// No visible window in the list. Wrapper: clear `selectedTarget` and the hover.
    case clearTargetAndHover

    /// "From scratch" initial-pick path with a valid pick. Wrapper: clear hovered + reset
    /// `selectedTarget` first, then move selection to `index`.
    case resetThenSelect(Int)

    /// "From scratch" but list has nothing to land on. `decide` returns `clearTargetAndHover` before it can get
    /// here, so nothing reaches it today. Wrapper: clear hovered, reset `selectedTarget` and
    /// `userPickedSelection`, and put `selectedIndex` back to 0.
    case resetWithoutSelection

    /// Move selection to `index`. `selectedTarget` follows to `list[index].id`.
    case selectAt(Int)
}

enum SelectionResolver {
    /// Actions can arrive after the model changes but before its deferred repaint repairs the index.
    /// Follow the displayed selection's identity; a removed target cannot hand an action to its neighbor.
    static func selectedWindow<Element>(in windows: [Element], at index: Int, target: String?,
                                        id: (Element) -> String) -> Element? {
        if windows.indices.contains(index), target == nil || id(windows[index]) == target {
            return windows[index]
        }
        guard let target else { return nil }
        return windows.first { id($0) == target }
    }

    /// Reconcile the rendered selection with the current model. Default-selection rules take precedence
    /// until the user commits to a target; a missing target is replaced by a visible neighbor.
    static func decide(_ i: SelectionInputs) -> SelectionDecision {
        // 1) Empty visible list.
        let visibleIndexes = i.list.indices.filter { i.list[$0].visible }
        guard !visibleIndexes.isEmpty else {
            return .clearTargetAndHover
        }
        // 2) Re-pick from scratch while the selection is still just the DEFAULT — no target yet, or the user
        // hasn't moved it. The window set is still settling as the switcher opens (tabs group, Spaces settle),
        // so a default computed a moment ago may no longer BE the second visible window; re-deriving keeps it
        // meaning "the window you were on before". Only a target the USER chose is followed by id below —
        // that's what must not jump when AX events reorder the list mid-show (#5665). Conflating the two locks
        // the default onto whatever occupied the slot mid-churn and then trails it across the list.
        if i.selectedTarget == nil || !i.userPickedSelection {
            return resetInitialPick(i)
        }
        // 3) Try to restore the user's chosen target by id.
        if let targetIndex = findTarget(i.list, i.selectedTarget) {
            return .selectAt(targetIndex)
        }
        // 4) Target gone after a shortcut action — hand the selection to the heir recorded at the press.
        if let heir = removalHeir(i) {
            return .selectAt(heir)
        }
        // 5) Target gone — adapt to the closest visible.
        return adapt(i, visibleIndexes: visibleIndexes)
    }

    /// The index `Windows.setInitialSelectedAndHoveredWindowIndex` selects; the reset is the wrapper's.
    static func initialPickIndex(_ i: SelectionInputs) -> Int? {
        if i.useLastFocusedRule, let idx = getLastFocusedOrderWindowIndex(i.list) {
            return idx
        }
        // Edge case: the top two drawn windows both minimized — land on the first rather than cycling past. Counts
        // drawn windows, as `secondVisibleIndex` does: under `Minimized windows: Hide` hidden ones keep their MRU place.
        let visible = i.list.indices.filter { i.list[$0].visible }
        if visible.count >= 2 && i.list[visible[0]].isMinimized && i.list[visible[1]].isMinimized {
            return visible[0]
        }
        return defaultPickIndexAsOfSummon(i.list, i.visibleCountAtSummon, i.currentWindowIsDrawn)
    }

    /// The default pick, over the MRU as it stood when the shortcut was pressed.
    ///
    /// **What is stepped over is the window you are ON, and only if it is actually drawn.** The rule reads
    /// "the window you were on before this one", which is the SECOND drawn window only while the first one
    /// is the current one. Filters can drop the current window from the list — `Apps to show: Non-active
    /// apps` removes the whole frontmost app — and then the first drawn window already IS the previous one:
    /// stepping over it lands on the one before THAT, so alt-tab skips a window and the two-window toggle
    /// never comes back (#5941). `currentWindowIsDrawn` is the shell's answer to that question.
    ///
    /// The list itself must keep showing the truth: a window created and focused behind the switcher takes
    /// tile 0 and pushes everything along. But the user pressed the shortcut to get back to the window they
    /// were on before, and that intent does not change because something else appeared afterwards. Stepping
    /// over such a newcomer keeps "previous window" meaning what it meant at the moment of the press, while
    /// the tiles around it move.
    ///
    /// **Only an arrival pushes the pick along; a replacement does not.** A newcomer can also take a tile
    /// that another window just gave up, and then nothing moved down for the pick to compensate for. Live
    /// case: two Finder windows with tabs, switch a tab, summon. The incoming tab is a window the model had
    /// never seen (untracked inactive tabs are the norm), so it is a newcomer at tile 0 — but the tab it
    /// replaced left the drawn list in the same breath, so tile 1 is still the other Finder window. Stepping
    /// over the newcomer aimed one tile past it, at an unrelated app. The two are told apart by the length of
    /// the list: as many newcomers are stepped over, from the front, as the drawn list grew since the summon.
    /// That is a count, not a match; SelectionResolverSpecs.md states the gap.
    ///
    /// This is not a pin to one window: it is re-derived every time, so a correction that tells us who was
    /// really frontmost at the press re-answers the question (a correction re-orders windows that were
    /// already there, so none of them is a newcomer), and a window that closes or stops being drawn simply
    /// drops out of the answer.
    /// When stepping over leaves nothing to land on, the plain rule takes over.
    static func defaultPickIndexAsOfSummon(_ list: [SelectionWindow], _ visibleCountAtSummon: Int,
                                           _ currentWindowIsDrawn: Bool = true) -> Int? {
        let visible = list.indices.filter { list[$0].visible }
        var arrivals = max(0, visible.count - visibleCountAtSummon)
        var asOfSummon = [Int]()
        for index in visible {
            if arrivals > 0 && list[index].appearedAfterSummon {
                arrivals -= 1
            } else {
                asOfSummon.append(index)
            }
        }
        guard let front = asOfSummon.first else {
            // Every drawn window arrived after the summon, so there is no "as of the summon" list to answer
            // from — fall back to the plain rule over what is drawn now, still stepping over the front only
            // when the current window is among it.
            return currentWindowIsDrawn ? secondVisibleIndex(list) : visible.first
        }
        guard currentWindowIsDrawn else { return front }
        return asOfSummon.count > 1 ? asOfSummon[1] : front
    }

    /// The default pick: the PREVIOUSLY-focused window, i.e. the SECOND visible window in MRU order — you
    /// summon the switcher to get back to the window you were on before this one. Wraps to the only visible
    /// window when there is just one; nil when none is visible.
    ///
    /// Counts VISIBLE windows, not raw indices: hidden windows sit in the MRU too. A background tab is fronted
    /// the moment it's discovered and then hidden once it's grouped, so index 0 can be hidden and index 1 IS
    /// the current window.
    static func secondVisibleIndex(_ list: [SelectionWindow]) -> Int? {
        let visible = list.indices.filter { list[$0].visible }
        guard let current = visible.first else { return nil }
        return visible.count > 1 ? visible[1] : current
    }

    /// Returns the index of the visible non-windowless window with the lowest `lastFocusOrder`.
    static func getLastFocusedOrderWindowIndex(_ list: [SelectionWindow]) -> Int? {
        var bestIndex: Int? = nil
        var bestOrder = Int.max
        for (idx, w) in list.enumerated() {
            if !w.isWindowlessApp && w.visible && w.lastFocusOrder < bestOrder {
                bestOrder = w.lastFocusOrder
                bestIndex = idx
            }
        }
        return bestIndex
    }

    /// Answers `SelectionInputs.currentWindowIsDrawn` from the frontmost app's own windows.
    ///
    /// The question is not "does this app have a drawn tile" but "is a window that could be the one the user
    /// is looking at being kept out of the list". Only a filter can do that, and only to a window that
    /// exists: an app with no such window is not having anything hidden from the user, so the ordinary rule
    /// applies and the front tile is stepped over as the window they are on.
    ///
    /// That distinction is the whole of #5960. Closing the last window of the frontmost app leaves it running
    /// and still frontmost with nothing but a windowless placeholder — which `Windowless apps: Hide` then
    /// drops — so no tile belonged to it and the pick stopped stepping over the front tile. The window on top
    /// of the screen was the front tile, and alt-tab handed the user the window they were already looking at.
    /// Same shape for an app left with only minimized windows under `Minimized windows: Hide`.
    ///
    /// So a placeholder, a phantom and a minimized window are all skipped: none of them is a window the user
    /// can be looking at. Everything else the app owns counts, drawn or not — which keeps #5941 exact for the
    /// filters that drop a whole app, and coarse for the Spaces / Screens ones. The shell falls back to this
    /// app-wide rule only when attention names no viable exact window.
    static func currentWindowIsDrawn(_ frontmostAppWindows: [FrontmostAppWindow]) -> Bool {
        let candidates = frontmostAppWindows.filter { !$0.isWindowlessApp && !$0.isPhantom && !$0.isMinimized }
        guard !candidates.isEmpty else { return true }
        return candidates.contains { $0.visible }
    }

    /// `.exactWindow` is exact: the shell gives it only when it can name the window that could be the drawn
    /// front one. `.application` uses the app-wide rule above. `.unknown` keeps the ordinary rule (`true`):
    /// guessing `false` while the user's window is drawn selects the window they are already on.
    static func currentWindowIsDrawn(_ evidence: CurrentWindowDrawEvidence) -> Bool {
        switch evidence {
        case .exactWindow(let isDrawn): return isDrawn
        case .application(let windows): return currentWindowIsDrawn(windows)
        case .unknown: return true
        }
    }

    static func removalFallback(_ list: [SelectionWindow], target: String, tabSiblings: [String]) -> SelectionRemovalFallback? {
        guard let index = list.firstIndex(where: { $0.id == target }) else { return nil }
        let after = list[(index + 1)...].filter { $0.visible }.map { $0.id }
        let before = list[..<index].reversed().filter { $0.visible }.map { $0.id }
        let hiddenSiblings = tabSiblings.filter { id in list.contains { $0.id == id && !$0.visible } }
        return SelectionRemovalFallback(target: target, candidates: hiddenSiblings + after + before)
    }

    private static func removalHeir(_ i: SelectionInputs) -> Int? {
        guard let fallback = i.removalFallback, fallback.target == i.selectedTarget else { return nil }
        return fallback.candidates.lazy.compactMap { findTarget(i.list, $0) }.first
    }

    /// The drawn index `step` tiles from `from`, wrapping around. `from` is clamped first: a window can close
    /// under the open switcher, and the selection fix-up runs behind `switcherUiRepaintCoalescer`, so a
    /// trackpad or key-repeat step can arrive with `from` past the end.
    static func indexAfterCycling(_ visible: [Bool], from: Int, step: Int) -> Int {
        guard visible.contains(true) else { return from }
        var target = min(from, visible.count - 1)
        for _ in 0...visible.count {
            let next = (target + step) % visible.count
            target = next < 0 ? visible.count + next : next
            if visible[target] { break }
        }
        return target
    }

    /// Find the user's chosen window by id, returning its current index if visible.
    static func findTarget(_ list: [SelectionWindow], _ targetId: String?) -> Int? {
        guard let targetId else { return nil }
        return list.firstIndex { $0.id == targetId && $0.visible }
    }

    /// **Where the hover highlight belongs after the list changed under it.**
    ///
    /// `hoveredIndex` is a position, and a structural change keeps it a valid position while making it point
    /// at a different window: insert or remove a tile before the hovered one and the highlight silently slides
    /// to a neighbour. A bounds check cannot see that, because nothing is out of bounds.
    ///
    /// So the hover is re-derived from the window it MEANT. Gone means gone: a window that left the list or is
    /// no longer drawn takes its highlight with it rather than handing it to whoever inherited the slot.
    static func reanchorHover(target: String, in list: [SelectionWindow]) -> Int? {
        list.firstIndex { $0.id == target && $0.visible }
    }

    // MARK: - Internal

    private static func resetInitialPick(_ i: SelectionInputs) -> SelectionDecision {
        if let idx = initialPickIndex(i) {
            return .resetThenSelect(idx)
        }
        return .resetWithoutSelection
    }

    /// Keeps `selectedIndex` while it is drawn; otherwise the nearest drawn index before it, or the first one
    /// after it when none comes before. `visibleIndexes` is non-empty by the caller's guard.
    private static func adapt(_ i: SelectionInputs, visibleIndexes: [Int]) -> SelectionDecision {
        guard !visibleIndexes.contains(i.selectedIndex) else { return .selectAt(i.selectedIndex) }
        return .selectAt(visibleIndexes.last(where: { $0 < i.selectedIndex }) ?? visibleIndexes[0])
    }
}

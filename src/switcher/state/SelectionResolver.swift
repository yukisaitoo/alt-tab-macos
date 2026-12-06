import Foundation

/// One window as seen by the selection kernel — just the fields selection logic needs.
/// Decouples the pure decision from the `Window` AppKit class so this is unit-testable.
struct SelectionWindow: Equatable {
    let id: String
    let visible: Bool
    let lastFocusOrder: Int
    let isWindowlessApp: Bool
}

/// Snapshot of everything the kernel needs to pick the next selection. No globals, no AppKit.
struct SelectionInputs: Equatable {
    let list: [SelectionWindow]
    let selectedIndex: Int
    let selectedTarget: String?
    /// An app is frontmost, so there is a window the user is on for the initial pick to land on.
    let hasFrontmostApp: Bool
    /// True once the user moved the selection themselves. Until then `selectedTarget` is merely where the
    /// DEFAULT landed, not a commitment to that window — see `SwitcherSession.userPickedSelection`.
    let userPickedSelection: Bool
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
        // so a default computed a moment ago may no longer be the window the user is on; re-deriving keeps it
        // meaning that. Only a target the USER chose is followed by id below —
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

    /// The index `Windows.setInitialSelectedAndHoveredWindowIndex` selects; the reset is the wrapper's. The
    /// switcher opens on the window the user is on, so a quick tap of the shortcut changes nothing: the drawn
    /// window focused most recently while an app is frontmost, else the first drawn one.
    static func initialPickIndex(_ i: SelectionInputs) -> Int? {
        if i.hasFrontmostApp, let idx = getLastFocusedOrderWindowIndex(i.list) { return idx }
        return i.list.indices.first { i.list[$0].visible }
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

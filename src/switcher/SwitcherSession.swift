import Cocoa

/// Holds all state scoped to a single switcher invocation: from when the user
/// first triggers the shortcut to when the panel is dismissed.
///
/// `current` is non-nil iff the switcher panel is conceptually shown to the
/// user. Lifetime is owned by `App.showUiOrCycleSelection` (creates) and
/// `App.hideUi` (destroys).
final class SwitcherSession {
    static var current: SwitcherSession? { didSet { isActive = current != nil } }
    /// Stored, not derived from `current`: the input taps and capture closures read it off main, and
    /// reading `current` there could retain a session main is releasing at that moment.
    private(set) static var isActive = false

    var isFirstSummon: Bool = true
    var forceDoNothingOnRelease: Bool = false

    /// `systemUptime` at which `TilesPanel.reveal()` made the panel visible this summon: the key-repeat grace
    /// anchor that cannot go missing.
    var panelShownAt: TimeInterval?
    /// The window whose capture the summon waits for before showing the panel, and since when
    /// (`App.revealPanelAfterCapture`).
    var awaitedThumbnail: (wid: CGWindowID, since: TimeInterval)?

    var selectedIndex: Int = 0
    var hoveredIndex: Int?
    var selectedTarget: String?
    /// The window `hoveredIndex` MEANS, so the highlight can be re-anchored when the list changes under it.
    /// An index alone survives a structural change as a valid number pointing at a different window: insert
    /// or remove a tile before the hovered one and the hover silently moves to its neighbour, which the
    /// bounds check cannot catch because the index is still in range.
    var hoveredTarget: String?
    /// True once the USER cycled the selection (shortcut/arrows), pointed at a tile, or acted on the
    /// selection (`ShortcutActions`), as opposed to it sitting on the default pick untouched. It decides
    /// whether `selectedTarget` is a commitment to
    /// follow or just where the default landed: a user's pick must stay on ITS window however the list
    /// reorders (#5665), while the default must keep tracking the model — the window set is still settling
    /// when the switcher opens, and locking the default onto whatever occupied the slot mid-churn made the
    /// selection trail that window to a nonsense position as the list reordered.
    var userPickedSelection = false
    /// Set by a shortcut action on the selected window; see `SelectionRemovalFallback`. Any selection move
    /// the user makes afterwards supersedes it.
    var removalFallback: SelectionRemovalFallback?

    func performUserSelection(_ update: () -> Void) {
        userPickedSelection = true
        update()
    }

    /// Every window id the model held when the shortcut was pressed. A window in here is one the user was
    /// already choosing among, so it can never be a "newcomer" the default pick steps over, however its
    /// focus moves afterwards.
    ///
    /// Gaining focus is NOT enough on its own: a tab group re-electing its representative mid-session focuses
    /// another tab of the SAME window, and stepping over it slides the pick one tile further each time. Presence
    /// at the summon is what tells a genuine newcomer from a reshuffle of what was already on screen.
    var windowIdsAtSummon = Set<String>()
    /// How many windows were DRAWN when the shortcut was pressed, measured on the first selection pass of the
    /// summon (see `Windows.selectionInputs`). Newcomers only push the default pick along while the list is
    /// longer than this — one that merely took the tile of a window that left it moved nothing.
    var visibleWindowCountAtSummon: Int?
}

import Cocoa

/// Holds all state scoped to a single switcher invocation: from when the user
/// first triggers the shortcut to when the panel is dismissed.
///
/// `current` is non-nil iff the switcher panel is conceptually shown to the
/// user. Lifetime is owned by `Switcher.showUiOrCycleSelection` (creates) and
/// `Switcher.hideUi` (destroys).
final class SwitcherSession {
    static var current: SwitcherSession? { didSet { isActive = current != nil } }
    /// Stored, not derived from `current`: the input taps and capture closures read it off main, and
    /// reading `current` there could retain a session main is releasing at that moment.
    private(set) static var isActive = false

    var isFirstSummon: Bool = true
    var forceDoNothingOnRelease: Bool = false

    /// `systemUptime` at which `TilesPanel.reveal()` made the panel visible, nil before that; ticks before reveal use
    /// the arm-relative fallback (`KeyRepeatPolicy.shouldApplyArtificialRepeat`).
    var panelShownAt: TimeInterval?
    /// The window whose capture the summon waits for before showing the panel, and since when
    /// (`Switcher.revealPanelAfterCapture`).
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
    /// whether `selectedTarget` is a commitment to follow or just where the default landed: a user's pick stays
    /// on ITS window however the list reorders, while the default keeps tracking the model, because the window
    /// set is still settling when the switcher opens.
    var userPickedSelection = false
    /// Set by a shortcut action on the selected window; see `SelectionRemovalFallback`. Any selection move
    /// the user makes afterwards supersedes it.
    var removalFallback: SelectionRemovalFallback?
    /// The app the quit shortcut last asked to quit, and the `systemUptime` it asked at (`QuitPolicy.action`).
    var quitRequest: (pid: pid_t, at: TimeInterval)?
}

import Cocoa

/// The switcher's selected and hovered tiles: the initial pick, cycling, hover, and following a window when the
/// list changes under an open switcher. Everything here acts on `SwitcherSession.current` and indexes `Windows.list`.
enum SwitcherSelection {
    private static var lastWindowActivityType = WindowActivityType.none

    static func voiceOverWindow(_ windowIndex: Int = (SwitcherSession.current?.selectedIndex ?? 0)) {
        guard SwitcherSession.isActive && TilesPanel.shared.isKeyWindow
                && NSWorkspace.shared.isVoiceOverEnabled else { return }
        // it seems that sometimes makeFirstResponder is called before the view is visible
        // and it creates a delay in showing the main window; calling it with some delay seems to work around this
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) {
            let window = TileGrid.recycledViews[windowIndex]
            if window.representedWindow != nil && window.window != nil {
                TilesPanel.shared.makeFirstResponder(window)
            }
        }
    }

    /// One-line dump of the switcher's tiles in list order + the selected index — the single most
    /// useful signal for the tab-detection race (a stray 2nd tile, a tile that appears/vanishes across two
    /// dumps, a selected index on the wrong tile). Debug level. `*` marks the selected tile;
    /// `+` shown / `-` hidden; per tile: app, wid, `t`abbed / `p`hantom / `f`ullscreen / `h`eld /
    /// `w`indowless-placeholder / `F`ocused flags, size, and spaceIds.
    /// Size is logged because tab grouping keys on it — without it a capture can't be replayed into the
    /// `RealWorldScenariosTests` corpus without inventing frames.
    ///
    /// `w` names a windowless placeholder, which otherwise shows only as a missing wid, so an app showing a
    /// real tile AND a placeholder doesn't read as two ordinary windows. `F` next to `p` shows a window flagged
    /// phantom while it is the focused one.
    static func logTileDump(_ context: String) {
        guard Logger.debugEnabled else { return }
        let selected = SwitcherSession.current?.selectedIndex ?? -1
        let frontmostPid = Applications.frontmostPid
        let tiles = Windows.list.enumerated().map { (i, w) -> String in
            let held = w.cgWindowId.map { Windows.windowsHeldVisibleForTab.contains($0) } ?? false
            let focused = w.application.pid == frontmostPid && w.application.focusedWindow === w
            let flags = "\(w.isTabbed ? "t" : "")\(w.isPhantom ? "p" : "")\(w.isFullscreen ? "f" : "")\(held ? "h" : "")\(w.isWindowlessApp ? "w" : "")\(focused ? "F" : "")"
            let app = w.application.runningApplication.localizedName ?? "?"
            let frame = w.size.map { "\(Int($0.width))x\(Int($0.height))@\(Int(w.position?.x ?? 0)),\(Int(w.position?.y ?? 0))" } ?? "-"
            // ax=<hash of the AXUIElement, mod 100000>: a diagnostic hash for spotting the same element across
            // wids (e.g. when Finder mints a new wid for a tab switch), not an identity; it may collide.
            let ax = w.axUiElement.map { String(CFHash($0) % 100000) } ?? "-"
            return "\(i == selected ? "*" : "")\(w.shouldShowTheUser ? "+" : "-")\(i):\(app)#\(w.cgWindowId ?? 0)ax\(ax)\(flags.isEmpty ? "" : "(\(flags))")\(frame)sp\(w.spaceIds)"
        }
        // `space=` is the Space the tiles below were filtered and sorted AGAINST, at the instant of this
        // render. Without it a capture cannot tell a wrong list from a right list judged against the Space
        // the user had just left, which is what the live Space tests assert on.
        Logger.debug { "show[\(context)] sel=\(selected) space=\(Spaces.currentSpaceId) "
            + "tiles=\(tiles.joined(separator: " "))" }
    }

    static func selectedWindow() -> Window? {
        guard let session = SwitcherSession.current,
              let window = SelectionResolver.selectedWindow(in: Windows.list, at: session.selectedIndex,
                  target: session.selectedTarget, id: { $0.id }) else { return nil }
        return window.shouldShowTheUser ? window : nil
    }

    static func setInitialSelectedAndHoveredWindowIndex() {
        guard let session = SwitcherSession.current else { return }
        let inputs = selectionInputs(session)
        let pickIndex = SelectionResolver.initialPickIndex(inputs)
        Logger.debug { "select initialPick=\(pickIndex.map(String.init) ?? "nil") hasFrontmostApp=\(inputs.hasFrontmostApp) visible=\(inputs.list.indices.filter { inputs.list[$0].visible })" }
        resetForInitialPick(session)
        if let idx = pickIndex {
            updateSelectedAndHoveredWindowIndex(idx)
        }
    }

    static func updateSelectedWindow() {
        guard let session = SwitcherSession.current else { return }
        let inputs = selectionInputs(session)
        let decision = SelectionResolver.decide(inputs)
        Logger.debug { "select decide=\(decision) fromTarget=\(session.selectedTarget ?? "nil") sel=\(session.selectedIndex)" }
        applySelectionDecision(decision, session: session)
        reanchorHover(session, inputs.list)
    }

    /// `closesOneTab`: closing a native tab leaves its window open, drawn by another tab. Minimize, hide
    /// and fullscreen act on the whole window or app, so its tabs cannot inherit the selection.
    static func commitToActionTarget(_ window: Window, closesOneTab: Bool) {
        guard let session = SwitcherSession.current else { return }
        session.userPickedSelection = true
        let siblings = closesOneTab ? (window.tabbedSiblingWids ?? []).compactMap { Windows.byWindowId[$0]?.id } : []
        session.removalFallback = SelectionResolver.removalFallback(selectionSnapshot(), target: window.id, tabSiblings: siblings)
    }

    private static func selectionInputs(_ session: SwitcherSession) -> SelectionInputs {
        SelectionInputs(
            list: selectionSnapshot(),
            selectedIndex: session.selectedIndex,
            selectedTarget: session.selectedTarget,
            hasFrontmostApp: Applications.frontmostPid != nil,
            userPickedSelection: session.userPickedSelection,
            removalFallback: session.removalFallback)
    }

    /// Project `Windows.list` into the kernel's window view (just the fields selection needs).
    private static func selectionSnapshot() -> [SelectionWindow] {
        Windows.list.map {
            SelectionWindow(id: $0.id, visible: $0.shouldShowTheUser, lastFocusOrder: $0.lastFocusOrder,
                            isWindowlessApp: $0.isWindowlessApp)
        }
    }

    /// **Where the hover highlight belongs after the list changed under it**, re-derived after every refresh
    /// that may have reordered the list.
    ///
    /// `hoveredIndex` is a position, and a structural change keeps it a valid position while making it point
    /// at a different window: insert or remove a tile before the hovered one and the highlight silently slides
    /// to a neighbour. A bounds check cannot see that, because nothing is out of bounds.
    ///
    /// So the hover is re-derived from the window it MEANT. Gone means gone: a window that left the list or is
    /// no longer drawn takes its highlight with it rather than handing it to whoever inherited the slot.
    /// Repaints both the tile that is losing it and the one taking it, so no stale highlight is left drawn on
    /// a tile that is no longer hovered.
    private static func reanchorHover(_ session: SwitcherSession, _ snapshot: [SelectionWindow]) {
        guard let target = session.hoveredTarget else { return }
        let previous = session.hoveredIndex
        let current = SelectionResolver.findTarget(snapshot, target)
        guard current != previous else { return }
        // The pointer is still over the tile it was on, which now draws another window. Forget that tile so
        // the next pointer move hovers whatever is under it.
        TileGrid.thumbnailOverView.previousTarget = nil
        session.hoveredIndex = current
        if current == nil { session.hoveredTarget = nil }
        [previous, current].compactMap { $0 }.forEach { TileGrid.highlight($0) }
    }

    private static func applySelectionDecision(_ decision: SelectionDecision, session: SwitcherSession) {
        switch decision {
        case .clearTargetAndHover:
            session.selectedTarget = nil
            session.hoveredIndex = nil
            session.hoveredTarget = nil
        case .resetThenSelect(let idx):
            resetForInitialPick(session)
            updateSelectedAndHoveredWindowIndex(idx)
        case .selectAt(let idx):
            updateSelectedAndHoveredWindowIndex(idx, fromRefresh: true)
        }
    }

    private static func resetForInitialPick(_ session: SwitcherSession) {
        let oldIndex = session.selectedIndex
        session.selectedIndex = 0
        session.selectedTarget = nil
        session.userPickedSelection = false
        TileGrid.highlight(oldIndex)
        if let oldHovered = session.hoveredIndex {
            session.hoveredIndex = nil
            session.hoveredTarget = nil
            TileGrid.highlight(oldHovered)
        }
    }

    /// `fromRefresh`: the list changed under the switcher, the user did nothing. The hover stays where the
    /// pointer put it (`reanchorHover` moves it with its window), and a pending `removalFallback` survives.
    static func updateSelectedAndHoveredWindowIndex(_ newIndex: Int, _ fromMouse: Bool = false, fromRefresh: Bool = false) {
        guard let session = SwitcherSession.current else { return }
        guard newIndex >= 0 && newIndex < Windows.list.count else { return }
        let newWindow = Windows.list[newIndex]
        guard newWindow.shouldShowTheUser else { return }
        var index: Int?
        if fromMouse {
            session.userPickedSelection = true
        }
        if fromMouse && (newIndex != session.hoveredIndex || lastWindowActivityType == .selection) {
            let oldIndex = session.hoveredIndex
            session.hoveredIndex = newIndex
            session.hoveredTarget = Windows.list[newIndex].id
            if let oldIndex {
                TileGrid.highlight(oldIndex)
            }
            index = session.hoveredIndex
            lastWindowActivityType = .hover
        }
        if !fromMouse && !fromRefresh {
            TileGrid.thumbnailOverView.resetHoveredWindow()
        }
        // The window at the same index can change. Its identity must still move so the selection follows
        // the new window instead of treating the previous one as selected.
        if !fromMouse
               && (newIndex != session.selectedIndex || session.selectedTarget != newWindow.id || lastWindowActivityType == .hover) {
            let oldIndex = session.selectedIndex
            if !fromRefresh { session.removalFallback = nil }
            session.selectedIndex = newIndex
            session.selectedTarget = newWindow.id
            TileGrid.highlight(oldIndex)
            index = session.selectedIndex
            lastWindowActivityType = .selection
        }
        guard let index else { return }
        TileGrid.highlight(index)
        // keyboard/programmatic selection scrolls the target into view; mouse hover must NOT, or hovering a
        // partially-clipped edge tile yanks the whole list — the accidental "edge scroll". Mouse users scroll
        // with the wheel/trackpad instead.
        if !fromMouse {
            let selectedView = TileGrid.recycledViews[index]
            TileGrid.scrollView.contentView.scrollToVisible(selectedView.frame)
        }
        voiceOverWindow(index)
    }

    static func cycleSelectedWindowIndex(_ step: Int, allowWrap: Bool = true) {
        guard let session = SwitcherSession.current else { return }
        guard Windows.list.contains(where: \.shouldShowTheUser) else { return }
        let selectedIndex = min(session.selectedIndex, Windows.list.count - 1)
        session.userPickedSelection = true  // from here the selection is the USER's pick, not the default
        let nextIndex = SelectionResolver.indexAfterCycling(Windows.list.map(\.shouldShowTheUser), from: selectedIndex, step: step)
        // don't wrap around at the end while key-repeating, or when the caller disallows wrapping
        if (((step > 0 && nextIndex < selectedIndex) || (step < 0 && nextIndex > selectedIndex)) &&
            (!allowWrap || ShortcutBinding.lastEventIsARepeat || !KeyRepeatTimer.timerIsSuspended))
               // don't cycle to another row, if !allowWrap
               || (!allowWrap && Windows.list[nextIndex].rowIndex != Windows.list[selectedIndex].rowIndex) {
            return
        }
        updateSelectedAndHoveredWindowIndex(nextIndex)
    }
}

private enum WindowActivityType {
    case none, hover, selection
}

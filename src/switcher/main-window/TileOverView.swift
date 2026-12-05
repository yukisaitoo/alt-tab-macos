import Cocoa

/// Above the tiles: the live window buttons over the hovered tile, laid out exactly over the ones every tile
/// draws at rest (`TileView`), so hovering only adds the symbols.
class TileOverView: FlippedView {
    static let buttonTypes: [TrafficLightButtonType] = [.close, .miniaturize, .fullscreen]
    let windowControlButtons = TileOverView.buttonTypes.map { TrafficLightButton($0, TileOverView.tooltip($0)) }
    var isShowingWindowControls = false
    weak var scrollView: ScrollView?
    var previousTarget: TileView?
    private var previousHoveredButton: TrafficLightButton?

    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _windowChangedKeyState() {}
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _layoutSubtreeWithOldSize(_ oldSize: NSSize) {}

    private static func tooltip(_ type: TrafficLightButtonType) -> String {
        switch type {
            case .close: return NSLocalizedString("Close window", comment: "")
            case .miniaturize: return NSLocalizedString("Minimize/Deminimize window", comment: "")
            case .fullscreen: return NSLocalizedString("Fullscreen/Defullscreen window", comment: "")
        }
    }

    convenience init() {
        self.init(frame: .zero)
        wantsLayer = true
        layer!.masksToBounds = false
        for button in windowControlButtons {
            addSubview(button)
            button.isHidden = true
        }
    }

    /// `point` is in the superview's coordinates, as AppKit passes it to `hitTest`.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let location = convert(point, from: superview)
        return windowControlButtons.first { !$0.isHidden && $0.bounds.contains($0.convert(location, from: self)) }
    }

    // MARK: - Mouse hover management

    func updateHover() {
        guard let scrollView, !scrollView.isCurrentlyScrolling, !ContextMenuEvents.isMenuOpen else { return }
        let location = convert(TilesPanel.shared.mouseLocationOutsideOfEventStream, from: nil)
        updateButtonHover(location)
        let newTarget = findTarget(location)
        guard newTarget !== previousTarget else { return }
        caTransaction {
            if let newTarget {
                hideWindowControls()
                newTarget.mouseMoved()
                showWindowControls(for: newTarget)
            } else {
                resetHoveredWindow()
            }
            previousTarget = newTarget
        }
    }

    /// Find the TrafficLightButton at the given point (in TileOverView's coordinate space)
    func findButton(_ location: NSPoint) -> TrafficLightButton? {
        guard isShowingWindowControls else { return nil }
        for button in windowControlButtons where !button.isHidden {
            let buttonPoint = button.convert(location, from: self)
            if button.bounds.contains(buttonPoint) {
                return button
            }
        }
        return nil
    }

    private func updateButtonHover(_ location: NSPoint) {
        let newHoveredButton = findButton(location)
        guard newHoveredButton !== previousHoveredButton else { return }
        if let old = previousHoveredButton {
            old.isMouseOver = false
            old.needsDisplay = true
        }
        if let new = newHoveredButton {
            new.isMouseOver = true
            new.needsDisplay = true
        }
        previousHoveredButton = newHoveredButton
    }

    /// Each tile is grown over the 1pt gap that follows it (`Appearance.interCellPadding`: right and below in LTR,
    /// left and below in RTL), so a pointer in the gap still hovers a tile.
    func findTarget(_ location: NSPoint) -> TileView? {
        guard let documentView = superview else { return nil }
        let leadingGrowth: CGFloat = App.shared.userInterfaceLayoutDirection == .leftToRight ? 0 : 1
        for case let view as TileView in documentView.subviews {
            let frame = view.frame
            let expandedFrame = CGRect(x: frame.minX - leadingGrowth, y: frame.minY, width: frame.width + 1, height: frame.height + 1)
            if expandedFrame.contains(location) {
                return view
            }
        }
        return nil
    }

    func resetHoveredWindow() {
        previousTarget = nil
        SwitcherSession.current?.hoveredTarget = nil
        if let oldIndex = SwitcherSession.current?.hoveredIndex {
            SwitcherSession.current?.hoveredIndex = nil
            TilesView.highlight(oldIndex)
        }
        hideWindowControls()
    }

    // MARK: - Window controls

    func showWindowControls(for view: TileView) {
        guard let window = view.window_ else { hideWindowControls(); return }
        isShowingWindowControls = true
        let origins = Self.buttonOrigins(window, anchor: CGPoint(x: view.buttonsOrigin.x + view.frame.minX, y: view.buttonsOrigin.y + view.frame.minY))
        for (button, origin) in zip(windowControlButtons, origins) {
            button.window_ = window
            if button.isHidden != (origin == nil) {
                button.isHidden = origin == nil
                button.needsDisplay = true
            }
            if let origin { assignIfDifferent(button, \.frame.origin, origin) }
        }
    }

    /// Where each of `buttonTypes` goes, in a row from `anchor`'s top-left, or nil when the window can't take that
    /// action. Slots stay fixed, so a missing button leaves a gap rather than moving the others.
    static func buttonOrigins(_ window: Window, anchor: CGPoint) -> [CGPoint?] {
        buttonTypes.enumerated().map { i, type in
            isAvailable(type, window) ? CGPoint(x: anchor.x + CGFloat(i) * (TrafficLightButton.size + TrafficLightButton.spacing), y: anchor.y) : nil
        }
    }

    private static func isAvailable(_ type: TrafficLightButtonType, _ window: Window) -> Bool {
        switch type {
            case .close: return window.canBeClosed()
            case .miniaturize, .fullscreen: return window.canBeMinDeminOrFullscreened()
        }
    }

    func hideWindowControls() {
        guard isShowingWindowControls else { return }
        isShowingWindowControls = false
        if let old = previousHoveredButton {
            old.isMouseOver = false
            previousHoveredButton = nil
        }
        for button in windowControlButtons {
            button.isHidden = true
        }
    }
}

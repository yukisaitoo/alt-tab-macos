import Cocoa

/// Above the tiles: the live window buttons over the hovered tile, laid out exactly over the ones every tile
/// draws at rest (`TileView`), so hovering only adds the symbols.
class TileOverView: FlippedView {
    static let buttonTypes: [TrafficLightButtonType] = [.close, .miniaturize, .fullscreen, .quit]
    private static let buttonInset = CGFloat(6)
    let windowControlButtons = [TrafficLightButton(.close, NSLocalizedString("Close window", comment: "")),
                                TrafficLightButton(.miniaturize, NSLocalizedString("Minimize/Deminimize window", comment: "")),
                                TrafficLightButton(.fullscreen, NSLocalizedString("Fullscreen/Defullscreen window", comment: "")),
                                TrafficLightButton(.quit, NSLocalizedString("Quit app", comment: ""))]
    var isShowingWindowControls = false
    weak var scrollView: ScrollView?
    var previousTarget: TileView?
    private var previousHoveredButton: TrafficLightButton?

    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _windowChangedKeyState() {}
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _layoutSubtreeWithOldSize(_ oldSize: NSSize) {}

    convenience init() {
        self.init(frame: .zero)
        wantsLayer = true
        layer!.masksToBounds = false
        for button in windowControlButtons {
            addSubview(button)
            button.isHidden = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        for button in windowControlButtons {
            guard !button.isHidden else { continue }
            let buttonPoint = button.convert(point, from: self)
            if button.bounds.contains(buttonPoint) {
                return button.hitTest(button.convert(point, from: self))
            }
        }
        return nil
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
        var newHoveredButton: TrafficLightButton?
        if isShowingWindowControls {
            for button in windowControlButtons where !button.isHidden {
                let buttonPoint = button.convert(location, from: self)
                if button.bounds.contains(buttonPoint) {
                    newHoveredButton = button
                    break
                }
            }
        }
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

    func findTarget(_ location: NSPoint) -> TileView? {
        guard let documentView = superview else { return nil }
        for case let view as TileView in documentView.subviews {
            let frame = view.frame
            let expandedFrame = CGRect(x: frame.minX - (App.shared.userInterfaceLayoutDirection == .leftToRight ? 0 : 1), y: frame.minY, width: frame.width + 1, height: frame.height + 1)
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
        let origins = Self.buttonOrigins(window, thumbnailFrame: view.thumbnail.frame.offsetBy(dx: view.frame.minX, dy: view.frame.minY))
        for (button, origin) in zip(windowControlButtons, origins) {
            button.window_ = window
            if button.isHidden != (origin == nil) {
                button.isHidden = origin == nil
                button.needsDisplay = true
            }
            if let origin { assignIfDifferent(&button.frame.origin, origin) }
        }
    }

    /// Where each of `buttonTypes` goes over a thumbnail, or nil when the window or app can't take that action.
    /// A thumbnail too narrow for one row wraps the rest onto further rows.
    static func buttonOrigins(_ window: Window, thumbnailFrame: CGRect) -> [CGPoint?] {
        var x = buttonInset
        var y = buttonInset
        return buttonTypes.map { type in
            let origin = CGPoint(x: thumbnailFrame.minX + x, y: thumbnailFrame.minY + y)
            x += TrafficLightButton.size + TrafficLightButton.spacing
            if x + TrafficLightButton.size > thumbnailFrame.width {
                x = buttonInset
                y += TrafficLightButton.size + TrafficLightButton.spacing
            }
            return isAvailable(type, window) ? origin : nil
        }
    }

    private static func isAvailable(_ type: TrafficLightButtonType, _ window: Window) -> Bool {
        switch type {
            case .quit: return window.application.canBeQuit()
            case .close: return window.canBeClosed()
            case .miniaturize, .fullscreen: return window.canBeMinDeminOrFullscreened()
            case .hide: return false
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

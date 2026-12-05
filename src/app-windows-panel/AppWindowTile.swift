import Cocoa

/// One window in the per-app window panel, laid out like a switcher tile: a row with close / minimize / fullscreen,
/// the app icon and the window's title, then the thumbnail. A click anywhere else focuses the window.
final class AppWindowTile: NSView {
    private let thumbnailShadow = NSView()
    private let thumbnail = LightImageView()
    private let appIcon = LightImageView()
    private let title = NSTextField(labelWithString: "")
    private let buttons = [TrafficLightButton(.close, NSLocalizedString("Close window", comment: "")),
                           TrafficLightButton(.miniaturize, NSLocalizedString("Minimize/Deminimize window", comment: "")),
                           TrafficLightButton(.fullscreen, NSLocalizedString("Fullscreen/Defullscreen window", comment: ""))]
    private var trackingArea: NSTrackingArea?
    private var isMouseInside = false
    private var showsCapture = false
    private var window_: Window?
    var onFocus: (() -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer!.cornerRadius = AppWindowsPanelLayout.tileCornerRadius
        layer!.cornerCurve = NativeLook.cornerCurve
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: 12)
        thumbnailShadow.wantsLayer = true
        thumbnail.wantsLayer = true
        NativeLook.roundThumbnail(thumbnail.layer!)
        [appIcon, title, thumbnailShadow, thumbnail].forEach { addSubview($0) }
        buttons.forEach {
            $0.tracksHoverItself = true
            addSubview($0)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ window: Window, _ application: Application, width: CGFloat, thumbnailSize: CGSize) {
        window_ = window
        title.stringValue = window.title.isEmpty ? (application.localizedName ?? "") : window.title
        // filled asynchronously and nobody is told, so it is re-read on every update
        if let icon = application.icon {
            appIcon.updateContents(.cgImage(icon), NSSize(width: AppWindowsPanelLayout.iconSize, height: AppWindowsPanelLayout.iconSize))
        } else {
            appIcon.releaseImage()
        }
        updateThumbnail(window, application, thumbnailSize)
        buttons.forEach { $0.window_ = window }
        thumbnail.layer!.opacity = window.isMinimized || application.isHidden ? NativeLook.dimmedOpacity : 1
        thumbnailShadow.layer!.opacity = thumbnail.layer!.opacity
        layoutContent(width, thumbnailSize)
        refreshButtons(window)
        refreshColors()
    }

    /// Also lets go of the window: a hidden tile would otherwise keep a closed `Window` alive, and its capture with it.
    func releaseImage() {
        thumbnail.releaseImage()
        window_ = nil
        buttons.forEach { $0.window_ = nil }
    }

    /// No mouse-exit arrives once the panel is ordered out or ignores the mouse, and tiles are reused.
    func resetHover() {
        isMouseInside = false
        refreshColors()
        buttons.forEach { $0.setMouseOver(false) }
    }

    /// The app's icon stands in until the window's first capture arrives; it gets no shadow or hairline, which
    /// would draw a box around its transparent corners.
    private func updateThumbnail(_ window: Window, _ application: Application, _ size: CGSize) {
        showsCapture = window.thumbnail != nil
        thumbnail.imageLayer.contentsGravity = showsCapture ? .resize : .resizeAspect
        if let image = window.thumbnail {
            thumbnail.updateContents(image, size)
        } else if let icon = application.icon {
            thumbnail.updateContents(.cgImage(icon), size)
        } else {
            thumbnail.releaseImage()
        }
        thumbnailShadow.isHidden = !showsCapture
        thumbnail.layer!.borderWidth = showsCapture ? 0.5 : 0
    }

    private func layoutContent(_ width: CGFloat, _ thumbnailSize: CGSize) {
        typealias L = AppWindowsPanelLayout
        let inset = L.tileInset
        frame.size = NSSize(width: width, height: L.tileHeight)
        let buttonY = inset + ((L.titleHeight - TrafficLightButton.size) / 2).rounded()
        for (i, button) in buttons.enumerated() {
            button.frame.origin = NSPoint(x: inset + CGFloat(i) * (TrafficLightButton.size + TrafficLightButton.spacing), y: buttonY)
        }
        let rowY = inset
        let iconX = inset + NativeLook.windowButtonsWidth + NativeLook.windowButtonsGap
        appIcon.frame = NSRect(x: iconX, y: rowY + ((L.titleHeight - L.iconSize) / 2).rounded(), width: L.iconSize, height: L.iconSize)
        let titleX = appIcon.frame.maxX + L.iconTitleSpacing
        title.frame = NSRect(x: titleX, y: rowY, width: width - titleX - inset, height: L.titleHeight)
        let thumbnailY = rowY + L.titleHeight + L.rowSpacing
        thumbnail.frame = NSRect(x: ((width - thumbnailSize.width) / 2).rounded(), y: thumbnailY, width: thumbnailSize.width, height: thumbnailSize.height)
        thumbnailShadow.frame = thumbnail.frame
        NativeLook.applyThumbnailShadow(thumbnailShadow.layer!, size: thumbnailSize)
    }

    private func refreshButtons(_ window: Window) {
        buttons[0].isHidden = !window.canBeClosed()
        buttons[1].isHidden = !window.canBeMinDeminOrFullscreened()
        buttons[2].isHidden = !window.canBeMinDeminOrFullscreened()
    }

    /// Layer colours don't follow a Dark/Light switch on their own, so they are resolved again on each update
    /// and appearance change.
    private func refreshColors() {
        layer!.backgroundColor = isMouseInside ? NativeLook.hoverFill(isDark: effectiveAppearance.isDarkMode) : nil
        // gray until the tile is hovered, like the buttons of a window that isn't in front
        buttons.forEach {
            $0.isActive = isMouseInside
            $0.needsDisplay = true
        }
        withDrawingAppearance { thumbnail.layer!.borderColor = NSColor.separatorColor.cgColor }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    // MARK: - Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isMouseInside = true
        refreshColors()
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        refreshColors()
    }

    // MARK: - Click

    /// Taken here so the matching mouse-up comes to this tile.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)), let window = window_ else { return }
        window.focus()
        onFocus?()
    }
}

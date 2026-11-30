import Cocoa

/// One window in the per-app window panel: its title, then its thumbnail, with close / minimize / fullscreen
/// buttons over the title row while the mouse is over the tile. A click anywhere else focuses the window.
final class AppWindowTile: NSView {
    private static let dimmedOpacity = Float(0.45)
    private let thumbnail = LightImageView()
    private let title = NSTextField(labelWithString: "")
    private let buttons = [TrafficLightButton(.close, NSLocalizedString("Close window", comment: "")),
                           TrafficLightButton(.miniaturize, NSLocalizedString("Minimize/Deminimize window", comment: "")),
                           TrafficLightButton(.fullscreen, NSLocalizedString("Fullscreen/Defullscreen window", comment: ""))]
    private var trackingArea: NSTrackingArea?
    private(set) var window_: Window?
    private var application: Application!
    var onFocus: (() -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer!.cornerRadius = 10
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: 12)
        thumbnail.wantsLayer = true
        thumbnail.layer!.cornerRadius = 6
        thumbnail.layer!.masksToBounds = true
        [title, thumbnail].forEach { addSubview($0) }
        buttons.forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// `window` is nil for an app the panel has no window for; the tile then shows the app's icon.
    func update(_ window: Window?, _ application: Application, width: CGFloat, thumbnailSize: CGSize) {
        window_ = window
        self.application = application
        title.stringValue = window.map { $0.title.isEmpty ? (application.localizedName ?? "") : $0.title } ?? (application.localizedName ?? "")
        updateThumbnail(window, application, thumbnailSize)
        buttons.forEach { $0.window_ = window }
        let isDimmed = window.map { $0.isMinimized || application.isHidden } ?? application.isHidden
        thumbnail.layer!.opacity = isDimmed ? Self.dimmedOpacity : 1
        layoutContent(width, thumbnailSize)
        refreshButtons()
    }

    func releaseImage() {
        thumbnail.releaseImage()
    }

    private func updateThumbnail(_ window: Window?, _ application: Application, _ size: CGSize) {
        let hasWindowImage = window?.thumbnail != nil && window?.isWindowlessApp == false
        thumbnail.imageLayer.contentsGravity = hasWindowImage ? .resize : .resizeAspect
        if hasWindowImage, let image = window?.thumbnail {
            thumbnail.updateContents(image, size)
        } else if let icon = application.icon {
            thumbnail.updateContents(.cgImage(icon), size)
        }
    }

    private func layoutContent(_ width: CGFloat, _ thumbnailSize: CGSize) {
        let inset = AppWindowsPanelLayout.tileInset
        frame.size = NSSize(width: width, height: AppWindowsPanelLayout.tileHeight)
        let buttonsWidth = CGFloat(buttons.count) * (TrafficLightButton.size + TrafficLightButton.spacing)
        for (i, button) in buttons.enumerated() {
            button.frame.origin = NSPoint(x: inset + CGFloat(i) * (TrafficLightButton.size + TrafficLightButton.spacing), y: inset + 1)
        }
        let titleX = isMouseInside ? inset + buttonsWidth : inset
        title.frame = NSRect(x: titleX, y: inset, width: width - titleX - inset, height: AppWindowsPanelLayout.titleHeight)
        let thumbnailY = inset + AppWindowsPanelLayout.titleHeight + AppWindowsPanelLayout.titleSpacing
        thumbnail.frame = NSRect(x: ((width - thumbnailSize.width) / 2).rounded(), y: thumbnailY, width: thumbnailSize.width, height: thumbnailSize.height)
    }

    // MARK: - Hover

    private var isMouseInside = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setMouseInside(true)
    }

    override func mouseExited(with event: NSEvent) {
        setMouseInside(false)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        buttons.forEach { button in
            let isOver = button.frame.contains(point)
            guard button.isMouseOver != isOver else { return }
            button.isMouseOver = isOver
            button.needsDisplay = true
        }
    }

    private func setMouseInside(_ inside: Bool) {
        isMouseInside = inside
        layer!.backgroundColor = inside ? NSColor.labelColor.withAlphaComponent(0.1).cgColor : nil
        if !inside { buttons.forEach { $0.isMouseOver = false } }
        layoutContent(frame.width, thumbnail.frame.size)
        refreshButtons()
    }

    private func refreshButtons() {
        guard let window = window_, !window.isWindowlessApp else {
            buttons.forEach { $0.isHidden = true }
            return
        }
        buttons[0].isHidden = !isMouseInside || !window.canBeClosed()
        buttons[1].isHidden = !isMouseInside || !window.canBeMinDeminOrFullscreened()
        buttons[2].isHidden = !isMouseInside || !window.canBeMinDeminOrFullscreened()
        buttons.forEach { $0.needsDisplay = true }
    }

    // MARK: - Click

    /// Taken here so the matching mouse-up comes to this tile.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if let window = window_ {
            window.focus()
        } else {
            application.runningApplication.activate(options: .activateAllWindows)
        }
        onFocus?()
    }
}

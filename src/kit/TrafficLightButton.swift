import Cocoa

/// Window buttons drawn like macOS titlebar buttons: flat discs whose symbol shows on hover. Like a window that
/// isn't in front, they are gray until they're "active" (the selected or hovered tile) or under the pointer.
class TrafficLightButton: NSButton {
    static let size = NativeLook.windowButtonSize
    static let spacing = NativeLook.windowButtonSpacing
    private static var restingImages = [RestingImageKey: CGImage]()
    var isMouseOver = false
    var isActive = true
    let type: TrafficLightButtonType
    var representedWindow: Window?
    /// For the per-app window panel, which gets normal mouse events. The switcher drives `isMouseOver` from its
    /// event tap instead (`TileOverView`).
    var tracksHoverItself = false
    private var hoverArea: NSTrackingArea?

    init(_ type: TrafficLightButtonType, _ tooltip: String) {
        self.type = type
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: TrafficLightButton.size, height: TrafficLightButton.size)))
        target = self
        action = #selector(onClick)
        toolTip = tooltip
        // `draw` paints the disc, so NSButton's default "Button" title would only reach VoiceOver
        title = ""
        setAccessibilityLabel(tooltip)
        appearance = NSAppearance(named: .aqua)
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    /// The per-app window panel never becomes key, so the first click must act. The switcher's clicks don't
    /// reach here: its event tap calls `onClick` directly.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc func onClick() {
        switch type {
            case .fullscreen: representedWindow?.toggleFullscreen()
            case .miniaturize: representedWindow?.minDemin()
            case .close: representedWindow?.close()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // not `trackingAreas.isEmpty`: the tooltip's own tracking area is already there
        guard tracksHoverItself, hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { setMouseOver(true) }

    override func mouseExited(with event: NSEvent) { setMouseOver(false) }

    func setMouseOver(_ over: Bool) {
        guard isMouseOver != over else { return }
        isMouseOver = over
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let hovered = isMouseOver || isHighlighted
        Self.draw(type, bounds, hovered: hovered, pressed: isHighlighted, isFullscreen: representedWindow?.isFullscreen ?? false,
            active: isActive || hovered, dark: superview?.effectiveAppearance.isDarkMode ?? false)
    }

    private struct RestingImageKey: Hashable {
        // periphery:ignore - read by the synthesized Hashable
        let type: TrafficLightButtonType
        // periphery:ignore - read by the synthesized Hashable
        let scale: CGFloat
        // periphery:ignore - read by the synthesized Hashable
        let graphite: Bool
        // periphery:ignore - read by the synthesized Hashable
        let active: Bool
        // periphery:ignore - read by the synthesized Hashable
        let dark: Bool
    }

    /// The button as drawn at rest, for tiles that show it without a live button (`TileView`). Drawn flipped and
    /// in sRGB like the live button (`NSButton.isFlipped` is true), so it matches the live button exactly.
    static func restingImage(_ type: TrafficLightButtonType, scale: CGFloat, active: Bool, dark: Bool) -> CGImage? {
        let key = RestingImageKey(type: type, scale: scale, graphite: NSColor.currentControlTint == .graphiteControlTint, active: active, dark: dark)
        if let image = restingImages[key] { return image }
        let pixels = Int((size * scale).rounded())
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(type, NSRect(x: 0, y: 0, width: size, height: size), hovered: false, pressed: false, isFullscreen: false, active: active, dark: dark)
        NSGraphicsContext.restoreGraphicsState()
        let image = context.makeImage()
        restingImages[key] = image
        return image
    }

    private static func draw(_ type: TrafficLightButtonType, _ bounds: NSRect, hovered: Bool, pressed: Bool, isFullscreen: Bool, active: Bool, dark: Bool) {
        let (fill, stroke, symbolColor) = active ? colors(type) : inactiveColors(dark)
        let disk = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.25, dy: 0.25))
        fill.setFill()
        disk.fill()
        stroke.setStroke()
        disk.lineWidth = 0.5
        disk.stroke()
        if hovered {
            drawSymbol(type, bounds, symbolColor, isFullscreen)
        }
        guard pressed else { return }
        NSColor.black.withAlphaComponent(0.2).setFill()
        disk.fill()
    }

    /// The gray macOS gives the buttons of a window that isn't in front.
    private static func inactiveColors(_ dark: Bool) -> (NSColor, NSColor, NSColor) {
        dark ? (rgb(0.35, 0.35, 0.37), rgb(0.29, 0.29, 0.31), .clear) : (rgb(0.80, 0.80, 0.81), rgb(0.71, 0.71, 0.72), .clear)
    }

    private static func colors(_ type: TrafficLightButtonType) -> (NSColor, NSColor, NSColor) {
        if NSColor.currentControlTint == .graphiteControlTint {
            return (rgb(0.56, 0.56, 0.58), rgb(0.48, 0.48, 0.50), rgb(0.20, 0.20, 0.22))
        }
        switch type {
            case .close: return (rgb(1, 0.373, 0.341), rgb(0.878, 0.267, 0.243), rgb(0.30, 0, 0))
            case .miniaturize: return (rgb(0.996, 0.737, 0.180), rgb(0.871, 0.631, 0.137), rgb(0.60, 0.34, 0))
            case .fullscreen: return (rgb(0.157, 0.784, 0.251), rgb(0.102, 0.671, 0.161), rgb(0, 0.40, 0))
        }
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    private static func drawSymbol(_ type: TrafficLightButtonType, _ bounds: NSRect, _ lineColor: NSColor, _ isFullscreen: Bool) {
        let symbol = NSBezierPath()
        switch type {
            case .fullscreen: drawFullscreenSymbol(symbol, bounds, lineColor, isFullscreen)
            case .miniaturize:
                symbol.move(to: NSMakePoint(bounds.width * 0.22, bounds.height / 2))
                symbol.line(to: NSMakePoint(bounds.width * 0.78, bounds.height / 2))
                symbol.lineWidth = 1.1
                lineColor.setStroke()
                symbol.stroke()
            case .close:
                symbol.move(to: NSMakePoint(bounds.width * 0.30, bounds.height * 0.30))
                symbol.line(to: NSMakePoint(bounds.width * 0.70, bounds.height * 0.70))
                symbol.move(to: NSMakePoint(bounds.width * 0.70, bounds.height * 0.30))
                symbol.line(to: NSMakePoint(bounds.width * 0.30, bounds.height * 0.70))
                symbol.lineWidth = 1.1
                lineColor.setStroke()
                symbol.stroke()
        }
    }

    private static func drawFullscreenSymbol(_ symbol: NSBezierPath, _ bounds: NSRect, _ lineColor: NSColor, _ isFullscreen: Bool) {
        let firstPointA, firstPointB, firstPointC, secondPointA, secondPointB, secondPointC: NSPoint
        if isFullscreen {
            // Defullscreen symbol that the angles of the two triangles are face-to-face
            firstPointA = NSMakePoint(bounds.width * 0.5, bounds.height * 0.5)
            firstPointB = NSMakePoint(bounds.width * 0.12, bounds.height * 0.5)
            firstPointC = NSMakePoint(bounds.width * 0.5, bounds.height * 0.12)
            secondPointA = NSMakePoint(bounds.width * 0.5, bounds.height * 0.5)
            secondPointB = NSMakePoint(bounds.width * 0.5, bounds.height * 0.88)
            secondPointC = NSMakePoint(bounds.width * 0.88, bounds.height * 0.5)
        } else {
            // Fullscreen symbol that the angles of the two triangles are back-to-back
            firstPointA = NSMakePoint(bounds.width * 0.25, bounds.height * 0.25)
            firstPointB = NSMakePoint(bounds.width * 0.25, bounds.height * 0.65)
            firstPointC = NSMakePoint(bounds.width * 0.65, bounds.height * 0.25)
            secondPointA = NSMakePoint(bounds.width * 0.75, bounds.height * 0.75)
            secondPointB = NSMakePoint(bounds.width * 0.35, bounds.height * 0.75)
            secondPointC = NSMakePoint(bounds.width * 0.75, bounds.height * 0.35)
        }
        symbol.move(to: firstPointA)
        symbol.line(to: firstPointB)
        symbol.line(to: firstPointC)
        symbol.close()
        lineColor.setFill()
        symbol.fill()
        symbol.removeAllPoints()
        symbol.move(to: secondPointA)
        symbol.line(to: secondPointB)
        symbol.line(to: secondPointC)
        symbol.close()
        symbol.fill()
    }
}

enum TrafficLightButtonType {
    case close
    case miniaturize
    case fullscreen
}

import Cocoa

/// Window and app buttons drawn like macOS titlebar buttons: flat discs whose symbol shows on hover. Quit and
/// hide are not titlebar buttons, so they stay neutral gray with their symbol always shown; quit turns red on hover.
class TrafficLightButton: NSButton {
    static let size = CGFloat(14)
    static let spacing = CGFloat(7)
    private static var restingImages = [RestingImageKey: CGImage]()
    var isMouseOver = false
    var type: TrafficLightButtonType!
    var window_: Window?
    /// The app that `.hide` and `.quit` act on. Falls back to `window_`'s app.
    var application_: Application?
    /// For the per-app window panel, which gets normal mouse events. The switcher drives `isMouseOver` from its
    /// event tap instead (`TileOverView`).
    var tracksHoverItself = false
    private var hoverArea: NSTrackingArea?

    init(_ type: TrafficLightButtonType, _ tooltip: String) {
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: TrafficLightButton.size, height: TrafficLightButton.size)))
        self.type = type
        target = self
        action = #selector(onClick)
        toolTip = tooltip
        appearance = NSAppearance(named: .aqua)
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    /// The per-app window panel never becomes key, so the first click must act. The switcher's clicks don't
    /// reach here: its event tap calls `onClick` directly.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc func onClick() {
        if (type == .fullscreen) {
            window_?.toggleFullscreen()
        } else if (type == .miniaturize) {
            window_?.minDemin()
        } else if (type == .close) {
            window_?.close()
        } else if (type == .quit) {
            (application_ ?? window_?.application)?.quit()
        } else if (type == .hide) {
            (application_ ?? window_?.application)?.hideOrShow()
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
        Self.draw(type, bounds, hovered: isMouseOver || isHighlighted, pressed: isHighlighted, isFullscreen: window_?.isFullscreen ?? false)
    }

    private struct RestingImageKey: Hashable {
        // periphery:ignore - read by the synthesized Hashable
        let type: TrafficLightButtonType
        // periphery:ignore - read by the synthesized Hashable
        let scale: CGFloat
        // periphery:ignore - read by the synthesized Hashable
        let graphite: Bool
    }

    /// The button as drawn at rest, for tiles that show it without a live button (`TileView`). Drawn flipped and
    /// in sRGB like the live button (`NSButton.isFlipped` is true), so the quit symbol isn't upside down.
    static func restingImage(_ type: TrafficLightButtonType, scale: CGFloat) -> CGImage? {
        let key = RestingImageKey(type: type, scale: scale, graphite: NSColor.currentControlTint == .graphiteControlTint)
        if let image = restingImages[key] { return image }
        let pixels = Int((size * scale).rounded())
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(type, NSRect(x: 0, y: 0, width: size, height: size), hovered: false, pressed: false, isFullscreen: false)
        NSGraphicsContext.restoreGraphicsState()
        let image = context.makeImage()
        restingImages[key] = image
        return image
    }

    private static func draw(_ type: TrafficLightButtonType, _ bounds: NSRect, hovered: Bool, pressed: Bool, isFullscreen: Bool) {
        let (fill, stroke, symbolColor) = colors(type, hovered: hovered)
        let disk = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.25, dy: 0.25))
        fill.setFill()
        disk.fill()
        stroke.setStroke()
        disk.lineWidth = 0.5
        disk.stroke()
        if hovered || type == .quit || type == .hide {
            drawSymbol(type, bounds, symbolColor, isFullscreen)
        }
        guard pressed else { return }
        NSColor.black.withAlphaComponent(0.2).setFill()
        disk.fill()
    }

    private static func colors(_ type: TrafficLightButtonType, hovered: Bool) -> (NSColor, NSColor, NSColor) {
        let neutral = (rgb(0.56, 0.56, 0.58), rgb(0.48, 0.48, 0.50), NSColor.white)
        if NSColor.currentControlTint == .graphiteControlTint && type != .quit && type != .hide {
            return (neutral.0, neutral.1, rgb(0.20, 0.20, 0.22))
        }
        switch type {
            case .close: return closeColors
            case .miniaturize: return (rgb(0.996, 0.737, 0.180), rgb(0.871, 0.631, 0.137), rgb(0.60, 0.34, 0))
            case .fullscreen: return (rgb(0.157, 0.784, 0.251), rgb(0.102, 0.671, 0.161), rgb(0, 0.40, 0))
            case .quit: return hovered ? closeColors : neutral
            case .hide: return hovered ? (rgb(0.46, 0.46, 0.48), rgb(0.40, 0.40, 0.42), NSColor.white) : neutral
        }
    }

    private static let closeColors = (rgb(1, 0.373, 0.341), rgb(0.878, 0.267, 0.243), rgb(0.30, 0, 0))

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    private static func drawSymbol(_ type: TrafficLightButtonType, _ bounds: NSRect, _ lineColor: NSColor, _ isFullscreen: Bool) {
        let symbol = NSBezierPath()
        if (type == .fullscreen) {
            var firstPointA, firstPointB, firstPointC, secondPointA, secondPointB, secondPointC: NSPoint!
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
        } else if (type == .miniaturize) {
            symbol.move(to: NSMakePoint(bounds.width * 0.22, bounds.height / 2))
            symbol.line(to: NSMakePoint(bounds.width * 0.78, bounds.height / 2))
            symbol.lineWidth = 1.1
            lineColor.setStroke()
            symbol.stroke()
        } else if (type == .close) {
            symbol.move(to: NSMakePoint(bounds.width * 0.30, bounds.height * 0.30))
            symbol.line(to: NSMakePoint(bounds.width * 0.70, bounds.height * 0.70))
            symbol.move(to: NSMakePoint(bounds.width * 0.70, bounds.height * 0.30))
            symbol.line(to: NSMakePoint(bounds.width * 0.30, bounds.height * 0.70))
            symbol.lineWidth = 1.1
            lineColor.setStroke()
            symbol.stroke()
        } else if (type == .hide) {
            symbol.appendOval(in: NSMakeRect(bounds.width * 0.22, bounds.height * 0.36, bounds.width * 0.56, bounds.height * 0.28))
            symbol.move(to: NSMakePoint(bounds.width * 0.25, bounds.height * 0.25))
            symbol.line(to: NSMakePoint(bounds.width * 0.75, bounds.height * 0.75))
            symbol.lineWidth = 1
            lineColor.setStroke()
            symbol.stroke()
        } else if (type == .quit) {
            let mouthAngle = CGFloat(80) / 2
            symbol.appendArc(
                withCenter: NSMakePoint(bounds.width / 2, bounds.height / 2),
                radius: bounds.width * 0.27,
                startAngle: 180 + 90 + mouthAngle,
                endAngle: 180 + 360 + 90 - mouthAngle
            )
            symbol.lineWidth = 1
            lineColor.setStroke()
            symbol.stroke()
            symbol.removeAllPoints()
            symbol.move(to: NSMakePoint(bounds.width / 2, bounds.height * 0.18))
            symbol.line(to: NSMakePoint(bounds.width / 2, bounds.height * 0.50))
            symbol.lineWidth = 1.2
            symbol.stroke()
        }
    }
}

enum TrafficLightButtonType {
    case hide
    case quit
    case close
    case miniaturize
    case fullscreen
}

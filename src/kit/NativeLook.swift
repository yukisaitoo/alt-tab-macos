import Cocoa

/// The look the switcher and the per-app window panel share, so they read as one family (see `NativeLookSpecs.md`).
/// Plain constants rather than `Appearance` statics: those are rewritten on every summon and start as placeholders.
enum NativeLook {
    static let cornerCurve = CALayerCornerCurve.continuous
    static let thumbnailCornerRadius = CGFloat(6)
    static let thumbnailShadowOpacity = Float(0.35)
    static let thumbnailShadowRadius = CGFloat(5)
    /// How far the shadow falls below the thumbnail.
    static let thumbnailShadowDrop = CGFloat(3)
    static let dimmedOpacity = Float(0.45)
    /// The window buttons (`TrafficLightButton`): their diameter and the gap between them.
    static let windowButtonSize = CGFloat(14)
    static let windowButtonSpacing = CGFloat(7)
    /// Close, minimize and fullscreen in a row, as they start a tile's title row.
    static let windowButtonsWidth = 3 * windowButtonSize + 2 * windowButtonSpacing
    /// Between the window buttons and the app icon after them.
    static let windowButtonsGap = CGFloat(8)

    /// Fixed sRGB values: a dynamic `NSColor`'s `cgColor` resolves against `NSAppearance.current`, not the
    /// view it is drawn in.
    static func selectionFill(isDark: Bool) -> CGColor {
        isDark ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16) : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.09)
    }

    static func hoverFill(isDark: Bool) -> CGColor {
        isDark ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08) : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.045)
    }

    /// A soft drop shadow drawn by an empty layer of the thumbnail's size, placed behind it. `shadowPath` keeps
    /// CoreAnimation from rendering it offscreen from the image's alpha on every frame. The layer must be in its
    /// tree: the offset is in its own coordinates, which point down inside a flipped view's layer.
    static func applyThumbnailShadow(_ layer: CALayer, size: CGSize) {
        layer.shadowColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        layer.shadowOpacity = thumbnailShadowOpacity
        layer.shadowRadius = thumbnailShadowRadius
        layer.shadowOffset = CGSize(width: 0, height: layer.contentsAreFlipped() ? thumbnailShadowDrop : -thumbnailShadowDrop)
        layer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: size),
            cornerWidth: thumbnailCornerRadius, cornerHeight: thumbnailCornerRadius, transform: nil)
    }

    static func roundThumbnail(_ layer: CALayer) {
        layer.cornerRadius = thumbnailCornerRadius
        layer.cornerCurve = cornerCurve
        layer.masksToBounds = true
    }
}

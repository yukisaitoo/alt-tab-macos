import Foundation

enum AppearanceTestable {
    /// The share of the screen's height the switcher may take.
    static let maxHeightOnScreen = CGFloat(0.8)

    /// How wide should the TilesPanel be, for comfortable viewing?
    /// * a comfortable field-of-view is 50-60 degrees
    /// * people sit at various distances from the screen. We can't know how far they sit
    /// * most people will seat far enough so that they can view the whole width of the screen
    /// * some people use wide-screen or TV monitors. Those people tend to be too close to the screen, since they need to use keyboard and mouse on their desk
    /// Let's use this heuristic: let's assume that people can view 60cm comfortably. Bigger screens can only show parts of AltTab
    /// Let's clamp at 90% like Windows 11
    /// Let's clamp at 45% (value for the biggest, 60" screens)
    static func comfortableWidth(_ physicalWidth: Double?) -> Double {
        if let physicalWidth {
            return min(0.9, max(0.45, 600.0 / physicalWidth))
        }
        return 0.9
    }

    /// The switcher's widest shape on a screen: its width share over its height share.
    static func panelAspectRatio(screenWidth: CGFloat, screenHeight: CGFloat, widthOnScreen: CGFloat) -> CGFloat {
        (screenWidth * widthOnScreen) / (screenHeight * maxHeightOnScreen)
    }

    // calculate windowMinWidthInRow and windowMaxWidthInRow such that:
    // * fullscreen windows fill their tile vertically
    // * narrow windows have enough width that a few words can be read from their title
    static func goodValuesForThumbnailsWidthMinMax(_ aspectRatio: CGFloat, _ rowsCount: CGFloat) -> (CGFloat, CGFloat) {
        let minRatio: CGFloat
        let maxRatio: CGFloat
        if aspectRatio >= 1 {
            minRatio = 0.7 / (aspectRatio * rowsCount)
            maxRatio = 1.5 / (aspectRatio * rowsCount)
        } else {
            minRatio = 1.3 / rowsCount
            maxRatio = 2.1 / rowsCount
        }
        // Both stay within [0.09, 0.30], and min never exceeds max: TileView widens every tile to min, so a min above
        // max would stretch tiles past the box that max sizes. Large TVs and few rows (Large) push min past 0.30.
        let hi = min(0.30, max(0.09, maxRatio))
        return (min(hi, max(0.09, minRatio)), hi)
    }
}

enum ThumbnailPlaceholderLayout {
    static func reservesWindowGeometry(_ windowSize: CGSize?, screenRecordingGranted: Bool) -> Bool {
        guard screenRecordingGranted, let windowSize else { return false }
        return windowSize.width > 0 && windowSize.height > 0
    }
}

import Cocoa

class Appearance {
    // size
    static var windowPadding = CGFloat(1000)
    static var windowCornerRadius = CGFloat(1000)
    static var cellCornerRadius = CGFloat(1000)
    static var edgeInsetsSize = CGFloat(1000)
    static var maxWidthOnScreen = CGFloat(1000)
    static var rowsCount = CGFloat(1000)
    static var iconSize = CGFloat(1000)
    static var fontHeight = CGFloat(3)
    static var font = NSFont.systemFont(ofSize: fontHeight)
    static var windowMinWidthInRow = CGFloat(1000)
    static var windowMaxWidthInRow = CGFloat(1000)

    // size: constants
    static let maxHeightOnScreen = CGFloat(0.8)
    static let interCellPadding = CGFloat(1)
    static let intraCellPadding = CGFloat(5)
    static let appIconLabelSpacing = CGFloat(6)

    // theme: the system's light or dark mode, read on every summon
    static var isDark = true
    static var fontColor = NSColor.red
    static let imagesShadowColor = NSColor.gray.withAlphaComponent(0.8) // for the app icon and the badge

    private static var currentSize: AppearanceSizePreference { Preferences.appearanceSize }

    static func update() {
        updateSize()
        updateTheme()
    }

    private static func updateSize() {
        maxWidthOnScreen = AppearanceTestable.comfortableWidth(NSScreen.preferred.physicalSize().map { $0.width })
        thumbnailsSize(NSScreen.preferred.isHorizontal(), currentSize)
        updateFont()
    }

    private static func updateTheme() {
        isDark = NSApp.effectiveAppearance.isDarkMode
        fontColor = isDark ? .white.withAlphaComponent(0.85) : .black.withAlphaComponent(0.8)
    }

    private static func thumbnailsSize(_ isHorizontalScreen: Bool, _ size: AppearanceSizePreference) {
        windowPadding = 14
        windowCornerRadius = 20
        edgeInsetsSize = 12
        if #available(macOS 26.0, *) {
            windowPadding = 20
            windowCornerRadius = 36
        }
        // concentric with the panel's corners
        cellCornerRadius = windowCornerRadius - windowPadding
        switch size {
            case .small:
                rowsCount = isHorizontalScreen ? 4 : 7
                iconSize = 16
                fontHeight = 13
            case .medium:
                rowsCount = isHorizontalScreen ? 3 : 6
                iconSize = 20
                fontHeight = 14
            case .large:
                rowsCount = isHorizontalScreen ? 2 : 5
                iconSize = 22
                fontHeight = 16
        }
        let tilesPanelRatio = (NSScreen.preferred.frame.width * maxWidthOnScreen) / (NSScreen.preferred.frame.height * maxHeightOnScreen)
        (windowMinWidthInRow, windowMaxWidthInRow) = AppearanceTestable.goodValuesForThumbnailsWidthMinMax(tilesPanelRatio, rowsCount)
    }

    private static func updateFont() {
        if #available(macOS 26.0, *) {
            font = NSFont.systemFont(ofSize: fontHeight, weight: .medium)
        } else {
            font = NSFont.systemFont(ofSize: fontHeight)
        }
    }
}

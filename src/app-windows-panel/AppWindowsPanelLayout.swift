import Foundation

/// Where the per-app window panel goes. Frames are Cocoa screen coordinates (origin bottom-left).
enum AppWindowsPanelAnchor: Equatable {
    /// Centered in a screen's visible frame. Only snapshot mode (`UiSnapshots`) places the panel this way.
    case centered(screen: CGRect)
    /// Next to a Dock icon, `gap` away from the Dock's edge, kept inside `screen`.
    case dockItem(item: CGRect, edge: DockEdge, gap: CGFloat, screen: CGRect)
}

enum DockEdge: Equatable {
    case bottom
    case left
    case right
}

/// The panel's sizes and placement, as arithmetic.
enum AppWindowsPanelLayout {
    static let thumbnailBox = CGSize(width: 280, height: 180)
    /// Narrow windows still get a tile wide enough to read a title.
    static let minTileWidth = CGFloat(160)
    /// A tile, top to bottom: one row with the window buttons, the app icon and the title, then the thumbnail — as in
    /// the switcher.
    static let titleHeight = CGFloat(18)
    static let iconSize = CGFloat(16)
    static let iconTitleSpacing = CGFloat(6)
    static let rowSpacing = CGFloat(4)
    static let tileInset = CGFloat(6)
    static let tileHeight = tileInset + titleHeight + rowSpacing + thumbnailBox.height + tileInset
    static let gridPadding = CGFloat(8)
    static let minPanelWidth = CGFloat(240)
    /// Concentric corners: thumbnail, then the tile around it, then the panel around the tiles.
    static let tileCornerRadius = NativeLook.thumbnailCornerRadius + tileInset
    static let cornerRadius = tileCornerRadius + gridPadding
    /// Share of the screen width the grid may use before it wraps to a new row.
    static let maxWidthRatio = CGFloat(0.8)

    /// Fills the box's height and keeps the window's aspect ratio, unless that makes it wider than the box.
    /// An unknown or empty size (windowless apps, a window not read yet) gets the whole box.
    static func thumbnailSize(windowSize: CGSize?, maxBox: CGSize = thumbnailBox) -> CGSize {
        guard let windowSize, windowSize.width > 0, windowSize.height > 0 else { return maxBox }
        let aspect = windowSize.width / windowSize.height
        let width = maxBox.height * aspect
        if width <= maxBox.width { return CGSize(width: width.rounded(), height: maxBox.height) }
        return CGSize(width: maxBox.width, height: (maxBox.width / aspect).rounded())
    }

    static func tileWidth(thumbnailWidth: CGFloat) -> CGFloat {
        max(thumbnailWidth, minTileWidth) + 2 * tileInset
    }

    /// The slot that says how many windows didn't fit.
    static let overflowTileWidth = tileWidth(thumbnailWidth: 0)

    /// The tiles the panel shows: the first `shownCount` windows, then, when `hiddenCount > 0`, the overflow
    /// label in the last origin of `layout`.
    struct Grid: Equatable {
        var layout: TileGridLayout.Result
        var shownCount: Int
        var hiddenCount: Int
    }

    /// As many rows as fit in `heightMax`, and always at least one window. When rows are cut, the last slot of
    /// the last row kept becomes the overflow label. One re-layout is enough: no tile is narrower than the label,
    /// so putting it in a tile's slot never moves a wrap. The exception is a grid so narrow that a row holds a
    /// single tile (under about 760pt of screen): the one window kept and the label then take two rows.
    static func grid(widths: [CGFloat], widthMax: CGFloat, heightMax: CGFloat) -> Grid {
        let all = layout(widths, widthMax)
        let rows = maxRows(heightMax: heightMax)
        guard all.rows.count > rows else { return Grid(layout: all, shownCount: widths.count, hiddenCount: 0) }
        let shown = max(1, all.rows.prefix(rows).joined().count - 1)
        return Grid(layout: layout(Array(widths.prefix(shown)) + [overflowTileWidth], widthMax),
            shownCount: shown, hiddenCount: widths.count - shown)
    }

    static func maxRows(heightMax: CGFloat) -> Int {
        max(1, Int(((heightMax - gridPadding) / (tileHeight + gridPadding)).rounded(.down)))
    }

    /// The panel's room along the screen's height. Above a bottom Dock it starts `gap` above the icon, not at the
    /// visible frame's bottom: with an auto-hidden Dock the visible frame reaches almost to the screen's edge,
    /// under the icons.
    static func heightMax(anchor: AppWindowsPanelAnchor) -> CGFloat {
        switch anchor {
            case .dockItem(let item, .bottom, let gap, let screen): return screen.maxY - max(screen.minY, item.maxY + gap)
            case .dockItem(_, _, _, let screen): return screen.height
            case .centered(let screen): return screen.height
        }
    }

    private static func layout(_ widths: [CGFloat], _ widthMax: CGFloat) -> TileGridLayout.Result {
        TileGridLayout.compute(TileGridLayout.Input(widths: widths, tileHeight: tileHeight, widthMax: widthMax, padding: gridPadding))
    }

    static func panelOrigin(panelSize: CGSize, anchor: AppWindowsPanelAnchor) -> CGPoint {
        switch anchor {
            case .centered(let screen):
                return clamp(CGPoint(x: screen.midX - panelSize.width / 2, y: screen.midY - panelSize.height / 2), panelSize, screen)
            case .dockItem(let item, let edge, let gap, let screen):
                return clamp(dockItemOrigin(panelSize, item, edge, gap), panelSize, screen)
        }
    }

    private static func dockItemOrigin(_ size: CGSize, _ item: CGRect, _ edge: DockEdge, _ gap: CGFloat) -> CGPoint {
        switch edge {
            case .bottom: return CGPoint(x: item.midX - size.width / 2, y: item.maxY + gap)
            case .left: return CGPoint(x: item.maxX + gap, y: item.midY - size.height / 2)
            case .right: return CGPoint(x: item.minX - gap - size.width, y: item.midY - size.height / 2)
        }
    }

    /// A panel larger than the screen sticks to the screen's left and top edges. `grid` keeps the panel within the
    /// screen's height, so only a screen shorter than one row gets here vertically.
    private static func clamp(_ origin: CGPoint, _ size: CGSize, _ screen: CGRect) -> CGPoint {
        let x = max(screen.minX, min(origin.x, screen.maxX - size.width))
        let y = min(screen.maxY - size.height, max(origin.y, screen.minY))
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}

import Foundation

/// Where the per-app window panel goes. Frames are Cocoa screen coordinates (origin bottom-left).
enum AppWindowsPanelAnchor: Equatable {
    /// Centered in a screen's visible frame.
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
    static let titleHeight = CGFloat(18)
    static let titleSpacing = CGFloat(4)
    static let tileInset = CGFloat(6)
    static let tileHeight = tileInset + titleHeight + titleSpacing + thumbnailBox.height + tileInset
    static let gridPadding = CGFloat(8)
    static let headerHeight = CGFloat(30)
    static let headerIconSize = CGFloat(18)
    static let minPanelWidth = CGFloat(240)
    /// The window buttons' distance from the thumbnail's top-left corner, as in the switcher.
    static let buttonInset = CGFloat(6)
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

    /// A panel larger than the screen sticks to the screen's left and top edges.
    private static func clamp(_ origin: CGPoint, _ size: CGSize, _ screen: CGRect) -> CGPoint {
        let x = max(screen.minX, min(origin.x, screen.maxX - size.width))
        let y = min(screen.maxY - size.height, max(origin.y, screen.minY))
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}

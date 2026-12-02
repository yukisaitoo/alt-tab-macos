import Cocoa

/// The per-app window panel's content: one tile per window placed by `TileGridLayout`. Each tile names the app
/// the way a switcher tile does, so there is no header.
final class AppWindowsView: NSView {
    private let effectView = makeEffectView(for: requiredEffectViewKind())
    private let content = FlippedView(frame: .zero)
    private var tiles = [AppWindowTile]()
    var onFocus: (() -> Void)?

    init() {
        super.init(frame: .zero)
        effectView.updateAppearance(cornerRadius: AppWindowsPanelLayout.cornerRadius)
        // below macOS 26, where this is an `NSVisualEffectView`: `updateAppearance` applies the switcher's material
        (effectView as? NSVisualEffectView)?.material = .popover
        effectView.autoresizingMask = [.width, .height]
        addSubview(effectView)
        content.autoresizingMask = [.width, .height]
        effectView.hostView.addSubview(content)
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    /// Lays out the header and one tile per window, and returns the size the panel should take.
    func update(_ application: Application, _ windows: [Window], widthMax: CGFloat) -> NSSize {
        let thumbnailSizes = windows.map { AppWindowsPanelLayout.thumbnailSize(windowSize: $0.size) }
        let widths = thumbnailSizes.map { AppWindowsPanelLayout.tileWidth(thumbnailWidth: $0.width) }
        let grid = TileGridLayout.compute(TileGridLayout.Input(widths: widths, tileHeight: AppWindowsPanelLayout.tileHeight,
            widthMax: widthMax, padding: AppWindowsPanelLayout.gridPadding))
        updateTiles(windows, application, widths, thumbnailSizes, grid)
        let size = NSSize(width: max(grid.maxX, AppWindowsPanelLayout.minPanelWidth), height: grid.maxY)
        frame.size = size
        effectView.frame = bounds
        content.frame = NSRect(origin: .zero, size: size)
        return size
    }

    func releaseImages() {
        tiles.forEach { $0.releaseImage() }
    }

    func resetHover() {
        tiles.forEach { $0.resetHover() }
    }

    private func updateTiles(_ windows: [Window], _ application: Application, _ widths: [CGFloat], _ thumbnailSizes: [CGSize], _ grid: TileGridLayout.Result) {
        while tiles.count > windows.count { tiles.removeLast().removeFromSuperview() }
        while tiles.count < windows.count { addTile() }
        for (i, tile) in tiles.enumerated() {
            tile.update(windows[i], application, width: widths[i], thumbnailSize: thumbnailSizes[i])
            tile.frame.origin = NSPoint(x: grid.origins[i].x, y: grid.origins[i].y)
        }
    }

    private func addTile() {
        let tile = AppWindowTile()
        tile.onFocus = { [weak self] in self?.onFocus?() }
        content.addSubview(tile)
        tiles.append(tile)
    }

}

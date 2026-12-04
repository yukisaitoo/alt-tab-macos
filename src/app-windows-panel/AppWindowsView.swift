import Cocoa

/// The per-app window panel's content: one tile per window that fits, placed by `TileGridLayout`, then a "+N more"
/// label for the rest. Each tile names the app
/// the way a switcher tile does, so there is no header.
final class AppWindowsView: NSView {
    private let effectView = makeEffectView()
    private let content = FlippedView(frame: .zero)
    private var tiles = [AppWindowTile]()
    private let overflowLabel = makeOverflowLabel()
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
        content.addSubview(overflowLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    /// Lays out one tile per window that fits, plus the overflow label, and returns the size the panel should take
    /// and how many windows it shows (the first ones of `windows`).
    func update(_ application: Application, _ windows: [Window], widthMax: CGFloat, heightMax: CGFloat) -> (size: NSSize, shownCount: Int) {
        let thumbnailSizes = windows.map { AppWindowsPanelLayout.thumbnailSize(windowSize: $0.size) }
        let widths = thumbnailSizes.map { AppWindowsPanelLayout.tileWidth(thumbnailWidth: $0.width) }
        let grid = AppWindowsPanelLayout.grid(widths: widths, widthMax: widthMax, heightMax: heightMax)
        updateTiles(Array(windows.prefix(grid.shownCount)), application, widths, thumbnailSizes, grid.layout)
        updateOverflowLabel(grid)
        let size = NSSize(width: max(grid.layout.maxX, AppWindowsPanelLayout.minPanelWidth), height: grid.layout.maxY)
        frame.size = size
        effectView.frame = bounds
        content.frame = NSRect(origin: .zero, size: size)
        return (size, grid.shownCount)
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

    private func updateOverflowLabel(_ grid: AppWindowsPanelLayout.Grid) {
        overflowLabel.isHidden = grid.hiddenCount == 0
        guard grid.hiddenCount > 0, let origin = grid.layout.origins.last else { return }
        overflowLabel.stringValue = String.localizedStringWithFormat(NSLocalizedString("+%d more", comment: "Dock preview: windows that didn't fit"), grid.hiddenCount)
        let height = overflowLabel.fittingSize.height
        overflowLabel.frame = NSRect(x: origin.x, y: origin.y + (AppWindowsPanelLayout.tileHeight - height) / 2,
            width: AppWindowsPanelLayout.overflowTileWidth, height: height)
    }

    private static func makeOverflowLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.isHidden = true
        return label
    }

    private func addTile() {
        let tile = AppWindowTile()
        tile.onFocus = { [weak self] in self?.onFocus?() }
        content.addSubview(tile)
        tiles.append(tile)
    }

}

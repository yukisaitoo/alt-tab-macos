import Cocoa

/// The per-app window panel's content: a header with the app's icon, name, hide and quit buttons, then one
/// tile per window placed by `TileGridLayout`.
final class AppWindowsView: NSView {
    private static let iconSize = AppWindowsPanelLayout.headerIconSize
    private let effectView = makeEffectView(for: requiredEffectViewKind())
    private let content = FlippedView(frame: .zero)
    private let icon = LightImageView()
    private let name = NSTextField(labelWithString: "")
    private let hideButton = TrafficLightButton(.hide, NSLocalizedString("Hide/Show app", comment: ""))
    private let quitButton = TrafficLightButton(.quit, NSLocalizedString("Quit app", comment: ""))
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
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        [hideButton, quitButton].forEach { $0.tracksHoverItself = true }
        [icon, name, hideButton, quitButton].forEach { content.addSubview($0) }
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
        let size = NSSize(width: max(grid.maxX, AppWindowsPanelLayout.minPanelWidth), height: AppWindowsPanelLayout.headerHeight + grid.maxY)
        updateHeader(application, size.width)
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
        [hideButton, quitButton].forEach { $0.setMouseOver(false) }
    }

    private func updateTiles(_ windows: [Window], _ application: Application, _ widths: [CGFloat], _ thumbnailSizes: [CGSize], _ grid: TileGridLayout.Result) {
        while tiles.count > windows.count { tiles.removeLast().removeFromSuperview() }
        while tiles.count < windows.count { addTile() }
        for (i, tile) in tiles.enumerated() {
            tile.update(windows[i], application, width: widths[i], thumbnailSize: thumbnailSizes[i])
            tile.frame.origin = NSPoint(x: grid.origins[i].x, y: AppWindowsPanelLayout.headerHeight + grid.origins[i].y)
        }
    }

    private func addTile() {
        let tile = AppWindowTile()
        tile.onFocus = { [weak self] in self?.onFocus?() }
        content.addSubview(tile)
        tiles.append(tile)
    }

    private func updateHeader(_ application: Application, _ width: CGFloat) {
        let padding = AppWindowsPanelLayout.gridPadding + AppWindowsPanelLayout.tileInset
        let midY = (AppWindowsPanelLayout.headerHeight + AppWindowsPanelLayout.gridPadding) / 2
        if let appIcon = application.icon { icon.updateContents(.cgImage(appIcon), NSSize(width: Self.iconSize, height: Self.iconSize)) }
        icon.frame = NSRect(x: padding, y: midY - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
        let buttonStep = TrafficLightButton.size + TrafficLightButton.spacing
        quitButton.frame.origin = NSPoint(x: width - padding - TrafficLightButton.size, y: midY - TrafficLightButton.size / 2)
        hideButton.frame.origin = NSPoint(x: quitButton.frame.minX - buttonStep, y: quitButton.frame.minY)
        [hideButton, quitButton].forEach { $0.application_ = application }
        quitButton.isHidden = !application.canBeQuit()
        name.stringValue = application.localizedName ?? ""
        let nameX = icon.frame.maxX + 8
        name.frame = NSRect(x: nameX, y: midY - 9, width: hideButton.frame.minX - 8 - nameX, height: 18)
    }
}

import Cocoa

class TileUnderLayer: CALayer {
    let selectedLayer = noAnimation { CALayer() }
    let hoveredLayer = noAnimation { CALayer() }

    override init() {
        super.init()
        delegate = NoAnimationDelegate.shared
        for highlightLayer in [selectedLayer, hoveredLayer] {
            highlightLayer.isHidden = true
            addSublayer(highlightLayer)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    func updateHighlight(selectedView: TileView?, hoveredView: TileView?) {
        updateLayer(selectedLayer, for: selectedView, isSelected: true)
        updateLayer(hoveredLayer, for: hoveredView, isSelected: false)
    }

    /// A tile with a zero frame is filtered out of this render (`TileGrid.fillTiles`), so it gets no highlight.
    private func updateLayer(_ highlightLayer: CALayer, for view: TileView?, isSelected: Bool) {
        guard let view, view.frame != .zero else {
            highlightLayer.isHidden = true
            return
        }
        highlightLayer.frame = view.highlightFrame.offsetBy(dx: view.frame.minX, dy: view.frame.minY)
        highlightLayer.cornerRadius = Appearance.cellCornerRadius
        highlightLayer.cornerCurve = NativeLook.cornerCurve
        highlightLayer.backgroundColor = isSelected ? NativeLook.selectionFill(isDark: Appearance.isDark) : NativeLook.hoverFill(isDark: Appearance.isDark)
        highlightLayer.isHidden = false
    }
}

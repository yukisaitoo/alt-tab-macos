import Cocoa

class TilesView {
    static var scrollView: ScrollView!
    static var contentView: EffectView!
    static var noWindowLabel = NSTextField(labelWithString: NSLocalizedString("No windows", comment: ""))
    static var rows = [[TileView]]()
    static var recycledViews = [TileView]()
    static var thumbnailsWidth = CGFloat(0.0)
    static var labelHeight = CGFloat(0)
    static var thumbnailUnderLayer = TileUnderLayer()
    static var thumbnailOverView = TileOverView()
    private static var initialized = false

    static func initialize() {
        guard !initialized else { return }
        configureNoWindowLabel()
        rebuildContentHierarchy()
        initialized = true
        growPoolToCoverWindows()
        labelHeight = labelLineHeight()
    }

    static func growPoolToCoverWindows() {
        let count = TilePool.tilesToAdd(poolSize: recycledViews.count, windowCount: Windows.list.count, uiIsBuilt: initialized)
        (0..<count).forEach { _ in recycledViews.append(TileView()) }
    }

    private static func configureNoWindowLabel() {
        noWindowLabel.textColor = .secondaryLabelColor
        noWindowLabel.font = .systemFont(ofSize: 13)
        noWindowLabel.alignment = .center
        noWindowLabel.isHidden = true
    }

    /// A title label is always drawn on one line, so its height is a property of the FONT and of nothing
    /// else. Measured off a tile's own label it would depend on that window's title: `NSCell.cellSize.height`
    /// grows by one line height per line break in the string, so one window titled with a multi-line string
    /// makes every tile in the grid that much taller. `WindowTitle` keeps such a string out of the model; this
    /// keeps the metric out of reach of whatever does get in.
    private static let labelHeightProbe = TileTitleView()

    static func labelLineHeight() -> CGFloat {
        labelHeightProbe.font = Appearance.font
        labelHeightProbe.stringValue = "Ag"
        return labelHeightProbe.cell!.cellSize.height
    }

    static func rebuildContentHierarchy() {
        updateEffectView()
        let host = contentView.hostView
        scrollView?.removeFromSuperview()
        scrollView = ScrollView()
        host.addSubview(scrollView)
        host.addSubview(noWindowLabel)
    }

    /// Made once and reused, so anything that varies with size is re-applied by `updateAppearance()`.
    private static func updateEffectView() {
        guard contentView != nil else {
            contentView = makeEffectView()
            return
        }
        contentView.updateAppearance()
    }

    static func reset() {
        NSScreen.updatePreferred()
        Appearance.update()
        // thumbnails pick up the new size from their next capture
        TilesPanel.updateMaxPossibleThumbnailSize()
        // app icons are captured once at launch; we need to manually update them if needed
        let old = TilesPanel.maxPossibleAppIconSize.width
        TilesPanel.updateMaxPossibleAppIconSize()
        if old != TilesPanel.maxPossibleAppIconSize.width {
            Applications.list.forEach { $0.fetchAppIcon(force: true) }
        }
        rebuildContentHierarchy()
        TilesPanel.shared.contentView = contentView
        // Reuse the pooled tiles instead of reallocating them; see `TileView.reapplyAppearance`.
        for view in TilesView.recycledViews {
            view.reapplyAppearance()
        }
        thumbnailUnderLayer = TileUnderLayer()
        thumbnailOverView = TileOverView()
        thumbnailOverView.scrollView = scrollView
        labelHeight = labelLineHeight()
    }

    static func highlight(_ indexInRecycledViews: Int) {
        guard indexInRecycledViews >= 0, indexInRecycledViews < recycledViews.count else { return }
        let view = recycledViews[indexInRecycledViews]
        guard view.frame != .zero else { return }
        let underLayer = TilesView.thumbnailUnderLayer
        let selectedIndex = SwitcherSession.current?.selectedIndex ?? 0
        guard selectedIndex >= 0, selectedIndex < recycledViews.count else { return }
        let focusedView = recycledViews[selectedIndex]
        let hoveredView = SwitcherSession.current?.hoveredIndex.flatMap { $0 >= 0 && $0 < recycledViews.count ? recycledViews[$0] : nil }
        underLayer.updateHighlight(focusedView: focusedView, hoveredView: hoveredView != focusedView ? hoveredView : nil)
        if activeButtonsView !== focusedView {
            activeButtonsView?.setButtonsActive(false)
            focusedView.setButtonsActive(true)
            activeButtonsView = focusedView
        }
    }

    /// The tile whose window buttons are drawn in colour: the selected one.
    private static weak var activeButtonsView: TileView?

    private static func nextRow(_ direction: Direction, allowWrap: Bool) -> [TileView]? {
        guard let currentRow = SwitcherSelection.selectedWindow()?.rowIndex, !rows.isEmpty else { return nil }
        let step = direction == .down ? 1 : -1
        let raw = currentRow + step
        guard rows.indices.contains(raw) || allowWrap else { return nil }
        let nextRow = (raw + rows.count) % rows.count
        if ((step > 0 && nextRow < currentRow) || (step < 0 && nextRow > currentRow)) &&
               (ATShortcut.lastEventIsARepeat || !KeyRepeatTimer.timerIsSuspended) {
            return nil
        }
        return rows[nextRow]
    }

    static func navigateUpOrDown(_ direction: Direction, allowWrap: Bool = true) {
        let selectedIndex = SwitcherSession.current?.selectedIndex ?? 0
        guard selectedIndex < TilesView.recycledViews.count else { return }
        let focusedViewFrame = TilesView.recycledViews[selectedIndex].frame
        let originCenter = NSMidX(focusedViewFrame)
        guard let targetRow = nextRow(direction, allowWrap: allowWrap), !targetRow.isEmpty else { return }
        // tile frames are in the document view, where the centred grid's midline is half its width
        let leftSide = originCenter < TilesView.thumbnailsWidth / 2
        let leadingSide = App.shared.userInterfaceLayoutDirection == .leftToRight ? leftSide : !leftSide
        let iterable = leadingSide ? targetRow : targetRow.reversed()
        guard let targetView = iterable.first(where: {
            if App.shared.userInterfaceLayoutDirection == .leftToRight {
                return leadingSide ? NSMaxX($0.frame) > originCenter : NSMinX($0.frame) < originCenter
            }
            return leadingSide ? NSMinX($0.frame) < originCenter : NSMaxX($0.frame) > originCenter
        }) ?? iterable.last else { return }
        guard let targetIndex = TilesView.recycledViews.firstIndex(of: targetView),
              let session = SwitcherSession.current else { return }
        session.userPickedSelection = true
        SwitcherSelection.updateSelectedAndHoveredWindowIndex(targetIndex)
    }

    static func updateItemsAndLayout(_ preservedScrollOrigin: CGPoint?) {
        let widthMax = TilesPanel.maxThumbnailsWidth().rounded()
        if let (maxX, maxY) = layoutTileViews(widthMax) {
            layoutParentViews(maxX, widthMax, maxY)
            centerRows()
            highlightStartView()
            if let preservedScrollOrigin {
                restoreScrollOrigin(preservedScrollOrigin)
            }
            scrollDefaultSelectionIntoView()
        }
    }

    static func currentScrollOrigin() -> CGPoint {
        return scrollView.contentView.bounds.origin
    }

    private static func restoreScrollOrigin(_ scrollOrigin: CGPoint) {
        guard let documentView = scrollView.documentView else { return }
        let visibleSize = scrollView.contentView.bounds.size
        let documentSize = documentView.frame.size
        let maxX = max(0, documentSize.width - visibleSize.width)
        let maxY = max(0, documentSize.height - visibleSize.height)
        let clampedOrigin = CGPoint(x: min(max(0, scrollOrigin.x), maxX), y: min(max(0, scrollOrigin.y), maxY))
        scrollView.contentView.scroll(to: clampedOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Puts this render's window on every recycled tile that has one, and releases the images the rest are
    /// still holding. Returns the tiles that will be placed, in model order, and whether the session ended
    /// half way — a caller that is about to commit a layout has nothing to commit in that case.
    private static func fillTiles(_ height: CGFloat) -> (tiles: [(index: Int, view: TileView)], aborted: Bool) {
        var tiles = [(index: Int, view: TileView)]()
        for index in 0..<TilesView.recycledViews.count {
            guard SwitcherSession.isActive else { return (tiles, true) }
            let view = TilesView.recycledViews[index]
            guard index < Windows.list.count else {
                // release images and stale window references from unused recycledViews; they take lots of RAM
                view.thumbnail.releaseImage()
                view.appIcon.releaseImage()
                view.window_ = nil
                continue
            }
            let window = Windows.list[index]
            guard window.shouldShowTheUser else {
                view.frame = .zero
                continue
            }
            view.updateRecycledCellWithNewContent(window, index, height)
            tiles.append((index, view))
        }
        return (tiles, false)
    }

    private static func gridInput(_ tiles: [(index: Int, view: TileView)], _ height: CGFloat, _ widthMax: CGFloat) -> TileGridLayout.Input {
        TileGridLayout.Input(widths: tiles.map { $0.view.frame.size.width }, tileHeight: height, widthMax: widthMax,
            padding: Appearance.interCellPadding,
            isLeftToRight: App.shared.userInterfaceLayoutDirection == .leftToRight)
    }

    private static func layoutTileViews(_ widthMax: CGFloat) -> (CGFloat, CGFloat)? {
        let height = TileView.maxThumbnailHeight()
        let filled = fillTiles(height)
        guard !filled.aborted else { return nil }
        let tiles = filled.tiles
        let layout = TileGridLayout.compute(gridInput(tiles, height, widthMax))
        for (position, tile) in tiles.enumerated() {
            tile.view.frame.origin = layout.origins[position]
        }
        rows = layout.rows.map { $0.map { tiles[$0].view } }
        for (rowIndex, row) in layout.rows.enumerated() {
            for position in row { Windows.list[tiles[position].index].rowIndex = rowIndex }
        }
        let newViews = tiles.map { $0.view }
        let maxX = layout.maxX
        let maxY = layout.maxY
        // One assignment: views in both the old and new lists are reordered rather than removed and re-added,
        // which would take the overlay's buttons out of the window (tooltips, tracking areas, first responder).
        scrollView.documentView!.subviews = newViews + [thumbnailOverView]
        thumbnailOverView.scrollView = scrollView
        let docLayer = scrollView.documentView!.layer!
        if thumbnailUnderLayer.superlayer !== docLayer {
            docLayer.insertSublayer(thumbnailUnderLayer, at: 0)
        }
        return (maxX, maxY)
    }

    private static func layoutParentViews(_ maxX: CGFloat, _ widthMax: CGFloat, _ maxY: CGFloat) {
        let heightMax = max(0, TilesPanel.maxThumbnailsHeight())
        let minWidth = min(widthMax, 320)
        TilesView.thumbnailsWidth = max(min(maxX, widthMax), maxX == 0 ? minWidth : 0)
        let thumbnailsHeight = min(maxY, heightMax)
        let frameWidth = TilesView.thumbnailsWidth + Appearance.windowPadding * 2
        let frameHeight = thumbnailsHeight + Appearance.windowPadding * 2
        let originX = Appearance.windowPadding
        let originY = Appearance.windowPadding
        contentView.frame.size = NSSize(width: frameWidth, height: frameHeight)
        let host = contentView.hostView
        if host !== contentView {
            host.frame = CGRect(origin: .zero, size: NSSize(width: frameWidth, height: frameHeight))
        }
        scrollView.frame.size = NSSize(width: TilesView.thumbnailsWidth, height: max(0, thumbnailsHeight))
        scrollView.frame.origin = CGPoint(x: originX, y: originY)
        scrollView.contentView.frame.size = scrollView.frame.size
        if App.shared.userInterfaceLayoutDirection == .rightToLeft {
            let croppedWidth = TileGridLayout.rightToLeftCropOffset(layoutWidth: widthMax, viewportWidth: TilesView.thumbnailsWidth)
            scrollView.documentView!.subviews.forEach { $0.frame.origin.x -= croppedWidth }
        }
        scrollView.documentView!.frame.size = NSSize(width: max(maxX, TilesView.thumbnailsWidth), height: maxY)
        let docSize = scrollView.documentView!.frame.size
        thumbnailOverView.frame = CGRect(origin: .zero, size: docSize)
        thumbnailUnderLayer.frame = CGRect(origin: .zero, size: docSize)
        let isEmpty = maxX == 0
        noWindowLabel.isHidden = !isEmpty
        if isEmpty {
            noWindowLabel.sizeToFit()
            let labelX = originX + (TilesView.thumbnailsWidth - noWindowLabel.frame.width) * 0.5
            let labelY = scrollView.frame.origin.y + (scrollView.frame.height - noWindowLabel.frame.height) * 0.5
            noWindowLabel.frame.origin = CGPoint(x: labelX, y: labelY)
        }
    }

    private static func centerRows() {
        guard SwitcherSession.isActive else { return }
        let offsets = TileGridLayout.centeringOffsets(rowWidths: rows.map { $0.map { $0.frame.size.width } },
            padding: Appearance.interCellPadding, within: thumbnailsWidth)
        let sign: CGFloat = App.shared.userInterfaceLayoutDirection == .leftToRight ? 1 : -1
        for (rowIndex, row) in rows.enumerated() {
            guard offsets[rowIndex] > 0 else { continue }
            for view in row { view.frame.origin.x += sign * offsets[rowIndex] }
        }
    }

    /// Until the user moves it, the selection is the window they are on, which the fixed order can put on any
    /// tile and which may have moved since the previous layout. The scroll in
    /// `SwitcherSelection.updateSelectedAndHoveredWindowIndex` ran against that previous layout, so it is repeated here,
    /// once the tiles sit where they will be drawn. A selection the user made keeps the scroll they left.
    private static func scrollDefaultSelectionIntoView() {
        guard let session = SwitcherSession.current, !session.userPickedSelection, SwitcherSelection.selectedWindow() != nil,
              recycledViews.indices.contains(session.selectedIndex) else { return }
        scrollView.contentView.scrollToVisible(recycledViews[session.selectedIndex].frame)
    }

    private static func highlightStartView() {
        let session = SwitcherSession.current
        if SwitcherSelection.selectedWindow() != nil {
            TilesView.highlight(session?.selectedIndex ?? 0)
        } else {
            thumbnailUnderLayer.updateHighlight(focusedView: nil, hoveredView: nil)
            thumbnailOverView.hideWindowControls()
        }
        if let hoveredWindowIndex = session?.hoveredIndex,
           hoveredWindowIndex >= 0,
           hoveredWindowIndex < Windows.list.count,
           Windows.list[hoveredWindowIndex].shouldShowTheUser {
            TilesView.highlight(hoveredWindowIndex)
            if thumbnailOverView.isShowingWindowControls {
                thumbnailOverView.showWindowControls(for: TilesView.recycledViews[hoveredWindowIndex])
            }
        } else {
            thumbnailOverView.hideWindowControls()
        }
    }

    static func windowIdsInViewport() -> Set<CGWindowID> {
        guard let scrollView else { return [] }
        let visibleBounds = scrollView.documentVisibleRect
        var ids = Set<CGWindowID>()
        let count = min(recycledViews.count, Windows.list.count)
        for index in 0..<count {
            let frame = recycledViews[index].frame
            if frame == .zero { continue } // filtered-out window, not "off-screen"
            if visibleBounds.intersects(frame), let wid = Windows.list[index].cgWindowId {
                ids.insert(wid)
            }
        }
        return ids
    }

    /// On macOS 27.2 the title fields stayed blank on screen unless they were drawn directly while the panel was
    /// ordered in; marking them `needsDisplay` after `makeKeyAndOrderFront` was not enough (measured with the
    /// snapshot mode, 2026-11-30). `force` redraws every shown title, for the panel's first frame; a filtered-out
    /// tile has a zero frame.
    static func redisplayTitles(force: Bool) {
        for view in recycledViews.prefix(Windows.list.count) where view.frame != .zero {
            if force { view.label.needsDisplay = true }
            view.label.displayIfNeeded()
        }
    }

    static func clearNeedsLayout() {
        var views = [NSView]()
        if let contentView { views.append(contentView as NSView) }
        views.append(noWindowLabel)
        if let scrollView {
            views.append(scrollView)
            views.append(scrollView.contentView)
            if let documentView = scrollView.documentView { views.append(documentView) }
        }
        for view in views {
            view.needsLayout = false
            view.needsDisplay = false
            view.needsUpdateConstraints = false
        }
    }
}

class ScrollView: NSScrollView {
    // overriding scrollWheel() turns this false; we force it to be true to enable responsive scrolling
    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    var isCurrentlyScrolling = false

    convenience init() {
        self.init(frame: .zero)
        documentView = TilesDocumentView(frame: .zero)
        documentView!.wantsLayer = true
        drawsBackground = false
        hasVerticalScroller = true
        verticalScrollElasticity = .none
        scrollerStyle = .overlay
        scrollerKnobStyle = .light
        horizontalScrollElasticity = .none
        usesPredominantAxisScrolling = true
        observeScrollingEvents()
    }

    private func observeScrollingEvents() {
        NotificationCenter.default.addObserver(self, selector: #selector(scrollingStarted), name: NSScrollView.willStartLiveScrollNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(scrollingEnded), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }

    @objc private func scrollingStarted() { isCurrentlyScrolling = true }
    @objc private func scrollingEnded() { isCurrentlyScrolling = false }

    /// holding shift and using the scrolling wheel will generate a horizontal movement
    /// shift can be part of shortcuts so we force shift scrolls to be vertical
    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.shift) && event.scrollingDeltaY == 0, let cgEvent = event.cgEvent else {
            super.scrollWheel(with: event)
            return
        }
        cgEvent.setDoubleValueField(.scrollWheelEventDeltaAxis1, value: cgEvent.getDoubleValueField(.scrollWheelEventDeltaAxis2))
        cgEvent.setDoubleValueField(.scrollWheelEventDeltaAxis2, value: 0)
        // Measured with synthetic line-unit wheel events (Darwin 27.2): NSEvent(cgEvent:) moves the vertical delta
        // back to horizontal while Shift is in the flags, so the swap above only sticks once Shift is removed.
        cgEvent.flags.remove(.maskShift)
        super.scrollWheel(with: NSEvent(cgEvent: cgEvent) ?? event)
    }
}

/// AppKit recursively walks every view under a window during makeKeyAndOrderFront and resize:
/// `_windowChangedKeyState` marks NSControl subviews needsDisplay, and `_layoutSubtreeWithOldSize:` drives the
/// autoresize layout pass. The switcher positions its tile views explicitly in `TilesView.updateItemsAndLayout`, so
/// both walks are pure overhead below this view; these no-op overrides stop the recursion here. Measured: AppKit then
/// never calls those methods on a tile or on the overlay.
class TilesDocumentView: FlippedView {
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _windowChangedKeyState() {}
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _layoutSubtreeWithOldSize(_ oldSize: NSSize) {}
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

enum Direction {
    case right
    case left
    /// The next window in the list, whichever way it reads.
    case next
    case up
    case down

    /// `.up` and `.down` move by row (`TilesView.navigateUpOrDown`) and never ask for a step.
    func step() -> Int {
        if self == .left {
            return App.shared.userInterfaceLayoutDirection == .leftToRight ? -1 : 1
        } else if self == .right {
            return App.shared.userInterfaceLayoutDirection == .leftToRight ? 1 : -1
        }
        return 1
    }
}

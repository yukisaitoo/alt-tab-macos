import Cocoa

/// One switcher tile: the title on top, the thumbnail, and the app icon centred under it. The window buttons are
/// drawn at rest over the thumbnail's top-left corner; `TileOverView` puts live buttons over them on hover.
class TileView: FlippedView {
    var window_: Window?
    var thumbnail = LightImageLayer()
    private let thumbnailShadow = noAnimation { CALayer() }
    var appIcon = LightImageLayer()
    private let restingButtons = TileOverView.buttonTypes.map { _ in noAnimation { CALayer() } }
    var label = TileTitleView(font: Appearance.font)
    var dockLabelIcon = TileFontIconView(badgeSize: TileFontIconView.badgeBaseSize(forIconSize: TileView.iconSize().width))
    /// The thumbnail area shows the app's icon: a windowless app, or a window not captured yet.
    private var showsIcon = false
    private var fullTitle = ""
    private var fullTitleWidth = CGFloat(0)

    var mouseUpCallback: (() -> Void)!
    var mouseMovedCallback: (() -> Void)!
    var indexInRecycledViews: Int!

    // for VoiceOver cursor; gate on window != nil so recycled TileViews not in the
    // current hierarchy are skipped by AppKit's key-view loop walker (called e.g.
    // from _selectFirstKeyView during makeKeyAndOrderFront), avoiding a
    // "different window" error on _validateFirstResponder.
    override var canBecomeKeyView: Bool { window != nil }
    override var acceptsFirstResponder: Bool { window != nil }

    // AppKit recursively walks every view in our subtree during makeKeyAndOrderFront and resize:
    // _windowChangedKeyState marks NSControl subviews needsDisplay; _layoutSubtreeWithOldSize: drives
    // the autoresize layout pass. The switcher positions its tile views explicitly in
    // TilesView.updateItemsAndLayout, so both walks are pure overhead on this subtree. Override as
    // no-ops to stop the recursion at the tile boundary. AppKit-native subviews (NSSearchField,
    // NSTextField labels) that live outside the tile subtree still get their normal passes.
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _windowChangedKeyState() {}
    // periphery:ignore - AppKit private overrides, found by the ObjC runtime rather than called
    @objc func _layoutSubtreeWithOldSize(_ oldSize: NSSize) {}

    override func isAccessibilityElement() -> Bool { true }

    func mouseMoved() {
        updateLabelTooltipIfNeeded()
        mouseMovedCallback()
    }

    private func updateLabelTooltipIfNeeded() {
        label.toolTip = fullTitleWidth >= label.frame.size.width ? fullTitle : nil
    }

    convenience init() {
        self.init(frame: .zero)
        setupView()
    }

    /// The frame used by TileUnderLayer to position the highlight rectangle: the full cell.
    var highlightFrame: CGRect { CGRect(origin: .zero, size: frame.size) }

    func updateRecycledCellWithNewContent(_ element: Window, _ index: Int, _ newHeight: CGFloat) {
        window_ = element
        label.toolTip = nil
        applyCurrentStyle()
        updateValues(element, index)
        updateSizes(newHeight)
        updatePositions()
        applyTitle()
    }

    func updateDockLabelIcon(_ dockLabel: String?) {
        assignIfDifferent(&dockLabelIcon.isHidden, dockLabel == nil || Appearance.iconSize == 0)
        if !dockLabelIcon.isHidden, let dockLabel {
            dockLabelIcon.setText(dockLabel)
            dockLabelIcon.setAccessibilityLabel(getAccessibilityTextForBadge(dockLabel))
        }
    }

    private func setupView() {
        setAccessibilityChildren([])
        wantsLayer = true
        layer!.masksToBounds = false
        setupSharedSubviews()
        applyCurrentStyle()
    }

    private func setupSharedSubviews() {
        NativeLook.roundThumbnail(thumbnail)
        layer!.addSublayer(appIcon)
        layer!.addSublayer(thumbnailShadow)
        layer!.addSublayer(thumbnail)
        restingButtons.forEach { layer!.addSublayer($0) }
        addSubview(label)
        addSubview(dockLabelIcon)
        label.fixHeight()
        // Disable implicit CALayer animations on the subviews. The `caTransaction { setDisableActions(true) }`
        // in `TilesPanel.updateContents` covers the bulk of the relayout, but `NSWindow.setContentSize`
        // triggers a follow-up layout pass that adjusts subview frames *outside* that transaction, and the
        // layer's default action dictionary would animate it. No animations are ever desired here.
        TileView.disableImplicitLayerAnimations(on: label)
        TileView.disableImplicitLayerAnimations(on: dockLabelIcon)
        applyShadows()
    }

    /// Re-apply every appearance-baked value on the long-lived subviews so a recycled tile can be
    /// reused across an appearance/screen/size change instead of being reallocated. Reallocating used
    /// to be how `TilesView.reset()` picked up these changes, but it freed the tooltip-owning label out from
    /// under NSToolTipManager, which crashed when an in-flight tooltip timer later fired. Reusing the objects
    /// retires that whole class of bug. Per-show layout (`updateRecycledCellWithNewContent`) already refreshes
    /// frames and content; this only covers the state baked at construction time.
    func reapplyAppearance() {
        label.reapplyAppearance()
        rebuildDockLabelIcon()
        applyShadows()
        applyCurrentStyle()
    }

    private func applyShadows() {
        appIcon.applyShadow(TileView.makeAppIconShadow(Appearance.imagesShadowColor))
        dockLabelIcon.shadow = TileView.makeShadow(Appearance.imagesShadowColor)
    }

    /// dockLabelIcon's badge metrics are baked into `let`s sized from the app-icon size, so it can't
    /// be reconfigured in place. Unlike the other subviews it owns no tooltip, so it's safe to
    /// recreate.
    /// A fresh badge is visible and reads "0". A screen change while the switcher is open rebuilds every
    /// tile, and the refresh that follows lands a few frames later, so the fresh badge takes the tile's
    /// current one (or hides) right away.
    private func rebuildDockLabelIcon() {
        dockLabelIcon.removeFromSuperview()
        dockLabelIcon = TileFontIconView(badgeSize: TileFontIconView.badgeBaseSize(forIconSize: TileView.iconSize().width))
        addSubview(dockLabelIcon)
        TileView.disableImplicitLayerAnimations(on: dockLabelIcon)
        dockLabelIcon.shadow = TileView.makeShadow(Appearance.imagesShadowColor)
        updateDockLabelIcon(window_?.dockLabel)
        updateDockLabelIconPosition()
    }

    /// Set `wantsLayer = true` and null out the implicit-animation entries in the layer's actions
    /// dictionary, so subsequent `frame` / `position` / `bounds` / `hidden` / `opacity` changes
    /// commit without a transition — even when triggered from an AppKit layout pass running
    /// outside our `caTransaction`. NSNull conforms to `CAAction` and is the documented sentinel
    /// for "no animation for this key".
    private static let nullActions: [String: any CAAction] = [
        "position": NSNull(),
        "bounds": NSNull(),
        "frame": NSNull(),
        "hidden": NSNull(),
        "opacity": NSNull(),
        "transform": NSNull(),
    ]
    private static func disableImplicitLayerAnimations(on view: NSView) {
        view.wantsLayer = true
        view.layer?.actions = nullActions
    }

    /// Called from `updateRecycledCellWithNewContent` so each summon picks up the active shortcut's size
    /// override without forcing a full `TilesView.reset()` (which would recreate all 20 recycled tiles).
    func applyCurrentStyle() {
        rebuildDockLabelIconIfIconSizeChanged()
    }

    /// The app-icon size follows the active shortcut's size, which can differ from the one this tile was
    /// built or last reset under.
    private func rebuildDockLabelIconIfIconSizeChanged() {
        guard dockLabelIcon.symbolSize != TileFontIconView.badgeBaseSize(forIconSize: TileView.iconSize().width) else { return }
        rebuildDockLabelIcon()
    }

    private func updateAppIcon(_ element: Window) {
        let appIconSize = TileView.iconSize()
        // Tiles are pooled: without this, a window whose icon isn't loaded shows the previous window's
        if element.icon == nil { appIcon.releaseImage() }
        appIcon.updateContents(.cgImage(element.icon), appIconSize)
    }

    private func updateValues(_ element: Window, _ index: Int) {
        assignIfDifferent(&thumbnailShadow.isHidden, element.thumbnail == nil)
        assignIfDifferent(&thumbnail.opacity, element.isMinimized || element.isHidden ? NativeLook.dimmedOpacity : 1)
        assignIfDifferent(&thumbnailShadow.opacity, thumbnail.opacity)
        assignIfDifferent(&appIcon.isHidden, element.isWindowlessApp)
        if let screenshot = element.thumbnail {
            showsIcon = false
            thumbnail.contentsGravity = .resize
            let thumbnailSize = TileView.thumbnailSize(element.thumbnailArea?.size, false)
            thumbnail.updateContents(screenshot, thumbnailSize)
        } else {
            let reservesWindowGeometry = ThumbnailPlaceholderLayout.reservesWindowGeometry(
                element.size, screenRecordingGranted: ScreenRecordingPermission.status == .granted)
            showsIcon = !reservesWindowGeometry
            thumbnail.contentsGravity = reservesWindowGeometry ? .resizeAspect : .resize
            let sourceSize = reservesWindowGeometry ? element.size : element.icon?.size()
            let thumbnailSize = TileView.thumbnailSize(sourceSize, !reservesWindowGeometry)
            if element.icon == nil { thumbnail.releaseImage() }
            thumbnail.updateContents(.cgImage(element.icon), thumbnailSize)
        }
        let title = getAppOrAndWindowTitle()
        let labelChanged = label.stringValue != title
        if labelChanged {
            label.stringValue = title
            setAccessibilityLabel(title)
        }
        fullTitle = title
        fullTitleWidth = label.cell!.cellSize.width
        updateAppIcon(element)
        updateDockLabelIcon(element.dockLabel)
        setAccessibilityHelp(getAccessibilityHelp(element.application.localizedName, element.dockLabel))
        mouseUpCallback = { () -> Void in App.focusSelectedWindow(element) }
        mouseMovedCallback = { () -> Void in Windows.updateSelectedAndHoveredWindowIndex(index, true) }
    }

    private func applyTitle() {
        label.attributedStringValue = NSAttributedString(string: fullTitle, attributes: baseTitleAttributes())
    }

    private func baseTitleAttributes() -> [NSAttributedString.Key: Any] {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = label.alignment
        paragraphStyle.baseWritingDirection = .leftToRight
        paragraphStyle.lineBreakMode = label.lineBreakMode
        return [.foregroundColor: Appearance.fontColor, .font: Appearance.font, .paragraphStyle: paragraphStyle]
    }

    private func updateSizes(_ newHeight: CGFloat) {
        setFrameWidthHeight(newHeight)
        label.setWidth(frame.width - Appearance.edgeInsetsSize * 2)
    }

    /// The title on top, the thumbnail under it, and the app icon on a fixed line at the bottom, so icons line up
    /// across a row whose thumbnails differ in height. An icon standing in for a thumbnail sits centred in the
    /// thumbnail's area instead.
    private func updatePositions() {
        let edgeInsets = Appearance.edgeInsetsSize
        let labelHeight = TilesView.layoutCache.labelHeight
        assignIfDifferent(&label.frame.origin, NSPoint(x: edgeInsets, y: edgeInsets))
        let iconY = frame.height - edgeInsets - appIcon.frame.height
        assignIfDifferent(&appIcon.frame.origin, NSPoint(x: ((frame.width - appIcon.frame.width) / 2).rounded(), y: iconY))
        let areaTop = edgeInsets + labelHeight + Appearance.intraCellPadding
        let areaHeight = iconY - Appearance.intraCellPadding - areaTop
        let thumbnailY = showsIcon ? areaTop + ((areaHeight - thumbnail.frame.height) / 2).rounded() : areaTop
        assignIfDifferent(&thumbnail.frame.origin, NSPoint(x: ((frame.width - thumbnail.frame.width) / 2).rounded(), y: thumbnailY))
        if !thumbnailShadow.isHidden {
            thumbnailShadow.frame = thumbnail.frame
            NativeLook.applyThumbnailShadow(thumbnailShadow, size: thumbnail.frame.size)
        }
        updateRestingButtons()
        updateDockLabelIconPosition()
    }

    /// A windowless app's tile only offers quit, and only on hover: a resting button would sit on its icon.
    private func updateRestingButtons() {
        let origins = window_.flatMap { $0.isWindowlessApp ? nil : TileOverView.buttonOrigins($0, thumbnailFrame: thumbnail.frame) } ?? []
        let scale = NSScreen.preferred.backingScaleFactor
        for (i, button) in restingButtons.enumerated() {
            let origin = i < origins.count ? origins[i] : nil
            assignIfDifferent(&button.isHidden, origin == nil)
            guard let origin else { continue }
            button.frame = CGRect(origin: origin, size: CGSize(width: TrafficLightButton.size, height: TrafficLightButton.size))
            button.contents = TrafficLightButton.restingImage(TileOverView.buttonTypes[i], scale: scale)
        }
    }

    /// At the top-right of the icon, or of the enlarged icon on a windowless app's tile.
    private func updateDockLabelIconPosition() {
        let icon = window_?.isWindowlessApp == true ? thumbnail.frame : appIcon.frame
        let iconSize = max(icon.width, icon.height)
        let offset = (iconSize * 0.05).rounded()
        assignIfDifferent(&dockLabelIcon.frame.origin.x, icon.maxX + offset - dockLabelIcon.frame.width)
        assignIfDifferent(&dockLabelIcon.frame.origin.y, icon.minY - offset)
    }

    private func getAppOrAndWindowTitle() -> String {
        let appName = window_?.application.localizedName
        let windowTitle = window_?.title
        if Preferences.showTitles == .appName {
            return appName ?? ""
        } else if Preferences.showTitles == .appNameAndWindowTitle {
            if appName == windowTitle {
                return appName ?? ""
            }
            return [appName, windowTitle].compactMap { $0 }.joined(separator: " - ")
        }
        return windowTitle ?? ""
    }

    private func setFrameWidthHeight(_ newHeight: CGFloat) {
        // Preferred to the width of the image, and the minimum width may be set to be large.
        let frameWidth = (thumbnail.frame.size.width + Appearance.edgeInsetsSize * 2).rounded()
        let widthMin = TileView.minThumbnailWidth()
        let width = max(frameWidth, widthMin).rounded()
        assignIfDifferent(&frame.size.width, width)
        assignIfDifferent(&frame.size.height, newHeight)
    }

    private func getAccessibilityHelp(_ appName: String?, _ dockLabel: String?) -> String {
        [appName, dockLabel.map { getAccessibilityTextForBadge($0) }]
            .compactMap { $0 }
            .joined(separator: " - ")
    }

    private func getAccessibilityTextForBadge(_ dockLabel: String) -> String {
        if let dockLabelInt = Int(dockLabel) {
            return String(format: NSLocalizedString("Red badge with number %@", comment: "VoiceOver description of an app notification badge"), NumberFormatter.localizedString(from: NSNumber(value: dockLabelInt), number: .decimal))
        }
        return NSLocalizedString("Red badge", comment: "VoiceOver description of an app notification badge")
    }

    static func makeShadow(_ color: NSColor?) -> NSShadow? {
        let shadow = NSShadow()
        shadow.shadowColor = color
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = 1
        return shadow
    }

    static func makeAppIconShadow(_ color: NSColor?) -> NSShadow? {
        guard let color else { return nil }
        let shadow = NSShadow()
        shadow.shadowColor = color.withAlphaComponent(0.4)
        shadow.shadowOffset = NSSize(width: 0.1, height: 1)
        shadow.shadowBlurRadius = 2
        return shadow
    }

    static func maxThumbnailWidth(_ screen: NSScreen = NSScreen.preferred) -> CGFloat {
        return TilesPanel.maxThumbnailsWidth(screen) * Appearance.windowMaxWidthInRow - Appearance.interCellPadding * 2
    }

    static func minThumbnailWidth(_ screen: NSScreen = NSScreen.preferred) -> CGFloat {
        return TilesPanel.maxThumbnailsWidth(screen) * Appearance.windowMinWidthInRow - Appearance.interCellPadding * 2
    }

    /// The maximum height that a thumbnail can be drawn
    /// maxThumbnailsHeight = maxThumbnailHeight * rowCount + interCellPadding * (rowCount - 1)
    /// maxThumbnailHeight = (maxThumbnailsHeight - interCellPadding * (rowCount - 1)) / rowCount
    static func maxThumbnailHeight(_ screen: NSScreen = NSScreen.preferred) -> CGFloat {
        return ((TilesPanel.maxThumbnailsHeight(screen) - Appearance.interCellPadding) / Appearance.rowsCount - Appearance.interCellPadding).rounded()
    }

    static func thumbnailSize(_ imageSize: NSSize?, _ isWindowlessApp: Bool) -> NSSize {
        guard let imageSize else { return NSSize(width: 0, height: 0) }
        let imageWidth = imageSize.width
        let imageHeight = imageSize.height
        let boxHeight = TileView.maxThumbnailHeight()
            - Appearance.edgeInsetsSize * 2
            - TilesView.layoutCache.labelHeight
            - Appearance.intraCellPadding * 2
            - Appearance.iconSize
        let boxWidth = TileView.maxThumbnailWidth()
            - Appearance.edgeInsetsSize * 2
        // an app icon standing in for a window stays an icon-sized picture, like system Cmd+Tab's
        let thumbnailHeightMax = isWindowlessApp ? (boxHeight * 0.55).rounded() : boxHeight
        let thumbnailWidthMax = isWindowlessApp ? min(boxWidth, thumbnailHeightMax) : boxWidth
        // don't stretch very small windows; keep them 1:1 in the switcher
        if !isWindowlessApp && imageWidth < thumbnailWidthMax && imageHeight < thumbnailHeightMax {
            return imageSize
        }
        let thumbnailHeight = min(imageHeight, thumbnailHeightMax)
        let thumbnailWidth = min(imageWidth, thumbnailWidthMax)
        let imageRatio = imageWidth / imageHeight
        let thumbnailRatio = thumbnailWidth / thumbnailHeight
        var width: CGFloat
        var height: CGFloat
        if thumbnailRatio > imageRatio {
            // Keep the height and reduce the width
            width = imageWidth * thumbnailHeight / imageHeight
            height = thumbnailHeight
        } else if thumbnailRatio < imageRatio {
            // Keep the width and reduce the height
            width = thumbnailWidth
            height = imageHeight * thumbnailWidth / imageWidth
        } else {
            // Enlarge the height to the maximum height and enlarge the width
            width = thumbnailHeightMax / imageHeight * imageWidth
            height = thumbnailHeightMax
        }
        return NSSize(width: width.rounded(), height: height.rounded())
    }

    static func iconSize(_ screen: NSScreen = NSScreen.preferred) -> NSSize {
        NSSize(width: Appearance.iconSize, height: Appearance.iconSize)
    }

    static func height(_ labelHeight: CGFloat) -> CGFloat {
        TileView.maxThumbnailHeight()
    }
}

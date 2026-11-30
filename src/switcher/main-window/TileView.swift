import Cocoa

class TileView: FlippedView {
    static let noOpenWindowToolTip = NSLocalizedString("App is running but has no open window", comment: "")

    var window_: Window?
    var thumbnail = LightImageLayer()
    var appIcon = LightImageLayer()
    var label = TileTitleView(font: Appearance.font)
    var statusIcons = StatusIconsView()
    var dockLabelIcon = TileFontIconView(badgeSize: TileFontIconView.badgeBaseSize(forIconSize: TileView.iconSize().width))
    var windowlessAppIndicator = WindowlessAppIndicator(tooltip: TileView.noOpenWindowToolTip)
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
        thumbnail.masksToBounds = false // let thumbnail shadows show
        layer!.addSublayer(appIcon)
        layer!.addSublayer(thumbnail)
        addSubviews([label, statusIcons])
        setSubviewAbove(windowlessAppIndicator)
        addSubview(dockLabelIcon)
        label.fixHeight()
        // Disable implicit CALayer animations on the subviews. The `caTransaction { setDisableActions(true) }`
        // in `TilesPanel.updateContents` covers the bulk of the relayout, but `NSWindow.setContentSize`
        // triggers a follow-up layout pass that adjusts subview frames *outside* that transaction, and the
        // layer's default action dictionary would animate it. No animations are ever desired here.
        TileView.disableImplicitLayerAnimations(on: label)
        TileView.disableImplicitLayerAnimations(on: statusIcons)
        TileView.disableImplicitLayerAnimations(on: windowlessAppIndicator)
        TileView.disableImplicitLayerAnimations(on: dockLabelIcon)
        applyShadows()
    }

    /// Re-apply every appearance-baked value on the long-lived subviews so a recycled tile can be
    /// reused across an appearance/screen/size change instead of being reallocated. Reallocating used
    /// to be how `TilesView.reset()` picked up these changes, but it freed the tooltip-owning subviews
    /// (label, statusIcons, windowlessAppIndicator) out from under NSToolTipManager, which crashed when
    /// an in-flight tooltip timer later fired. Reusing the objects retires that whole class of bug.
    /// Per-show layout (`updateRecycledCellWithNewContent`) already refreshes frames and content; this
    /// only covers the state baked at construction time.
    func reapplyAppearance() {
        label.reapplyAppearance()
        statusIcons.reapplyAppearance()
        windowlessAppIndicator.reapplyAppearance()
        rebuildDockLabelIcon()
        applyShadows()
        applyCurrentStyle()
    }

    private func applyShadows() {
        thumbnail.applyShadow(TileView.makeThumbnailShadow(Appearance.imagesShadowColor))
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
        assignIfDifferent(&windowlessAppIndicator.isHidden, !element.isWindowlessApp)
        statusIcons.update(
            isHidden: element.isHidden && !Preferences.hideStatusIcons,
            isFullscreen: element.isFullscreen && !Preferences.hideStatusIcons,
            isMinimized: element.isMinimized && !Preferences.hideStatusIcons,
            showSpace: !(element.isWindowlessApp || Spaces.isSingleSpace() || Preferences.hideSpaceNumberLabels || {
                let shortcutIndex = SwitcherSession.current?.shortcutIndex ?? 0
                return Preferences.spacesToShow[shortcutIndex] == .visible && (
                    NSScreen.screens.count < 2 || Preferences.screensToShow[shortcutIndex] == .showingAltTab
                )
            }())
        )
        if let screenshot = element.thumbnail {
            thumbnail.contentsGravity = .resize
            let thumbnailSize = TileView.thumbnailSize(element.thumbnailArea?.size, false)
            thumbnail.updateContents(screenshot, thumbnailSize)
        } else {
            let reservesWindowGeometry = ThumbnailPlaceholderLayout.reservesWindowGeometry(
                element.size, screenRecordingGranted: ScreenRecordingPermission.status == .granted)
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
        label.updateTruncationModeIfNeeded()
        if statusIcons.spaceVisible {
            let spaceIndex = element.spaceIndexes.first
            if element.isOnAllSpaces || (spaceIndex != nil && spaceIndex! > 30) {
                statusIcons.setSpaceStar()
            } else if let spaceIndex {
                statusIcons.setSpaceNumber(spaceIndex)
            }
        }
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
        let hWidth = frame.width - Appearance.edgeInsetsSize * 2
        let labelWidth = hWidth - appIcon.frame.width - Appearance.appIconLabelSpacing - statusIcons.totalWidth
        label.setWidth(labelWidth)
    }

    private func updatePositions() {
        let edgeInsets = Appearance.edgeInsetsSize
        assignIfDifferent(&appIcon.frame.origin, NSPoint(x: edgeInsets, y: edgeInsets))
        let hWidth = frame.width - edgeInsets * 2
        let hHeight = max(appIcon.frame.height, TilesView.layoutCache.labelHeight)
        if App.shared.userInterfaceLayoutDirection == .rightToLeft {
            assignIfDifferent(&appIcon.frame.origin.x, edgeInsets + hWidth - appIcon.frame.width)
        }
        statusIcons.layoutIcons(hWidth: hWidth, hHeight: hHeight, edgeInsets: edgeInsets)
        let labelWidth = hWidth - appIcon.frame.width - Appearance.appIconLabelSpacing - statusIcons.totalWidth
        let labelX: CGFloat
        if App.shared.userInterfaceLayoutDirection == .leftToRight {
            labelX = appIcon.frame.maxX + Appearance.appIconLabelSpacing
        } else {
            labelX = edgeInsets + hWidth - appIcon.frame.width - Appearance.appIconLabelSpacing - labelWidth
        }
        assignIfDifferent(&label.frame.origin.x, labelX)
        assignIfDifferent(&label.frame.origin.y, edgeInsets + ((hHeight - TilesView.layoutCache.labelHeight) / 2).rounded())
        assignIfDifferent(&thumbnail.frame.origin, NSPoint(x: edgeInsets, y: edgeInsets + hHeight + Appearance.intraCellPadding))
        thumbnail.centerInSuperlayer(x: true)
        updateWindowlessAppIndicatorPosition()
        updateDockLabelIconPosition()
    }

    private func updateDockLabelIconPosition() {
        let iconSize = max(appIcon.frame.width, appIcon.frame.height)
        let offset = (iconSize * 0.05).rounded()
        let badgeTopRightX = appIcon.frame.maxX + offset
        let badgeTopRightY = appIcon.frame.minY - offset
        assignIfDifferent(&dockLabelIcon.frame.origin.x, badgeTopRightX - dockLabelIcon.frame.width)
        assignIfDifferent(&dockLabelIcon.frame.origin.y, badgeTopRightY)
    }

    private func updateWindowlessAppIndicatorPosition() {
        guard !windowlessAppIndicator.isHidden else { return }
        assignIfDifferent(&windowlessAppIndicator.frame.origin.x, windowlessIndicatorXPosition())
        assignIfDifferent(&windowlessAppIndicator.frame.origin.y, windowlessIndicatorYPosition())
        windowlessAppIndicator.needsDisplay = true
    }

    private func windowlessIndicatorXPosition() -> CGFloat {
        thumbnail.frame.origin.x + ((thumbnail.frame.width - windowlessAppIndicator.frame.width) / 2).rounded()
    }

    private func windowlessIndicatorYPosition() -> CGFloat {
        (thumbnail.frame.maxY - windowlessAppIndicator.frame.height + 10).rounded()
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

    static func makeThumbnailShadow(_ color: NSColor?) -> NSShadow? {
        guard let color else { return nil }
        let shadow = NSShadow()
        shadow.shadowColor = color.withAlphaComponent(0.4)
        shadow.shadowOffset = NSSize(width: 0.8, height: 2.2)
        shadow.shadowBlurRadius = 3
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
        let thumbnailHeightMax = TileView.maxThumbnailHeight()
            - Appearance.edgeInsetsSize * 2
            - Appearance.intraCellPadding
            - Appearance.iconSize
        let thumbnailWidthMax = TileView.maxThumbnailWidth()
            - Appearance.edgeInsetsSize * 2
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

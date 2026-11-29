import Cocoa

struct ShowHideRowInfo {
    var rowId: String!
    var uncheckedImage: String!
    var checkedImage: String!
    var subTitle: String?
    var leftViews = [NSView]()
    var rightViews = [NSView]()
}

class IllustratedImageThemeView: ClickHoverImageView {
    override var acceptsFirstResponder: Bool { false }
    static let padding = CGFloat(4)
    /// The settings artwork is drawn on a 320pt-wide canvas clipped to a 12pt corner.
    private static let artworkCornerRatio = CGFloat(12) / 320
    var theme: String!
    var imageName: String!
    var isFocused: Bool = false
    private var imageCornerRadius: CGFloat!

    static func artworkName(_ name: String) -> String {
        "settings-" + name.replacingOccurrences(of: "_light", with: "")
            .replacingOccurrences(of: "_dark", with: "").replacingOccurrences(of: "_", with: "-")
    }

    init(_ width: CGFloat) {
        let theme = "light"
        let imageName = IllustratedImageThemeView.getConcatenatedImageName(theme)
        let imageWidth = width - IllustratedImageThemeView.padding
        let imageCornerRadius = imageWidth * Self.artworkCornerRatio
        let imageView = LocalizedIllustrationView(Self.artworkName(imageName))
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer!.masksToBounds = true
        imageView.layer!.cornerRadius = imageCornerRadius
        super.init(infoCircle: imageView)
        self.theme = theme
        self.imageName = imageName
        self.imageCornerRadius = imageCornerRadius
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        let imageHeight = imageWidth / 1.6
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: imageWidth),
            imageView.heightAnchor.constraint(equalToConstant: imageHeight),
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: IllustratedImageThemeView.padding),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -IllustratedImageThemeView.padding),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: IllustratedImageThemeView.padding),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -IllustratedImageThemeView.padding),
        ])
        highlight(false)
        onClick = { [weak self] (event, view) in
            self?.highlight(false)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    private func setBorder() {
        layer?.cornerRadius = imageCornerRadius + IllustratedImageThemeView.padding
        layer?.borderColor = isFocused ? NSColor.systemAccentColor.cgColor : NSColor.lightGray.cgColor
        layer?.borderWidth = 3
    }

    private func setFocused(_ focused: Bool) {
        isFocused = focused
    }

    func highlight(_ highlighted: Bool, _ imageName: String = "") {
        if highlighted && imageName.isEmpty {
            return
        }
        setFocused(highlighted)
        setBorder()
        if highlighted {
            updateImage(imageName)
        } else {
            (infoCircle as! LocalizedIllustrationView).artwork = Self.artworkName(self.imageName)
        }
    }

    private func updateImage(_ imageName: String) {
        (infoCircle as! LocalizedIllustrationView).artwork = Self.artworkName(getStyleThemeImageName(imageName))
    }

    static func getConcatenatedImageName(_ theme: String, _ imageName: String = "") -> String {
        if imageName.isEmpty {
            // thumbnails_light
            return "thumbnails_" + theme
        }
        // thumbnails_show_status_icons_light
        return "thumbnails_" + imageName + "_" + theme
    }

    func getStyleThemeImageName(_ imageName: String = "") -> String {
        return IllustratedImageThemeView.getConcatenatedImageName(theme, imageName)
    }

    static func resetImage(_ illustratedImageView: IllustratedImageThemeView, _ event: NSEvent, _ view: NSView) {
        let locationInView = view.convert(event.locationInWindow, from: nil)
        if !view.bounds.contains(locationInView) {
            illustratedImageView.highlight(false)
        }
    }
}

class ShowHideIllustratedView {
    // Row labels exposed so `CustomizeStyleSheet.searchableStrings` can reference them without
    // duplicating `NSLocalizedString` calls. Each is the single source of truth for that row's
    // localized text; `setupItems` below uses these constants when building the rows.
    static let hideStatusIconsLabel = NSLocalizedString("Hide status icons", comment: "")
    static let hideStatusIconsSubtitle = NSLocalizedString("AltTab will show if the window is currently minimized or fullscreen with a status icon.", comment: "")
    static let hideSpaceNumberLabelsLabel = NSLocalizedString("Hide Space number labels", comment: "")
    static let hideColoredCirclesLabel = NSLocalizedString("Hide colored circles on mouse hover", comment: "")

    private var showHideRows = [ShowHideRowInfo]()
    var illustratedImageView: IllustratedImageThemeView!
    var table: TableGroupView!

    init(_ illustratedImageView: IllustratedImageThemeView) {
        self.illustratedImageView = illustratedImageView
        setupItems()
    }

    func makeView() -> TableGroupSetView {
        table = TableGroupView(width: CustomizeStyleSheet.width)
        for row in showHideRows {
            table.addRow(leftViews: row.leftViews, rightViews: row.rightViews, onClick: { [weak self] _, _ in
                self?.clickCheckbox(rowId: row.rowId)
                self?.updateImageView(rowId: row.rowId)
            }, onMouseEntered: { [weak self] _, _ in
                self?.updateImageView(rowId: row.rowId)
            })
        }
        table.onMouseExited = { [weak self] event, view in
            guard let self else { return }
            IllustratedImageThemeView.resetImage(self.illustratedImageView, event, view)
        }
        return TableGroupSetView(originalViews: [table], padding: 0)
    }

    private func setupItems() {
        var hideStatusIcons = ShowHideRowInfo()
        hideStatusIcons.rowId = "hideStatusIcons"
        hideStatusIcons.uncheckedImage = "show_status_icons"
        hideStatusIcons.checkedImage = "hide_status_icons"
        hideStatusIcons.leftViews = [TableGroupView.makeText(ShowHideIllustratedView.hideStatusIconsLabel)]
        hideStatusIcons.subTitle = ShowHideIllustratedView.hideStatusIconsSubtitle
        hideStatusIcons.rightViews.append(LabelAndControl.makeInfoButton(searchableTooltipTexts: [hideStatusIcons.subTitle!], onMouseEntered: { event, view in
            Popover.shared.show(event: event, positioningView: view, message: hideStatusIcons.subTitle!)
        }, onMouseExited: { event, view in
            Popover.shared.hide()
        }))
        hideStatusIcons.rightViews.append(LabelAndControl.makeSwitch(hideStatusIcons.rowId, extraAction: { sender in
            self.onCheckboxClicked(sender: sender, rowId: hideStatusIcons.rowId)
        }))
        showHideRows.append(hideStatusIcons)
        var hideSpaceNumberLabels = ShowHideRowInfo()
        hideSpaceNumberLabels.rowId = "hideSpaceNumberLabels"
        hideSpaceNumberLabels.uncheckedImage = "show_space_number_labels"
        hideSpaceNumberLabels.checkedImage = "hide_space_number_labels"
        hideSpaceNumberLabels.leftViews = [TableGroupView.makeText(ShowHideIllustratedView.hideSpaceNumberLabelsLabel)]
        hideSpaceNumberLabels.rightViews.append(LabelAndControl.makeSwitch(hideSpaceNumberLabels.rowId, extraAction: { sender in
            self.onCheckboxClicked(sender: sender, rowId: hideSpaceNumberLabels.rowId)
        }))
        showHideRows.append(hideSpaceNumberLabels)
        var hideColoredCircles = ShowHideRowInfo()
        hideColoredCircles.rowId = "hideColoredCircles"
        hideColoredCircles.uncheckedImage = "show_colored_circles"
        hideColoredCircles.checkedImage = "hide_colored_circles"
        hideColoredCircles.leftViews = [TableGroupView.makeText(ShowHideIllustratedView.hideColoredCirclesLabel)]
        hideColoredCircles.rightViews.append(LabelAndControl.makeSwitch(hideColoredCircles.rowId, extraAction: { sender in
            self.onCheckboxClicked(sender: sender, rowId: hideColoredCircles.rowId)
        }))
        showHideRows.append(hideColoredCircles)
    }

    /// Handles the event when a checkbox is clicked.
    /// Updates the image view based on the state of the checkbox.
    ///
    /// - Parameters:
    ///   - sender: The checkbox button that was clicked.
    ///   - rowId: The identifier for the row associated with the checkbox.
    private func onCheckboxClicked(sender: NSControl, rowId: String) {
        if let sender = sender as? NSButton {
            let isChecked = sender.state == .on
            updateImageView(rowId: rowId, isChecked: isChecked)
        }
    }

    private func updateImageView(rowId: String, isChecked: Bool) {
        guard let row = showHideRows.first(where: { $0.rowId.elementsEqual(rowId) }) else { return }
        let imageName = isChecked ? row.checkedImage : row.uncheckedImage
        illustratedImageView.highlight(true, imageName!)
    }

    private func updateImageView(rowId: String) {
        guard let row = showHideRows.first(where: { $0.rowId.elementsEqual(rowId) }) else { return }
        row.rightViews.forEach { view in
            if let checkbox = view as? NSButton {
                let isChecked = checkbox.state == .on
                let imageName = isChecked ? row.checkedImage : row.uncheckedImage
                illustratedImageView.highlight(true, imageName!)
            }
        }
    }

    private func clickCheckbox(rowId: String) {
        let row = showHideRows.first {
            $0.rowId.elementsEqual(rowId)
        }
        row?.rightViews.forEach { view in
            if let checkbox = view as? NSButton {
                // Toggle the checkbox state
                checkbox.state = (checkbox.state == .on) ? .off : .on
            }
        }
    }
}

class Popover: NSPopover {
    static let shared = Popover()
    private var hidingInitiated = true
    private var searchQuery = ""
    private var searchMatchRanges: ((String, String) -> [Range<Int>])?
    private var currentMessage = ""
    private weak var currentMessageLabel: NSTextField?
    private var appearanceObservation: NSKeyValueObservation?

    override init() {
        super.init()
        delegate = self
        contentViewController = NSViewController()
        behavior = .semitransient
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    func hide() {
        performClose(nil)
    }

    func updateSearchContext(_ query: String, _ searchMatchRanges: @escaping (String, String) -> [Range<Int>]) {
        searchQuery = query
        self.searchMatchRanges = searchMatchRanges
        applySearchHighlightToCurrentMessage()
    }

    func show(event: NSEvent, positioningView: NSView, message: String, extraView: NSView? = nil) {
        if !hidingInitiated { return }
        hidingInitiated = false
        let view = NSView()
        let label = NSTextField(labelWithString: message)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.isEditable = false
        label.isSelectable = true
        label.font = NSFont.systemFont(ofSize: 12)
        let actualView: NSView = extraView == nil ? label : StackView([label, extraView!], .vertical)
        view.addSubview(actualView)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(lessThanOrEqualToConstant: 400),
            actualView.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            actualView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            actualView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            actualView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
        ])
        currentMessage = message
        currentMessageLabel = label
        applySearchHighlightToCurrentMessage()
        contentViewController?.view = view
        // Convert the mouse location to the positioning view's coordinate system
        let locationInWindow = event.locationInWindow
        let locationInPositioningView = positioningView.convert(locationInWindow, from: nil)
        let rect = CGRect(origin: locationInPositioningView, size: .zero)
        appearanceObservation = positioningView.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] view, _ in
            self?.appearance = view.effectiveAppearance
        }
        show(relativeTo: rect, of: positioningView, preferredEdge: .minX)
    }

    private func applySearchHighlightToCurrentMessage() {
        guard let label = currentMessageLabel else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: label.font ?? NSFont.systemFont(ofSize: 12),
            .foregroundColor: label.textColor ?? NSColor.labelColor
        ]
        let attributed = NSMutableAttributedString(string: currentMessage, attributes: attributes)
        guard let searchMatchRanges, !currentMessage.isEmpty else {
            label.attributedStringValue = attributed
            return
        }
        let ranges = searchMatchRanges(searchQuery, currentMessage)
        guard !ranges.isEmpty else {
            label.attributedStringValue = attributed
            return
        }
        SettingsSearchHighlight.applyInlineHighlight(to: attributed, ranges: ranges, in: currentMessage)
        label.attributedStringValue = attributed
    }
}

extension Popover: NSPopoverDelegate {
    func popoverWillClose(_ notification: Notification) {
        appearanceObservation = nil
        hidingInitiated = true
        currentMessage = ""
        currentMessageLabel = nil
    }
}

class AppearanceTab: NSObject {
    // Localized labels for the per-setting rows. Exposed so `ShortcutEditor.AppearancePane`
    // (the per-shortcut override pane) can reference the same string for each conceptual
    // setting instead of re-`NSLocalizedString`-ing them.
    static let labelSize = NSLocalizedString("Size", comment: "")
    static let labelTheme = NSLocalizedString("Theme", comment: "")
    static let labelShortcutStyle = NSLocalizedString("After keys are released", comment: "")
    static let sizes = AppearanceSizePreference.allCases
    static let shortcutStyles = ShortcutStylePreference.allCases

    static var customizeStyleButton: NSButton!
    static var animationsButton: NSButton!
    static var customizeStyleSheet: CustomizeStyleSheet!
    static var animationsSheet: AnimationsSheet!

    /// One icon button per overridable preference, parked at the trailing edge of each row (same
    /// position as the "unlink" icon in the per-shortcut Appearance section in `ControlsTab`).
    /// Hidden when no shortcut overrides the global. Tooltip on hover lists the overriding
    /// shortcut numbers; click navigates to the first one's Appearance pane in `ControlsTab`.
    private static var overrideInfoIcons = [String: NSButton]()

    static func initTab() -> NSView {
        customizeStyleButton = NSButton(title: NSLocalizedString("Customize more…", comment: ""), target: self, action: #selector(showCustomizeStyleSheet))
        animationsButton = NSButton(title: NSLocalizedString("Animations", comment: "") + "…", target: self, action: #selector(showAnimationsSheet))
        // Sheets are constructed lazily on first show — see `showCustomizeStyleSheet` /
        // `showAnimationsSheet`.
        return makeView()
    }

    static func cleanup() {
        // Don't call .close() — NSWindow's default `isReleasedWhenClosed = true` interacts
        // badly with our manual nil-out and causes double-release. ARC reclaims the sheet
        // when the static ref is nilled.
        customizeStyleButton = nil
        animationsButton = nil
        customizeStyleSheet = nil
        animationsSheet = nil
        overrideInfoIcons.removeAll()
    }

    private static func makeView() -> NSStackView {
        let appearanceView = makeAppearanceView()
        let multipleScreensView = makeMultipleScreensView()
        // `padding: 0` — `TableGroupSetView` adds 20pt of horizontal inset by default before its
        // inner content stack. The enclosing section (from `SettingsWindow.addSection`) already
        // provides the section's left margin via `contentHorizontalPadding`, so adding another
        // 20pt here pushes the TGV content to `container.leading + 20`, while the section title
        // sits at `container.leading + TableGroupView.padding(10)` — a 10pt visible misalignment
        // between the title and the row content below it.
        let view = TableGroupSetView(originalViews: [appearanceView, multipleScreensView, animationsButton], titleTableGroupSpacing: 15, padding: 0, bottomPadding: 0)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: view.fittingSize.width).isActive = true
        return view
    }

    private static func makeAppearanceView() -> NSView {
        let table = TableGroupView(width: SettingsWindow.contentWidth)
        table.addRow(leftText: AppearanceTab.labelSize,
            rightViews: [makeSegmentedRow("appearanceSize", sizes), makeOverrideIcon("appearanceSizeOverride")])
        table.addRow(leftText: AppearanceTab.labelTheme,
            rightViews: [makeSegmentedRow("appearanceTheme", AppearanceThemePreference.allCases), makeOverrideIcon("appearanceThemeOverride")])
        table.addRow(leftText: AppearanceTab.labelShortcutStyle,
            rightViews: [makeSegmentedRow("shortcutStyle", shortcutStyles), makeOverrideIcon("shortcutStyleOverride")])
        table.addRow(rightViews: customizeStyleButton)
        refreshAllOverrideInfoLabels()
        return table
    }

    private static func makeSegmentedRow(_ rawName: String, _ cases: [MacroPreference]) -> NSSegmentedControl {
        LabelAndControl.makeSegmentedControl(rawName, cases, segmentWidth: 105, extraAction: { _ in
            ControlsTab.syncOverrideControlsToGlobal()
            refreshAllOverrideInfoLabels()
        })
    }

    /// Build the override-indicator icon button parked at the trailing edge of each global row.
    /// Visible iff at least one shortcut overrides this global. Tooltip lists the overriding
    /// shortcut numbers; click navigates to the first overriding shortcut's Appearance pane in
    /// `ControlsTab`.
    private static func makeOverrideIcon(_ overrideBaseName: String) -> NSButton {
        // `arrow.triangle.branch` rotated 180° — reads as "this value has branches going
        // downward to other shortcuts". Visually distinct from the chain-link unlink button.
        let image = NSImage.fromSymbol(.arrowTriangleBranch, pointSize: 14, rotated180: true)
        let button = LabelAndControl.makeOverrideSymbolButton(image, target: self, action: #selector(overrideInfoClicked(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(overrideBaseName)
        overrideInfoIcons[overrideBaseName] = button
        return button
    }

    private static func refreshOverrideInfoIcon(_ overrideBaseName: String, _ globalKey: String) {
        guard let icon = overrideInfoIcons[overrideBaseName] else { return }
        let indices = Preferences.shortcutIndicesWithDifferentValue(overrideBaseName, globalKey: globalKey)
        if indices.isEmpty {
            icon.isHidden = true
            icon.toolTip = nil
        } else {
            let numbers = indices.map { String($0 + 1) }.joined(separator: ", ")
            icon.toolTip = NSLocalizedString("Overridden in Shortcut:", comment: "") + " " + numbers
            icon.tag = indices[0]
            icon.isHidden = false
        }
    }

    /// Refresh every override-indicator icon's visibility + tooltip. Wrapped in
    /// `preserveScrollPosition` since toggling icon visibility can change the row's measured
    /// width and otherwise nudge the user's scroll position. During the initial build the window
    /// singleton isn't assigned yet (`init` sets `SettingsWindow.shared` only after `setupView`
    /// returns), so we still run the refresh — just without scroll preservation, which isn't
    /// needed before the window is on-screen anyway.
    static func refreshAllOverrideInfoLabels() {
        let refresh = {
            for (overrideBaseName, globalKey) in Preferences.overrideToGlobalKey {
                refreshOverrideInfoIcon(overrideBaseName, globalKey)
            }
        }
        if let window = SettingsWindow.shared {
            window.preserveScrollPosition(during: refresh)
        } else {
            refresh()
        }
    }

    @objc static func overrideInfoClicked(_ sender: NSButton) {
        SettingsWindow.shared?.navigateToSection("controls")
        ControlsTab.selectShortcutAndShowAppearance(sender.tag)
    }

    private static func makeMultipleScreensView() -> NSView {
        let table = TableGroupView(title: NSLocalizedString("Multiple screens", comment: ""), width: SettingsWindow.contentWidth)
        _ = table.addRow(leftText: NSLocalizedString("Show on", comment: ""),
            rightViews: LabelAndControl.makeDropdown("showOnScreen", ShowOnScreenPreference.allCases))
        return table
    }

    @objc static func showCustomizeStyleSheet() {
        if customizeStyleSheet == nil { customizeStyleSheet = CustomizeStyleSheet() }
        SettingsWindow.shared.beginSheetWithSearchHighlight(customizeStyleSheet)
    }

    @objc static func showAnimationsSheet() {
        if animationsSheet == nil { animationsSheet = AnimationsSheet() }
        SettingsWindow.shared.beginSheetWithSearchHighlight(animationsSheet)
    }
}

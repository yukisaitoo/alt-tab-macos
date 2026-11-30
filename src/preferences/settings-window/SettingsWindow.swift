import Cocoa

private struct SettingsSectionDefinition {
    let id: String
    let title: String
    let symbol: Symbols
    let builder: () -> NSView
}

private final class SettingsSection {
    let id: String
    let title: String
    let icon: NSImage
    let container: NSView
    let anchor: NSView
    let interSectionSpacingConstraint: NSLayoutConstraint
    let bottomSpacingConstraint: NSLayoutConstraint
    let titleTopConstraint: NSLayoutConstraint

    init(_ id: String,
         _ title: String,
         _ icon: NSImage,
         _ container: NSView,
         _ anchor: NSView,
         _ interSectionSpacingConstraint: NSLayoutConstraint,
         _ bottomSpacingConstraint: NSLayoutConstraint,
         _ titleTopConstraint: NSLayoutConstraint) {
        self.id = id
        self.title = title
        self.icon = icon
        self.container = container
        self.anchor = anchor
        self.interSectionSpacingConstraint = interSectionSpacingConstraint
        self.bottomSpacingConstraint = bottomSpacingConstraint
        self.titleTopConstraint = titleTopConstraint
    }
}

private final class SettingsSidebarCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier(rawValue: "SettingsSidebarCell")
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { refreshStyle() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    private func setupView() {
        iconView.imageScaling = .scaleProportionallyDown
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        addSubview(titleLabel)
        // Standard `NSTableCellView` layout for an `NSTableView.style = .sourceList` sidebar:
        // a small leading inset, an icon, a fixed gap, then the title label. AppKit handles the
        // selection highlight pill and the sidebar material/background.
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsWindow.sidebarItemContentInset),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -SettingsWindow.sidebarItemContentInset),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refreshStyle()
    }

    func configure(_ section: SettingsSection) {
        titleLabel.stringValue = section.title
        iconView.image = section.icon
        iconView.image?.isTemplate = true
        refreshStyle()
    }

    private func refreshStyle() {
        let selected = backgroundStyle == .emphasized
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.textColor = selected ? .white : .labelColor
        iconView.contentTintColor = selected ? .white : .secondaryLabelColor
    }
}

private final class SettingsFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class SidebarTableView: NSTableView {
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
}

class SettingsWindow: NSWindow {
    static let contentWidth = CGFloat(710)
    /// Horizontal margin inside each section between the section's container and the
    /// TableGroupView's rounded background, so the gray-bg blocks "float" inside the section
    /// rather than extend edge-to-edge. The window width includes 2× this on top of the regular
    /// `contentWidth`, so TGVs keep their natural width and gain a visible gutter on each side.
    static let sectionContentHorizontalMargin = CGFloat(15)
    static let sidebarWidth = max(175, makeQuitButton().intrinsicContentSize.width.rounded(.up) + 2 * sidebarHorizontalPadding)
    /// Outer left pad between the splitview divider and the TableGroupView background. Kept
    /// symmetric with `contentTrailingPadding` so the visible TGV "shoulders" match on both sides.
    private static let contentHorizontalPadding = CGFloat(5)
    /// Trailing pad between the TableGroupView and the window edge. The visible gap from the
    /// right-most control to the window edge is `contentTrailingPadding + TableGroupView.padding`
    /// (= 5 + 10 = 15pt), since `TableGroupView` adds ~10pt of internal padding on the right of
    /// each row's content.
    private static let contentTrailingPadding = CGFloat(5)
    private static let contentTopPadding = CGFloat(0)
    private static let topSectionTitlePadding = CGFloat(20)
    private static let contentBottomPadding = CGFloat(20)
    static let sectionTitleSpacing = CGFloat(10)
    private static let sectionInterSectionSpacing = CGFloat(15)
    private static let sectionBottomSpacing = CGFloat(30) - sectionInterSectionSpacing
    private static let sectionScrollTopPadding = CGFloat(20)
    private static let sectionSelectionTriggerRatioWhenScrollingDown = CGFloat(0.4)
    private static let sectionSelectionTriggerRatioWhenScrollingUp = CGFloat(0.6)
    private static let sectionSelectionDirectionDeltaThreshold = CGFloat(0.25)
    private static let minWindowHeight = CGFloat(400)
    private static let defaultWindowHeight = CGFloat(600)
    private static let sidebarTopInset = CGFloat(40)
    private static let logoIconSize = NSSize(width: 48, height: 48)
    static let sidebarHorizontalPadding = CGFloat(10)
    /// Padding inside the row's cell view between the cell's leading edge and the icon.
    /// `NSTableView.style = .sourceList` already inserts the cell content into its rounded
    /// highlight pill, so we only add a small visual breathing-room here.
    static let sidebarItemContentInset = CGFloat(4)
    static var shared: SettingsWindow!

    override var canBecomeKey: Bool { SecondaryWindows.canBecomeKey }

    private let splitViewController = NSSplitViewController()
    private let sidebarContainer = NSView()
    private let contentContainer = NSView()
    private let sidebarScrollView = NSScrollView()
    private let sidebarTableView = SidebarTableView()
    private let rightScrollView = NSScrollView()
    private let sectionsDocumentView = SettingsFlippedView(frame: .zero)
    private let sectionsStack = NSStackView()
    private let quitButton = SettingsWindow.makeQuitButton()
    private var sections = [SettingsSection]()
    private var selectedSectionId: String?
    private var sectionsStackBottomConstraint: NSLayoutConstraint!
    private var liveResizeOriginX: CGFloat?
    private var sectionSelectionTriggerRatio = SettingsWindow.sectionSelectionTriggerRatioWhenScrollingDown
    private var lastContentScrollY: CGFloat?
    private var isProgrammaticScrollInProgress = false

    convenience init() {
        // Leading pad is the title-to-divider gap; trailing pad is the card-outer-edge-to-window
        // gap. They're intentionally asymmetric because `TableGroupView`'s ~10pt internal padding
        // already adds a visual gap on the right — so the visible content sits roughly the same
        // distance from the window edge as the title sits from the divider.
        // Window width = sidebar + content + outer paddings + section's horizontal margins on
        // both sides. The section margins give TableGroupViews (gray-bg blocks) a visible gutter
        // on each side; without that extra width, narrower content (e.g. a TGV using
        // `contentWidth`) would leave dead space relative to wider content (e.g. the Controls
        // tab's sidebar+editor layout, which already consumes the full `contentWidth`).
        let windowWidth = Self.sidebarWidth + Self.contentWidth + Self.contentHorizontalPadding + Self.contentTrailingPadding + 2 * Self.sectionContentHorizontalMargin
        self.init(contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: Self.defaultWindowHeight),
                  styleMask: [.titled, .miniaturizable, .closable, .resizable, .fullSizeContentView],
                  backing: .buffered, defer: false)
        minSize = NSSize(width: windowWidth, height: Self.minWindowHeight)
        maxSize = NSSize(width: windowWidth, height: CGFloat.greatestFiniteMagnitude)
        setupWindow()
        setupView()
        // setFrameAutosaveNameSafely applies the persisted frame (dropping a corrupt one that would
        // otherwise abort the app) and returns whether a VALID saved frame existed — false on first
        // launch OR when the saved frame was corrupt, both of which should fall through to the default.
        let hasSavedFrame = setFrameAutosaveNameSafely("SettingsWindow")
        if !hasSavedFrame {
            // No saved frame → enforce the default size and center on the active screen. AppKit's
            // `init(contentRect:)` isn't load-bearing here because the unified toolbar can shift
            // the effective frame; setting `contentSize` explicitly is the safe path.
            setContentSize(NSSize(width: windowWidth, height: Self.defaultWindowHeight))
            center()
        }
        Self.shared = self
    }

    private func setupWindow() {
        delegate = self
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.showsBaselineSeparator = false
        self.toolbar = toolbar
        toolbarStyle = .unified
        titlebarSeparatorStyle = .none
    }

    private func setupView() {
        setupSplitView()
        setupSidebar()
        setupContentPane()
        sectionDefinitions().forEach { addSection($0) }
        updateSectionsSpacing()
        sidebarTableView.reloadData()
        if let first = sections.first { selectSection(first, scroll: false) }
    }

    private func setupSplitView() {
        let sidebarVC = NSViewController()
        sidebarVC.view = sidebarContainer
        let contentVC = NSViewController()
        contentVC.view = contentContainer
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = Self.sidebarWidth
        sidebarItem.maximumThickness = Self.sidebarWidth
        let contentItem = NSSplitViewItem(viewController: contentVC)
        splitViewController.splitViewItems = [sidebarItem, contentItem]
        splitViewController.splitView.dividerStyle = .thin
        contentViewController = splitViewController
    }

    private func setupSidebar() {
        let logo = setupLogo(sidebarContainer)
        setupQuitButton(sidebarContainer)
        setupSidebarTable(sidebarContainer, below: logo)
    }

    private func setupContentPane() {
        rightScrollView.drawsBackground = false
        rightScrollView.hasVerticalScroller = true
        rightScrollView.hasHorizontalScroller = false
        rightScrollView.scrollerStyle = .overlay
        rightScrollView.automaticallyAdjustsContentInsets = false
        rightScrollView.contentInsets = NSEdgeInsetsZero
        rightScrollView.scrollerInsets = NSEdgeInsetsZero
        rightScrollView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(rightScrollView)
        sectionsDocumentView.translatesAutoresizingMaskIntoConstraints = false
        rightScrollView.documentView = sectionsDocumentView
        sectionsStack.orientation = .vertical
        sectionsStack.spacing = 0
        sectionsStack.alignment = .leading
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false
        sectionsDocumentView.addSubview(sectionsStack)
        installContentScrollObserver()
        // macOS positions the window controls (traffic lights) by the *system* language via
        // `windowTitlebarLayoutDirection`; our content mirrors by the *app* language. When they
        // disagree (e.g. an RTL app on an LTR system), the content pane lands on the traffic-light
        // side. Apple's docs say to consult `windowTitlebarLayoutDirection` when using
        // `titlebarAppearsTransparent` with controls under the title bar — so in that case inset the
        // content's top enough to clear the traffic lights. We reuse the sidebar's top inset so the
        // two panes line up; the lights then float over empty space, like over the sidebar (#5792).
        let contentPaneIsOnTrafficLightSide = App.shared.userInterfaceLayoutDirection != windowTitlebarLayoutDirection
        let rightScrollViewTopInset = contentPaneIsOnTrafficLightSide ? Self.sidebarTopInset : 0
        let rightScrollViewTop = rightScrollView.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: rightScrollViewTopInset)
        NSLayoutConstraint.activate([
            rightScrollView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            rightScrollView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            rightScrollViewTop,
            rightScrollView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            sectionsStack.topAnchor.constraint(equalTo: sectionsDocumentView.topAnchor, constant: Self.contentTopPadding),
            sectionsStack.leadingAnchor.constraint(equalTo: sectionsDocumentView.leadingAnchor, constant: Self.contentHorizontalPadding),
            sectionsStack.trailingAnchor.constraint(equalTo: sectionsDocumentView.trailingAnchor, constant: -Self.contentTrailingPadding),
            sectionsDocumentView.widthAnchor.constraint(equalTo: rightScrollView.contentView.widthAnchor),
        ])
        sectionsStackBottomConstraint = sectionsStack.bottomAnchor.constraint(equalTo: sectionsDocumentView.bottomAnchor, constant: -Self.contentBottomPadding)
        sectionsStackBottomConstraint.isActive = true
    }

    private func installContentScrollObserver() {
        rightScrollView.contentView.postsBoundsChangedNotifications = true
        lastContentScrollY = rightScrollView.contentView.bounds.minY
        NotificationCenter.default.addObserver(self, selector: #selector(contentViewBoundsDidChange), name: NSView.boundsDidChangeNotification, object: rightScrollView.contentView)
    }

    /// The app icon and name atop the sidebar, so the window reads as AltTab's at a glance.
    private func setupLogo(_ parent: NSView) -> NSView {
        let icon = NSImageView(image: NSImage(cgImage: App.appIcon, size: Self.logoIconSize))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.fit(Self.logoIconSize.width, Self.logoIconSize.height)
        let name = NSTextField(labelWithString: App.name)
        name.font = .systemFont(ofSize: 15, weight: .semibold)
        let logo = NSStackView(views: [icon, name])
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.spacing = 8
        logo.alignment = .centerY
        parent.addSubview(logo)
        NSLayoutConstraint.activate([
            logo.topAnchor.constraint(equalTo: parent.topAnchor, constant: Self.sidebarTopInset),
            logo.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: Self.sidebarHorizontalPadding + 2),
        ])
        return logo
    }

    private func setupSidebarTable(_ parent: NSView, below logo: NSView) {
        sidebarScrollView.drawsBackground = false
        sidebarScrollView.hasVerticalScroller = true
        sidebarScrollView.hasHorizontalScroller = false
        sidebarScrollView.scrollerStyle = .overlay
        sidebarTableView.headerView = nil
        sidebarTableView.intercellSpacing = NSSize(width: 0, height: 2)
        sidebarTableView.rowHeight = 30
        sidebarTableView.backgroundColor = .clear
        sidebarTableView.focusRingType = .none
        sidebarTableView.usesAlternatingRowBackgroundColors = false
        sidebarTableView.style = .sourceList
        sidebarTableView.delegate = self
        sidebarTableView.dataSource = self
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(rawValue: "SettingsSidebarColumn"))
        column.resizingMask = .autoresizingMask
        sidebarTableView.addTableColumn(column)
        sidebarScrollView.documentView = sidebarTableView
        sidebarScrollView.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(sidebarScrollView)
        NSLayoutConstraint.activate([
            sidebarScrollView.topAnchor.constraint(equalTo: logo.bottomAnchor, constant: 24),
            // Flush to the sidebar edges: the `.sourceList` style already insets the row highlight
            // pill by ~10pt, so insetting the scroll view would push the highlight too far in.
            sidebarScrollView.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            sidebarScrollView.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            sidebarScrollView.bottomAnchor.constraint(equalTo: quitButton.topAnchor, constant: -20),
        ])
    }

    private func setupQuitButton(_ parent: NSView) {
        quitButton.toolTip = quitButton.title
        quitButton.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(quitButton)
        NSLayoutConstraint.activate([
            quitButton.centerXAnchor.constraint(equalTo: parent.centerXAnchor),
            quitButton.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -10),
            quitButton.widthAnchor.constraint(lessThanOrEqualTo: parent.widthAnchor, constant: -Self.sidebarHorizontalPadding * 2),
        ])
    }

    private static func makeQuitButton() -> NSButton {
        let button = NSButton(title: String(format: NSLocalizedString("Quit %@", comment: "%@ is AltTab"), App.name), target: nil, action: #selector(NSApplication.terminate(_:)))
        button.bezelStyle = .rounded
        button.attributedTitle = NSAttributedString(string: button.title, attributes: [
            .foregroundColor: NSColor.systemRed,
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
        ])
        return button
    }

    private func sectionDefinitions() -> [SettingsSectionDefinition] {
        [
            SettingsSectionDefinition(id: "appearance", title: NSLocalizedString("Appearance", comment: ""), symbol: .paintpalette, builder: AppearanceTab.initTab),
            SettingsSectionDefinition(id: "controls", title: NSLocalizedString("Controls", comment: ""), symbol: .command, builder: ControlsTab.initTab),
            SettingsSectionDefinition(id: "general", title: NSLocalizedString("General", comment: ""), symbol: .gearshape, builder: GeneralTab.initTab),
            SettingsSectionDefinition(id: "exceptions", title: NSLocalizedString("Exceptions", comment: ""), symbol: .handRaised, builder: ExceptionsTab.initTab),
        ]
    }

    private func sidebarImage(_ definition: SettingsSectionDefinition) -> NSImage {
        return NSImage.fromSymbol(definition.symbol, pointSize: 18)
    }

    private func addSection(_ definition: SettingsSectionDefinition) {
        let sectionTitle = TableGroupView.makeText(definition.title, bold: true)
        sectionTitle.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        sectionTitle.lineBreakMode = .byWordWrapping
        sectionTitle.maximumNumberOfLines = 0
        // `makeText` hardcodes `.left`, which parks this full-width title under the LTR traffic
        // lights when the app is RTL but the system stays LTR (#5792). Follow the app direction.
        sectionTitle.alignment = App.shared.userInterfaceLayoutDirection == .rightToLeft ? .right : .left
        let sectionView = definition.builder()
        let container = NSView()
        let spacer = NSView()
        container.addSubview(sectionTitle)
        container.addSubview(sectionView)
        container.addSubview(spacer)
        sectionTitle.translatesAutoresizingMaskIntoConstraints = false
        sectionView.translatesAutoresizingMaskIntoConstraints = false
        spacer.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        let titleTopConstraint = sectionTitle.topAnchor.constraint(equalTo: container.topAnchor)
        let interSectionSpacingConstraint = spacer.topAnchor.constraint(equalTo: sectionView.bottomAnchor, constant: Self.sectionInterSectionSpacing)
        let spacerHeightConstraint = spacer.heightAnchor.constraint(equalToConstant: Self.sectionBottomSpacing)
        NSLayoutConstraint.activate([
            titleTopConstraint,
            // Section title sits at the section content's left margin + the TableGroupView's
            // internal padding — i.e., the same x as the row content text inside the TGV below
            // it. The TGV itself is inset by `sectionContentHorizontalMargin`; the title needs
            // to also account for the TGV's internal `TableGroupView.padding` so they line up.
            sectionTitle.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.sectionContentHorizontalMargin + TableGroupView.padding),
            sectionTitle.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            sectionView.topAnchor.constraint(equalTo: sectionTitle.bottomAnchor, constant: Self.sectionTitleSpacing),
            // 15pt horizontal margin between the section's left/right and the TGV's rounded
            // background, so the gray-bg block floats inside the section instead of touching
            // the splitview divider / window edge.
            sectionView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.sectionContentHorizontalMargin),
            sectionView.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -Self.sectionContentHorizontalMargin),
            interSectionSpacingConstraint,
            spacer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            spacer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            spacer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            spacerHeightConstraint,
        ])
        sectionsStack.addArrangedSubview(container)
        container.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
        let section = SettingsSection(definition.id,
                                      definition.title,
                                      sidebarImage(definition),
                                      container,
                                      sectionTitle,
                                      interSectionSpacingConstraint,
                                      spacerHeightConstraint,
                                      titleTopConstraint)
        sections.append(section)
    }

    private func updateSectionsSpacing() {
        sections.enumerated().forEach { index, section in
            let isFirst = index == 0
            let isLast = index == sections.count - 1
            section.titleTopConstraint.constant = isFirst ? Self.topSectionTitlePadding : 0
            section.interSectionSpacingConstraint.constant = isLast ? 0 : Self.sectionInterSectionSpacing
            section.bottomSpacingConstraint.constant = isLast ? 0 : Self.sectionBottomSpacing
        }
    }

    // periphery:ignore:parameters notification - NotificationCenter selector signature
    @objc private func contentViewBoundsDidChange(_ notification: Notification) {
        let currentY = rightScrollView.contentView.bounds.minY
        if isProgrammaticScrollInProgress {
            lastContentScrollY = currentY
            return
        }
        updateSectionSelectionTriggerRatio(currentY)
        guard let section = sectionAtCurrentScrollPosition(sectionSelectionTriggerRatio) else { return }
        guard selectedSectionId != section.id else { return }
        selectSection(section, scroll: false)
    }

    private func updateSectionSelectionTriggerRatio(_ currentY: CGFloat) {
        defer { lastContentScrollY = currentY }
        guard let lastContentScrollY else { return }
        let deltaY = currentY - lastContentScrollY
        if deltaY > Self.sectionSelectionDirectionDeltaThreshold {
            sectionSelectionTriggerRatio = Self.sectionSelectionTriggerRatioWhenScrollingDown
            return
        }
        if deltaY < -Self.sectionSelectionDirectionDeltaThreshold {
            sectionSelectionTriggerRatio = Self.sectionSelectionTriggerRatioWhenScrollingUp
        }
    }

    private func sectionAtCurrentScrollPosition(_ triggerRatio: CGFloat) -> SettingsSection? {
        guard !sections.isEmpty else { return nil }
        let visibleBounds = rightScrollView.contentView.bounds
        let sectionTopY = visibleBounds.minY + visibleBounds.height * triggerRatio
        return sections.last {
            $0.anchor.convert($0.anchor.bounds, to: sectionsDocumentView).minY <= sectionTopY
        } ?? sections[0]
    }

    func navigateToSection(_ sectionId: String) {
        guard let section = sections.first(where: { $0.id == sectionId }) else { return }
        selectSection(section, scroll: true)
    }

    /// Run `changes` while preserving the user's scroll position. If the change in document height
    /// pushes the scroll origin, we compensate so the visible region stays put. Used by
    /// `AppearanceTab.refreshAllOverrideInfoLabels` when toggling override-info rows so the user's
    /// view doesn't jump.
    func preserveScrollPosition(during changes: () -> Void) {
        sectionsDocumentView.layoutSubtreeIfNeeded()
        let oldHeight = sectionsDocumentView.frame.height
        let oldY = rightScrollView.contentView.bounds.origin.y
        changes()
        sectionsDocumentView.layoutSubtreeIfNeeded()
        let delta = sectionsDocumentView.frame.height - oldHeight
        if oldY > 0 && delta != 0 {
            rightScrollView.contentView.scroll(to: NSPoint(x: 0, y: max(oldY + delta, 0)))
            rightScrollView.reflectScrolledClipView(rightScrollView.contentView)
        }
    }

    private func selectSection(_ section: SettingsSection, scroll: Bool, selectInSidebar: Bool = true) {
        selectedSectionId = section.id
        if selectInSidebar, let row = sections.firstIndex(where: { $0.id == section.id }), sidebarTableView.selectedRow != row {
            sidebarTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        guard scroll else { return }
        scrollToSection(section)
    }

    private func scrollToSection(_ section: SettingsSection) {
        guard isVisible else { return }
        sectionsDocumentView.layoutSubtreeIfNeeded()
        let anchorFrame = section.anchor.convert(section.anchor.bounds, to: sectionsDocumentView)
        let targetY = max(anchorFrame.minY - Self.sectionScrollTopPadding, 0)
        isProgrammaticScrollInProgress = true
        defer { isProgrammaticScrollInProgress = false }
        rightScrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        rightScrollView.reflectScrolledClipView(rightScrollView.contentView)
        lastContentScrollY = targetY
    }

    override func close() {
        hideAppIfLastWindowIsClosed()
        super.close()
    }

}

extension SettingsWindow: NSWindowDelegate {
    func windowWillStartLiveResize(_ notification: Notification) {
        liveResizeOriginX = frame.origin.x
    }

    func windowDidResize(_ notification: Notification) {
        guard inLiveResize, let liveResizeOriginX else { return }
        guard abs(frame.origin.x - liveResizeOriginX) > 0 else { return }
        setFrameOrigin(NSPoint(x: liveResizeOriginX, y: frame.origin.y))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        liveResizeOriginX = nil
    }

    func windowWillClose(_ notification: Notification) {
        // Defer to the next runloop tick: tearing down view trees, removing observers,
        // and dropping the last strong ref to `self` while AppKit is still inside its own
        // close machinery causes objc_release crashes on re-entry.
        DispatchQueue.main.async { [weak self] in
            guard let self, SettingsWindow.shared === self else { return }
            AppearanceTab.cleanup()
            ControlsTab.cleanup()
            GeneralTab.cleanup()
            ExceptionsTab.cleanup()
            SettingsWindow.shared = nil
        }
    }
}

extension SettingsWindow: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        30
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let section = sections[row]
        let cell = tableView.makeView(withIdentifier: SettingsSidebarCellView.identifier, owner: self) as? SettingsSidebarCellView ?? {
            let view = SettingsSidebarCellView()
            view.identifier = SettingsSidebarCellView.identifier
            return view
        }()
        cell.configure(section)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebarTableView.selectedRow
        guard row >= 0, row < sections.count else { return }
        let section = sections[row]
        if selectedSectionId == section.id { return }
        selectSection(section, scroll: true, selectInSidebar: false)
    }
}

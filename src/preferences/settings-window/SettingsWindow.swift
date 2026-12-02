import Cocoa

private struct SettingsSectionDefinition {
    let id: String
    let title: String
    let symbolName: String
    let color: NSColor
    let builder: () -> NSView
}

private final class SettingsSection {
    let id: String
    let title: String
    let icon: NSImage
    /// The page shown in the content pane while this section is selected.
    let page: NSView

    init(_ id: String, _ title: String, _ icon: NSImage, _ page: NSView) {
        self.id = id
        self.title = title
        self.icon = icon
        self.page = page
    }
}

/// A standard source-list cell: AppKit styles the title for the selection through `textField`; the icon is a
/// coloured badge that stays as drawn.
private final class SettingsSidebarCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier(rawValue: "SettingsSidebarCell")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView()
        let title = NSTextField(labelWithString: "")
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingTail
        [icon, title].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        imageView = icon
        textField = title
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsWindow.sidebarItemContentInset),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: SettingsWindow.sidebarIconSize),
            icon.heightAnchor.constraint(equalToConstant: SettingsWindow.sidebarIconSize),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -SettingsWindow.sidebarItemContentInset),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    func configure(_ section: SettingsSection) {
        textField?.stringValue = section.title
        imageView?.image = section.icon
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

/// Laid out like System Settings: a sidebar of sections, one page per section, the section's name as the window
/// title in the toolbar (see `SettingsWindowSpecs.md`).
class SettingsWindow: NSWindow {
    static let contentWidth = CGFloat(600)
    /// Gutter between a page's edges and its grouped tables.
    static let sectionContentHorizontalMargin = CGFloat(20)
    static let sidebarWidth = max(185, makeQuitButton().intrinsicContentSize.width.rounded(.up) + 2 * sidebarHorizontalPadding)
    private static let pageTopPadding = CGFloat(0)
    private static let pageBottomPadding = CGFloat(20)
    private static let minWindowHeight = CGFloat(400)
    private static let defaultWindowHeight = CGFloat(600)
    private static let logoIconSize = NSSize(width: 32, height: 32)
    static let sidebarHorizontalPadding = CGFloat(10)
    static let sidebarIconSize = CGFloat(20)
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
    private let quitButton = SettingsWindow.makeQuitButton()
    private var sections = [SettingsSection]()
    private var selectedSectionId: String?
    private var liveResizeOriginX: CGFloat?

    convenience init() {
        let windowWidth = Self.sidebarWidth + Self.contentWidth + 2 * Self.sectionContentHorizontalMargin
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
        // pages are swapped in and out, so Tab must follow whichever one is shown
        autorecalculatesKeyViewLoop = true
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = self
        self.toolbar = toolbar
        toolbarStyle = .unified
    }

    private func setupView() {
        setupSplitView()
        setupSidebar()
        setupContentPane()
        sectionDefinitions().forEach { addSection($0) }
        sidebarTableView.reloadData()
        if let first = sections.first { selectSection(first) }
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

    /// Automatic insets keep a page clear of the toolbar while it scrolls under it.
    private func setupContentPane() {
        rightScrollView.drawsBackground = false
        rightScrollView.hasVerticalScroller = true
        rightScrollView.hasHorizontalScroller = false
        rightScrollView.scrollerStyle = .overlay
        rightScrollView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(rightScrollView)
        NSLayoutConstraint.activate([
            rightScrollView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            rightScrollView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            rightScrollView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            rightScrollView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    /// The app's icon, name and version atop the sidebar, like the account row atop System Settings.
    private func setupLogo(_ parent: NSView) -> NSView {
        let icon = NSImageView(image: NSImage(cgImage: App.appIcon, size: Self.logoIconSize))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.fit(Self.logoIconSize.width, Self.logoIconSize.height)
        let text = NSMutableAttributedString(string: App.name + "\n", attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), .foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: App.version, attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor]))
        let label = NSTextField(labelWithAttributedString: text)
        let logo = NSStackView(views: [icon, label])
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.spacing = 8
        logo.alignment = .centerY
        parent.addSubview(logo)
        NSLayoutConstraint.activate([
            logo.topAnchor.constraint(equalTo: parent.safeAreaLayoutGuide.topAnchor, constant: 8),
            logo.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: Self.sidebarHorizontalPadding + Self.sidebarItemContentInset),
            logo.trailingAnchor.constraint(lessThanOrEqualTo: parent.trailingAnchor, constant: -Self.sidebarHorizontalPadding),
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
        sidebarTableView.rowHeight = 28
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
            sidebarScrollView.topAnchor.constraint(equalTo: logo.bottomAnchor, constant: 14),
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
            SettingsSectionDefinition(id: "appearance", title: NSLocalizedString("Appearance", comment: ""), symbolName: "paintpalette.fill", color: .systemBlue, builder: AppearanceTab.initTab),
            SettingsSectionDefinition(id: "controls", title: NSLocalizedString("Controls", comment: ""), symbolName: "command", color: .systemGray, builder: ControlsTab.initTab),
            SettingsSectionDefinition(id: "general", title: NSLocalizedString("General", comment: ""), symbolName: "gearshape.fill", color: .systemGray, builder: GeneralTab.initTab),
            SettingsSectionDefinition(id: "exceptions", title: NSLocalizedString("Exceptions", comment: ""), symbolName: "hand.raised.fill", color: .systemOrange, builder: ExceptionsTab.initTab),
        ]
    }

    /// A white symbol on a coloured rounded square, like System Settings' sidebar.
    private static func sidebarIcon(_ symbolName: String, _ color: NSColor) -> NSImage {
        let size = NSSize(width: sidebarIconSize, height: sidebarIconSize)
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        return NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            guard let symbol else { return true }
            let origin = NSPoint(x: ((rect.width - symbol.size.width) / 2).rounded(), y: ((rect.height - symbol.size.height) / 2).rounded())
            symbol.draw(in: NSRect(origin: origin, size: symbol.size))
            return true
        }
    }

    private func addSection(_ definition: SettingsSectionDefinition) {
        let content = definition.builder()
        let page = SettingsFlippedView()
        page.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: page.topAnchor, constant: Self.pageTopPadding),
            content.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: Self.sectionContentHorizontalMargin),
            content.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -Self.sectionContentHorizontalMargin),
            content.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -Self.pageBottomPadding),
        ])
        sections.append(SettingsSection(definition.id, definition.title, Self.sidebarIcon(definition.symbolName, definition.color), page))
    }

    func navigateToSection(_ sectionId: String) {
        guard let section = sections.first(where: { $0.id == sectionId }) else { return }
        selectSection(section)
    }

    private func selectSection(_ section: SettingsSection, selectInSidebar: Bool = true) {
        selectedSectionId = section.id
        if selectInSidebar, let row = sections.firstIndex(where: { $0.id == section.id }), sidebarTableView.selectedRow != row {
            sidebarTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        title = section.title
        showPage(section.page)
    }

    /// The top of a page sits below the toolbar, at minus the clip view's top inset.
    private func showPage(_ page: NSView) {
        guard rightScrollView.documentView !== page else { return }
        rightScrollView.documentView = page
        page.widthAnchor.constraint(equalTo: rightScrollView.contentView.widthAnchor).isActive = true
        page.layoutSubtreeIfNeeded()
        rightScrollView.contentView.scroll(to: NSPoint(x: 0, y: -rightScrollView.contentView.contentInsets.top))
        rightScrollView.reflectScrolledClipView(rightScrollView.contentView)
    }

    override func close() {
        hideAppIfLastWindowIsClosed()
        super.close()
    }
}

/// Only the separator that keeps the title over the content pane, beside the sidebar.
extension SettingsWindow: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { nil }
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
        selectSection(section, selectInSidebar: false)
    }
}

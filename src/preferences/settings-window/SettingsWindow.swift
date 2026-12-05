import Cocoa

private struct SettingsSectionDefinition {
    let id: String
    let title: String
    let symbolName: String
    let color: NSColor
    let builder: () -> NSView
}

private struct SettingsSection {
    let id: String
    let title: String
    let icon: NSImage
    /// The page shown in the content pane while this section is selected.
    let page: NSView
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

/// Laid out like System Settings: a sidebar of sections and one page per section, headed by its name (see
/// `SettingsWindowSpecs.md`).
class SettingsWindow: NSWindow {
    static let contentWidth = CGFloat(600)
    /// Gutter between a page's edges and its grouped tables.
    static let sectionContentHorizontalMargin = CGFloat(20)
    private static let sidebarWidth = CGFloat(185)
    private static let pageTopPadding = CGFloat(8)
    private static let headingSpacing = CGFloat(10)
    private static let pageBottomPadding = CGFloat(20)
    private static let minWindowHeight = CGFloat(400)
    private static let defaultWindowHeight = CGFloat(600)
    private static let logoIconSize = NSSize(width: 32, height: 32)
    private static let sidebarHorizontalPadding = CGFloat(10)
    fileprivate static let sidebarIconSize = CGFloat(20)
    /// The sidebar cell's horizontal inset, before its icon and after its title. The `.sourceList` style already
    /// places the cell inside the row's highlight pill. The logo uses it too, so it lines up with the icons.
    fileprivate static let sidebarItemContentInset = CGFloat(4)
    static var shared: SettingsWindow!

    override var canBecomeKey: Bool { SecondaryWindows.canBecomeKey }

    private let splitViewController = NSSplitViewController()
    private let sidebarContainer = NSView()
    private let contentContainer = NSView()
    private let sidebarScrollView = NSScrollView()
    private let sidebarTableView = SidebarTableView()
    private let rightScrollView = NSScrollView()

    /// Settings keeps overlay scrollers: its pages are laid out at a fixed width, and a legacy scroller would squeeze
    /// them by its 17pt. AppKit restyles every scroll view when "Show scroll bars" changes, so `SystemScrollerStyleEvents`
    /// calls this again then.
    func forceOverlayScrollers() { [sidebarScrollView, rightScrollView].forEach { $0.scrollerStyle = .overlay } }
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
            // No saved frame → enforce the default size and center on the active screen.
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
        // No toolbar and no visible title: on macOS 26 a title shown in the toolbar highlights the toolbar's
        // backdrop under the pointer, like a button. Each page carries its own heading instead.
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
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
        setupSidebarTable(sidebarContainer, below: logo)
    }

    /// Automatic insets keep a page clear of the title bar (traffic lights) while it scrolls under it.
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
        // like System Settings: a click on blank space or a Cmd-click keeps the open section highlighted
        sidebarTableView.allowsEmptySelection = false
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
            // pill, so insetting the scroll view would push the highlight too far in.
            sidebarScrollView.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            sidebarScrollView.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            sidebarScrollView.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -10),
        ])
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
        let heading = NSTextField(labelWithString: definition.title)
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        page.translatesAutoresizingMaskIntoConstraints = false
        [heading, content].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview($0)
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: page.topAnchor, constant: Self.pageTopPadding),
            heading.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: Self.sectionContentHorizontalMargin + TableGroupView.padding),
            content.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: Self.headingSpacing),
            content.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: Self.sectionContentHorizontalMargin),
            content.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -Self.sectionContentHorizontalMargin),
            content.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -Self.pageBottomPadding),
        ])
        sections.append(SettingsSection(id: definition.id, title: definition.title, icon: Self.sidebarIcon(definition.symbolName, definition.color), page: page))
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

    /// The top of a page sits below the title bar, at minus the clip view's top inset.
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

extension SettingsWindow: NSWindowDelegate {
    func windowWillStartLiveResize(_ notification: Notification) {
        liveResizeOriginX = frame.origin.x
    }

    func windowDidResize(_ notification: Notification) {
        guard inLiveResize, let liveResizeOriginX else { return }
        guard frame.origin.x != liveResizeOriginX else { return }
        setFrameOrigin(NSPoint(x: liveResizeOriginX, y: frame.origin.y))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        liveResizeOriginX = nil
    }

    func windowWillClose(_ notification: Notification) {
        // Defer to the next runloop tick: tearing down view trees, removing observers,
        // and dropping the last strong ref to `self` while AppKit is still inside its own
        // close machinery causes objc_release crashes on re-entry. A Settings command queued behind the close
        // (Cmd-W then Cmd-,) can show this same window again before the block runs; it must then keep its state.
        DispatchQueue.main.async { [weak self] in
            guard let self, SettingsWindow.shared === self, !self.isVisible else { return }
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
        guard row >= 0 else { return }
        let section = sections[row]
        // `selectSection`'s own `selectRowIndexes` lands here too, and goes on to show the page itself
        if selectedSectionId == section.id { return }
        selectSection(section, selectInSidebar: false)
    }
}

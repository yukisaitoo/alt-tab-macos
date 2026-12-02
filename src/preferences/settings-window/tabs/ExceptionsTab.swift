import Cocoa
import UniformTypeIdentifiers

/// The Exceptions page: a standard table of apps beside the editor for the selected one. The table keeps one row
/// selected while there are rows; arrow keys and clicks move the selection natively.
class ExceptionsTab {
    private static let sidebarWidth = CGFloat(220)
    private static let rowHeight = CGFloat(38)
    private static let iconSize = CGFloat(24)
    private static let minContainerHeight = CGFloat(470)
    private static let sidebarHorizontalPadding = TableGroupView.padding
    private static let editorTopBottomPadding = TableGroupView.padding
    private static let editorHorizontalPadding = TableGroupView.padding
    private static var editorWidth: CGFloat { SettingsWindow.contentWidth - sidebarWidth - 1 }

    private static var items: [ExceptionEntry] = []
    private static var selectedIndex = -1
    private static var tableView: NSTableView?
    private static let tableController = ExceptionsTableController()
    /// Names and icons by bundle ID, resolved off the main thread once each, so redrawing a row never flashes
    /// the placeholder again.
    private static var displayInfo = [String: AppDisplayInfo]()
    private static var resolving = Set<String>()
    private static var editorView: ExceptionEditorView!
    private static var countButtons: NSSegmentedControl?

    static func initTab() -> NSView {
        items = Preferences.exceptions
        selectedIndex = items.isEmpty ? -1 : 0
        editorView = ExceptionEditorView()
        let view = makeContainer()
        refreshSidebarRows()
        refreshSelection()
        refreshCountButtons()
        return view
    }

    static func cleanup() {
        // re-resolved on the next open, so an app installed meanwhile gets its name and icon
        displayInfo.removeAll()
        items.removeAll()
        selectedIndex = -1
        tableView = nil
        editorView = nil
        countButtons = nil
    }

    private static func makeContainer() -> NSView {
        let container = makeSidebarEditorContainer(sidebar: makeSidebar(), editor: makeEditorPane(), minHeight: minContainerHeight)
        return TableGroupSetView(originalViews: [container], padding: 0, bottomPadding: 0)
    }

    private static func makeSidebar() -> NSView {
        let sidebar = NSView()
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.widthAnchor.constraint(equalToConstant: sidebarWidth).isActive = true
        let section = SidebarListContainer()
        let scrollView = makeTable()
        section.addSubview(scrollView)
        let buttons = makeAddRemoveButtons()
        sidebar.addSubviews([section, buttons])
        NSLayoutConstraint.activate([
            section.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: TableGroupView.padding),
            section.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: sidebarHorizontalPadding),
            section.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -sidebarHorizontalPadding),
            section.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -TableGroupView.padding),
            scrollView.topAnchor.constraint(equalTo: section.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: section.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: section.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: section.bottomAnchor),
            buttons.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: sidebarHorizontalPadding),
            buttons.trailingAnchor.constraint(lessThanOrEqualTo: sidebar.trailingAnchor, constant: -sidebarHorizontalPadding),
            buttons.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -TableGroupView.padding),
        ])
        return sidebar
    }

    private static func makeTable() -> NSScrollView {
        let table = NSTableView()
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.rowHeight = rowHeight
        table.focusRingType = .none
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("exception"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.dataSource = tableController
        table.delegate = tableController
        tableView = table
        let scrollView = PageScrollingListView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = table
        return scrollView
    }

    private static func makeEditorPane() -> NSView {
        let pane = NSView()
        pane.translatesAutoresizingMaskIntoConstraints = false
        pane.widthAnchor.constraint(equalToConstant: editorWidth).isActive = true
        pane.addSubview(editorView)
        NSLayoutConstraint.activate([
            editorView.topAnchor.constraint(equalTo: pane.topAnchor, constant: editorTopBottomPadding),
            // No leading padding: the card sits right after the separator. Visual gap from the
            // sidebar section comes from the sidebar's own trailing margin (TableGroupView.padding).
            editorView.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            editorView.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -editorHorizontalPadding),
            editorView.bottomAnchor.constraint(lessThanOrEqualTo: pane.bottomAnchor, constant: -editorTopBottomPadding),
        ])
        return pane
    }

    private static func makeAddRemoveButtons() -> NSView {
        let plus = NSImage.fromSymbol(.plus, pointSize: 11)
        let minus = NSImage.fromSymbol(.minus, pointSize: 11)
        let segments = NSSegmentedControl(images: [plus, minus], trackingMode: .momentary, target: self, action: #selector(countButtonClicked(_:)))
        segments.translatesAutoresizingMaskIntoConstraints = false
        segments.segmentStyle = .rounded
        segments.setWidth(28, forSegment: 0)
        segments.setWidth(28, forSegment: 1)
        countButtons = segments
        let row = NSStackView(views: [segments])
        row.orientation = .horizontal
        row.alignment = .leading
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    @objc private static func countButtonClicked(_ sender: NSSegmentedControl) {
        // the segmented control doesn't take focus, so end a field edit here or rebinding the editor drops it
        sender.window?.makeFirstResponder(nil)
        let segment = sender.selectedSegment
        sender.selectedSegment = -1
        if segment == 0 {
            showAddMenu(near: sender)
        } else if segment == 1 {
            removeSelected()
        }
    }

    private static func showAddMenu(near sender: NSSegmentedControl) {
        let menu = NSMenu()
        let runningAppsItem = NSMenuItem(title: NSLocalizedString("Add a running app", comment: ""), action: nil, keyEquivalent: "")
        runningAppsItem.submenu = buildRunningAppsSubmenu()
        menu.addItem(runningAppsItem)
        let diskItem = NSMenuItem(title: NSLocalizedString("Add an app from disk", comment: ""), action: #selector(addFromDisk(_:)), keyEquivalent: "")
        diskItem.target = self
        menu.addItem(diskItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    // periphery:ignore:parameters sender - NSMenuItem target/action signature
    @objc private static func addFromDisk(_ sender: NSMenuItem) {
        let dialog = NSOpenPanel()
        dialog.allowsMultipleSelection = false
        dialog.allowedContentTypes = [.application]
        dialog.canChooseDirectories = false
        dialog.beginSheetModal(for: SettingsWindow.shared) {
            if $0 == .OK, let url = dialog.url, let bundleId = Bundle(url: url)?.bundleIdentifier {
                addException(bundleId)
            }
        }
    }

    private static func buildRunningAppsSubmenu() -> NSMenu {
        let submenu = NSMenu()
        runningAppsForMenu().forEach { submenu.addItem(makeRunningAppItem($0.app, $0.bundleId)) }
        return submenu
    }

    private static func runningAppsForMenu() -> [(app: NSRunningApplication, bundleId: String)] {
        let existingIds = Set(items.map { $0.bundleIdentifier })
        var appsByBundleId = [String: NSRunningApplication]()
        runningAppCandidates().forEach {
            guard let bundleId = $0.bundleIdentifier, !existingIds.contains(bundleId), appsByBundleId[bundleId] == nil else { return }
            appsByBundleId[bundleId] = $0
        }
        return appsByBundleId.map { ($0.value, $0.key) }.sorted { appMenuTitle($0.app).localizedStandardCompare(appMenuTitle($1.app)) == .orderedAscending }
    }

    private static func runningAppCandidates() -> [NSRunningApplication] {
        Windows.list.map { $0.application.runningApplication } + NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    private static func makeRunningAppItem(_ app: NSRunningApplication, _ bundleId: String) -> NSMenuItem {
        let item = NSMenuItem(title: appMenuTitle(app), action: #selector(addRunningApp(_:)), keyEquivalent: "")
        if let path = app.bundleURL?.path {
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
        }
        item.representedObject = bundleId
        item.target = self
        return item
    }

    private static func appMenuTitle(_ app: NSRunningApplication) -> String {
        app.localizedName ?? app.bundleIdentifier ?? ""
    }

    @objc private static func addRunningApp(_ sender: NSMenuItem) {
        guard let bundleId = sender.representedObject as? String else { return }
        addException(bundleId)
    }

    private static func addException(_ bundleId: String) {
        if let existing = items.firstIndex(where: { $0.bundleIdentifier == bundleId }) {
            selectIndex(existing)
            return
        }
        items.append(ExceptionEntry(bundleIdentifier: bundleId, hide: .always, ignore: .none, windowTitleContains: nil))
        savePreferences()
        refreshSidebarRows()
        selectIndex(items.count - 1)
    }

    private static func removeSelected() {
        guard selectedIndex >= 0, selectedIndex < items.count else { return }
        items.remove(at: selectedIndex)
        savePreferences()
        selectedIndex = items.isEmpty ? -1 : min(selectedIndex, items.count - 1)
        refreshSidebarRows()
        refreshSelection()
        refreshCountButtons()
    }

    private static func savePreferences() {
        Preferences.set("exceptions", items)
    }

    private static func refreshSidebarRows() {
        tableView?.reloadData()
        syncTableSelection()
    }

    private static func selectIndex(_ index: Int) {
        guard index >= 0, index < items.count else { return }
        selectedIndex = index
        refreshSelection()
        refreshCountButtons()
        tableView?.scrollRowToVisible(index)
    }

    private static func syncTableSelection() {
        guard let tableView, selectedIndex != tableView.selectedRow else { return }
        if selectedIndex >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
    }

    private static func refreshSelection() {
        syncTableSelection()
        guard selectedIndex >= 0, selectedIndex < items.count else {
            editorView.clear()
            return
        }
        editorView.bind(to: items[selectedIndex]) { updated in
            guard selectedIndex >= 0, selectedIndex < items.count else { return }
            items[selectedIndex] = updated
            savePreferences()
            tableView?.reloadData(forRowIndexes: IndexSet(integer: selectedIndex), columnIndexes: IndexSet(integer: 0))
        }
    }

    private static func refreshCountButtons() {
        countButtons?.setEnabled(true, forSegment: 0)
        countButtons?.setEnabled(selectedIndex >= 0 && selectedIndex < items.count, forSegment: 1)
    }

    private static func summaryString(for entry: ExceptionEntry) -> String {
        var parts: [String] = []
        if entry.hide != .none {
            parts.append(NSLocalizedString("Hide", comment: ""))
        }
        if entry.ignore != .none {
            parts.append(NSLocalizedString("Ignore shortcuts", comment: ""))
        }
        return parts.joined(separator: " • ")
    }

    // MARK: - Table

    fileprivate static var rowCount: Int { items.count }

    fileprivate static func configure(_ cell: ExceptionCellView, row: Int) {
        let entry = items[row]
        let info = displayInfo[entry.bundleIdentifier]
        if info == nil { resolveDisplayInfo(entry.bundleIdentifier) }
        let summary = summaryString(for: entry)
        cell.update(name: info?.name ?? entry.bundleIdentifier, summary: summary, icon: info?.icon ?? AppDisplayInfo.genericIcon)
    }

    private static func resolveDisplayInfo(_ bundleId: String) {
        guard resolving.insert(bundleId).inserted else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let info = AppDisplayInfo.resolve(bundleId: bundleId)
            DispatchQueue.main.async {
                resolving.remove(bundleId)
                displayInfo[bundleId] = info
                let rows = IndexSet(items.indices.filter { items[$0].bundleIdentifier == bundleId })
                guard !rows.isEmpty else { return }
                tableView?.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: 0))
            }
        }
    }

    /// A click on empty space would deselect; the editor always shows one exception while there are any.
    fileprivate static func tableSelectionDidChange(_ row: Int) {
        guard row >= 0 else {
            syncTableSelection()
            return
        }
        guard row != selectedIndex else { return }
        selectIndex(row)
    }

    fileprivate static let cellIconSize = iconSize
}

/// A list short enough not to scroll hands the scroll wheel to the Settings page around it.
private final class PageScrollingListView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard let document = documentView, document.frame.height <= contentView.bounds.height else { return super.scrollWheel(with: event) }
        nextResponder?.scrollWheel(with: event)
    }
}

private final class ExceptionsTableController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private static let cellId = NSUserInterfaceItemIdentifier("ExceptionCell")

    func numberOfRows(in tableView: NSTableView) -> Int { ExceptionsTab.rowCount }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellId, owner: nil) as? ExceptionCellView ?? {
            let cell = ExceptionCellView()
            cell.identifier = Self.cellId
            return cell
        }()
        ExceptionsTab.configure(cell, row: row)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView = notification.object as? NSTableView else { return }
        ExceptionsTab.tableSelectionDidChange(tableView.selectedRow)
    }
}

/// The app's icon, then its name over a one-line summary. AppKit adjusts both labels' colours for the
/// selection through the cell's background style.
private final class ExceptionCellView: NSTableCellView {
    private let summary = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: "")
        title.lineBreakMode = .byTruncatingHead
        summary.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        [icon, title, summary].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        imageView = icon
        textField = title
        let size = ExceptionsTab.cellIconSize
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: size),
            icon.heightAnchor.constraint(equalToConstant: size),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            title.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 1),
            summary.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            summary.topAnchor.constraint(equalTo: centerYAnchor, constant: 1),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    func update(name: String, summary text: String, icon: NSImage) {
        textField?.stringValue = name
        summary.stringValue = text
        imageView?.image = icon
        toolTip = text.isEmpty ? name : "\(name)\n\(text)"
    }
}

struct AppDisplayInfo {
    let name: String
    let icon: NSImage

    static let genericIcon: NSImage = NSWorkspace.shared.icon(for: .application)

    static func resolve(bundleId: String) -> AppDisplayInfo {
        guard !bundleId.isEmpty else {
            return AppDisplayInfo(name: bundleId, icon: genericIcon)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return fromBundle(at: url, fallbackName: bundleId)
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
           let path = running.bundleURL?.path {
            return AppDisplayInfo(name: running.localizedName ?? bundleId, icon: NSWorkspace.shared.icon(forFile: path))
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            ($0.bundleIdentifier ?? "").hasPrefix(bundleId)
        }), let path = running.bundleURL?.path {
            return AppDisplayInfo(name: bundleId, icon: NSWorkspace.shared.icon(forFile: path))
        }
        if let match = installedApps.first(where: { $0.bundleId.hasPrefix(bundleId) }) {
            return AppDisplayInfo(name: bundleId, icon: NSWorkspace.shared.icon(forFile: match.url.path))
        }
        return AppDisplayInfo(name: bundleId, icon: genericIcon)
    }

    private static func fromBundle(at url: URL, fallbackName: String) -> AppDisplayInfo {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let bundle = Bundle(url: url)
        let name = (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle?.infoDictionary?["CFBundleName"] as? String)
            ?? fallbackName
        return AppDisplayInfo(name: name, icon: icon)
    }

    // Cached on first access. Enumerates .app bundles in standard app directories.
    // .skipsPackageDescendants stops the enumerator from descending into .app packages but still
    // yields the .app URL itself, so nested apps (e.g. /Applications/Parallels/*.app) are found.
    private static let installedApps: [(bundleId: String, url: URL)] = {
        var apps: [(String, URL)] = []
        let dirs = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        let fm = FileManager.default
        for dir in dirs {
            guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while let item = enumerator.nextObject() as? URL {
                guard item.pathExtension == "app", let bundleId = Bundle(url: item)?.bundleIdentifier else { continue }
                apps.append((bundleId, item))
            }
        }
        return apps
    }()
}

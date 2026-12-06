import Cocoa
import UniformTypeIdentifiers

/// The Exceptions page: a standard table of apps beside the editor for the selected one. The table keeps one row
/// selected while there are rows; arrow keys and clicks move the selection natively.
class ExceptionsPage {
    private static let listWidth = CGFloat(220)
    private static let listSeparatorWidth = CGFloat(1)
    private static let rowHeight = CGFloat(38)
    fileprivate static let iconSize = CGFloat(24)
    private static let minContainerHeight = CGFloat(470)
    private static var editorWidth: CGFloat { SettingsWindow.contentWidth - listWidth - listSeparatorWidth }

    private static var items: [ExceptionEntry] = []
    private static var selectedIndex = -1
    private static var tableView: NSTableView?
    private static let tableController = ExceptionsTableController()
    /// Names and icons by bundle ID, resolved off the main thread once each, so redrawing a row or the editor's
    /// header never flashes the placeholder again.
    private static var displayInfo = [String: AppDisplayInfo]()
    private static var resolving = Set<String>()
    private static var editorView: ExceptionEditorView!
    private static var addRemoveButtons: NSSegmentedControl?

    static func makePage() -> NSView {
        items = Preferences.exceptions
        selectedIndex = items.isEmpty ? -1 : 0
        editorView = ExceptionEditorView()
        let view = makeContainer()
        refreshListRows()
        refreshSelection()
        refreshRemoveEnabled()
        return view
    }

    static func cleanup() {
        // re-resolved on the next open, so an app installed meanwhile gets its name and icon (the installed-app list
        // behind a prefix entry's icon is read once per launch)
        displayInfo.removeAll()
        items.removeAll()
        selectedIndex = -1
        tableView = nil
        editorView = nil
        addRemoveButtons = nil
    }

    private static func makeContainer() -> NSView {
        let container = makeListEditorCard(list: makeList(), editor: makeEditorPane(), minHeight: minContainerHeight)
        return TableGroupSetView(originalViews: [container])
    }

    /// The [list | 1pt separator | editor] row of the page, on one card. The list and the editor pin their own widths;
    /// the three share a height.
    private static func makeListEditorCard(list: NSView, editor: NSView, minHeight: CGFloat) -> ClippedCard {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: listSeparatorWidth).isActive = true
        let content = NSStackView(views: [list, separator, editor])
        content.orientation = .horizontal
        content.alignment = .top
        content.spacing = 0
        content.translatesAutoresizingMaskIntoConstraints = false
        list.heightAnchor.constraint(equalTo: editor.heightAnchor).isActive = true
        // a vertical separator box is otherwise only a few points tall under `.top` alignment
        separator.heightAnchor.constraint(equalTo: list.heightAnchor).isActive = true
        let container = ClippedCard()
        container.widthAnchor.constraint(equalToConstant: SettingsWindow.contentWidth).isActive = true
        container.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight).isActive = true
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private static func makeList() -> NSView {
        let list = NSView()
        list.translatesAutoresizingMaskIntoConstraints = false
        list.widthAnchor.constraint(equalToConstant: listWidth).isActive = true
        let card = ClippedCard()
        let scrollView = makeTable()
        card.addSubview(scrollView)
        let buttons = makeAddRemoveButtons()
        list.addSubviews([card, buttons])
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: list.topAnchor, constant: TableGroupView.padding),
            card.leadingAnchor.constraint(equalTo: list.leadingAnchor, constant: TableGroupView.padding),
            card.trailingAnchor.constraint(equalTo: list.trailingAnchor, constant: -TableGroupView.padding),
            card.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -TableGroupView.padding),
            scrollView.topAnchor.constraint(equalTo: card.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            buttons.leadingAnchor.constraint(equalTo: list.leadingAnchor, constant: TableGroupView.padding),
            buttons.trailingAnchor.constraint(lessThanOrEqualTo: list.trailingAnchor, constant: -TableGroupView.padding),
            buttons.bottomAnchor.constraint(equalTo: list.bottomAnchor, constant: -TableGroupView.padding),
        ])
        return list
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
            editorView.topAnchor.constraint(equalTo: pane.topAnchor, constant: TableGroupView.padding),
            // No leading padding: the card sits right after the separator. Visual gap from the
            // list card comes from the list's own trailing margin (TableGroupView.padding).
            editorView.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            editorView.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -TableGroupView.padding),
            editorView.bottomAnchor.constraint(lessThanOrEqualTo: pane.bottomAnchor, constant: -TableGroupView.padding),
        ])
        return pane
    }

    private static func makeAddRemoveButtons() -> NSView {
        let plus = NSImage.fromSymbol(.plus, pointSize: 11)
        let minus = NSImage.fromSymbol(.minus, pointSize: 11)
        let segments = NSSegmentedControl(images: [plus, minus], trackingMode: .momentary, target: self, action: #selector(addRemoveClicked(_:)))
        segments.translatesAutoresizingMaskIntoConstraints = false
        segments.segmentStyle = .rounded
        segments.setWidth(28, forSegment: 0)
        segments.setWidth(28, forSegment: 1)
        addRemoveButtons = segments
        return segments
    }

    @objc private static func addRemoveClicked(_ sender: NSSegmentedControl) {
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
            guard $0 == .OK, let url = dialog.url else { return }
            guard let bundleId = Bundle(url: url)?.bundleIdentifier else { return alertNoBundleId() }
            addException(bundleId)
        }
    }

    /// Exceptions match apps by bundle ID, so an app without one can't be added.
    private static func alertNoBundleId() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = NSLocalizedString("This app has no bundle identifier, so AltTab can’t match it.", comment: "Exceptions: an app picked from disk has no CFBundleIdentifier")
        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
        // the open panel's sheet is still ending when its handler runs
        DispatchQueue.main.async { alert.present(attachedTo: SettingsWindow.shared) { _ in } }
    }

    private static func buildRunningAppsSubmenu() -> NSMenu {
        let submenu = NSMenu()
        runningAppsForMenu().forEach { submenu.addItem(makeRunningAppItem($0.app, $0.bundleId)) }
        return submenu
    }

    private static func runningAppsForMenu() -> [(app: NSRunningApplication, bundleId: String)] {
        let existingIds = Set(items.map { $0.bundleIdentifier })
        var appsByBundleId = [String: NSRunningApplication]()
        let candidates = Windows.list.map { $0.application.runningApplication } + NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        candidates.forEach {
            guard let bundleId = $0.bundleIdentifier, !existingIds.contains(bundleId), appsByBundleId[bundleId] == nil else { return }
            appsByBundleId[bundleId] = $0
        }
        return appsByBundleId.map { ($0.value, $0.key) }.sorted { appMenuTitle($0.app).localizedStandardCompare(appMenuTitle($1.app)) == .orderedAscending }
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
        items.append(ExceptionEntry(bundleIdentifier: bundleId, hide: .always, ignore: .none))
        savePreferences()
        refreshListRows()
        selectIndex(items.count - 1)
    }

    private static func removeSelected() {
        guard selectedIndex >= 0, selectedIndex < items.count else { return }
        items.remove(at: selectedIndex)
        savePreferences()
        selectedIndex = items.isEmpty ? -1 : min(selectedIndex, items.count - 1)
        refreshListRows()
        refreshSelection()
        refreshRemoveEnabled()
    }

    private static func savePreferences() {
        Preferences.setExceptions(items)
    }

    private static func refreshListRows() {
        tableView?.reloadData()
        syncTableSelection()
    }

    private static func selectIndex(_ index: Int) {
        guard index >= 0, index < items.count else { return }
        selectedIndex = index
        refreshSelection()
        refreshRemoveEnabled()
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
        editorView.bind(to: items[selectedIndex], onChange: { updated in
            guard selectedIndex >= 0, selectedIndex < items.count else { return }
            items[selectedIndex] = updated
            savePreferences()
            tableView?.reloadData(forRowIndexes: IndexSet(integer: selectedIndex), columnIndexes: IndexSet(integer: 0))
        }, onBundleIdEdit: bundleIdEdited)
        showEditorHeader(items[selectedIndex].bundleIdentifier)
    }

    private static func showEditorHeader(_ bundleId: String) {
        let info = displayInfo[bundleId]
        if info == nil { resolveDisplayInfo(bundleId) }
        editorView.showHeader(bundleId, info)
    }

    private static func bundleIdEdited(_ typed: String) {
        guard selectedIndex >= 0, selectedIndex < items.count else { return }
        switch ExceptionBundleIdEdit.resolve(typed, editing: selectedIndex, ids: items.map { $0.bundleIdentifier }) {
            case .revert:
                editorView.revertBundleId()
                NSSound.beep()
            case .selectExisting(let index): selectIndex(index)
            case .accept(let id):
                editorView.acceptBundleId(id)
                showEditorHeader(id)
        }
    }

    private static func refreshRemoveEnabled() {
        addRemoveButtons?.setEnabled(selectedIndex >= 0 && selectedIndex < items.count, forSegment: 1)
    }

    private static func summaryString(for entry: ExceptionEntry) -> String {
        ExceptionRowSummary.text(entry,
                                 hide: NSLocalizedString("Switcher", comment: "Exceptions list: the app is hidden in the switcher"),
                                 ignore: NSLocalizedString("Shortcuts", comment: "Exceptions list: AltTab's shortcuts are ignored in the app"),
                                 dockPreview: NSLocalizedString("Dock", comment: "Exceptions list: the app's Dock previews are hidden"))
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
                editorView?.showHeader(bundleId, info)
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

    func numberOfRows(in tableView: NSTableView) -> Int { ExceptionsPage.rowCount }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellId, owner: nil) as? ExceptionCellView ?? {
            let cell = ExceptionCellView()
            cell.identifier = Self.cellId
            return cell
        }()
        ExceptionsPage.configure(cell, row: row)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView = notification.object as? NSTableView else { return }
        ExceptionsPage.tableSelectionDidChange(tableView.selectedRow)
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
        let size = ExceptionsPage.iconSize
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
        return AppDisplayInfo(name: bundleId, icon: soleCoveredAppURL(bundleId).map { NSWorkspace.shared.icon(forFile: $0.path) } ?? genericIcon)
    }

    /// See "Icon in Settings" in ExceptionMatcherSpecs.md.
    private static func soleCoveredAppURL(_ entry: String) -> URL? {
        let running = NSWorkspace.shared.runningApplications.compactMap { app in app.bundleIdentifier.map { (bundleId: $0, url: app.bundleURL) } }
        guard let sole = ExceptionMatcher.soleCoveredBundleId(entry, among: running.map { $0.bundleId } + installedApps.map { $0.bundleId }) else { return nil }
        return running.first { $0.bundleId == sole && $0.url != nil }?.url ?? installedApps.first { $0.bundleId == sole }?.url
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

    // .skipsPackageDescendants stops the enumerator from descending into .app packages but still
    // yields the .app URL itself, so nested apps (e.g. /Applications/Parallels/*.app) are found.
    private static let installedApps: [(bundleId: String, url: URL)] = {
        var apps: [(String, URL)] = []
        let dirs = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        let fm = FileManager.default
        for dir in dirs {
            guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while let item = enumerator.nextObject() as? URL {
                // the plist itself, not `Bundle(url:)`: Foundation keeps every bundle it creates for the process's life
                guard item.pathExtension == "app",
                      let bundleId = NSDictionary(contentsOf: item.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String else { continue }
                apps.append((bundleId, item))
            }
        }
        return apps
    }()
}

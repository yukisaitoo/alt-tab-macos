import Cocoa

class ExceptionEditorView: NSView {
    private var entry: ExceptionEntry = ExceptionEntry(bundleIdentifier: "", hide: .none, ignore: .none)
    private var onChange: ((ExceptionEntry) -> Void)?
    /// The Bundle ID field's finished edit goes to the list, which checks it against the other entries and answers
    /// with `revertBundleId`, `acceptBundleId` or a new selection.
    private var onBundleIdEdit: ((String) -> Void)?

    private let outerStack = NSStackView()
    private let headerIconView = NSImageView()
    private let headerNameLabel = NSTextField(labelWithString: "")
    private let bundleIdField = NSTextField(string: "")
    private let hideDropdown = PopupButtonLikeSystemSettings()
    private let ignoreDropdown = PopupButtonLikeSystemSettings()
    private let dockPreviewDropdown = PopupButtonLikeSystemSettings()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    func bind(to entry: ExceptionEntry, onChange: @escaping (ExceptionEntry) -> Void, onBundleIdEdit: @escaping (String) -> Void) {
        self.entry = entry
        self.onChange = onChange
        self.onBundleIdEdit = onBundleIdEdit
        outerStack.isHidden = false
        refreshFromEntry()
    }

    func clear() {
        outerStack.isHidden = true
    }

    private func setupLayout() {
        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 18
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        let header = makeHeader()
        let group = makeBehaviorGroup()
        outerStack.addArrangedSubview(header)
        outerStack.addArrangedSubview(group)
        addSubview(outerStack)
        NSLayoutConstraint.activate([
            outerStack.topAnchor.constraint(equalTo: topAnchor),
            outerStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            outerStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            // Force the behavior card to fill the editor's full width so its rows can extend to the
            // right edge. NSStackView's .leading alignment leaves it at intrinsic width otherwise.
            group.trailingAnchor.constraint(equalTo: outerStack.trailingAnchor),
        ])
    }

    private func makeHeader() -> NSView {
        headerIconView.translatesAutoresizingMaskIntoConstraints = false
        headerIconView.imageScaling = .scaleProportionallyUpOrDown
        headerIconView.widthAnchor.constraint(equalToConstant: 56).isActive = true
        headerIconView.heightAnchor.constraint(equalToConstant: 56).isActive = true
        headerNameLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        headerNameLabel.lineBreakMode = .byTruncatingTail
        let row = NSStackView(views: [headerIconView, headerNameLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func makeBehaviorGroup() -> NSView {
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        rows.distribution = .fill
        rows.translatesAutoresizingMaskIntoConstraints = false
        let bundleRow = makeBundleIdRow()
        let hideRow = makeHideRow()
        let ignoreRow = makeIgnoreRow()
        let dockPreviewRow = makeDockPreviewRow()
        addToGroup(rows, view: bundleRow, addSeparator: false)
        addToGroup(rows, view: hideRow, addSeparator: true)
        addToGroup(rows, view: ignoreRow, addSeparator: true)
        addToGroup(rows, view: dockPreviewRow, addSeparator: true)
        // The card is a background sibling (not the rows' container) so the stack drives its size.
        let card = TableGroupView.makeCard()
        let group = NSView()
        group.translatesAutoresizingMaskIntoConstraints = false
        group.addSubview(card)
        group.addSubview(rows)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: group.topAnchor),
            card.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: group.bottomAnchor),
            rows.topAnchor.constraint(equalTo: group.topAnchor),
            rows.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: group.bottomAnchor),
        ])
        return group
    }

    private func addToGroup(_ group: NSStackView, view: NSView, addSeparator: Bool) {
        if addSeparator {
            let sep = makeSeparator()
            group.addArrangedSubview(sep)
            sep.leadingAnchor.constraint(equalTo: group.leadingAnchor).isActive = true
            sep.trailingAnchor.constraint(equalTo: group.trailingAnchor).isActive = true
        }
        group.addArrangedSubview(view)
        view.leadingAnchor.constraint(equalTo: group.leadingAnchor).isActive = true
        view.trailingAnchor.constraint(equalTo: group.trailingAnchor).isActive = true
    }

    /// NSBox's native separator adapts to Dark/Light by itself.
    private func makeSeparator() -> NSView {
        let sep = sidebarSeparatorView()
        sep.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return sep
    }

    private func makeBundleIdRow() -> NSView {
        let label = makeRowLabel(NSLocalizedString("Bundle ID", comment: ""))
        bundleIdField.translatesAutoresizingMaskIntoConstraints = false
        bundleIdField.placeholderString = NSLocalizedString("e.g. com.example.app", comment: "")
        bundleIdField.cell?.sendsActionOnEndEditing = true
        bundleIdField.target = self
        bundleIdField.action = #selector(bundleIdChanged(_:))
        bundleIdField.lineBreakMode = .byTruncatingHead
        bundleIdField.usesSingleLineMode = true
        return makeRow(label: label, control: bundleIdField, controlMinWidth: 200)
    }

    private func makeHideRow() -> NSView {
        let label = makeRowLabel(NSLocalizedString("Hide in switcher", comment: ""))
        hideDropdown.translatesAutoresizingMaskIntoConstraints = false
        hideDropdown.addItems(withTitles: ExceptionHidePreference.allCases.map { $0.localizedString })
        hideDropdown.target = self
        hideDropdown.action = #selector(hideChanged(_:))
        return makeRow(label: label, control: hideDropdown)
    }

    private func makeIgnoreRow() -> NSView {
        let label = makeRowLabel(NSLocalizedString("Ignore shortcuts", comment: ""))
        ignoreDropdown.translatesAutoresizingMaskIntoConstraints = false
        ignoreDropdown.addItems(withTitles: ExceptionIgnorePreference.allCases.map { $0.localizedString })
        ignoreDropdown.target = self
        ignoreDropdown.action = #selector(ignoreChanged(_:))
        return makeRow(label: label, control: ignoreDropdown)
    }

    private func makeDockPreviewRow() -> NSView {
        let label = makeRowLabel(NSLocalizedString("Hide in Dock previews", comment: ""))
        dockPreviewDropdown.translatesAutoresizingMaskIntoConstraints = false
        // the same words as the "Hide in switcher" menu; item 1 is "Always", which `hideDockPreview` stores as true
        dockPreviewDropdown.addItems(withTitles: [ExceptionHidePreference.none.localizedString, ExceptionHidePreference.always.localizedString])
        dockPreviewDropdown.target = self
        dockPreviewDropdown.action = #selector(dockPreviewChanged(_:))
        return makeRow(label: label, control: dockPreviewDropdown)
    }

    private func makeRow(label: NSTextField, control: NSView, controlMinWidth: CGFloat = 0) -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        row.distribution = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        row.edgeInsets = NSEdgeInsets(top: 11, left: TableGroupView.padding, bottom: 11, right: TableGroupView.padding)
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        if controlMinWidth > 0 {
            control.widthAnchor.constraint(greaterThanOrEqualToConstant: controlMinWidth).isActive = true
        }
        return row
    }

    private func makeRowLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13)
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        return label
    }

    private func refreshFromEntry() {
        let bundleId = entry.bundleIdentifier
        bundleIdField.stringValue = bundleId
        // the menus list every case in order (`makeHideRow`, `makeIgnoreRow`)
        hideDropdown.selectItem(at: entry.hide.index)
        ignoreDropdown.selectItem(at: entry.ignore.index)
        dockPreviewDropdown.selectItem(at: entry.hideDockPreview ? 1 : 0)
    }

    /// The app's name and icon from `ExceptionsTab`'s cache, or the bundle ID and the generic icon until it resolves
    /// them. A late answer for another entry is ignored.
    func showHeader(_ bundleId: String, _ info: AppDisplayInfo?) {
        guard bundleId == entry.bundleIdentifier else { return }
        headerIconView.image = info?.icon ?? AppDisplayInfo.genericIcon
        headerNameLabel.stringValue = info?.name ?? bundleId
    }

    @objc private func bundleIdChanged(_ sender: NSTextField) {
        onBundleIdEdit?(sender.stringValue)
    }

    func revertBundleId() {
        bundleIdField.stringValue = entry.bundleIdentifier
    }

    func acceptBundleId(_ newBundleId: String) {
        if bundleIdField.stringValue != newBundleId { bundleIdField.stringValue = newBundleId }
        guard newBundleId != entry.bundleIdentifier else { return }
        entry.bundleIdentifier = newBundleId
        emitChange()
    }

    @objc private func hideChanged(_ sender: NSPopUpButton) {
        entry.hide = ExceptionHidePreference.allCases[sender.indexOfSelectedItem]
        emitChange()
    }

    @objc private func ignoreChanged(_ sender: NSPopUpButton) {
        entry.ignore = ExceptionIgnorePreference.allCases[sender.indexOfSelectedItem]
        emitChange()
    }

    @objc private func dockPreviewChanged(_ sender: NSPopUpButton) {
        entry.hideDockPreview = sender.indexOfSelectedItem == 1
        emitChange()
    }

    private func emitChange() {
        onChange?(entry)
    }
}


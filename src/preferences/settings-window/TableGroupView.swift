import Cocoa

/// A custom view that organizes an array of views into a vertical stack to show the system like UI,
/// with specific handling for `TableGroupView` and other view types.
class TableGroupSetView: NSStackView {
    override var acceptsFirstResponder: Bool { true }
    static let spacing = CGFloat(20)
    static let tableGroupSpacing = CGFloat(5)
    static let othersSpacing = CGFloat(10)
    static let titleTableGroupSpacing = CGFloat(20)
    static let padding = CGFloat(20)
    static let leftRightPadding = 2 * TableGroupSetView.padding

    var verticalViews = [NSView]()
    var originalViews = [NSView]()

    convenience init(originalViews: [NSView],
                     toolsViews: [NSView]? = nil,
                     spacing: CGFloat = TableGroupSetView.spacing,
                     tableGroupSpacing: CGFloat = TableGroupSetView.tableGroupSpacing,
                     titleTableGroupSpacing: CGFloat = TableGroupSetView.titleTableGroupSpacing,
                     othersSpacing: CGFloat = TableGroupSetView.othersSpacing,
                     padding: CGFloat = TableGroupSetView.padding,
                     topPadding: CGFloat? = nil,
                     bottomPadding: CGFloat? = nil,
                     othersAlignment: NSLayoutConstraint.Attribute = .trailing,
                     toolsAlignment: NSLayoutConstraint.Attribute = .centerX) {
        self.init(frame: .zero)
        let resolvedTopPadding = topPadding ?? padding
        let resolvedBottomPadding = bottomPadding ?? padding
        self.spacing = spacing
        orientation = .vertical
        self.originalViews = originalViews
        var continuousTableGroups = [NSView]()
        var continuousOthers = [NSView]()
        var lastViewWasTableGroup = false
        // Consecutive views of the same kind share one wrapping stack. Each of these closes the run it
        // owns and is a no-op on an empty run, so they can be called at every boundary unconditionally.
        func flushTableGroups() {
            addContinuousTableGroupsToSetViews(&continuousTableGroups,
                                               views: &verticalViews,
                                               tableGroupSpacing: tableGroupSpacing,
                                               titleTableGroupSpacing: titleTableGroupSpacing,
                                               horizontalPadding: padding,
                                               topPadding: resolvedTopPadding)
        }
        func flushOthers() {
            addContinuousOthersToSetViews(&continuousOthers,
                                          views: &verticalViews,
                                          othersSpacing: othersSpacing,
                                          horizontalPadding: padding,
                                          topPadding: resolvedTopPadding,
                                          alignment: othersAlignment)
        }
        func addTools(_ views: [NSView]) {
            addToolsViewToSetViews(views, views: &verticalViews, horizontalPadding: padding, topPadding: resolvedTopPadding, alignment: toolsAlignment)
        }
        for view in originalViews {
            if view is TableGroupView {
                if !lastViewWasTableGroup { flushOthers() }
                continuousTableGroups.append(view)
                lastViewWasTableGroup = true
            } else {
                if lastViewWasTableGroup { flushTableGroups() }
                continuousOthers.append(view)
                lastViewWasTableGroup = false
            }
        }
        flushTableGroups()
        flushOthers()
        if let toolsViews {
            addTools(toolsViews)
        }
        if let lastStackView = verticalViews.last {
            lastStackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -resolvedBottomPadding).isActive = true
        }
    }

    func addContinuousTableGroupsToSetViews(_ continuousTableGroups: inout [NSView],
                                            views: inout [NSView],
                                            tableGroupSpacing: CGFloat,
                                            titleTableGroupSpacing: CGFloat,
                                            horizontalPadding: CGFloat,
                                            topPadding: CGFloat) {
        if !continuousTableGroups.isEmpty {
            let stackView = NSStackView()
            stackView.orientation = .vertical
            stackView.spacing = tableGroupSpacing
            stackView.alignment = .leading
            continuousTableGroups.enumerated().forEach { (index, view) in
                if let tableGroupView = view as? TableGroupView, tableGroupView.title != nil {
                    var spacerHeight = CGFloat(0)
                    if index == 0 && !views.isEmpty {
                        // at first, height: spacing + padding
                        spacerHeight = titleTableGroupSpacing - spacing
                    } else if index > 0 {
                        // inner, height: tableGroupSpacing + padding
                        spacerHeight = titleTableGroupSpacing
                    }
                    let spacerView = NSView()
                    spacerView.translatesAutoresizingMaskIntoConstraints = false
                    spacerView.heightAnchor.constraint(equalToConstant: spacerHeight).isActive = true
                    stackView.addArrangedSubview(spacerView)
                    stackView.setCustomSpacing(0, after: spacerView)
                }
                stackView.addArrangedSubview(view)
                stackView.setCustomSpacing(0, after: view)
            }
            continuousTableGroups.removeAll()
            addArrangedSubview(stackView)
            setStackViewConstraints(stackView, isFirst: views.isEmpty, horizontalPadding: horizontalPadding, topPadding: topPadding)
            views.append(stackView)
        }
    }

    func addContinuousOthersToSetViews(_ continuousOthers: inout [NSView],
                                       views: inout [NSView],
                                       othersSpacing: CGFloat,
                                       horizontalPadding: CGFloat,
                                       topPadding: CGFloat,
                                       alignment: NSLayoutConstraint.Attribute) {
        if !continuousOthers.isEmpty {
            let stackView = NSStackView()
            stackView.orientation = .horizontal
            stackView.spacing = othersSpacing
            stackView.alignment = alignment
            stackView.setViews(continuousOthers, in: .leading)
            continuousOthers.removeAll()
            addArrangedSubview(stackView)
            setStackViewConstraints(stackView, isFirst: views.isEmpty, horizontalPadding: horizontalPadding, topPadding: topPadding)
            views.append(stackView)
        }
    }

    func addToolsViewToSetViews(_ originalViews: [NSView],
                                views: inout [NSView],
                                horizontalPadding: CGFloat,
                                topPadding: CGFloat,
                                alignment: NSLayoutConstraint.Attribute) {
        if !originalViews.isEmpty {
            let stackView = NSStackView()
            stackView.orientation = .horizontal
            stackView.spacing = TableGroupSetView.othersSpacing
            stackView.alignment = alignment
            stackView.setViews(originalViews, in: .leading)
            addArrangedSubview(stackView)
            setStackViewConstraints(stackView, isFirst: views.isEmpty, horizontalPadding: horizontalPadding, topPadding: topPadding)
            views.append(stackView)
        }
    }

    func setStackViewConstraints(_ stackView: NSStackView, isFirst: Bool, horizontalPadding: CGFloat, topPadding: CGFloat) {
        stackView.translatesAutoresizingMaskIntoConstraints = false
        if isFirst {
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: topPadding).isActive = true
        }
        stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding).isActive = true
        stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding).isActive = true
    }
}

/// A custom component view that organizes titles and rows in a stack view format,
/// likes system settings UI, with configurable styles.
class TableGroupView: NSStackView {
    static let spacing = CGFloat(10)
    static let padding = CGFloat(10)
    static let rowIntraSpacing = CGFloat(5)
    static let cornerRadius = CGFloat(5)
    static let borderWidth = CGFloat(1)
    /// Corner of the native `.primary` NSBox card, so rows and masked containers clip to it.
    /// Measured on macOS 27 (12pt continuous, like System Settings); older releases draw a tighter group box.
    static let cardCornerRadius: CGFloat = {
        if #available(macOS 26.0, *) { return 12 }
        return cornerRadius
    }()

    /// The native group box AppKit draws behind System Settings-style forms. It adapts to Dark/Light
    /// and to the OS release on its own.
    static func makeCard() -> NSBox {
        let card = NSBox()
        card.boxType = .primary
        card.titlePosition = .noTitle
        card.contentViewMargins = .zero
        card.translatesAutoresizingMaskIntoConstraints = false
        return card
    }

    var title: String?
    var width: CGFloat = 500
    let titleLabel = NSTextField(labelWithString: "")
    let titleStackView = NSStackView()
    private let tableStackView = NSStackView()
    private var rows = [NSView]()

    struct Row {
        let leftTitle: String
        let subTitle: String?
        let rightViews: [NSView]

        init(leftTitle: String, subTitle: String? = nil, rightViews: [NSView]) {
            self.leftTitle = leftTitle
            self.subTitle = subTitle
            self.rightViews = rightViews
        }
    }

    init(title: String? = nil, width: CGFloat = 500) {
        self.width = width
        self.title = title
        super.init(frame: .zero)
        setupView()
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    private func setupView() {
        orientation = .vertical
        spacing = TableGroupView.spacing
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        wantsLayer = true
        setupTitleView()
        setupTable()
    }

    private func setupTitleView() {
        guard let title else { return }
        titleStackView.orientation = .vertical
        titleStackView.alignment = .leading
        titleStackView.spacing = TableGroupView.rowIntraSpacing
        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.alignment = .natural
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 0
        titleStackView.addArrangedSubview(titleLabel)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.leadingAnchor.constraint(equalTo: titleStackView.leadingAnchor, constant: TableGroupView.padding).isActive = true
        titleLabel.trailingAnchor.constraint(equalTo: titleStackView.trailingAnchor, constant: -TableGroupView.padding).isActive = true
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        addArrangedSubview(titleStackView)
        titleStackView.translatesAutoresizingMaskIntoConstraints = false
        titleStackView.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
        titleStackView.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        titleStackView.topAnchor.constraint(equalTo: topAnchor).isActive = true
    }

    private func setupTable() {
        tableStackView.orientation = .vertical
        tableStackView.spacing = 0
        tableStackView.translatesAutoresizingMaskIntoConstraints = false
        // The card is a background sibling (not the rows' container) so the rows stack keeps driving its size.
        let card = TableGroupView.makeCard()
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(card)
        container.addSubview(tableStackView)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: container.topAnchor),
            card.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            tableStackView.topAnchor.constraint(equalTo: container.topAnchor),
            tableStackView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            tableStackView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tableStackView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        addArrangedSubview(container)
        container.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        container.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
    }

    func addRow(_ row: Row) {
        addRow(leftText: row.leftTitle, rightViews: row.rightViews, subText: row.subTitle)
    }

    func addRow(leftText: String, rightViews: NSView) {
        addRow(leftText: leftText, rightViews: [rightViews])
    }

    func addRow(leftText: String, rightViews: [NSView], subText: String? = nil) {
        let rowView = createRowView()
        let mainRow = createMainRow(leftViews: [TableGroupView.makeText(leftText)], rightViews: rightViews)
        setMainRow(mainRow, in: rowView)
        if let subText {
            setSecondaryRow(createSubLabel(with: subText), rowView: rowView, mainRow: mainRow)
        } else {
            mainRow.bottomAnchor.constraint(equalTo: rowView.bottomAnchor, constant: -TableGroupView.padding).isActive = true
        }
        addSeparatorIfNeeded()
        tableStackView.addArrangedSubview(rowView)
        rows.append(rowView)
        updateRowCornerRadius()
    }

    private func createRowView() -> NSStackView {
        let rowView = NSStackView()
        rowView.orientation = .vertical
        rowView.alignment = .leading
        rowView.spacing = TableGroupView.rowIntraSpacing
        rowView.wantsLayer = true
        // The row layer clips its content to the table's rounded corners (see updateRowCornerRadius).
        rowView.layer?.masksToBounds = true
        rowView.layer?.cornerCurve = .continuous
        return rowView
    }

    static func makeText(_ leftText: String) -> LightLabel {
        // `LightLabel`, not `NSTextField`: see `LightLabel` for the per-redraw cost it avoids.
        let leftLabel = LightLabel(leftText)
        leftLabel.alignment = .left
        leftLabel.lineBreakMode = .byTruncatingTail
        leftLabel.maximumNumberOfLines = 1
        return leftLabel
    }

    private func createMainRow(leftViews: [NSView], rightViews: [NSView]) -> NSStackView {
        let mainRow = NSStackView()
        mainRow.orientation = .horizontal
        mainRow.spacing = 0
        let spacer = NSView() // Spacer to fill the middle space
        let leftStackView = NSStackView()
        leftStackView.orientation = .horizontal
        // Centered, not left to chance: the stack can come out as tall as the row's controls, and then a label
        // with no vertical alignment sat at its top, a few points above the control beside it.
        leftStackView.alignment = .centerY
        leftStackView.spacing = TableGroupView.spacing
        leftStackView.setViews(leftViews, in: .leading)
        let rightStackView = NSStackView()
        rightStackView.orientation = .horizontal
        rightStackView.spacing = TableGroupView.spacing
        rightStackView.setViews(rightViews, in: .leading)
        mainRow.addArrangedSubview(leftStackView)
        mainRow.addArrangedSubview(spacer)
        mainRow.addArrangedSubview(rightStackView)
        leftStackView.translatesAutoresizingMaskIntoConstraints = false
        rightStackView.translatesAutoresizingMaskIntoConstraints = false
        spacer.translatesAutoresizingMaskIntoConstraints = false
        leftStackView.leadingAnchor.constraint(equalTo: mainRow.leadingAnchor).isActive = true
        rightStackView.trailingAnchor.constraint(equalTo: mainRow.trailingAnchor).isActive = true
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        return mainRow
    }

    private func setMainRow(_ mainRow: NSStackView, in rowView: NSStackView) {
        rowView.addArrangedSubview(mainRow)
        mainRow.translatesAutoresizingMaskIntoConstraints = false
        mainRow.topAnchor.constraint(equalTo: rowView.topAnchor, constant: TableGroupView.padding).isActive = true
        mainRow.leadingAnchor.constraint(equalTo: rowView.leadingAnchor, constant: TableGroupView.padding).isActive = true
        mainRow.trailingAnchor.constraint(equalTo: rowView.trailingAnchor, constant: -TableGroupView.padding).isActive = true
        mainRow.heightAnchor.constraint(equalToConstant: mainRow.fittingSize.height).isActive = true
    }

    private func createSubLabel(with text: String) -> NSTextField {
        let subLabel = NSTextField(wrappingLabelWithString: text)
        subLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        subLabel.textColor = .secondaryLabelColor
        subLabel.isSelectable = false
        subLabel.alignment = .left
        subLabel.lineBreakMode = .byWordWrapping
        subLabel.maximumNumberOfLines = 0
        subLabel.setContentHuggingPriority(.required, for: .vertical)
        subLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        let subLabelHeight = calculateHeightForLabel(subLabel, width: width - 2 * TableGroupView.padding)
        subLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: subLabelHeight).isActive = true
        return subLabel
    }

    private func setSecondaryRow(_ subLabel: NSView, rowView: NSStackView, mainRow: NSStackView) {
        let secondaryRow = NSStackView()
        secondaryRow.orientation = .horizontal
        secondaryRow.alignment = .leading
        secondaryRow.spacing = TableGroupView.rowIntraSpacing
        secondaryRow.setViews([subLabel], in: .leading)
        rowView.addSubview(secondaryRow)
        secondaryRow.translatesAutoresizingMaskIntoConstraints = false
        secondaryRow.topAnchor.constraint(equalTo: mainRow.bottomAnchor, constant: 2).isActive = true
        secondaryRow.bottomAnchor.constraint(equalTo: rowView.bottomAnchor, constant: -TableGroupView.padding).isActive = true
        // constrain trailing to the right views' leading so subtitle wraps before the toggle
        let rightStackView = mainRow.arrangedSubviews[2]
        secondaryRow.leadingAnchor.constraint(equalTo: rowView.leadingAnchor, constant: TableGroupView.padding).isActive = true
        secondaryRow.trailingAnchor.constraint(lessThanOrEqualTo: rightStackView.leadingAnchor).isActive = true
    }

    private func addSeparatorIfNeeded() {
        guard !rows.isEmpty else { return }
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        // System Settings draws its row separators at half the strength of the stock separator. The fade
        // goes on a wrapper: an NSBox given an alphaValue below 1 before it's laid out never draws its line.
        let separator = NSView()
        separator.alphaValue = 0.5
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: separator.topAnchor),
            line.bottomAnchor.constraint(equalTo: separator.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: separator.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: separator.trailingAnchor),
        ])
        tableStackView.addArrangedSubview(separator)
        separator.heightAnchor.constraint(equalToConstant: TableGroupView.borderWidth).isActive = true
        separator.centerXAnchor.constraint(equalTo: tableStackView.centerXAnchor).isActive = true
        separator.widthAnchor.constraint(equalToConstant: width - 2 * TableGroupView.padding).isActive = true
    }

    private func calculateHeightForLabel(_ label: NSTextField, width: CGFloat) -> CGFloat {
        let fittingSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let boundingRect = label.attributedStringValue.boundingRect(with: fittingSize, options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(boundingRect.height)
    }

    private func updateRowCornerRadius() {
        let cornerRadius = TableGroupView.cardCornerRadius
        for (index, row) in rows.enumerated() {
            if rows.count == 1 {
                row.layer?.cornerRadius = cornerRadius
                row.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner, .layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if index == 0 {
                row.layer?.cornerRadius = cornerRadius
                row.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else if index == rows.count - 1 {
                row.layer?.cornerRadius = cornerRadius
                row.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else {
                row.layer?.cornerRadius = 0
                row.layer?.maskedCorners = []
            }
        }
    }
}

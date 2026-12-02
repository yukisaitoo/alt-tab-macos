import Cocoa

/// One step of the first-run permissions window, drawn as a rounded card. The live step shows its
/// justification; a finished or not-yet-reached step collapses to its title row, so the window always has
/// exactly one thing to act on.
/// `PermissionFlow` decides which is which.
class PermissionView: NSView {
    private static let horizontalInset = CGFloat(15)
    private static let liveVerticalInset = CGFloat(13)
    private static let collapsedVerticalInset = CGFloat(11)
    private static let badgeSize = CGFloat(20)
    /// Indent that lines the detail rows up with the title rather than with the badge.
    private static let detailIndent = badgeSize + 9

    private let badge: PermissionStepBadge
    private let title = BoldLabel("")
    private let status = NSTextField(labelWithString: "")
    private let justification = NSTextField(wrappingLabelWithString: "")
    /// "Grant permission" next to "Skipped", for a user who changes their mind. Hidden otherwise.
    private let grantAfterSkip: NSButton
    private let trailingRow: NSStackView
    private var collapsedHeightConstraint: NSLayoutConstraint!
    private var expandedHeightConstraint: NSLayoutConstraint!
    private var state = PermissionFlow.StepState.upcoming

    init(_ stepNumber: Int, _ title: String, _ justification: String, onGrantAfterSkip: @escaping () -> Void = {}) {
        badge = PermissionStepBadge(stepNumber)
        grantAfterSkip = Button(NSLocalizedString("Grant permission", comment: "Permissions window button")) { _ in onGrantAfterSkip() }
        trailingRow = NSStackView(views: [status, grantAfterSkip])
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer!.cornerRadius = 10
        self.title.stringValue = title
        self.title.font = .systemFont(ofSize: 13, weight: .semibold)
        self.justification.stringValue = justification
        self.justification.font = .systemFont(ofSize: 12)
        self.justification.textColor = .secondaryLabelColor
        self.justification.isSelectable = false
        // set up front, so the window's first `fittingSize` wraps it at its real width
        self.justification.preferredMaxLayoutWidth = PermissionsWindow.contentWidth - 2 * PermissionsWindow.contentInset - 2 * Self.horizontalInset - Self.detailIndent
        status.font = .systemFont(ofSize: 11.5, weight: .medium)
        grantAfterSkip.isBordered = false
        grantAfterSkip.attributedTitle = NSAttributedString(string: grantAfterSkip.title, attributes: [
            .foregroundColor: NSColor.linkColor,
            .font: NSFont.systemFont(ofSize: 11.5),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        grantAfterSkip.isHidden = true
        trailingRow.spacing = 10
        trailingRow.alignment = .centerY
        setupConstraints()
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    private func setupConstraints() {
        [badge, title, trailingRow, justification].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        let inset = Self.horizontalInset
        collapsedHeightConstraint = bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: Self.collapsedVerticalInset)
        expandedHeightConstraint = bottomAnchor.constraint(equalTo: justification.bottomAnchor, constant: Self.liveVerticalInset)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: Self.liveVerticalInset),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + Self.detailIndent),
            title.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            trailingRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            trailingRow.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 8),
            trailingRow.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            justification.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            justification.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            justification.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 6),
        ])
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    func update(_ state: PermissionFlow.StepState, _ permissionStatus: PermissionStatus, offersGrantAfterSkip: Bool) {
        self.state = state
        grantAfterSkip.isHidden = !offersGrantAfterSkip
        badge.update(state, skipped: permissionStatus == .skipped)
        let isLive = state == .live
        justification.isHidden = !isLive
        // Deactivate before activating: for a moment both would be active, which AppKit reports as a conflict
        NSLayoutConstraint.deactivate([isLive ? collapsedHeightConstraint : expandedHeightConstraint])
        NSLayoutConstraint.activate([isLive ? expandedHeightConstraint : collapsedHeightConstraint])
        title.textColor = state == .upcoming ? .tertiaryLabelColor : .labelColor
        updateStatusLabel(state, permissionStatus)
        needsDisplay = true
    }

    private func updateStatusLabel(_ state: PermissionFlow.StepState, _ permissionStatus: PermissionStatus) {
        switch state {
            case .live:
                status.stringValue = ""
            case .upcoming:
                status.stringValue = NSLocalizedString("Next", comment: "Permissions window: a step the user hasn't reached yet")
                status.textColor = .tertiaryLabelColor
            case .done:
                let skipped = permissionStatus == .skipped
                status.stringValue = skipped
                    ? NSLocalizedString("Skipped", comment: "")
                    : NSLocalizedString("Allowed", comment: "")
                status.textColor = skipped ? .systemOrange : .systemGreen
        }
    }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        withDrawingAppearance {
            let isLive = state == .live
            layer!.backgroundColor = (isLive ? NSColor.controlBackgroundColor : NSColor.underPageBackgroundColor).cgColor
            layer!.borderWidth = isLive ? 1.5 : 1
            layer!.borderColor = (isLive ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        }
    }
}

/// The symbol at the head of a step: its number while pending (filled once it's the live one), then a checkmark,
/// or a minus for a skipped step.
private class PermissionStepBadge: NSImageView {
    private let stepNumber: Int

    init(_ stepNumber: Int) {
        self.stepNumber = stepNumber
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 20),
            heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    func update(_ state: PermissionFlow.StepState, skipped: Bool) {
        let symbol: (name: String, color: NSColor)
        switch state {
            case .done: symbol = skipped ? ("minus.circle.fill", .systemOrange) : ("checkmark.circle.fill", .systemGreen)
            case .live: symbol = ("\(stepNumber).circle.fill", .controlAccentColor)
            case .upcoming: symbol = ("\(stepNumber).circle", .tertiaryLabelColor)
        }
        image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
        contentTintColor = symbol.color
    }
}

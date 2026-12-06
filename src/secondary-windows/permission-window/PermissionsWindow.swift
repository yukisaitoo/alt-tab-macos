import Cocoa

/// The first screen a new user sees. It walks the two macOS permissions one step at a time (see
/// `PermissionFlow`); its bottom bar's button grants the next permission. Reopened later (from Settings or the
/// menubar callout) with nothing left to resolve, grant becomes close.
///
/// There is deliberately no close box: closing quits AltTab until startup (see `windowShouldClose`), and users take a
/// close box for "I'll deal with this later". Losing the titlebar means losing the drag handle too, hence
/// `isMovableByWindowBackground`.
class PermissionsWindow: NSWindow {
    static let contentWidth = CGFloat(440)
    static let contentInset = CGFloat(22)
    static var shared: PermissionsWindow!
    override var canBecomeKey: Bool { SecondaryWindows.canBecomeKey }

    private var accessibilityView: PermissionView!
    private var screenRecordingView: PermissionView!
    private var primaryButton: NSButton!
    private var waiveView: NSView!

    convenience init() {
        self.init(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        delegate = self
        setupWindow()
        setupView()
        Self.shared = self
    }

    /// After each permission check. tccd posts for any app's change, so a hidden window waits for `show` to render.
    static func updatePermissionViews() {
        guard let window = Self.shared, window.isVisible else { return }
        window.render()
    }

    /// "Grant permission" next to "Skipped", also reached from the menubar callout: the window shows Screen Recording
    /// live again, and macOS asks, or opens the pane if it already did.
    static func grantScreenRecording() {
        ScreenRecordingPermission.unwaive()
        App.showPermissionsWindow()
        ScreenRecordingPermission.request()
    }

    /// Shows the window, or brings it forward when it is open behind another window.
    static func show() {
        Self.shared.render()
        if !Self.shared.isVisible {
            Logger.debug { "" }
            Self.shared.center()
        }
        App.shared.activate(ignoringOtherApps: true)
        Self.shared.makeKeyAndOrderFront(nil)
    }

    private func setupWindow() {
        applySecondaryWindowChrome(NSLocalizedString("AltTab requires some permissions", comment: "Permissions window title"))
        isMovableByWindowBackground = true
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach {
            standardWindowButton($0)?.isHidden = true
        }
    }

    private func setupView() {
        let content = NSStackView(views: [makeHeader(), makeAccessibilityView(), makeScreenRecordingView()])
        content.translatesAutoresizingMaskIntoConstraints = false
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.setHuggingPriority(.defaultHigh, for: .vertical)
        let bar = makeBottomBar()
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.addSubviews([content, bar])
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: Self.contentWidth),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.contentInset),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.contentInset),
            bar.topAnchor.constraint(equalTo: content.bottomAnchor, constant: 18),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            accessibilityView.widthAnchor.constraint(equalTo: content.widthAnchor),
            screenRecordingView.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
        contentView = root
    }

    private func makeHeader() -> NSView {
        let iconSize = NSSize(width: 50, height: 50)
        let icon = LightImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.updateContents(.cgImage(App.appIcon), iconSize)
        icon.fit(iconSize.width, iconSize.height)
        let text = NSTextField(wrappingLabelWithString: title)
        text.translatesAutoresizingMaskIntoConstraints = false
        text.font = .systemFont(ofSize: 17, weight: .semibold)
        text.isSelectable = false
        let header = NSStackView(views: [icon, text])
        header.translatesAutoresizingMaskIntoConstraints = false
        header.spacing = 14
        header.alignment = .centerY
        return header
    }

    private func makeAccessibilityView() -> NSView {
        accessibilityView = PermissionView(
            1,
            Self.accessibilityPermissionName(),
            NSLocalizedString("AltTab requires this permission to focus windows for you.", comment: "Permissions window"))
        return accessibilityView
    }

    /// macOS 27 renamed the Accessibility list "Device Control and Data Access". The card keeps its first half: Grant
    /// lands the user on the list, so it only has to be recognizable there, and "Data Access" would promise more than
    /// AltTab uses. The translations are the first half of Apple's own, from the Privacy & Security pane.
    private static func accessibilityPermissionName() -> String {
        if #available(macOS 27.0, *) {
            return NSLocalizedString("Device Control", comment: "Name of the Accessibility permission since macOS 27: the first half of \"Device Control and Data Access\", as System Settings shows it")
        }
        return NSLocalizedString("Accessibility", comment: "")
    }

    private func makeScreenRecordingView() -> NSView {
        screenRecordingView = PermissionView(
            2,
            NSLocalizedString("Screen Recording", comment: ""),
            NSLocalizedString("AltTab requires this permission to show you pictures of each window.", comment: "Permissions window"),
            onGrantAfterSkip: { Self.grantScreenRecording() })
        return screenRecordingView
    }

    private func makeBottomBar() -> NSView {
        primaryButton = Button(NSLocalizedString("Grant permission", comment: "Permissions window button")) { [weak self] _ in
            self?.performPrimaryAction()
        }
        primaryButton.keyEquivalent = "\r"
        waiveView = makeWaiveView()
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 12).isActive = true
        return PermissionsBottomBar(views: [spacer, waiveView, primaryButton])
    }

    /// "Continue without thumbnails", with what it costs written underneath. Styled as a link, not a bordered
    /// button: it is the weaker of the two paths and shouldn't look like the way forward.
    private func makeWaiveView() -> NSView {
        let link = Button(NSLocalizedString("Continue without thumbnails", comment: "Permissions window")) { _ in
            ScreenRecordingPermission.waive()
        }
        link.isBordered = false
        link.attributedTitle = NSAttributedString(string: link.title, attributes: [
            .foregroundColor: NSColor.secondaryLabelColor,
            .font: NSFont.systemFont(ofSize: 11.5),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        let warning = NSTextField(labelWithString: "⚠︎ " + NSLocalizedString("Windows will show as app icons", comment: "Permissions window"))
        warning.translatesAutoresizingMaskIntoConstraints = false
        warning.font = .systemFont(ofSize: 10.5)
        warning.textColor = .systemOrange
        let stack = NSStackView(views: [link, warning])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 2
        return stack
    }

    /// What the window shows and acts on; see `PermissionFlow.shownScreenRecording`.
    private static func statuses() -> (accessibility: PermissionStatus, screenRecording: PermissionStatus) {
        (AccessibilityPermission.status,
         PermissionFlow.shownScreenRecording(ScreenRecordingPermission.status, skipPreference: Preferences.screenRecordingPermissionSkipped))
    }

    private func performPrimaryAction() {
        let (accessibility, screenRecording) = Self.statuses()
        switch PermissionFlow.primaryAction(accessibility: accessibility, screenRecording: screenRecording) {
            case .grant:
                guard let step = PermissionFlow.liveStep(accessibility: accessibility, screenRecording: screenRecording) else { return }
                grantLiveStep(step)
            case .close: close()
        }
    }

    private func grantLiveStep(_ step: PermissionFlow.Step) {
        Logger.debug { "\(step)" }
        switch step {
            case .accessibility: AccessibilityPermission.request()
            case .screenRecording: ScreenRecordingPermission.request()
        }
    }

    private func render() {
        let (accessibility, screenRecording) = Self.statuses()
        accessibilityView.update(PermissionFlow.state(of: .accessibility, accessibility: accessibility, screenRecording: screenRecording), accessibility,
            offersGrantAfterSkip: false)
        screenRecordingView.update(PermissionFlow.state(of: .screenRecording, accessibility: accessibility, screenRecording: screenRecording), screenRecording,
            offersGrantAfterSkip: PermissionFlow.offersGrantAfterSkip(accessibility: accessibility, screenRecording: screenRecording))
        waiveView.isHidden = !PermissionFlow.showsWaiveOption(accessibility: accessibility, screenRecording: screenRecording)
        primaryButton.title = PermissionFlow.primaryAction(accessibility: accessibility, screenRecording: screenRecording) == .close
            ? NSLocalizedString("Close", comment: "Permissions window button")
            : NSLocalizedString("Grant permission", comment: "Permissions window button")
        fitContent()
    }

    /// Keeps the top edge where it is, so the header stays put while the steps below it change. Resizes only on a
    /// change: a window resize can be a round trip to WindowServer.
    private func fitContent() {
        contentView!.layoutSubtreeIfNeeded()
        let size = frameRect(forContentRect: NSRect(origin: .zero, size: contentView!.fittingSize)).size
        guard size != frame.size else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    override func close() {
        hideAppIfLastWindowIsClosed()
        super.close()
    }
}

extension PermissionsWindow: NSWindowDelegate {
    /// Reachable via Cmd-W (the main menu's Close) even without a close button. Before the permissions
    /// pass, AltTab can't run, so closing the window quits it.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !SystemPermissions.preStartupPermissionsPassed else { return true }
        Logger.debug { "accessibility:\(AccessibilityPermission.status), screenRecording:\(ScreenRecordingPermission.status)" }
        App.shared.terminate(self)
        return false // prevent the close; termination will close everything once
    }
}

/// The bar holding the window's action: a hairline above it and a recessed fill, so it reads as window
/// chrome rather than as part of the steps. Its first view is a spacer that is the gap before the others.
private class PermissionsBottomBar: NSView {
    private let stack: NSStackView

    init(views: [NSView]) {
        stack = NSStackView(views: views)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.alignment = .centerY
        stack.spacing = 16
        // no gap after the spacer, or the bar exceeds the window width
        stack.setCustomSpacing(0, after: views[0])
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}

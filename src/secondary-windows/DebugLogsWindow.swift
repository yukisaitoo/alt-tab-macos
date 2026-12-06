import Cocoa

class DebugLogsWindow: NSPanel {
    static var shared: DebugLogsWindow?
    override var canBecomeKey: Bool { SecondaryWindows.canBecomeKey }
    private var scrollView: NSScrollView!
    private var textView: NSTextView!
    private var copyLogsButton: NSButton!
    private var copyFeedbackTimer: Timer?
    private var filterControl: NSSegmentedControl!
    private var selectedMinLevel: LogLevel = .debug
    private var isAutoScrolling = true
    private var isPerformingAutoScroll = false
    private var entries = [(LogLevel, String)]()
    /// Bumped by each new tap. A line carries the generation of the tap that delivered it, so lines already queued
    /// when the log was cleared are dropped. `Logger.setTap` runs on Logger's serial write queue, after every line
    /// queued before it.
    private var tapGeneration = 0
    private var isListening = false
    private var windowAdmissionCheckbox: NSButton!
    private var filterWindowAdmission = false
    private static let logFont = NSFont.userFixedPitchFont(ofSize: 11)!
    private static let levels: [LogLevel] = [.debug, .info, .warning, .error]
    private static let defaultAttrs: [NSAttributedString.Key: Any] = [.font: logFont, .foregroundColor: NSColor.labelColor]
    /// Lines kept while the window is open. A trim rebuilds the whole text, so it waits for `trimSlack` extra lines,
    /// and it waits while the reader is scrolled up, where dropping lines above would shift what they are reading.
    private static let maxEntries = 10_000
    private static let trimSlack = 2_000

    convenience init() {
        self.init(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 750),
                  styleMask: [.titled, .utilityWindow, .closable, .miniaturizable, .resizable],
                  backing: .buffered, defer: false)
        setupWindow()
        setupView()
        // Keep the persisted frame key stable to preserve the user's window placement.
        setFrameAutosaveNameSafely("DebugWindow")
        Self.shared = self
    }

    private func setupWindow() {
        applySecondaryWindowChrome(NSLocalizedString("Debug Logs", comment: ""), hiddenTitlebar: false)
        minSize = NSSize(width: 400, height: 300)
    }

    private static func colorForLevel(_ level: LogLevel) -> NSColor {
        switch level {
            case .debug: return .systemGreen
            case .info: return .systemBlue
            case .warning: return .systemOrange
            case .error: return .systemRed
        }
    }

    private static func colorDot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }

    private func setupView() {
        let filterLabel = NSTextField(labelWithString: "Log Level:")
        filterLabel.translatesAutoresizingMaskIntoConstraints = false
        filterControl = NSSegmentedControl(labels: ["Debug", "Info", "Warning", "Error"],
                                           trackingMode: .selectOne, target: nil, action: nil)
        filterControl.translatesAutoresizingMaskIntoConstraints = false
        filterControl.selectedSegment = 0
        filterControl.onAction = { [weak self] _ in self?.filterChanged() }
        for i in 0..<Self.levels.count {
            filterControl.setImage(Self.colorDot(Self.colorForLevel(Self.levels[i])), forSegment: i)
            filterControl.setImageScaling(.scaleProportionallyDown, forSegment: i)
        }
        windowAdmissionCheckbox = NSButton(checkboxWithTitle: "Accepted/Rejected windows", target: nil, action: nil)
        windowAdmissionCheckbox.translatesAutoresizingMaskIntoConstraints = false
        windowAdmissionCheckbox.onAction = { [weak self] _ in self?.windowAdmissionFilterChanged() }
        let filterRow = NSStackView(views: [filterLabel, filterControl, windowAdmissionCheckbox])
        filterRow.translatesAutoresizingMaskIntoConstraints = false
        filterRow.orientation = .horizontal
        filterRow.spacing = 8
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.backgroundColor = .textBackgroundColor
        textView = NSTextView()
        textView.isEditable = false
        textView.font = Self.logFont
        textView.isHorizontallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer!.widthTracksTextView = false
        textView.textContainer!.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.backgroundColor = .textBackgroundColor
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrollViewDidScroll),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        copyLogsButton = NSButton(title: "Copy all", target: nil, action: nil)
        copyLogsButton.translatesAutoresizingMaskIntoConstraints = false
        copyLogsButton.bezelStyle = .rounded
        copyLogsButton.controlSize = .small
        copyLogsButton.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        copyLogsButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyLogsButton.imagePosition = .imageLeading
        copyLogsButton.onAction = { [weak self] _ in self?.copyAllLogs() }
        let clearLogsButton = NSButton(title: "Clear logs", target: nil, action: nil)
        clearLogsButton.translatesAutoresizingMaskIntoConstraints = false
        clearLogsButton.bezelStyle = .rounded
        clearLogsButton.controlSize = .small
        clearLogsButton.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        clearLogsButton.onAction = { [weak self] _ in self?.clearLogs() }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(filterRow)
        container.addSubview(scrollView)
        container.addSubview(copyLogsButton)
        container.addSubview(clearLogsButton)
        contentView = container
        let padding: CGFloat = 12
        NSLayoutConstraint.activate([
            filterRow.topAnchor.constraint(equalTo: container.topAnchor, constant: padding),
            filterRow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: padding),
            scrollView.topAnchor.constraint(equalTo: filterRow.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: padding),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -padding),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -padding),
            copyLogsButton.centerYAnchor.constraint(equalTo: filterRow.centerYAnchor),
            clearLogsButton.centerYAnchor.constraint(equalTo: filterRow.centerYAnchor),
            clearLogsButton.leadingAnchor.constraint(greaterThanOrEqualTo: filterRow.trailingAnchor, constant: 16),
            copyLogsButton.leadingAnchor.constraint(equalTo: clearLogsButton.trailingAnchor, constant: 24),
            copyLogsButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -padding),
        ])
    }

    private func startListening() {
        guard !isListening else { return }
        installTap()
        // Capture every level, including tab-detection decisions, regardless of the `--logs=` level.
        Logger.minLevel = .debug
        isListening = true
    }

    private func installTap() {
        tapGeneration += 1
        let generation = tapGeneration
        Logger.setTap { [weak self] level, message in
            DispatchQueue.main.async { self?.appendEntry(level, message, generation) }
        }
    }

    private func stopListening() {
        guard isListening else { return }
        Logger.setTap(nil)
        Logger.initialize()
        isListening = false
    }

    private func filterChanged() {
        selectedMinLevel = Self.levels[filterControl.selectedSegment]
        rebuildText()
    }

    private func windowAdmissionFilterChanged() {
        filterWindowAdmission = windowAdmissionCheckbox.state == .on
        rebuildText()
    }

    private func shouldShowEntry(_ level: LogLevel, _ message: String) -> Bool {
        level >= selectedMinLevel &&
            (!filterWindowAdmission || message.contains("surface accepted") || message.contains("surface not admitted"))
    }

    private func attributedLine(_ text: String, _ level: LogLevel) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: Self.defaultAttrs)
        guard let range = text.range(of: level.word) else { return result }
        result.addAttribute(.foregroundColor, value: Self.colorForLevel(level),
                            range: NSRange(range, in: text))
        return result
    }

    private func rebuildText() {
        let filtered = entries.filter { shouldShowEntry($0.0, $0.1) }
        let result = NSMutableAttributedString()
        for (i, entry) in filtered.enumerated() {
            if i > 0 { result.append(NSAttributedString(string: "\n", attributes: Self.defaultAttrs)) }
            result.append(attributedLine(entry.1, entry.0))
        }
        textView.textStorage?.setAttributedString(result)
        if isAutoScrolling {
            scrollToBottom()
        }
    }

    private func appendEntry(_ level: LogLevel, _ message: String, _ generation: Int) {
        guard isListening, generation == tapGeneration else { return }
        entries.append((level, message))
        if isAutoScrolling, entries.count > Self.maxEntries + Self.trimSlack {
            entries.removeFirst(entries.count - Self.maxEntries)
            rebuildText()
            return
        }
        guard shouldShowEntry(level, message) else { return }
        let prefix = (textView.textStorage?.length ?? 0) == 0 ? "" : "\n"
        textView.textStorage?.append(attributedLine(prefix + message, level))
        if isAutoScrolling {
            scrollToBottom()
        }
    }

    #if DEBUG
    /// Snapshot mode feeds lines the way the tap delivers them and reads back what the window keeps.
    static var debugLimits: (maxEntries: Int, trimSlack: Int) { (maxEntries, trimSlack) }
    var debugEntries: [String] { entries.map { $0.1 } }
    func debugAppend(_ message: String) { appendEntry(.debug, message, tapGeneration) }
    #endif

    private func copyAllLogs() {
        // copy the full unfiltered buffer, so a shared log isn't missing lines hidden by the level filter
        let text = entries.map { $0.1 }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copyLogsButton.title = "Copied!"
        copyLogsButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        copyFeedbackTimer?.invalidate()
        copyFeedbackTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in self?.resetCopyFeedback() }
    }

    private func clearLogs() {
        if isListening { installTap() }
        entries.removeAll()
        textView.textStorage?.setAttributedString(NSAttributedString())
        scrollView.contentView.setBoundsOrigin(.zero)
        isAutoScrolling = true
        resetCopyFeedback()
    }

    private func resetCopyFeedback() {
        copyFeedbackTimer?.invalidate()
        copyFeedbackTimer = nil
        copyLogsButton.title = "Copy all"
        copyLogsButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
    }

    private func scrollToBottom() {
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let clipView = scrollView.contentView
        let maxY = textView.frame.height - clipView.bounds.height
        guard maxY > 0 else { return }
        isPerformingAutoScroll = true
        clipView.setBoundsOrigin(NSPoint(x: clipView.bounds.origin.x, y: maxY))
        isPerformingAutoScroll = false
    }

    // periphery:ignore:parameters notification - NotificationCenter selector signature
    @objc private func scrollViewDidScroll(_ notification: Notification) {
        guard !isPerformingAutoScroll else { return }
        let clipView = scrollView.contentView
        isAutoScrolling = clipView.bounds.origin.y + clipView.bounds.height >= textView.frame.height - 1
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        startListening()
        super.makeKeyAndOrderFront(sender)
    }

    override func close() {
        stopListening()
        clearLogs()
        selectedMinLevel = .debug
        filterControl.selectedSegment = 0
        filterWindowAdmission = false
        windowAdmissionCheckbox.state = .off
        hideAppIfLastWindowIsClosed()
        super.close()
    }
}

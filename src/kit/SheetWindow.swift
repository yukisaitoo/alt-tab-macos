import Cocoa

class SheetWindow: NSWindow {
    override var canBecomeKey: Bool { true }

    static let width = CGFloat(500)
    private let separator = NSBox()
    var doneButton: NSButton!

    convenience init() {
        self.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        makeDoneButton()
        setupView()
    }

    func setupView() {
        let contentView = makeContentView()
        let view = NSStackView()
        view.orientation = .vertical
        view.alignment = .centerX
        view.spacing = TableGroupSetView.spacing
        view.addArrangedSubview(contentView)
        contentView.topAnchor.constraint(equalTo: view.topAnchor, constant: TableGroupSetView.padding).isActive = true
        contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -TableGroupSetView.padding).isActive = true
        contentView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: TableGroupSetView.padding).isActive = true
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
        view.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalToConstant: SheetWindow.width + TableGroupSetView.leftRightPadding).isActive = true
        separator.topAnchor.constraint(equalTo: contentView.bottomAnchor, constant: TableGroupSetView.padding).isActive = true
        view.addArrangedSubview(doneButton)
        doneButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -TableGroupSetView.padding).isActive = true
        doneButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -TableGroupSetView.padding).isActive = true
        self.contentView = view
    }

    func makeContentView() -> NSView {
        return NSView()
    }

    /// The Return key makes it the default button, which macOS draws prominent on its own.
    private func makeDoneButton() {
        doneButton = NSButton(title: NSLocalizedString("Done", comment: ""), target: self, action: #selector(cancel))
        doneButton.keyEquivalent = "\r"
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        doneButton.setContentHuggingPriority(.required, for: .horizontal)
    }

    // allow to close with the escape key
    // periphery:ignore:parameters sender - responder-chain signature (Esc closes the sheet)
    @objc func cancel(_ sender: Any?) {
        sheetParent!.endSheet(self)
    }
}

extension NSAlert {
    /// Attaches the alert to `window`, or to the sheet already on it, when it is on screen; otherwise
    /// the alert is app-modal.
    func present(attachedTo window: NSWindow?, _ completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let parent = Self.sheetParent(window) else { return completion(runModal()) }
        beginSheetModal(for: parent, completionHandler: completion)
    }

    /// The same, for callers that need the answer before returning: the sheet runs its own modal loop.
    /// An aborted loop (`NSApp.abortModal`) answers `.abort`, which no caller treats as a button.
    func runAttached(to window: NSWindow?) -> NSApplication.ModalResponse {
        guard let parent = Self.sheetParent(window) else { return runModal() }
        beginSheetModal(for: parent) { [weak self] response in
            guard NSApp.modalWindow === self?.window else { return }
            NSApp.stopModal(withCode: response)
        }
        return NSApp.runModal(for: self.window)
    }

    private static func sheetParent(_ window: NSWindow?) -> NSWindow? {
        guard var parent = window, parent.isVisible else { return nil }
        while let sheet = parent.attachedSheet { parent = sheet }
        return parent
    }
}

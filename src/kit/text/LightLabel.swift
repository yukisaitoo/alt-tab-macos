import Cocoa

/// A single-line, read-only label: an `NSView` whose `draw(_:)` renders its text with `NSAttributedString.draw(in:)`
/// (CoreText), instead of an `NSTextField` and its cell and TextKit machinery. The Settings row titles use it
/// (`TableGroupView.addRow`). No editing, selection, focus ring or IME; accessibility registers it as `.staticText`.
final class LightLabel: NSView {
    private static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private static let paragraphStyle: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.alignment = .left
        p.lineBreakMode = .byTruncatingTail
        return p
    }()
    var stringValue: String = "" {
        didSet {
            guard stringValue != oldValue else { return }
            invalidateContentCache()
            setAccessibilityLabel(stringValue)
        }
    }
    private var cachedIntrinsicSize: NSSize?

    init(_ string: String = "") {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        if !string.isEmpty {
            stringValue = string
            setAccessibilityLabel(string)
        }
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func isAccessibilityElement() -> Bool { true }

    private func invalidateContentCache() {
        cachedIntrinsicSize = nil
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private func renderedAttributedString() -> NSAttributedString {
        NSAttributedString(string: stringValue, attributes: [
            .font: Self.font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: Self.paragraphStyle,
        ])
    }

    override var intrinsicContentSize: NSSize {
        if let cachedIntrinsicSize { return cachedIntrinsicSize }
        let measured = stringValue.isEmpty ? NSSize(width: 0, height: Self.font.ascender - Self.font.descender) : renderedAttributedString().size()
        let size = NSSize(width: ceil(measured.width), height: ceil(measured.height))
        cachedIntrinsicSize = size
        return size
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !stringValue.isEmpty else { return }
        let attr = renderedAttributedString()
        // `draw(in:)` starts at the rect's top (y = 0 in this flipped view), so the text is centred by hand
        let textSize = attr.size()
        attr.draw(in: NSRect(x: 0, y: max(0, (bounds.height - textSize.height) / 2), width: bounds.width, height: textSize.height))
    }
}

import Cocoa

/// A single-line, read-only label: an `NSView` whose `draw(_:)` renders its text with `NSAttributedString.draw(in:)`
/// (CoreText), instead of an `NSTextField` and its cell and TextKit machinery. The Settings row titles use it
/// (`TableGroupView.addRow`). No editing, selection, focus ring or IME; accessibility registers it as `.staticText`.
final class LightLabel: NSView {
    var stringValue: String = "" {
        didSet {
            guard stringValue != oldValue else { return }
            invalidateContentCache()
            setAccessibilityLabel(stringValue)
        }
    }

    var textColor: NSColor = .labelColor {
        didSet { if textColor != oldValue { needsDisplay = true } }
    }
    var font: NSFont = NSFont.systemFont(ofSize: NSFont.systemFontSize) {
        didSet {
            guard font != oldValue else { return }
            invalidateContentCache()
        }
    }
    var alignment: NSTextAlignment = .left {
        didSet { if alignment != oldValue { needsDisplay = true } }
    }
    var lineBreakMode: NSLineBreakMode = .byTruncatingTail {
        didSet {
            guard lineBreakMode != oldValue else { return }
            invalidateContentCache()
        }
    }
    private var cachedIntrinsicSize: NSSize?
    private var lastIntrinsicWidth: CGFloat = -1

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

    private func paragraphStyle() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        p.lineBreakMode = lineBreakMode
        return p
    }

    private func renderedAttributedString() -> NSAttributedString {
        NSAttributedString(string: stringValue, attributes: [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle(),
        ])
    }

    override var intrinsicContentSize: NSSize {
        if let cached = cachedIntrinsicSize, lastIntrinsicWidth == bounds.width {
            return cached
        }
        guard !stringValue.isEmpty else {
            let size = NSSize(width: 0, height: ceil(font.ascender - font.descender))
            cachedIntrinsicSize = size
            lastIntrinsicWidth = bounds.width
            return size
        }
        let measured = renderedAttributedString().size()
        let size = NSSize(width: ceil(measured.width), height: ceil(measured.height))
        cachedIntrinsicSize = size
        lastIntrinsicWidth = bounds.width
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

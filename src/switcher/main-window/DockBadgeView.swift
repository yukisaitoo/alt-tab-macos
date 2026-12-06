import Cocoa

/// The red Dock badge (unread count) drawn on a switcher tile's app icon.
class DockBadgeView: NSView {
    private struct BadgeSizing {
        static let containerFromIconRatio = CGFloat(0.43)
        static let textFromContainerRatio = CGFloat(0.57)
        static let minContainerHeight = CGFloat(11)
        static let minTextHeight = CGFloat(8)
        static let maxTextHeight = CGFloat(18)
        static let horizontalPaddingRatio = CGFloat(0.10)
        static let minHorizontalPadding = CGFloat(2)
        static let maxDigits = 4
    }

    static func badgeBaseSize(forIconSize iconSize: CGFloat) -> CGFloat {
        max((iconSize * BadgeSizing.containerFromIconRatio).rounded(), BadgeSizing.minContainerHeight)
    }

    let badgeSize: CGFloat
    private let fillColor = NSColor(srgbRed: 1, green: 0.25, blue: 0.2, alpha: 0.9)
    private let textColor = NSColor.white
    private let badgeFont: NSFont
    private let containerHeight: CGFloat
    private let horizontalPadding: CGFloat
    private var text = ""
    private var attributedText: NSAttributedString
    private var textSize: NSSize
    /// "8888": every count up to `maxDigits` fits it, so a changing count never moves the badge.
    private let widestDigitsWidth: CGFloat

    init(badgeSize: CGFloat) {
        self.badgeSize = badgeSize
        let metrics = Self.badgeMetrics(badgeSize)
        containerHeight = metrics.containerHeight
        horizontalPadding = Self.horizontalPadding(metrics.containerHeight)
        badgeFont = NSFont.systemFont(ofSize: metrics.textHeight)
        text = "0"
        attributedText = NSAttributedString(string: text, attributes: [.font: badgeFont, .foregroundColor: textColor])
        textSize = attributedText.size()
        let widest = String(repeating: "8", count: BadgeSizing.maxDigits)
        widestDigitsWidth = NSAttributedString(string: widest, attributes: [.font: badgeFont]).size().width
        super.init(frame: .zero)
        frame.size = frameSize(textWidth: widestDigitsWidth)
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    /// A label longer than `maxDigits` shows as an empty badge. One wider than "8888" ("WWWW", emoji) widens
    /// the frame, which the caller re-anchors.
    func setText(_ newText: String) {
        let newText = newText.count <= BadgeSizing.maxDigits ? newText : ""
        guard newText != text else { return }
        text = newText
        attributedText = NSAttributedString(string: newText, attributes: [.font: badgeFont, .foregroundColor: textColor])
        textSize = attributedText.size()
        frame.size = frameSize(textWidth: max(textSize.width, widestDigitsWidth))
        needsDisplay = true
    }

    #if DEBUG
    /// The width the drawn pill needs for the current label.
    var debugTextWidthWithPadding: CGFloat { textSize.width + horizontalPadding * 2 }
    #endif

    override func draw(_ dirtyRect: NSRect) {
        let size = frameSize(textWidth: textSize.width)
        let rect = NSRect(x: (frame.width - size.width).rounded(), y: 0, width: size.width, height: size.height)
        fillColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        attributedText.draw(at: NSPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2))
    }

    private func frameSize(textWidth: CGFloat) -> NSSize {
        let width = max(containerHeight, textWidth + horizontalPadding * 2)
        return NSSize(width: ceil(width), height: ceil(containerHeight))
    }

    private static func horizontalPadding(_ height: CGFloat) -> CGFloat {
        max(BadgeSizing.minHorizontalPadding, (height * BadgeSizing.horizontalPaddingRatio).rounded())
    }

    /// `badgeBaseSize` already floors the size, but `init` takes any value, so the floor is applied here too.
    private static func badgeMetrics(_ size: CGFloat) -> (containerHeight: CGFloat, textHeight: CGFloat) {
        let rawContainerHeight = max(BadgeSizing.minContainerHeight, size.rounded())
        let textHeight = min(max((rawContainerHeight * BadgeSizing.textFromContainerRatio).rounded(), BadgeSizing.minTextHeight), BadgeSizing.maxTextHeight)
        let compactContainerHeight = (textHeight / BadgeSizing.textFromContainerRatio).rounded(.up)
        return (min(rawContainerHeight, compactContainerHeight), textHeight)
    }
}

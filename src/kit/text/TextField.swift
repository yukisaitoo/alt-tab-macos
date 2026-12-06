import Cocoa

class TextField: NSTextField {
    // NSTextField has 2px insets left and right by default; we remove those
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    convenience init(_ labelWithString: String) {
        self.init(labelWithString: labelWithString)
        translatesAutoresizingMaskIntoConstraints = false
    }
}

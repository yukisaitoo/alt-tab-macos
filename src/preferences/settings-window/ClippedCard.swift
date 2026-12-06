import Cocoa

/// A rounded card that clips what it holds to its shape.
class ClippedCard: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        // The layer only clips the content to the card's rounded shape; the native card draws the background.
        layer?.cornerRadius = TableGroupView.cardCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        let card = TableGroupView.makeCard()
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }
}

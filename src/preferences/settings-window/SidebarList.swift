import Cocoa

/// The separator between the Exceptions page's list and its editor.
let sidebarSeparatorWidth = CGFloat(1)

func sidebarSeparatorView() -> NSBox {
    let separator = NSBox()
    separator.boxType = .separator
    separator.translatesAutoresizingMaskIntoConstraints = false
    return separator
}

/// Builds the [sidebar | 1pt separator | editor] horizontal chassis of the Exceptions page. Callers are responsible
/// for pinning a fixed width on `sidebar` and `editor`. Sidebar, separator and editor heights are tied, and the
/// content is pinned to all four edges of the returned `SidebarListContainer`.
func makeSidebarEditorContainer(sidebar: NSView, editor: NSView, minHeight: CGFloat) -> SidebarListContainer {
    let separator = sidebarSeparatorView()
    separator.widthAnchor.constraint(equalToConstant: sidebarSeparatorWidth).isActive = true
    let content = NSStackView(views: [sidebar, separator, editor])
    content.orientation = .horizontal
    content.alignment = .top
    content.spacing = 0
    content.translatesAutoresizingMaskIntoConstraints = false
    sidebar.heightAnchor.constraint(equalTo: editor.heightAnchor).isActive = true
    // a vertical separator box is otherwise only a few points tall under `.top` alignment
    separator.heightAnchor.constraint(equalTo: sidebar.heightAnchor).isActive = true
    let container = SidebarListContainer()
    container.widthAnchor.constraint(equalToConstant: SettingsWindow.contentWidth).isActive = true
    container.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight).isActive = true
    container.addSubview(content)
    NSLayoutConstraint.activate([
        content.topAnchor.constraint(equalTo: container.topAnchor),
        content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    return container
}

/// A rounded card that clips what it holds to its shape.
class SidebarListContainer: NSView {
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

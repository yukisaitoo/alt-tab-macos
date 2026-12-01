import Foundation

/// Dock hover previews' timings, geometry and decisions over plain values, so they are testable without the
/// Dock (see `DockPreviewsRulesSpecs.md`). `DockPreviews` feeds them live values.
enum DockPreviewsRules {
    static let hoverDelay = 0.2
    static let checkInterval = 0.2
    static let leaveGrace = 0.25
    /// A hover notification older than this no longer keeps the panel open: its read failed or never came back.
    static let hoverPendingTimeout = 1.0
    /// A mouse-down this long before the hover began still counts: the Dock can repeat its notification
    /// after a click, which restarts the wait.
    static let clickMargin = 0.3
    static let gap = CGFloat(8)
    static let pointerSlop = CGFloat(8)

    /// The app under the pointer in the Dock, with its icon in Cocoa coordinates.
    struct Hover: Equatable {
        let pid: pid_t
        let icon: CGRect
    }

    enum Outcome: Equatable {
        case ignore
        case show
        /// A click or drag happened: don't show, and don't show this app again until the pointer leaves its icon.
        case dismiss
    }

    // MARK: - Geometry

    /// Accessibility frames are top-left based on the primary screen; Cocoa frames are bottom-left.
    static func cocoaRect(axFrame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: axFrame.minX, y: primaryScreenHeight - axFrame.maxY, width: axFrame.width, height: axFrame.height)
    }

    /// A Dock taller than wide is on a side, left or right by which half of the screen it is in. Holds while an
    /// auto-hidden Dock is hidden or sliding, when only its position is off.
    static func dockEdge(listFrame: CGRect, screen: CGRect) -> DockEdge {
        guard listFrame.height > listFrame.width else { return .bottom }
        return listFrame.midX < screen.midX ? .left : .right
    }

    static func isPointer(_ point: CGPoint, onItem item: CGRect) -> Bool {
        item.insetBy(dx: -pointerSlop, dy: -pointerSlop).contains(point)
    }

    /// The panel, the icon, and the strip between them across the icon's extent.
    static func keepOpenRegions(icon: CGRect, panel: CGRect, edge: DockEdge) -> [CGRect] {
        let strip: CGRect
        switch edge {
            case .left: strip = CGRect(x: icon.maxX, y: icon.minY, width: max(0, panel.minX - icon.maxX), height: icon.height)
            case .right: strip = CGRect(x: panel.maxX, y: icon.minY, width: max(0, icon.minX - panel.maxX), height: icon.height)
            case .bottom: strip = CGRect(x: icon.minX, y: icon.maxY, width: icon.width, height: max(0, panel.minY - icon.maxY))
        }
        return [panel, icon.insetBy(dx: -pointerSlop, dy: -pointerSlop), strip]
    }

    // MARK: - Decisions

    /// What a Dock read, done `waited` seconds after the latest hover notification, leads to. A read that no
    /// longer matches the pointer is stale; the shown app is a duplicate notification; the dismissed app needs
    /// the pointer to leave its icon first.
    static func outcome(hoveredPid: pid_t?, pointerOnItem: Bool, mouseDownAge: Double, waited: Double,
                        buttonHeld: Bool, dismissedPid: pid_t?, shownPid: pid_t?) -> Outcome {
        guard let hoveredPid, pointerOnItem, hoveredPid != shownPid, hoveredPid != dismissedPid else { return .ignore }
        if buttonHeld || mouseDownAge < waited + clickMargin { return .dismiss }
        return .show
    }

    /// Whether the open panel stays: the pointer is in one of `keepOpenRegions`, or a new hover is on its way
    /// (moving along the Dock leaves the shown icon before the next panel is ready).
    static func keepsOpen(pointer: CGPoint, icon: CGRect, panel: CGRect, edge: DockEdge, hoverPending: Bool) -> Bool {
        hoverPending || keepOpenRegions(icon: icon, panel: panel, edge: edge).contains { $0.contains(pointer) }
    }

    /// The dismissed app is forgotten once the pointer is off its icon.
    static func keepsDismissed(_ dismissed: Hover, pointer: CGPoint) -> Bool {
        isPointer(pointer, onItem: dismissed.icon)
    }
}

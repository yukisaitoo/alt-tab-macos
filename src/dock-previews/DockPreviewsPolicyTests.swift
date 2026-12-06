import XCTest

/// Documents Dock hover previews' geometry and decisions by pinning `DockPreviewsPolicy`.
/// Groups: A coordinates · B Dock edge · C pointer on an icon · D keeping the panel open · E read outcome
final class DockPreviewsPolicyTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let leftIcon = CGRect(x: 4, y: 400, width: 40, height: 40)
    private let leftPanel = CGRect(x: 52, y: 300, width: 300, height: 240)

    private func outcome(hovered: pid_t = 1, onItem: Bool = true, mouseDownAge: Double = 10, waited: Double = 0.2,
                         buttonHeld: Bool = false, dismissed: pid_t? = nil, shown: pid_t? = nil) -> DockPreviewsPolicy.Outcome {
        DockPreviewsPolicy.outcome(hoveredPid: hovered, pointerOnItem: onItem, mouseDownAge: mouseDownAge, waited: waited,
            buttonHeld: buttonHeld, dismissedPid: dismissed, shownPid: shown)
    }

    // MARK: - A. Coordinates

    func testAccessibilityFrameIsFlippedAgainstThePrimaryScreen() {
        let flipped = DockPreviewsPolicy.cocoaRect(axFrame: CGRect(x: 4, y: 100, width: 40, height: 50), primaryScreenHeight: 900)
        XCTAssertEqual(flipped, CGRect(x: 4, y: 750, width: 40, height: 50))
    }

    // MARK: - B. Dock edge

    func testWideDockIsAtTheBottom() {
        XCTAssertEqual(DockPreviewsPolicy.dockEdge(listFrame: CGRect(x: 400, y: 0, width: 600, height: 60), screen: screen), .bottom)
    }

    func testTallDockOnTheLeftHalfIsLeft() {
        XCTAssertEqual(DockPreviewsPolicy.dockEdge(listFrame: CGRect(x: 0, y: 200, width: 50, height: 500), screen: screen), .left)
    }

    func testTallDockOnTheRightHalfIsRight() {
        XCTAssertEqual(DockPreviewsPolicy.dockEdge(listFrame: CGRect(x: 1390, y: 200, width: 50, height: 500), screen: screen), .right)
    }

    func testHiddenSideDocksKeepTheirEdge() {
        XCTAssertEqual(DockPreviewsPolicy.dockEdge(listFrame: CGRect(x: -48, y: 200, width: 50, height: 500), screen: screen), .left)
        XCTAssertEqual(DockPreviewsPolicy.dockEdge(listFrame: CGRect(x: 1438, y: 200, width: 50, height: 500), screen: screen), .right)
    }

    // MARK: - C. Pointer on an icon

    func testPointerWithinTheSlopIsOnTheIcon() {
        XCTAssertTrue(DockPreviewsPolicy.isPointer(CGPoint(x: 50, y: 420), onItem: leftIcon))
        XCTAssertTrue(DockPreviewsPolicy.isPointer(CGPoint(x: 20, y: 395), onItem: leftIcon))
    }

    func testPointerBeyondTheSlopIsOff() {
        XCTAssertFalse(DockPreviewsPolicy.isPointer(CGPoint(x: 60, y: 420), onItem: leftIcon))
        XCTAssertFalse(DockPreviewsPolicy.isPointer(CGPoint(x: 20, y: 380), onItem: leftIcon))
    }

    // MARK: - D. Keeping the panel open

    func testPointerInThePanelKeepsItOpen() {
        XCTAssertTrue(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 200, y: 310), icon: leftIcon, panel: leftPanel, edge: .left, hoverPending: false))
    }

    func testPointerInTheGapBesideTheIconKeepsItOpen() {
        XCTAssertTrue(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 51, y: 405), icon: leftIcon, panel: leftPanel, edge: .left, hoverPending: false))
    }

    func testGapStripsForBottomAndRightDocks() {
        let bottomIcon = CGRect(x: 600, y: 4, width: 40, height: 40)
        let bottomPanel = CGRect(x: 470, y: 52, width: 300, height: 240)
        XCTAssertTrue(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 620, y: 51), icon: bottomIcon, panel: bottomPanel, edge: .bottom, hoverPending: false))
        let rightIcon = CGRect(x: 1396, y: 400, width: 40, height: 40)
        let rightPanel = CGRect(x: 1088, y: 300, width: 300, height: 240)
        XCTAssertTrue(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 1389, y: 420), icon: rightIcon, panel: rightPanel, edge: .right, hoverPending: false))
    }

    func testPointerElsewhereLetsItClose() {
        XCTAssertFalse(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 700, y: 450), icon: leftIcon, panel: leftPanel, edge: .left, hoverPending: false))
        XCTAssertFalse(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 20, y: 200), icon: leftIcon, panel: leftPanel, edge: .left, hoverPending: false))
    }

    func testPendingHoverKeepsItOpen() {
        XCTAssertTrue(DockPreviewsPolicy.keepsOpen(pointer: CGPoint(x: 20, y: 200), icon: leftIcon, panel: leftPanel, edge: .left, hoverPending: true))
    }

    // MARK: - E. Read outcome

    func testRunningAppUnderThePointerShows() {
        XCTAssertEqual(outcome(), .show)
    }

    func testStaleReadIsIgnored() {
        XCTAssertEqual(outcome(onItem: false), .ignore)
    }

    func testAlreadyShownAppIsIgnored() {
        XCTAssertEqual(outcome(shown: 1), .ignore)
        XCTAssertEqual(outcome(shown: 2), .show)
    }

    func testDismissedAppIsIgnored() {
        XCTAssertEqual(outcome(dismissed: 1), .ignore)
        XCTAssertEqual(outcome(dismissed: 2), .show)
    }

    func testRecentClickDismisses() {
        XCTAssertEqual(outcome(mouseDownAge: 0.1), .dismiss)
        XCTAssertEqual(outcome(mouseDownAge: 0.45, waited: 0.2), .dismiss)
        XCTAssertEqual(outcome(mouseDownAge: 0.6, waited: 0.2), .show)
    }

    func testHeldButtonDismisses() {
        XCTAssertEqual(outcome(buttonHeld: true), .dismiss)
    }
}

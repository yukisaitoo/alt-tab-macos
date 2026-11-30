import XCTest

/// Documents the per-app window panel's sizes and placement by pinning `AppWindowsPanelLayout`.
/// Groups: A thumbnail size · B tile width · C centered placement · D Dock placement
final class AppWindowsPanelLayoutTests: XCTestCase {
    private let box = CGSize(width: 280, height: 180)
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    // MARK: - A. Thumbnail size

    func testLandscapeWindowFillsTheBoxHeight() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 1200, height: 900), maxBox: box), CGSize(width: 240, height: 180))
    }

    func testVeryWideWindowIsLimitedByTheBoxWidth() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 2800, height: 900), maxBox: box), CGSize(width: 280, height: 90))
    }

    func testPortraitWindowKeepsItsAspectRatio() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 600, height: 1200), maxBox: box), CGSize(width: 90, height: 180))
    }

    func testUnknownOrEmptySizeGetsTheWholeBox() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: nil, maxBox: box), box)
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 0, height: 500), maxBox: box), box)
    }

    // MARK: - B. Tile width

    func testNarrowThumbnailGetsTheMinimumTileWidth() {
        XCTAssertEqual(AppWindowsPanelLayout.tileWidth(thumbnailWidth: 90), AppWindowsPanelLayout.minTileWidth + 2 * AppWindowsPanelLayout.tileInset)
    }

    func testWideThumbnailSetsTheTileWidth() {
        XCTAssertEqual(AppWindowsPanelLayout.tileWidth(thumbnailWidth: 240), 240 + 2 * AppWindowsPanelLayout.tileInset)
    }

    // MARK: - C. Centered placement

    func testCenteredInTheScreen() {
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 400, height: 300), anchor: .centered(screen: screen))
        XCTAssertEqual(origin, CGPoint(x: 520, y: 300))
    }

    func testCenteredOnASecondDisplay() {
        let second = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 400, height: 300), anchor: .centered(screen: second))
        XCTAssertEqual(origin, CGPoint(x: 2200, y: 190))
    }

    func testPanelLargerThanTheScreenSticksToTheTopLeft() {
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 2000, height: 1000), anchor: .centered(screen: screen))
        XCTAssertEqual(origin, CGPoint(x: 0, y: -100))
    }

    // MARK: - D. Dock placement

    func testBottomDockCentersAboveTheIcon() {
        let item = CGRect(x: 700, y: 0, width: 60, height: 60)
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 400, height: 300), anchor: .dockItem(item: item, edge: .bottom, gap: 10, screen: screen))
        XCTAssertEqual(origin, CGPoint(x: 530, y: 70))
    }

    func testBottomDockIconNearTheEdgeIsClampedToTheScreen() {
        let item = CGRect(x: 10, y: 0, width: 60, height: 60)
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 400, height: 300), anchor: .dockItem(item: item, edge: .bottom, gap: 10, screen: screen))
        XCTAssertEqual(origin, CGPoint(x: 0, y: 70))
    }

    func testLeftDockOpensToTheRight() {
        let item = CGRect(x: 0, y: 400, width: 60, height: 60)
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 400, height: 300), anchor: .dockItem(item: item, edge: .left, gap: 10, screen: screen))
        XCTAssertEqual(origin, CGPoint(x: 70, y: 280))
    }

    func testRightDockOpensToTheLeft() {
        let item = CGRect(x: 1380, y: 400, width: 60, height: 60)
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: 400, height: 300), anchor: .dockItem(item: item, edge: .right, gap: 10, screen: screen))
        XCTAssertEqual(origin, CGPoint(x: 970, y: 280))
    }
}

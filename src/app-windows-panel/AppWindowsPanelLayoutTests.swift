import XCTest

/// Documents the per-app window panel's sizes and placement by pinning `AppWindowsPanelLayout`.
/// Groups: A thumbnail size · B tile width · C centered placement · D Dock placement · E height limit
final class AppWindowsPanelLayoutTests: XCTestCase {
    private let box = CGSize(width: 280, height: 180)
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    // MARK: - A. Thumbnail size

    func testLandscapeWindowFillsTheBoxHeight() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 1200, height: 900)), CGSize(width: 240, height: 180))
    }

    func testVeryWideWindowIsLimitedByTheBoxWidth() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 2800, height: 900)), CGSize(width: 280, height: 90))
    }

    func testPortraitWindowKeepsItsAspectRatio() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 600, height: 1200)), CGSize(width: 90, height: 180))
    }

    func testUnknownOrEmptySizeGetsTheWholeBox() {
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: nil), box)
        XCTAssertEqual(AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 0, height: 500)), box)
    }

    // MARK: - B. Tile width

    func testVeryNarrowThumbnailGetsTheMinimumTileWidth() {
        XCTAssertEqual(AppWindowsPanelLayout.minTileWidth, 86)
        XCTAssertEqual(AppWindowsPanelLayout.tileWidth(thumbnailWidth: 50), AppWindowsPanelLayout.minTileWidth + 2 * AppWindowsPanelLayout.tileInset)
    }

    /// A FaceTime call's window is portrait: its thumbnail is 108pt wide, and the tile only adds its insets.
    func testPortraitThumbnailSetsTheTileWidth() {
        let thumbnail = AppWindowsPanelLayout.thumbnailSize(windowSize: CGSize(width: 600, height: 1000))
        XCTAssertEqual(thumbnail.width, 108)
        XCTAssertEqual(AppWindowsPanelLayout.tileWidth(thumbnailWidth: thumbnail.width), 108 + 2 * AppWindowsPanelLayout.tileInset)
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

    func testPanelTallerThanAShortScreenSticksToTheTopLeft() {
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

    // MARK: - E. Height limit

    /// 252pt tiles at a 1152pt grid width: 4 per row (8 + 4 × 260 = 1048; a 5th would end at 1308).
    private let tile = CGFloat(252)
    private let gridWidth = CGFloat(1152)
    private var rowHeight: CGFloat { AppWindowsPanelLayout.tileHeight + AppWindowsPanelLayout.gridPadding }

    private func heightFor(rows: Int) -> CGFloat { AppWindowsPanelLayout.gridPadding + CGFloat(rows) * rowHeight }

    func testExactFitShowsEveryWindowWithNoLabel() {
        let grid = AppWindowsPanelLayout.grid(widths: Array(repeating: tile, count: 12), widthMax: gridWidth, heightMax: heightFor(rows: 3))
        XCTAssertEqual(grid.shownCount, 12)
        XCTAssertEqual(grid.hiddenCount, 0)
        XCTAssertEqual(grid.layout.rows.count, 3)
    }

    func testOneRowTooManyGivesTheLastKeptSlotToTheLabel() {
        let grid = AppWindowsPanelLayout.grid(widths: Array(repeating: tile, count: 12), widthMax: gridWidth, heightMax: heightFor(rows: 3) - 1)
        XCTAssertEqual(grid.shownCount, 7)
        XCTAssertEqual(grid.hiddenCount, 5)
        XCTAssertEqual(grid.layout.origins.count, 8)
        XCTAssertEqual(grid.layout.rows.count, 2)
        XCTAssertEqual(grid.layout.origins.last, CGPoint(x: 8 + 3 * (tile + 8), y: 8 + rowHeight))
    }

    func testHiddenCountIsEveryWindowThatDidNotFit() {
        let grid = AppWindowsPanelLayout.grid(widths: Array(repeating: tile, count: 30), widthMax: gridWidth, heightMax: heightFor(rows: 2))
        XCTAssertEqual(grid.shownCount + grid.hiddenCount, 30)
        XCTAssertEqual(grid.hiddenCount, 23)
    }

    func testGridNeverTallerThanItsRoom() {
        for height in stride(from: heightFor(rows: 1), through: 1200, by: 37) {
            let grid = AppWindowsPanelLayout.grid(widths: Array(repeating: tile, count: 40), widthMax: gridWidth, heightMax: height)
            XCTAssertLessThanOrEqual(grid.layout.maxY, height)
        }
    }

    func testNarrowLabelNeverStartsANewRow() {
        let widths: [CGFloat] = [172, 292, 172, 292, 172, 292, 172, 292]
        let grid = AppWindowsPanelLayout.grid(widths: widths, widthMax: 1000, heightMax: heightFor(rows: 1))
        XCTAssertEqual(grid.layout.rows, [[0, 1, 2, 3]])
        XCTAssertEqual(grid.shownCount, 3)
        XCTAssertEqual(grid.hiddenCount, 5)
    }

    func testAtLeastOneWindowOnAScreenShorterThanOneRow() {
        let grid = AppWindowsPanelLayout.grid(widths: Array(repeating: tile, count: 6), widthMax: gridWidth, heightMax: 100)
        XCTAssertEqual(AppWindowsPanelLayout.maxRows(heightMax: 100), 1)
        XCTAssertEqual(grid.shownCount, 3)
        XCTAssertEqual(grid.hiddenCount, 3)
    }

    /// With room for one row, the one window kept (292pt) and the label (98pt) share it only in 8 + 292 + 8 + 98 + 8
    /// = 414pt of grid: 80% of a 517.5pt screen. Below that the label takes a second row.
    func testNarrowScreenWithRoomForOneRowPutsTheLabelOnASecondRow() {
        XCTAssertEqual(AppWindowsPanelLayout.overflowTileWidth, 98)
        let narrow = AppWindowsPanelLayout.grid(widths: [292, 292], widthMax: 413, heightMax: heightFor(rows: 1))
        XCTAssertEqual(narrow.layout.rows, [[0], [1]])
        XCTAssertEqual(narrow.shownCount, 1)
        XCTAssertEqual(narrow.hiddenCount, 1)
        XCTAssertEqual(narrow.layout.maxY, heightFor(rows: 2))
        let wide = AppWindowsPanelLayout.grid(widths: [292, 292], widthMax: 518 * AppWindowsPanelLayout.maxWidthRatio, heightMax: heightFor(rows: 1))
        XCTAssertEqual(wide.layout.rows, [[0, 1]])
    }

    /// The two-row panel above is taller than its 426pt room above a bottom Dock, so it is moved down over the icon.
    func testNarrowScreenTwoRowPanelOverlapsABottomDockIcon() {
        let item = CGRect(x: 220, y: 4, width: 60, height: 66)
        let visible = CGRect(x: 0, y: 4, width: 500, height: 500)
        let anchor = AppWindowsPanelAnchor.dockItem(item: item, edge: .bottom, gap: 8, screen: visible)
        let grid = AppWindowsPanelLayout.grid(widths: [292, 292], widthMax: visible.width * AppWindowsPanelLayout.maxWidthRatio, heightMax: AppWindowsPanelLayout.heightMax(anchor: anchor))
        XCTAssertEqual(grid.layout.maxY, heightFor(rows: 2))
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: grid.layout.maxX, height: grid.layout.maxY), anchor: anchor)
        XCTAssertEqual(origin.y, visible.maxY - grid.layout.maxY)
        XCTAssertLessThan(origin.y, item.maxY)
    }

    func testBottomDockRoomStartsAboveTheIcon() {
        let item = CGRect(x: 700, y: 4, width: 60, height: 66)
        let anchor = AppWindowsPanelAnchor.dockItem(item: item, edge: .bottom, gap: 8, screen: CGRect(x: 0, y: 4, width: 1440, height: 871))
        XCTAssertEqual(AppWindowsPanelLayout.heightMax(anchor: anchor), 875 - 78)
    }

    func testWidthLimitIsAShareOfTheScreenWidth() {
        XCTAssertEqual(AppWindowsPanelLayout.widthMax(anchor: .centered(screen: screen)), 1152)
        XCTAssertEqual(AppWindowsPanelLayout.widthMax(anchor: .dockItem(item: .zero, edge: .left, gap: 8, screen: screen)), 1152)
    }

    func testBottomDockPanelNeverReachesTheIcon() {
        let item = CGRect(x: 700, y: 4, width: 60, height: 66)
        let visible = CGRect(x: 0, y: 4, width: 1440, height: 871)
        let anchor = AppWindowsPanelAnchor.dockItem(item: item, edge: .bottom, gap: 8, screen: visible)
        let grid = AppWindowsPanelLayout.grid(widths: Array(repeating: tile, count: 40), widthMax: gridWidth, heightMax: AppWindowsPanelLayout.heightMax(anchor: anchor))
        let origin = AppWindowsPanelLayout.panelOrigin(panelSize: CGSize(width: grid.layout.maxX, height: grid.layout.maxY), anchor: anchor)
        XCTAssertEqual(origin.y, item.maxY + 8)
        XCTAssertLessThanOrEqual(origin.y + grid.layout.maxY, visible.maxY)
    }

    /// One portrait window: the panel is its 120pt tile plus the grid padding, with no margin beside it.
    func testOnePortraitWindowPanelHugsItsTile() {
        let grid = AppWindowsPanelLayout.grid(widths: [120], widthMax: gridWidth, heightMax: heightFor(rows: 1))
        XCTAssertEqual(grid.layout.maxX, 8 + 120 + 8)
        XCTAssertEqual(grid.layout.origins, [CGPoint(x: 8, y: 8)])
    }

    func testSideDocksAndCenteredUseTheWholeHeight() {
        let item = CGRect(x: 0, y: 400, width: 60, height: 60)
        XCTAssertEqual(AppWindowsPanelLayout.heightMax(anchor: .dockItem(item: item, edge: .left, gap: 8, screen: screen)), 900)
        XCTAssertEqual(AppWindowsPanelLayout.heightMax(anchor: .dockItem(item: item, edge: .right, gap: 8, screen: screen)), 900)
        XCTAssertEqual(AppWindowsPanelLayout.heightMax(anchor: .centered(screen: screen)), 900)
    }
}

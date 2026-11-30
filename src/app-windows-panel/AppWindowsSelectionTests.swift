import XCTest

/// Documents which windows the per-app window panel lists, and their order, by pinning
/// `AppWindowsSelection.select` against `WindowState` / `ApplicationState` snapshots.
/// Groups: A which app · B filtering · C current Space · D order · E windowless placeholder
final class AppWindowsSelectionTests: XCTestCase {
    private struct Item {
        let id: String
        let window: WindowState
        let app: ApplicationState
    }

    private func item(_ id: String, pid: pid_t = 1, focus: Int = 0, creation: Int = 0, isMinimized: Bool = false,
                      isWindowless: Bool = false, isPhantom: Bool = false, isTabbed: Bool = false,
                      spaceIds: [UInt64] = [10], appHidden: Bool = false) -> Item {
        let window = WindowState(id: id, isPhantom: isPhantom, isWindowlessApp: isWindowless, isFullscreen: false,
            isMinimized: isMinimized, isTabbed: isTabbed, isOnAllSpaces: false, spaceIds: spaceIds, spaceIndexes: [],
            lastFocusOrder: focus, creationOrder: creation, title: id)
        return Item(id: id, window: window, app: ApplicationState(pid: pid, bundleIdentifier: nil, localizedName: nil, isHidden: appHidden))
    }

    private func select(_ items: [Item], pid: pid_t = 1, currentSpaceOnly: Bool = false, visible: [UInt64] = [10]) -> [String] {
        AppWindowsSelection.select(items, pid: pid, currentSpaceOnly: currentSpaceOnly, visibleSpaceIds: visible) { ($0.window, $0.app) }.map(\.id)
    }

    // MARK: - A. Which app

    func testOnlyTheRequestedAppsWindows() {
        XCTAssertEqual(select([item("a", pid: 1), item("b", pid: 2), item("c", pid: 1, focus: 1)]), ["a", "c"])
    }

    func testUnknownAppGivesNothing() {
        XCTAssertEqual(select([item("a", pid: 1)], pid: 9), [])
    }

    // MARK: - B. Filtering

    func testPhantomAndNonRepresentativeTabsAreDropped() {
        XCTAssertEqual(select([item("a"), item("phantom", focus: 1, isPhantom: true), item("tab", focus: 2, isTabbed: true)]), ["a"])
    }

    func testAllSpacesKeepsWindowsOnOtherSpaces() {
        XCTAssertEqual(select([item("here", spaceIds: [10]), item("there", focus: 1, spaceIds: [20])]), ["here", "there"])
    }

    // MARK: - C. Current Space

    func testCurrentSpaceDropsWindowsOnOtherSpaces() {
        XCTAssertEqual(select([item("here", spaceIds: [10]), item("there", focus: 1, spaceIds: [20])], currentSpaceOnly: true), ["here"])
    }

    func testCurrentSpaceKeepsMinimizedWindowsWithoutASpace() {
        XCTAssertEqual(select([item("here"), item("min", focus: 1, isMinimized: true, spaceIds: [])], currentSpaceOnly: true), ["here", "min"])
    }

    func testCurrentSpaceCountsEveryDisplaysVisibleSpace() {
        let items = [item("display1", spaceIds: [10]), item("display2", focus: 1, spaceIds: [20]), item("other", focus: 2, spaceIds: [30])]
        XCTAssertEqual(select(items, currentSpaceOnly: true, visible: [10, 20]), ["display1", "display2"])
    }

    // MARK: - D. Order

    func testMostRecentlyFocusedFirst() {
        XCTAssertEqual(select([item("old", focus: 2), item("new", focus: 0), item("mid", focus: 1)]), ["new", "mid", "old"])
    }

    func testMinimizedWindowsGoLast() {
        XCTAssertEqual(select([item("min", focus: 0, isMinimized: true), item("a", focus: 1), item("b", focus: 2)]), ["a", "b", "min"])
    }

    func testHiddenAppKeepsFocusOrder() {
        let items = [item("b", focus: 1, appHidden: true), item("a", focus: 0, appHidden: true)]
        XCTAssertEqual(select(items), ["a", "b"])
    }

    func testCreationOrderBreaksFocusTies() {
        XCTAssertEqual(select([item("second", creation: 2), item("first", creation: 1)]), ["first", "second"])
    }

    // MARK: - E. Windowless placeholder

    func testPlaceholderShownWhenTheAppHasNoWindow() {
        XCTAssertEqual(select([item("placeholder", isWindowless: true, spaceIds: [])]), ["placeholder"])
    }

    func testPlaceholderDroppedWhenTheAppHasAWindow() {
        XCTAssertEqual(select([item("placeholder", isWindowless: true, spaceIds: []), item("a", focus: 1)]), ["a"])
    }
}

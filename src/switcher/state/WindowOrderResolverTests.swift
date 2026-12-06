import XCTest

/// Pins the switcher's window display order: `WindowOrderResolver.isOrderedBefore`. Each test builds
/// two `OrderWindow`s (a `WindowState` snapshot + `ApplicationState`) differing in one fact and asserts
/// the comparator's answer under the right knobs. Pure data in, `Bool` out.
///
/// Groups: A show-at-the-end buckets · D alphabetical · E space · F tiebreak/symmetry.
final class WindowOrderResolverTests: XCTestCase {

    private func w(isWindowlessApp: Bool = false, isHidden: Bool = false, isMinimized: Bool = false,
                   isOnAllSpaces: Bool = false, spaceIndexes: [Int] = [], held: Bool = false,
                   creationOrder: Int = 0,
                   appName: String = "App", windowTitle: String = "Title") -> OrderWindow {
        var state = WindowState(id: "w", isPhantom: false, isWindowlessApp: isWindowlessApp,
                                isFullscreen: false, isMinimized: isMinimized, isTabbed: false,
                                isOnAllSpaces: isOnAllSpaces, spaceIds: [], spaceIndexes: spaceIndexes,
                                lastFocusOrder: 0, creationOrder: creationOrder, title: windowTitle)
        state.isHeldVisibleForTab = held
        let app = ApplicationState(pid: 0, bundleIdentifier: nil, localizedName: appName, isHidden: isHidden)
        return OrderWindow(state: state, app: app)
    }

    // MARK: - A. Show-at-the-end buckets

    func testWindowlessPushedToEndWhenConfigured() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isWindowlessApp: true), w(isWindowlessApp: false),
                                                           windowlessAtEnd: true))
    }

    func testRealWindowBeforeWindowlessWhenConfigured() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isWindowlessApp: false), w(isWindowlessApp: true),
                                                          windowlessAtEnd: true))
    }

    func testWindowlessNotSeparatedWhenFlagOff() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isWindowlessApp: true, creationOrder: 0),
                                                          w(isWindowlessApp: false, creationOrder: 1),
                                                          windowlessAtEnd: false, sortType: .space))
    }

    func testHiddenPushedToEndWhenConfigured() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isHidden: true), w(isHidden: false),
                                                           hiddenAtEnd: true))
    }

    func testMinimizedPushedToEndWhenConfigured() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isMinimized: true), w(isMinimized: false),
                                                           minimizedAtEnd: true))
    }

    /// The bucket outranks the sort type: by creation order alone the hidden window would come first.
    func testShownWindowBeforeMoreRecentHiddenWhenConfigured() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isHidden: false, creationOrder: 1),
                                                          w(isHidden: true, creationOrder: 0), hiddenAtEnd: true))
    }

    func testUnminimizedWindowBeforeMoreRecentMinimizedWhenConfigured() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isMinimized: false, creationOrder: 1),
                                                          w(isMinimized: true, creationOrder: 0), minimizedAtEnd: true))
    }

    // MARK: - D. Alphabetical

    func testAlphabeticalByAppName() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(appName: "Aaa"), w(appName: "Bbb"),
                                                          sortType: .alphabetical))
    }

    func testAlphabeticalTitleBreaksTieWithinSameApp() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(appName: "Same", windowTitle: "Alpha"),
                                                          w(appName: "Same", windowTitle: "Beta"),
                                                          sortType: .alphabetical))
    }

    /// Same app and title (two "Untitled" documents): the older window first, however focus moved.
    func testAlphabeticalTiebreaksByCreationOrder() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(creationOrder: 0, appName: "Same", windowTitle: "Same"),
                                                          w(creationOrder: 1, appName: "Same", windowTitle: "Same"),
                                                          sortType: .alphabetical))
    }

    // MARK: - E. Space

    func testSpaceAllSpacesWindowsFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: true),
                                                          w(isOnAllSpaces: false, spaceIndexes: [0]),
                                                          sortType: .space))
    }

    func testSpaceLowerSpaceIndexFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(spaceIndexes: [0]), w(spaceIndexes: [2]),
                                                          sortType: .space))
    }

    func testSpaceTiebreaksByAppName() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(spaceIndexes: [1], appName: "Aaa"),
                                                          w(spaceIndexes: [1], appName: "Bbb"),
                                                          sortType: .space))
    }

    /// Both windows on all spaces → no space-index ordering, fall through to alphabetical tiebreak.
    func testSpaceBothOnAllSpacesTiebreaksByAppName() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: true, appName: "Aaa"),
                                                          w(isOnAllSpaces: true, appName: "Bbb"),
                                                          sortType: .space))
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: true, appName: "Bbb"),
                                                           w(isOnAllSpaces: true, appName: "Aaa"),
                                                           sortType: .space))
    }

    /// b on all spaces does not sort after a: the mirror of `testSpaceAllSpacesWindowsFirst`, which a strict
    /// weak ordering needs to hold in both argument orders.
    func testSpaceOnlyBOnAllSpacesSortsBFirst() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: false, spaceIndexes: [0]),
                                                           w(isOnAllSpaces: true),
                                                           sortType: .space))
    }

    func testSpaceWindowWithoutSpaceIndexSortsLast() {
        let indexed = w(spaceIndexes: [3], appName: "Bbb")
        let unindexed = w(spaceIndexes: [], appName: "Aaa")
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(indexed, unindexed, sortType: .space))
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(unindexed, indexed, sortType: .space))
    }

    /// A tab held through the new-tab discovery gap has no Space yet; the filter shows it as on the current
    /// Space, so the sort places it there too rather than after every window that has a Space.
    func testSpaceSpacelessHeldTabSortsAsOnTheCurrentSpace() {
        let held = w(held: true, appName: "Aaa")
        let later = w(spaceIndexes: [3], appName: "Bbb")
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(held, later, sortType: .space, currentSpaceIndex: 1))
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(later, held, sortType: .space, currentSpaceIndex: 1))
    }

    // MARK: - F. Tiebreak / symmetry

    func testEqualWindowsAreNotOrderedBeforeEachOther() {
        let a = w(creationOrder: 3)
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(a, a, sortType: .space))
    }
}

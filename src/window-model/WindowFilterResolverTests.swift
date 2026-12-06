import XCTest

/// Documents the "which windows show in the switcher" matrix by pinning
/// `WindowFilterResolver.shouldShow` against canonical `WindowState` / `ApplicationState` snapshots.
///
/// Groups: A always-excluded · B hidden apps · C windowless · D fullscreen · E minimized · F spaces ·
/// G screens · H tabs · I combinations.
final class WindowFilterResolverTests: XCTestCase {

    private func ws(isPhantom: Bool = false, isWindowlessApp: Bool = false, isFullscreen: Bool = false,
                    isMinimized: Bool = false, isTabbed: Bool = false, isHeldVisibleForTab: Bool = false,
                    isOnAllSpaces: Bool = false, spaceIds: [UInt64] = [], title: String = "Title") -> WindowState {
        WindowState(isPhantom: isPhantom, isWindowlessApp: isWindowlessApp,
                    isFullscreen: isFullscreen, isMinimized: isMinimized, isTabbed: isTabbed,
                    isHeldVisibleForTab: isHeldVisibleForTab,
                    isOnAllSpaces: isOnAllSpaces, spaceIds: spaceIds, spaceIndexes: [],
                    lastFocusOrder: 0, creationOrder: 0, title: title)
    }

    private func appState(pid: pid_t = 0, bundleIdentifier: String? = nil, appIsHidden: Bool = false) -> ApplicationState {
        ApplicationState(pid: pid, bundleIdentifier: bundleIdentifier, localizedName: nil, isHidden: appIsHidden)
    }

    // MARK: - A. Defaults & always-excluded

    func testDefaultsShowARealWindow() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(), isOnPreferredScreen: true))
    }

    func testPhantomIsHidden() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isPhantom: true), appState(), isOnPreferredScreen: true))
    }

    func testHiddenByExceptionIsHidden() {
        let except = ExceptionEntry(bundleIdentifier: "com.x", hide: .always, ignore: .none)
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(bundleIdentifier: "com.x.app"),
                                                      exceptions: [except], isOnPreferredScreen: true))
    }

    // MARK: - B. Hidden apps (⌘H)

    func testHideHiddenHidesHiddenApp() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(appIsHidden: true),
                                                       hideHidden: true, isOnPreferredScreen: true))
    }

    func testHiddenAppShownWhenNotHiding() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(appIsHidden: true),
                                                      hideHidden: false, isOnPreferredScreen: true))
    }

    // MARK: - C. Windowless apps

    func testWindowlessShownByDefault() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isWindowlessApp: true), appState(),
                                                      isOnPreferredScreen: true))
    }

    func testHideWindowlessHidesIt() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isWindowlessApp: true), appState(),
                                                       hideWindowless: true, isOnPreferredScreen: true))
    }

    func testWindowlessBypassesWindowOnlyFilters() {
        // A windowless row shows even under the Space and screen filters, which only apply to real windows.
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isWindowlessApp: true, spaceIds: [99]), appState(),
                                                      onlyVisibleSpaces: true, onlyPreferredScreen: true,
                                                      visibleSpaceIds: [1], isOnPreferredScreen: false))
    }

    // MARK: - D. Fullscreen

    func testHideFullscreenHidesFullscreen() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isFullscreen: true), appState(),
                                                       hideFullscreen: true, isOnPreferredScreen: true))
    }

    func testFullscreenShownWhenNotHiding() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isFullscreen: true), appState(),
                                                      hideFullscreen: false, isOnPreferredScreen: true))
    }

    // MARK: - E. Minimized

    func testHideMinimizedHidesMinimized() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isMinimized: true), appState(),
                                                       hideMinimized: true, isOnPreferredScreen: true))
    }

    func testMinimizedShownWhenNotHiding() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isMinimized: true), appState(),
                                                      hideMinimized: false, isOnPreferredScreen: true))
    }

    // MARK: - F. Spaces

    func testOnlyVisibleSpacesHidesWindowNotInVisibleSpace() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(spaceIds: [99]), appState(),
                                                       onlyVisibleSpaces: true, visibleSpaceIds: [1],
                                                       isOnPreferredScreen: true))
    }

    func testOnlyVisibleSpacesShowsWindowInVisibleSpace() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(spaceIds: [1]), appState(),
                                                      onlyVisibleSpaces: true, visibleSpaceIds: [1],
                                                      isOnPreferredScreen: true))
    }

    func testOnlyNonVisibleSpacesHidesWindowInVisibleSpace() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(spaceIds: [1]), appState(),
                                                       onlyNonVisibleSpaces: true, visibleSpaceIds: [1],
                                                       isOnPreferredScreen: true))
    }

    /// A Space-less held tab counts as on the visible Space, so it must show under `.visible`.
    func testOnlyVisibleSpacesShowsSpacelessHeldTab() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isHeldVisibleForTab: true, spaceIds: []), appState(),
                                                      onlyVisibleSpaces: true, visibleSpaceIds: [1],
                                                      isOnPreferredScreen: false))
    }

    /// The mirror: a held tab is on the visible Space, so `.nonVisible` must hide it.
    func testOnlyNonVisibleSpacesHidesHeldTab() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isHeldVisibleForTab: true, spaceIds: []), appState(),
                                                       onlyNonVisibleSpaces: true, visibleSpaceIds: [1],
                                                       isOnPreferredScreen: true))
    }

    // MARK: - G. Screens

    func testOnlyPreferredScreenHidesOffScreenWindow() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(),
                                                       onlyPreferredScreen: true, isOnPreferredScreen: false))
    }

    func testOnlyPreferredScreenShowsOnScreenWindow() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(),
                                                      onlyPreferredScreen: true, isOnPreferredScreen: true))
    }

    /// A held tab is on the preferred screen (the swap happened there), so the preferred-screen gate must
    /// not drop it even when the OS reports it off-screen (a Space-less window has no screen to be on).
    func testOnlyPreferredScreenShowsHeldTab() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isHeldVisibleForTab: true), appState(),
                                                      onlyPreferredScreen: true, isOnPreferredScreen: false))
    }

    /// A held window that joined its fullscreen Space on another screen is judged by that Space.
    func testOnlyPreferredScreenHidesHeldWindowOnAnotherScreensSpace() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isHeldVisibleForTab: true, spaceIds: [2]), appState(),
                                                       onlyPreferredScreen: true, isOnPreferredScreen: false))
    }

    /// Same for the Space gate: a held window that holds a Space is judged by it.
    func testOnlyVisibleSpacesHidesHeldWindowOnNonVisibleSpace() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isHeldVisibleForTab: true, spaceIds: [2]), appState(),
                                                       onlyVisibleSpaces: true, visibleSpaceIds: [1],
                                                       isOnPreferredScreen: true))
    }

    // MARK: - H. Tabs (macOS native tabs)

    func testNonFrontmostTabHidden() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isTabbed: true), appState(), isOnPreferredScreen: true))
    }

    // MARK: - I. Combinations

    func testAllFiltersOnAndWindowPassesEachShows() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(
            ws(spaceIds: [1]), appState(pid: 100),
            hideHidden: true, hideWindowless: true, hideFullscreen: true,
            hideMinimized: true, onlyVisibleSpaces: true, onlyPreferredScreen: true,
            visibleSpaceIds: [1], isOnPreferredScreen: true))
    }

    func testPhantomBeatsWindowlessShow() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isPhantom: true, isWindowlessApp: true), appState(),
                                                       hideWindowless: false, isOnPreferredScreen: true))
    }
}

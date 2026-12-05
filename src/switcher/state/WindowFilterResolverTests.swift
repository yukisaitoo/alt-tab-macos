import XCTest

/// Documents the "which windows show in the switcher" matrix by pinning
/// `WindowFilterResolver.shouldShow` against canonical `WindowState` / `ApplicationState` snapshots.
/// Each test starts from a plain visible real window + an all-permissive config and flips exactly one
/// knob, so every filter dimension is isolated.
///
/// Groups: A always-excluded · B app scope · C hidden apps · D windowless · E fullscreen ·
/// F minimized · G spaces · H screens · I tabs · J combinations.
final class WindowFilterResolverTests: XCTestCase {

    private func ws(isPhantom: Bool = false, isWindowlessApp: Bool = false, isFullscreen: Bool = false,
                    isMinimized: Bool = false, isTabbed: Bool = false, isHeldVisibleForTab: Bool = false,
                    isOnAllSpaces: Bool = false, spaceIds: [UInt64] = [], title: String = "Title") -> WindowState {
        WindowState(id: "w", isPhantom: isPhantom, isWindowlessApp: isWindowlessApp,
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

    /// Asking for the active app overrides a blanket hide rule for the frontmost app (#5810).
    func testActiveAppScopeOverridesABlanketHideForTheFrontmostApp() {
        let except = ExceptionEntry(bundleIdentifier: "com.x", hide: .always, ignore: .none)
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(pid: 100, bundleIdentifier: "com.x.app"),
            onlyFrontmostApp: true, frontmostPid: 100, exceptions: [except], isOnPreferredScreen: true))
    }

    /// Being frontmost alone is not the override: without the active-app scope the hide rule applies.
    func testBeingFrontmostWithoutTheActiveAppScopeKeepsTheHide() {
        let except = ExceptionEntry(bundleIdentifier: "com.x", hide: .always, ignore: .none)
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(pid: 100, bundleIdentifier: "com.x.app"),
            frontmostPid: 100, exceptions: [except], isOnPreferredScreen: true))
    }

    // MARK: - B. App scope (appsToShow)

    func testOnlyFrontmostAppHidesNonFrontmost() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(pid: 100),
                                                       onlyFrontmostApp: true, frontmostPid: 200,
                                                       isOnPreferredScreen: true))
    }

    func testOnlyFrontmostAppShowsFrontmost() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(pid: 100),
                                                      onlyFrontmostApp: true, frontmostPid: 100,
                                                      isOnPreferredScreen: true))
    }

    func testExcludeFrontmostAppHidesFrontmost() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(pid: 100),
                                                       excludeFrontmostApp: true, frontmostPid: 100,
                                                       isOnPreferredScreen: true))
    }

    func testExcludeFrontmostAppShowsNonFrontmost() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(pid: 100),
                                                      excludeFrontmostApp: true, frontmostPid: 200,
                                                      isOnPreferredScreen: true))
    }

    // MARK: - C. Hidden apps (⌘H)

    func testHideHiddenHidesHiddenApp() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(), appState(appIsHidden: true),
                                                       hideHidden: true, isOnPreferredScreen: true))
    }

    func testHiddenAppShownWhenNotHiding() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(), appState(appIsHidden: true),
                                                      hideHidden: false, isOnPreferredScreen: true))
    }

    // MARK: - D. Windowless apps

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

    // MARK: - E. Fullscreen

    func testHideFullscreenHidesFullscreen() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isFullscreen: true), appState(),
                                                       hideFullscreen: true, isOnPreferredScreen: true))
    }

    func testFullscreenShownWhenNotHiding() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isFullscreen: true), appState(),
                                                      hideFullscreen: false, isOnPreferredScreen: true))
    }

    // MARK: - F. Minimized

    func testHideMinimizedHidesMinimized() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isMinimized: true), appState(),
                                                       hideMinimized: true, isOnPreferredScreen: true))
    }

    func testMinimizedShownWhenNotHiding() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isMinimized: true), appState(),
                                                      hideMinimized: false, isOnPreferredScreen: true))
    }

    // MARK: - G. Spaces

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

    // MARK: - H. Screens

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

    /// A window entering fullscreen on another screen can be held through the transition (#6087). Once it
    /// joined its fullscreen Space, that Space decides the screen, so the gate drops it.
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

    // MARK: - I. Tabs (macOS native tabs)

    func testNonFrontmostTabHiddenWhenGrouping() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isTabbed: true), appState(),
                                                       separateTabs: false, isOnPreferredScreen: true))
    }

    func testTabbedShownWhenSeparateTabs() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(ws(isTabbed: true), appState(),
                                                      separateTabs: true, isOnPreferredScreen: true))
    }

    // MARK: - J. Combinations

    func testAllFiltersOnAndWindowPassesEachShows() {
        XCTAssertTrue(WindowFilterResolver.shouldShow(
            ws(spaceIds: [1]), appState(pid: 100),
            onlyFrontmostApp: true, hideHidden: true, hideWindowless: true, hideFullscreen: true,
            hideMinimized: true, onlyVisibleSpaces: true, onlyPreferredScreen: true, separateTabs: false,
            frontmostPid: 100, visibleSpaceIds: [1], isOnPreferredScreen: true))
    }

    func testPhantomBeatsWindowlessShow() {
        XCTAssertFalse(WindowFilterResolver.shouldShow(ws(isPhantom: true, isWindowlessApp: true), appState(),
                                                       hideWindowless: false, isOnPreferredScreen: true))
    }
}

import XCTest

/// Pins the per-app exception matching: whether a window is hidden from the switcher (`hide` rule),
/// whether AltTab's shortcuts are disabled while an app is frontmost (`ignore` rule), and whether its Dock
/// preview is hidden. Operates on canonical `WindowState` / `ApplicationState` records — no
/// `Window`/`Application` references.
///
/// Groups: A per-exception hide rule · B hidesWindow (gate + hide) · C disablesShortcuts (gate + ignore) ·
/// D the bundle-id gate and the sole covered id · E hidesDockPreview.
final class ExceptionMatcherTests: XCTestCase {

    private func entry(_ bundle: String, hide: ExceptionHidePreference = .none,
                       ignore: ExceptionIgnorePreference = .none, titles: [String]? = nil, dock: Bool = false) -> ExceptionEntry {
        ExceptionEntry(bundleIdentifier: bundle, hide: hide, ignore: ignore, windowTitleContains: titles, hideDockPreview: dock)
    }

    private func ws(title: String = "", isWindowlessApp: Bool = false) -> WindowState {
        WindowState(id: "w", isPhantom: false, isWindowlessApp: isWindowlessApp,
                    isFullscreen: false, isMinimized: false, isTabbed: false, isOnAllSpaces: false,
                    spaceIds: [], spaceIndexes: [], lastFocusOrder: 0, creationOrder: 0, title: title)
    }

    private func appState(bundleId: String? = nil) -> ApplicationState {
        ApplicationState(pid: 0, bundleIdentifier: bundleId, localizedName: nil, isHidden: false)
    }

    // MARK: - A. Per-exception hide rule (hideMatches)

    func testHideNoneNeverMatches() {
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .none), ws(title: "t")))
    }

    func testHideAlwaysMatches() {
        XCTAssertTrue(ExceptionMatcher.hideMatches(entry("x", hide: .always), ws(title: "t")))
    }

    func testHideWhenNoOpenWindowMatchesWindowlessOnly() {
        XCTAssertTrue(ExceptionMatcher.hideMatches(entry("x", hide: .whenNoOpenWindow), ws(isWindowlessApp: true)))
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .whenNoOpenWindow), ws(isWindowlessApp: false)))
    }

    func testHideWindowTitleContainsMatchesSubstring() {
        XCTAssertTrue(ExceptionMatcher.hideMatches(entry("x", hide: .windowTitleContains, titles: ["Inspector"]),
                                                   ws(title: "Web Inspector")))
    }

    func testHideWindowTitleContainsNoMatch() {
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .windowTitleContains, titles: ["Inspector"]),
                                                    ws(title: "Main Window")))
    }

    func testHideWindowTitleContainsNilOrEmptyPatternsNeverMatch() {
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .windowTitleContains, titles: nil), ws(title: "Main")))
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .windowTitleContains, titles: []), ws(title: "Main")))
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .windowTitleContains, titles: [""]), ws(title: "Main")))
    }

    func testHideAlwaysIgnoredWithActiveAppOverride() {
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .always), ws(title: "t"), activeAppOverride: true))
    }

    func testHideWhenNoOpenWindowIgnoredWithActiveAppOverride() {
        XCTAssertFalse(ExceptionMatcher.hideMatches(entry("x", hide: .whenNoOpenWindow), ws(isWindowlessApp: true), activeAppOverride: true))
    }

    func testHideWindowTitleContainsStillFiresWithActiveAppOverride() {
        XCTAssertTrue(ExceptionMatcher.hideMatches(entry("x", hide: .windowTitleContains, titles: ["Inspector"]),
                                                   ws(title: "Web Inspector"), activeAppOverride: true))
    }

    // MARK: - B. hidesWindow (bundle-id prefix gate + hide rule)

    func testHidesWindowWhenPrefixMatchesAndRuleFires() {
        XCTAssertTrue(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.foo.bar"),
                                                   exceptions: [entry("com.foo", hide: .always)]))
    }

    func testDoesNotHideWhenPrefixDiffers() {
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.bar"),
                                                    exceptions: [entry("com.foo", hide: .always)]))
    }

    func testDoesNotHideWhenBundleIdentifierEmpty() {
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.foo"),
                                                    exceptions: [entry("", hide: .always)]))
    }

    func testDoesNotHideWhenAppBundleIdNil() {
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: nil),
                                                    exceptions: [entry("com.foo", hide: .always)]))
    }

    func testHidesWindowMatchesAnyExceptionInList() {
        XCTAssertTrue(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.foo"),
                                                   exceptions: [entry("com.other", hide: .always), entry("com.foo", hide: .always)]))
    }

    func testDoesNotHideWhenRuleIsNoneEvenIfPrefixMatches() {
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.foo"),
                                                    exceptions: [entry("com.foo", hide: .none)]))
    }

    func testActiveAppOverrideIgnoresAlwaysHide() {
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.foo.bar"),
                                                    exceptions: [entry("com.foo", hide: .always)], activeAppOverride: true))
    }

    func testActiveAppOverrideStillHidesByWindowTitle() {
        XCTAssertTrue(ExceptionMatcher.hidesWindow(ws(title: "Web Inspector"), appState(bundleId: "com.foo.bar"),
                                                   exceptions: [entry("com.foo", hide: .windowTitleContains, titles: ["Inspector"])],
                                                   activeAppOverride: true))
    }

    // MARK: - C. disablesShortcuts (bundle-id prefix gate + ignore rule)

    func testDisablesShortcutsWhenIgnoreAlways() {
        XCTAssertTrue(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.foo.bar"), isFullscreen: false,
                                                         exceptions: [entry("com.foo", ignore: .always)]))
    }

    func testDisablesShortcutsWhenFullscreenAndFullscreen() {
        XCTAssertTrue(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.foo"), isFullscreen: true,
                                                         exceptions: [entry("com.foo", ignore: .whenFullscreen)]))
    }

    func testDoesNotDisableWhenFullscreenRuleButNotFullscreen() {
        XCTAssertFalse(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.foo"), isFullscreen: false,
                                                          exceptions: [entry("com.foo", ignore: .whenFullscreen)]))
    }

    func testDoesNotDisableWhenIgnoreNone() {
        XCTAssertFalse(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.foo"), isFullscreen: true,
                                                          exceptions: [entry("com.foo", ignore: .none)]))
    }

    func testDoesNotDisableWhenPrefixDiffers() {
        XCTAssertFalse(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.bar"), isFullscreen: true,
                                                          exceptions: [entry("com.foo", ignore: .always)]))
    }

    func testDoesNotDisableWhenAppBundleIdNil() {
        XCTAssertFalse(ExceptionMatcher.disablesShortcuts(appState(bundleId: nil), isFullscreen: true,
                                                          exceptions: [entry("com.foo", ignore: .always)]))
    }

    func testDoesNotDisableForAnIdThatOnlySharesTheEntrysCharacters() {
        XCTAssertFalse(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.microsoft.VSCodeInsiders"), isFullscreen: false,
                                                          exceptions: [entry("com.microsoft.VSCode", ignore: .always)]))
    }

    // MARK: - D. Bundle-id gate (covers) and soleCoveredBundleId

    func testCoversTheSameIdAndIdsUnderItAtAComponentBoundary() {
        XCTAssertTrue(ExceptionMatcher.covers("com.foo", bundleId: "com.foo"))
        XCTAssertTrue(ExceptionMatcher.covers("com.foo", bundleId: "com.foo.bar"))
        XCTAssertFalse(ExceptionMatcher.covers("com.foo", bundleId: "com.foobar"))
        XCTAssertFalse(ExceptionMatcher.covers("com.foo.bar", bundleId: "com.foo"))
    }

    func testAnEntryEndingInADotCoversEveryIdUnderIt() {
        XCTAssertTrue(ExceptionMatcher.covers("com.parallels.", bundleId: "com.parallels.desktop.console"))
        XCTAssertFalse(ExceptionMatcher.covers("com.parallels.", bundleId: "com.parallelsx.app"))
    }

    func testAnEmptyEntryCoversNothing() {
        XCTAssertFalse(ExceptionMatcher.covers("", bundleId: "com.foo"))
    }

    func testDoesNotHideAWindowOfAnAppWhoseIdOnlySharesTheEntrysCharacters() {
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.apple.SafariTechnologyPreview"),
                                                    exceptions: [entry("com.apple.Safari", hide: .always)]))
    }

    func testSoleCoveredIdIsReturnedOnlyWhenExactlyOneIdIsCovered() {
        XCTAssertEqual(ExceptionMatcher.soleCoveredBundleId("com.foo", among: ["com.foobar", "com.foo.app", "com.foo.app"]), "com.foo.app")
        XCTAssertNil(ExceptionMatcher.soleCoveredBundleId("com.apple", among: ["com.apple.finder", "com.apple.dock"]))
        XCTAssertNil(ExceptionMatcher.soleCoveredBundleId("com.foo", among: ["com.foobar"]))
    }

    // MARK: - E. hidesDockPreview (bundle-id gate + hideDockPreview)

    func testHidesDockPreviewOfACoveredAppWithTheOptionOn() {
        XCTAssertTrue(ExceptionMatcher.hidesDockPreview(bundleIdentifier: "com.apple.FaceTime", exceptions: [entry("com.apple.FaceTime", dock: true)]))
        XCTAssertTrue(ExceptionMatcher.hidesDockPreview(bundleIdentifier: "com.foo.bar", exceptions: [entry("com.foo", dock: true)]))
    }

    func testKeepsDockPreviewWhenTheOptionIsOff() {
        XCTAssertFalse(ExceptionMatcher.hidesDockPreview(bundleIdentifier: "com.foo", exceptions: [entry("com.foo", hide: .always, ignore: .always)]))
    }

    func testKeepsDockPreviewOfAnAppTheEntryDoesNotCover() {
        XCTAssertFalse(ExceptionMatcher.hidesDockPreview(bundleIdentifier: "com.foobar", exceptions: [entry("com.foo", dock: true)]))
        XCTAssertFalse(ExceptionMatcher.hidesDockPreview(bundleIdentifier: "com.foo", exceptions: [entry("", dock: true)]))
        XCTAssertFalse(ExceptionMatcher.hidesDockPreview(bundleIdentifier: nil, exceptions: [entry("com.foo", dock: true)]))
    }

    func testAnyCoveringEntryWithTheOptionOnIsEnough() {
        XCTAssertTrue(ExceptionMatcher.hidesDockPreview(bundleIdentifier: "com.foo.bar",
                                                        exceptions: [entry("com.foo.bar"), entry("com.foo", dock: true)]))
    }

    func testTheDockOptionDoesNotHideWindowsOrDisableShortcuts() {
        let e = [entry("com.foo", dock: true)]
        XCTAssertFalse(ExceptionMatcher.hidesWindow(ws(), appState(bundleId: "com.foo"), exceptions: e))
        XCTAssertFalse(ExceptionMatcher.disablesShortcuts(appState(bundleId: "com.foo"), isFullscreen: true, exceptions: e))
    }
}

final class ShortcutExceptionContextResolverTests: XCTestCase {
    private let process = ProcessGeneration(pid: 7, generation: 1)

    private func window(_ wid: UInt32, fullscreen: Bool, currentSpace: Bool = true, display: String? = "A",
                        visibleSpace: Bool? = nil) -> FullscreenWindowEvidence {
        FullscreenWindowEvidence(pid: process.pid, wid: wid, isFullscreen: fullscreen,
            isOnCurrentSpace: currentSpace, display: display, isOnVisibleSpace: visibleSpace ?? currentSpace)
    }

    func testExactAttentionIgnoresTheActiveFlagAndAFullscreenSiblingElsewhere() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 1))
        XCTAssertFalse(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: true,
            windows: [window(1, fullscreen: false), window(2, fullscreen: true, currentSpace: false)]))
    }

    /// #5842: the fact can still name the windowed Connection Center after a swipe back to the fullscreen
    /// session's Space.
    func testAStaleExactFactStillSeesTheFullscreenWindowOnTheCurrentSpace() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 1))
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: false,
            windows: [window(1, fullscreen: false, currentSpace: false), window(2, fullscreen: true)]))
    }

    /// Clicking from a fullscreen Space on display A into the app's windowed window on display B: B is where
    /// the user is, whatever `Spaces.currentSpaceId` still says.
    func testAFullscreenSiblingShownOnAnotherDisplayDoesNotCount() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 1))
        XCTAssertFalse(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: false,
            windows: [window(1, fullscreen: false, display: "B"), window(2, fullscreen: true, display: "A")]))
    }

    /// The #5842 case on two displays: the stale fact names Connection Center on the session's display.
    func testAStaleExactFactSeesTheFullscreenWindowShownOnItsOwnDisplay() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 1))
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: false,
            windows: [window(1, fullscreen: false, currentSpace: false, display: "A"),
                      window(2, fullscreen: true, currentSpace: false, display: "A", visibleSpace: true),
                      window(3, fullscreen: false, display: "B")]))
    }

    /// A fullscreen window whose Space membership was never observed carries `Window.init`'s current-Space
    /// guess, which says nothing about where it is.
    func testAFullscreenSiblingWithUnknownMembershipDoesNotCount() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 1))
        XCTAssertFalse(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: false,
            windows: [window(1, fullscreen: false, currentSpace: false),
                      window(2, fullscreen: true, display: nil, visibleSpace: false)]))
    }

    func testExactAttentionRecognizesFullscreenOutsideCurrentSpaceCache() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 1))
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: false, windows: [window(1, fullscreen: true, currentSpace: false)]))
    }

    func testUnknownAndAppOnlyAttentionKeepConservativeFallback() {
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(.unknown, appPid: process.pid,
            activeWindowIsFullscreen: false, windows: [window(2, fullscreen: true)]))
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(.application(process), appPid: process.pid,
            activeWindowIsFullscreen: true, windows: []))
    }

    func testMissingExactWindowKeepsConservativeFallback() {
        let context = CurrentUserContext.window(WindowIdentity(process: process, wid: 99))
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(context, appPid: process.pid,
            activeWindowIsFullscreen: false, windows: [window(2, fullscreen: true)]))
    }

    /// The fallback's second half: a fullscreen window of the app counts only on the current Space.
    func testFallbackCountsAFullscreenWindowOnlyOnTheCurrentSpace() {
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(.application(process), appPid: process.pid,
            activeWindowIsFullscreen: false, windows: [window(2, fullscreen: true)]))
        XCTAssertFalse(ShortcutExceptionContextResolver.isFullscreen(.application(process), appPid: process.pid,
            activeWindowIsFullscreen: false, windows: [window(2, fullscreen: true, currentSpace: false)]))
    }

    func testFallbackIgnoresAnotherAppsFullscreenWindow() {
        let other = FullscreenWindowEvidence(pid: process.pid + 1, wid: 2, isFullscreen: true, isOnCurrentSpace: true)
        XCTAssertFalse(ShortcutExceptionContextResolver.isFullscreen(.application(process), appPid: process.pid,
            activeWindowIsFullscreen: false, windows: [other]))
    }

    /// Exact attention naming another process is no evidence about this app: the fallback answers.
    func testExactAttentionForAnotherProcessFallsBackToTheActiveFlag() {
        let elsewhere = CurrentUserContext.window(WindowIdentity(process: ProcessGeneration(pid: 8, generation: 1), wid: 1))
        XCTAssertTrue(ShortcutExceptionContextResolver.isFullscreen(elsewhere, appPid: process.pid,
            activeWindowIsFullscreen: true, windows: [window(1, fullscreen: false)]))
    }
}

import Foundation

/// Decides whether a single window is shown to the user in the switcher, given the filter preferences and the
/// surrounding context. Pure kernel: the dropdown booleans default to `false` so tests only spell out what they
/// exercise. `isOnPreferredScreen` is an `@autoclosure` because it is the one OS-coupled fact (`Window.isOnScreen`
/// reads `Spaces.screenSpacesMap` and multi-screen geometry), so `&&` only reaches it for windows that passed
/// the cheaper filters.
enum WindowFilterResolver {
    static func shouldShow(_ s: WindowState, _ app: ApplicationState,
                           onlyFrontmostApp: Bool = false,       // appsToShow == .active
                           excludeFrontmostApp: Bool = false,    // appsToShow == .nonActive
                           hideHidden: Bool = false,             // showHiddenWindows == .hide
                           hideWindowless: Bool = false,         // showWindowlessApps == .hide
                           hideFullscreen: Bool = false,         // showFullscreenWindows == .hide
                           hideMinimized: Bool = false,          // showMinimizedWindows == .hide
                           onlyVisibleSpaces: Bool = false,      // spacesToShow == .visible
                           onlyNonVisibleSpaces: Bool = false,   // spacesToShow == .nonVisible
                           onlyPreferredScreen: Bool = false,    // screensToShow == .showingAltTab
                           separateTabs: Bool = false,           // groupTabs == .separateWindows
                           frontmostPid: pid_t? = nil,
                           visibleSpaceIds: [UInt64] = [],       // CGSSpaceID === UInt64
                           exceptions: [ExceptionEntry] = [],
                           isOnPreferredScreen: @autoclosure () -> Bool) -> Bool {
        !s.isPhantom &&
            // Asking for the active app overrides the Exceptions list's blanket hide rules (#5810); see
            // `ExceptionMatcher.hidesWindow`.
            !ExceptionMatcher.hidesWindow(s, app, exceptions: exceptions,
                activeAppOverride: onlyFrontmostApp && frontmostPid == app.pid) &&
            !(onlyFrontmostApp && frontmostPid != app.pid) &&
            !(excludeFrontmostApp && frontmostPid == app.pid) &&
            !(hideHidden && app.isHidden) &&
            ((!hideWindowless && s.isWindowlessApp) ||
                !s.isWindowlessApp &&
                !(hideFullscreen && s.isFullscreen) &&
                !(hideMinimized && s.isMinimized) &&
                // A Space-less held tab counts as on the visible Space and the preferred screen
                // (WindowFilterResolverSpecs.md, "Held tabs")
                !(onlyVisibleSpaces && !s.isSpacelessHold && !inAnyVisibleSpace(s, visibleSpaceIds)) &&
                !(onlyNonVisibleSpaces && (s.isSpacelessHold || inAnyVisibleSpace(s, visibleSpaceIds))) &&
                !(onlyPreferredScreen && !s.isSpacelessHold && !isOnPreferredScreen()) &&
                (separateTabs || !s.isTabbed))
    }

    private static func inAnyVisibleSpace(_ s: WindowState, _ visibleSpaceIds: [UInt64]) -> Bool {
        visibleSpaceIds.contains { s.spaceIds.contains($0) }
    }
}

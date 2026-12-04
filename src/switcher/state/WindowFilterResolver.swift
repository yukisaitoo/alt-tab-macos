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
            // Asking for the active app is explicit, so it overrides the Exceptions list (#5810).
            !ExceptionMatcher.hidesWindow(s, app, exceptions: exceptions,
                activeAppOverride: onlyFrontmostApp && frontmostPid == app.pid) &&
            !(onlyFrontmostApp && !(frontmostPid == app.pid)) &&
            !(excludeFrontmostApp && frontmostPid == app.pid) &&
            !(hideHidden && app.isHidden) &&
            ((!hideWindowless && s.isWindowlessApp) ||
                !s.isWindowlessApp &&
                !(hideFullscreen && s.isFullscreen) &&
                !(hideMinimized && s.isMinimized) &&
                // A held tab (kept visible through the new-tab discovery gap) just backgrounded on the
                // CURRENT visible Space, so it is Space-less yet belongs on-screen. `isPhantom` already
                // exempts it, but these Space/screen gates are SEPARATE and would still hide it — on the
                // FIRST tab of a window, where no group exists yet to borrow it a Space. Treat
                // it as "on the visible Space and preferred screen": shows under `.visible`, hidden under
                // `.nonVisible`, and never dropped by the preferred-screen gate. See `isSpacelessHold`.
                !(onlyVisibleSpaces && !isSpacelessHold(s) && !inAnyVisibleSpace(s, visibleSpaceIds)) &&
                !(onlyNonVisibleSpaces && (isSpacelessHold(s) || inAnyVisibleSpace(s, visibleSpaceIds))) &&
                !(onlyPreferredScreen && !isSpacelessHold(s) && !isOnPreferredScreen()) &&
                (separateTabs || !s.isTabbed))
    }

    /// The hold stands in for a Space only while the window has none. A window entering fullscreen can be
    /// held too (it leaves its Space before joining the new one, while the transition creates windows), and
    /// that hold can run to its 20s cap; it holds a real Space by then, on whichever screen it went
    /// fullscreen, so the gates must judge it by that Space (#6087).
    private static func isSpacelessHold(_ s: WindowState) -> Bool {
        s.isHeldVisibleForTab && s.spaceIds.isEmpty
    }

    private static func inAnyVisibleSpace(_ s: WindowState, _ visibleSpaceIds: [UInt64]) -> Bool {
        visibleSpaceIds.contains { visibleSpace in s.spaceIds.contains { $0 == visibleSpace } }
    }
}

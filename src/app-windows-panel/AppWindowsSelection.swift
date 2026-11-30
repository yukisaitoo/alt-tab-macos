import Foundation

/// Which of an app's windows the per-app window panel lists, and in what order. Works on value snapshots so
/// it stays testable; the panel passes `Windows.list` with each window's `state` and `application.state`.
enum AppWindowsSelection {
    /// The app's windows that pass `WindowFilterResolver` with no per-shortcut filters (it drops phantom
    /// windows and non-representative tabs), most recently focused first, minimized windows and a hidden app's
    /// windows last. With `currentSpaceOnly`, windows on no visible Space are dropped, except minimized ones:
    /// macOS doesn't reliably report which Space a minimized window belongs to. The app's windowless
    /// placeholder is listed only when it has no real window.
    static func select<T>(_ items: [T], pid: pid_t, currentSpaceOnly: Bool, visibleSpaceIds: [UInt64],
                          state: (T) -> (window: WindowState, app: ApplicationState)) -> [T] {
        let candidates = items.compactMap { item -> (item: T, window: WindowState, app: ApplicationState)? in
            let (window, app) = state(item)
            guard app.pid == pid, WindowFilterResolver.shouldShow(window, app,
                onlyVisibleSpaces: currentSpaceOnly && !window.isMinimized, visibleSpaceIds: visibleSpaceIds,
                isOnPreferredScreen: true) else { return nil }
            return (item, window, app)
        }
        let real = candidates.filter { !$0.window.isWindowlessApp }
        let chosen = real.isEmpty ? Array(candidates.prefix(1)) : real
        return chosen.sorted { isBefore(($0.window, $0.app), ($1.window, $1.app)) }.map(\.item)
    }

    private static func isBefore(_ a: (window: WindowState, app: ApplicationState), _ b: (window: WindowState, app: ApplicationState)) -> Bool {
        let aSinks = sinks(a.window, a.app)
        let bSinks = sinks(b.window, b.app)
        if aSinks != bSinks { return bSinks }
        if a.window.lastFocusOrder != b.window.lastFocusOrder { return a.window.lastFocusOrder < b.window.lastFocusOrder }
        return a.window.creationOrder < b.window.creationOrder
    }

    private static func sinks(_ window: WindowState, _ app: ApplicationState) -> Bool {
        window.isMinimized || app.isHidden
    }
}

import Foundation

/// Decides the display order of windows in the switcher: the user's chosen order (recently-focused /
/// recently-created / alphabetical / by-space), after pushing any "show at the end" buckets (windowless /
/// hidden / minimized) to the back, with a stable `lastFocusOrder` tiebreak. Pure kernel.
///
/// `OrderWindow` bundles the canonical `WindowState` + `ApplicationState` for a window; `OrderWindow`s are
/// precomputed once per window and read repeatedly during sort. The config knobs are plain labeled params
/// with defaults.

enum OrderSortType: Equatable { case recentlyFocused, recentlyCreated, alphabetical, space }

/// A window's data + its app's data, for ordering.
struct OrderWindow: Equatable {
    let state: WindowState
    let app: ApplicationState
}

enum WindowOrderResolver {
    /// Strict-weak-ordering "should `a` sort before `b`?"
    static func isOrderedBefore(_ a: OrderWindow, _ b: OrderWindow,
                                windowlessAtEnd: Bool = false,   // showWindowlessApps == .showAtTheEnd
                                hiddenAtEnd: Bool = false,       // showHiddenWindows == .showAtTheEnd
                                minimizedAtEnd: Bool = false,    // showMinimizedWindows == .showAtTheEnd
                                sortType: OrderSortType = .recentlyFocused) -> Bool {
        // separate buckets for these window types (pushed to the end)
        if windowlessAtEnd && a.state.isWindowlessApp != b.state.isWindowlessApp { return b.state.isWindowlessApp }
        if hiddenAtEnd && a.app.isHidden != b.app.isHidden { return b.app.isHidden }
        if minimizedAtEnd && a.state.isMinimized != b.state.isMinimized { return b.state.isMinimized }
        // sort within each bucket
        if sortType == .recentlyFocused { return a.state.lastFocusOrder < b.state.lastFocusOrder }
        if sortType == .recentlyCreated { return b.state.creationOrder < a.state.creationOrder }
        var order = ComparisonResult.orderedSame
        if sortType == .alphabetical {
            order = compareByAppNameThenTitle(a, b)
        }
        if sortType == .space {
            if a.state.isOnAllSpaces && b.state.isOnAllSpaces {
                order = .orderedSame
            } else if a.state.isOnAllSpaces {
                order = .orderedAscending
            } else if b.state.isOnAllSpaces {
                order = .orderedDescending
            } else if let s0 = a.state.spaceIndexes.first, let s1 = b.state.spaceIndexes.first {
                order = intOrder(s0, s1)
            } else if a.state.spaceIndexes.first != nil {
                order = .orderedAscending
            } else if b.state.spaceIndexes.first != nil {
                order = .orderedDescending
            }
            if order == .orderedSame {
                order = compareByAppNameThenTitle(a, b)
            }
        }
        if order == .orderedSame {
            order = intOrder(a.state.lastFocusOrder, b.state.lastFocusOrder)
        }
        return order == .orderedAscending
    }

    static func compareByAppNameThenTitle(_ a: OrderWindow, _ b: OrderWindow) -> ComparisonResult {
        let order = (a.app.localizedName ?? "").localizedStandardCompare(b.app.localizedName ?? "")
        if order == .orderedSame {
            return a.state.title.localizedStandardCompare(b.state.title)
        }
        return order
    }

    private static func intOrder(_ a: Int, _ b: Int) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}

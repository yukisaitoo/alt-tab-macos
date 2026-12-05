import Foundation

enum OrderSortType { case recentlyFocused, recentlyCreated, alphabetical, space }

/// A window's data + its app's data, for ordering.
struct OrderWindow {
    let state: WindowState
    let app: ApplicationState
}

/// The display order of windows in the switcher. "Show at the end" buckets (windowless / hidden / minimized)
/// come first, then the sort type; the `lastFocusOrder` tiebreak applies only to alphabetical and space.
enum WindowOrderResolver {
    /// Strict-weak-ordering "should `a` sort before `b`?"
    static func isOrderedBefore(_ a: OrderWindow, _ b: OrderWindow,
                                windowlessAtEnd: Bool = false,   // showWindowlessApps == .showAtTheEnd
                                hiddenAtEnd: Bool = false,       // showHiddenWindows == .showAtTheEnd
                                minimizedAtEnd: Bool = false,    // showMinimizedWindows == .showAtTheEnd
                                sortType: OrderSortType = .recentlyFocused,
                                currentSpaceIndex: Int? = nil) -> Bool {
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
            } else if let s0 = spaceIndex(a, currentSpaceIndex), let s1 = spaceIndex(b, currentSpaceIndex) {
                order = intOrder(s0, s1)
            } else if spaceIndex(a, currentSpaceIndex) != nil {
                order = .orderedAscending
            } else if spaceIndex(b, currentSpaceIndex) != nil {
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

    private static func compareByAppNameThenTitle(_ a: OrderWindow, _ b: OrderWindow) -> ComparisonResult {
        let order = (a.app.localizedName ?? "").localizedStandardCompare(b.app.localizedName ?? "")
        if order == .orderedSame {
            return a.state.title.localizedStandardCompare(b.state.title)
        }
        return order
    }

    /// A Space-less held tab sorts as on the current Space, where the filter shows it.
    private static func spaceIndex(_ w: OrderWindow, _ currentSpaceIndex: Int?) -> Int? {
        w.state.spaceIndexes.first ?? (w.state.isSpacelessHold ? currentSpaceIndex : nil)
    }

    private static func intOrder(_ a: Int, _ b: Int) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}

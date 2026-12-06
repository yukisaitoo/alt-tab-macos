import CoreGraphics

enum WindowLifecycleState: Equatable {
    case unverified
    case alive
    case axElementEnded
    case replacementPending
    case surfaceEnded
    case confirmedClosed
}

enum AxElementEndAvailability: Equatable {
    case foundReplacement
    case absent
    case noAnswer
}

enum AxElementEndVerdict: Equatable {
    case replacementFound
    case inconclusive
    case confirmedClosed
}

/// `groupShrank`: a still-published sibling's tab bar lost a tab. `groupGone`: no window the app publishes on
/// a Space the group was on carries the group's `AXTabGroup` identity any more. Either is the positive tab
/// evidence a retained surface needs; an inactive tab is absent from the app's window list while alive, so
/// absence alone never condemns a tab. Finder retains the closed group's last surface and sends no destroy
/// for it, so without `groupGone` a whole-group close left that window pending forever
/// (`testWholeTabGroupCloseConfirmsWhenNoPublishedWindowHostsTheGroup`).
/// `appHidden`: WeChat ends its window's element and stops publishing the window on ⌘H while the WindowServer
/// keeps the surface, so a hidden app's AX absence says "hidden", not "closed". The element comes back
/// with the window on unhide (`applyObservedWindowCreated` rebinds it).
enum AxElementEndPolicy {
    static func decide(ax: AxElementEndAvailability, surfacePresent: Bool, isTabbed: Bool,
                       groupShrank: Bool, groupGone: Bool, axQueryCoversWindow: Bool,
                       appHidden: Bool) -> AxElementEndVerdict {
        if ax == .foundReplacement { return .replacementFound }
        if !surfacePresent { return .confirmedClosed }
        if ax == .noAnswer || appHidden { return .inconclusive }
        if isTabbed { return groupShrank || groupGone ? .confirmedClosed : .inconclusive }
        if !axQueryCoversWindow { return .inconclusive }
        return .confirmedClosed
    }

    /// What an absent tab's siblings say: whether any may still live, and whether one's tab bar shrank below
    /// `previousTabCount`, the tab's own last count. Liveness is asked whatever that count is: a tab adopted
    /// by inactive-tab discovery and never selected has none, and leaving its live siblings unasked condemned
    /// it whenever the app had just rebuilt its `AXTabGroup` (`testATabWithoutItsOwnCountStillAsksItsSiblings`).
    static func siblingEvidence(siblings: [CGWindowID], previousTabCount: Int?,
                                probe: (CGWindowID) -> (present: Bool, tabCount: Int?)) -> (mayLive: Bool, shrank: Bool) {
        var mayLive = false
        for sibling in siblings {
            let answer = probe(sibling)
            mayLive = mayLive || answer.present
            if let previousTabCount, let tabCount = answer.tabCount, tabCount < previousTabCount { return (mayLive, true) }
            if mayLive && previousTabCount == nil { break }
        }
        return (mayLive, false)
    }
}

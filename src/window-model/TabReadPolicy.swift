import Cocoa

/// What we have learned about whether an app uses OS tabs at all.
enum AppTabCapability: Equatable {
    /// no window of this app has been read yet
    case unknown
    /// an `AXTabGroup` was found on one of its windows at least once
    case seenTabGroup
    /// every read so far found no `AXTabGroup`
    case neverSeenTabGroup
}

/// One tracked window, as the policy sees it.
struct TabReadCandidate: Equatable {
    let wid: CGWindowID
    let capability: AppTabCapability
    /// the owning app gained or lost a window since this window's tabs were last read
    let appWindowsChangedSinceLastRead: Bool
    /// nil = tabs have never been read for this window. Lower = read longer ago.
    let lastReadGeneration: UInt64?
    /// reads in a row that ended unknown since the last completed one
    var unknownStreak = 0
    /// the generation of the newest unknown read
    var lastUnknownGeneration: UInt64? = nil
    /// the owning app gained or lost a window since the newest unknown read
    var appWindowsChangedSinceLastUnknown = false
}

/// **Which windows pay for a tab read on a given switcher show.** The tab read is the most expensive thing
/// AltTab asks of other processes, and everything that changes a tab group already announces itself, so the
/// per-show read is a backstop: owed when something structural happened, when nothing is known yet, or by a
/// slow rolling sweep. The cost, the rules and what is deliberately not a rule are in `TabReadPolicySpecs.md`.
enum TabReadPolicy {
    /// How many otherwise-skipped windows are re-read per pass, oldest first. Small on purpose: it exists so
    /// a notification that never arrived is corrected within a few summons, not so the sweep stays cheap by
    /// accident. At 5, a 40-window desktop is fully re-checked inside ~8 shows at ~1/8 the cost of reading
    /// all of them.
    static let backstopReadsPerPass = 5
    /// Unknown reads in a row after which rules 1-3 stop electing a window until its app's window set changes
    /// again. Enough to ride out a tab bar mid-animation or one elapsed budget.
    static let unknownReadsBeforeBackstop = 3

    static func windowsToRead(_ candidates: [TabReadCandidate]) -> Set<CGWindowID> {
        var read = Set<CGWindowID>()
        var backstopEligible = [TabReadCandidate]()
        for candidate in candidates {
            let owed = candidate.lastReadGeneration == nil || candidate.capability == .unknown
                || candidate.appWindowsChangedSinceLastRead
            let failing = candidate.unknownStreak >= unknownReadsBeforeBackstop
                && !candidate.appWindowsChangedSinceLastUnknown
            if owed && !failing { read.insert(candidate.wid) } else { backstopEligible.append(candidate) }
        }
        // longest since the newest attempt first, completed or not, so a window that keeps failing goes to the back
        let ordered = backstopEligible.sorted {
            let a = max($0.lastReadGeneration ?? 0, $0.lastUnknownGeneration ?? 0)
            let b = max($1.lastReadGeneration ?? 0, $1.lastUnknownGeneration ?? 0)
            return a != b ? a < b : $0.wid < $1.wid
        }
        for candidate in ordered.prefix(backstopReadsPerPass) { read.insert(candidate.wid) }
        return read
    }
}

/// Page size bounds each allocation, not the number of children a window may expose. All pages share
/// the caller's time budget; partial reads are unknown and cannot prove a window has no tab group.
enum AxChildrenTraversal {
    enum Result: Equatable {
        case complete
        case stopped
        case unknown
    }

    static func walk<Element>(pageSize: Int, mayRead: () -> Bool, count: () -> Int?,
                              page: (Int, Int) -> [Element]?, visit: (Element) -> Bool?) -> Result {
        guard pageSize > 0, mayRead(), let total = count(), total >= 0 else { return .unknown }
        var offset = 0
        while offset < total {
            let amount = min(pageSize, total - offset)
            guard mayRead(), let elements = page(offset, amount), elements.count == amount else { return .unknown }
            for element in elements {
                guard mayRead(), let stop = visit(element) else { return .unknown }
                if stop { return .stopped }
            }
            offset += amount
        }
        // A shrinking or growing tree between page IPCs is not a complete observation.
        if total > pageSize {
            guard mayRead(), count() == total else { return .unknown }
        }
        return .complete
    }
}

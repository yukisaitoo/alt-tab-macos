import CoreGraphics

/// The identity of one native tab GROUP, as the OS itself models it: the `AXUIElementID` of the window's
/// `AXTabGroup` element. Every window of a group hands out the SAME element while it is the selected tab, so
/// two windows reporting the same token are in the same group by construction — no titles, no geometry, no
/// arrival-time pairing. Measured on Finder / Terminal / TextEdit (see `TabGroupsTable.recordToken` for the
/// limits that come with it). `UInt64` rather than `AXUIElementID` because this layer is pure and the AX
/// typealias lives in the app target only; the two are the same width and the shell passes one straight in.
typealias TabGroupToken = UInt64

/// The tab-group registry as a pure value type — the live `TabGroups` class delegates its storage and
/// mutations here, so the reducer and the live model share ONE implementation of membership semantics: a wid
/// belongs to at most one group, a group has ≥ 2 members and exactly one representative, `isTabbed` = member
/// ∧ ¬representative. Mutations return their log lines instead of logging (the caller logs / the replay
/// harness records), keeping this type dependency-free.
struct TabGroupsTable: Equatable {
    private(set) var membersByGroup = [Int: [CGWindowID]]()
    private(set) var groupByWid = [CGWindowID: Int]()
    private(set) var representativeByGroup = [Int: CGWindowID]()
    private(set) var nextGroupId = 1
    /// The last `AXTabGroup` element each window named while it was the SELECTED tab. Not a group id: the
    /// OS replaces the element on "Merge All Windows" and on every fullscreen transition, so this is a token
    /// that windows agree on for as long as it lives, and a new one simply starts a new agreement.
    private(set) var tokenByWid = [CGWindowID: TabGroupToken]()
    /// Groups geometry formed on the visible's AXTabGroup COUNT alone. Their links are our inference, so they
    /// must not stand in for AX confirmation on a later geometry pass (`TabWindow.groupFormedByTabCountOnly`).
    private(set) var countOnlyGroups = Set<Int>()

    /// What a mutation did: whether anything changed, which wids left membership, and the log lines to emit,
    /// in order.
    struct Mutation {
        var changed = false
        /// Test-facing: nothing in production reads it; the dissolution tests assert on it.
        var ungroupedWids = [CGWindowID]()
        var logs = [String]()
    }

    /// Picks a group's representative after a shrink left it without one. Called with the remaining member
    /// wids and the MID-MUTATION table (the shrunk member list is already written), so the caller can build
    /// coherent `TabWindow` snapshots for `TabGroupResolver.groupRepresentative`.
    typealias RepresentativePicker = ([CGWindowID], TabGroupsTable) -> CGWindowID?

    func groupId(of wid: CGWindowID) -> Int? { groupByWid[wid] }

    /// Remember which group element `wid` named on its last read as the selected tab.
    ///
    /// Three rules, each of them measured on Finder, Terminal and TextEdit:
    /// - **A nil read never clears.** Only the SELECTED tab exposes a tab bar at all, and Terminal's and
    ///   TextEdit's fullscreen bars are in a separate window no downward walk reaches — so "no token now" is
    ///   routine for a window that is still very much a tab. Same doctrine as nil titles: a group shrinks on
    ///   a positive signal, never on an absence.
    /// - **A DIFFERENT token overwrites.** That is a real move: a tab dragged into another window's bar
    ///   reports the destination's element from then on (its wid and element never change, only the group).
    ///   Overwriting is what stops the old group claiming it.
    /// - **Leaving or dissolving a group clears it.** A window that has never been grouped may still hold the
    ///   token of the bar it last read, which is how membership accrues (`matchSiblings` claims by it).
    mutating func recordToken(_ token: TabGroupToken?, for wid: CGWindowID) {
        guard let token else { return }
        tokenByWid[wid] = token
    }

    func siblingWids(of wid: CGWindowID) -> [CGWindowID]? {
        guard let gid = groupByWid[wid], let members = membersByGroup[gid] else { return nil }
        return members
    }

    func isTabbed(_ wid: CGWindowID) -> Bool {
        guard let gid = groupByWid[wid] else { return false }
        return representativeByGroup[gid] != wid
    }

    /// Does this group have a CLAIM TO THE SCREEN — a member on some Space, or one held through a tab swap?
    /// A live group's background tabs are legitimately Space-less and its representative must show, but a
    /// group whose EVERY member is Space-less is dead remains (Finder retains destroyed tab windows), and
    /// exempting those from phantom detection kept a ghost tile visible forever and shielded the corpses
    /// from the dead-window sweep. `spaceIdsOf` reads from whichever window store the caller owns.
    /// Known gap: a BORROWED Space counts as a claim, so a dead group can keep one forever. When a background
    /// member is synced before its representative, it borrows the representative's Space (`applyWindowSpaces`),
    /// the representative then reads empty and borrows it back (`showAsGroupRepresentative`), and every sync
    /// repeats that loan. Ignoring borrowed Spaces here is not the fix: a live group's representative is
    /// briefly Space-less mid-swap, and its ghost tile would flicker.
    func hasScreenClaim(_ gid: Int, held: Set<CGWindowID>, spaceIdsOf: (CGWindowID) -> [UInt64]?) -> Bool {
        (membersByGroup[gid] ?? []).contains { !(spaceIdsOf($0)?.isEmpty ?? true) || held.contains($0) }
    }

    /// The member `wid`'s group shows (its active tab), unless that is `wid` itself.
    func activeTabSibling(of wid: CGWindowID) -> CGWindowID? {
        guard let gid = groupByWid[wid], let rep = representativeByGroup[gid], rep != wid else { return nil }
        return rep
    }

    /// Make `wids` a group, EXACTLY: members taken from other groups shrink or dissolve those groups.
    /// `countOnly`: geometry confirmed this fold by the tab count alone. A group that keeps any member of a
    /// group confirmed otherwise stays confirmed, and a confirmed re-formation clears the mark.
    mutating func form(_ wids: [CGWindowID], representative: CGWindowID, reason: String, countOnly: Bool = false,
                       repPicker: RepresentativePicker) -> Mutation {
        var members = [CGWindowID]()
        for w in wids where !members.contains(w) { members.append(w) }
        guard members.count > 1, members.contains(representative) else { return Mutation() }
        // fast path: the exact same set already IS a group — order + representative upkeep only, no log spam
        if let gid = groupByWid[representative], Set(membersByGroup[gid] ?? []) == Set(members) {
            membersByGroup[gid] = members
            if !countOnly { countOnlyGroups.remove(gid) }
            return setRepresentative(representative, reason: reason)
        }
        var result = Mutation(changed: true)
        let oldGids = Set(members.compactMap { groupByWid[$0] })
        let gid = nextGroupId
        nextGroupId += 1
        for w in members { groupByWid[w] = gid }
        membersByGroup[gid] = members
        representativeByGroup[gid] = representative
        if countOnly && oldGids.allSatisfy({ countOnlyGroups.contains($0) }) { countOnlyGroups.insert(gid) }
        for old in oldGids { shrinkAfterDetach(old, reason: "\(reason)→g\(gid)", repPicker: repPicker, into: &result) }
        result.logs.append("group form g\(gid) rep=#\(representative) members=\(members) reason=\(reason)")
        return result
    }

    /// Take `wid` out of its group (see `TabGroups.remove`).
    mutating func remove(_ wid: CGWindowID, reason: String, repPicker: RepresentativePicker) -> Mutation {
        guard let gid = groupByWid[wid] else { return Mutation() }
        var result = Mutation(changed: true)
        groupByWid[wid] = nil
        tokenByWid[wid] = nil
        result.ungroupedWids.append(wid)
        shrinkAfterDetach(gid, reason: "\(reason) -#\(wid)", repPicker: repPicker, into: &result)
        return result
    }

    /// Move a group's representative — which member it shows. No-op (and no log) when already there.
    mutating func setRepresentative(_ wid: CGWindowID, reason: String) -> Mutation {
        guard let gid = groupByWid[wid], representativeByGroup[gid] != wid else { return Mutation() }
        representativeByGroup[gid] = wid
        return Mutation(changed: true, logs: ["group rep g\(gid) rep=#\(wid) reason=\(reason)"])
    }

    /// Settle a group after members were detached: drop them from the member list, dissolve when ≤ 1
    /// remains, re-pick the representative if it was the one taken.
    private mutating func shrinkAfterDetach(_ gid: Int, reason: String, repPicker: RepresentativePicker,
                                            into result: inout Mutation) {
        let remaining = (membersByGroup[gid] ?? []).filter { groupByWid[$0] == gid }
        if remaining.count <= 1 {
            for w in remaining {
                groupByWid[w] = nil
                tokenByWid[w] = nil
                result.ungroupedWids.append(w)
            }
            membersByGroup[gid] = nil
            representativeByGroup[gid] = nil
            countOnlyGroups.remove(gid)
            result.logs.append("group dissolve g\(gid) reason=\(reason)")
        } else {
            membersByGroup[gid] = remaining
            // a group must always have a representative (else every member derives tabbed and the whole
            // group hides) — re-pick when it left with the detached members
            if !remaining.contains(representativeByGroup[gid] ?? 0) {
                representativeByGroup[gid] = repPicker(remaining, self) ?? remaining.first
            }
            result.logs.append("group shrink g\(gid) members=\(remaining) rep=#\(representativeByGroup[gid] ?? 0) reason=\(reason)")
        }
    }
}

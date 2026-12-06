import CoreGraphics
import Foundation

/// One window as the reducer sees it.
///
/// **The synthetic-fact rule lives here.** Facts the adapter writes that aren't raw OS reports — the hold
/// (`held`), a borrowed Space (`spaceIsBorrowed`), the mirrored fullscreen flag (`isFullscreenMirrored`) —
/// are first-class fields, so no kernel can read a synthetic fact as OS evidence. `genuineIsFullscreen` masks the
/// mirrored copy for the projections that must see only OS evidence (`tabWindow` and `Windows.describedSurfaces`);
/// `storedWindowState` keeps the mirrored value, so the filters treat a fullscreen window's background tabs as
/// fullscreen. `TrackedWindowState.tabWindow` is the only projection to the tab kernels' `TabWindow`, forwarding
/// the hold and the borrow: the live `TabGroups` re-pick goes through it too, and a second copy would drift.
struct TrackedWindow: Equatable {
    /// stable identity: "wid-N" for tracked windows, "pid-N" for an app's
    /// windowless placeholder (placeholders hold MRU slots, so they must exist here for the shifts to match)
    var id: String
    var wid: CGWindowID?
    var pid: pid_t
    var title = ""
    var size: CGSize?
    var position: CGPoint?
    var spaceIds = [UInt64]()               // CGSSpaceID === UInt64
    var spaceIndexes = [Int]()              // SpaceIndex === Int
    var isOnAllSpaces = false
    /// SYNTHETIC marker: `spaceIds` was COPIED from a tab sibling (the backfill onto background tabs; the
    /// borrow onto a representative that just backgrounded) rather than reported by CGS/WindowServer. A
    /// borrowed Space is OUR annotation, not evidence: rules that read "holds a Space" as "genuinely
    /// on-screen" must see this flag, or the annotation defeats them (see `TabGroupResolver`'s annotated-Space
    /// rule). Cleared whenever genuine Space evidence arrives (a CGS map hit, a 1325 delta).
    ///
    /// Leaving the group does NOT clear it, and does not strip the Space either: stripping writes a fact
    /// nobody told us — "CGS places this window nowhere" — which is precisely the strong phantom signal, so an
    /// ungrouped live window would be HIDDEN on our own guess
    /// (`testLeavingAGroupKeepsTheLentSpaceSoALiveWindowIsNotHidden`). The flag alone keeps an orphaned
    /// ex-member claimable (`testExRepresentativeWithABorrowedSpaceIsClaimable`), and an ex-member that is
    /// genuinely gone is not left standing: a completed empty Space answer turns it phantom and hands it to the
    /// dead-window sweep. A failed query stays unknown and preserves this value until another provider answers.
    var spaceIsBorrowed = false
    var isFullscreen = false
    /// SYNTHETIC marker: `isFullscreen` was MIRRORED from the active tab sibling, not reported by the
    /// WindowServer (a background tab gets no WS geometry event, so its own flag would go stale — the mirror
    /// keeps the fullscreen/minimized FILTERS correct for the whole group). Like `spaceIsBorrowed`, it marks
    /// a synthetic write: tab-grouping rules must see only GENUINE (OS-reported) fullscreen
    /// (`testFullscreenMirroredTabsAreNeverClaimedAcrossFrames`). Cleared whenever the WindowServer
    /// reports the flag genuinely.
    var isFullscreenMirrored = false
    /// Fullscreen as the OS reported it, with the mirrored copy masked: what tab grouping and admission read.
    var genuineIsFullscreen: Bool { isFullscreen && !isFullscreenMirrored }
    var isMinimized = false
    var isWindowlessApp = false
    /// the latched CGS phantom verdict; the user-facing value is the derived `isPhantom(app:held:groups:spaceIdsOf:)`
    var cgsPhantomLatch = false
    /// The WindowServer's ordered-in bit (`WsWindowState.isVisible`): this window is ON SCREEN right now.
    /// Genuine OS evidence, not an annotation.
    ///
    /// It is what separates a background TAB from a window that merely lost its Space membership, which is a
    /// distinction geometry alone cannot make. Measured on macOS 26 by building a
    /// real tab group: the background tab reads ordered-OUT with `spaceTypeMask` 0 and no CGS Space, while
    /// its selected sibling and an unrelated window both read ordered-IN, `spaceTypeMask` 1, with a Space.
    /// So an on-screen window is never somebody's background tab, whatever the Space query says about it.
    ///
    /// Defaults FALSE = "not known to be on screen". The grouping rules only ever refuse a fold on a TRUE, but
    /// other rules read `!isOrderedIn` as evidence (`isClosingOffScreen`, background-tab detection), so a
    /// window whose bit was never learned counts as off-screen there.
    var isOrderedIn = false
    /// The WindowServer's compositing alpha (`WsRawWindow.alpha`). `0` is the alpha-0 phantom family stated
    /// exactly rather than inferred; 1 is every ordinary window. Defaults to 1 so an unset fixture is opaque.
    var alpha: Float = 1
    /// The Space this window most recently LEFT (from a 1326), cleared when it joins one again. HISTORY, and
    /// the only thing that distinguishes a tab which just backgrounded inside window A from a brand-new tab
    /// of window B: by current facts both are merely Space-less, same app, same size, unlinked. Genuine CGS
    /// evidence, not an annotation: the event names the Space.
    var lastLeftSpaceId: UInt64?
    /// **The handover edge.** The wid that took this window's place on the Space it just left — its 1326 and
    /// that wid's 1325 name the same Space within `recentPairingWindow`. Cleared when this window joins a
    /// Space again (it is no longer the one that was replaced).
    ///
    /// This is the fact a Space cannot supply. `lastLeftSpaceId` names the SPACE left, which identifies the
    /// WINDOW only where one window owns a Space — true in fullscreen, false everywhere else: two Terminal
    /// windows stacked at the same frame on one Space are identical on every other fact, so "it left Space 1"
    /// is true of both and geometry hands one window's tab to the other
    /// (`testBackgroundedTabIsNotStolenByAStackedWindowOfTheSameApp`). The successor's WID names the window.
    ///
    /// Recorded from either direction, because the two halves race: the leave may land first (the join is
    /// paired when it arrives) or the join first (the leave is paired against the remembered join). The
    /// `HandoverOrder` fuzz axis exists to keep both live.
    var replacedByWid: CGWindowID?
    /// The other end of the same edge: the wid THIS window replaced on the Space it just joined. Read by
    /// `dragOutVerdict`, which owns the rule: a join that replaced the previous representative or a group
    /// member is a tab SWITCH; one that replaced an unrelated window, or nobody, is a drag-out candidate.
    /// Cleared when this window leaves a Space.
    var replacedWid: CGWindowID?
    /// Tab-button count from this window's last AXTabGroup read (0 = none / not tabbed). Written by the two
    /// paths that read tabs (`discoveryLanded`, `titleAndTabsRead`) and NEVER cleared by a nil read: an
    /// active tab reports no AXTabGroup transiently while tabs are created or switched, and the whole
    /// nil-titles policy exists because that transient must not be read as "no longer tabbed". Cleared only
    /// by a positive signal, when a read RETURNS titles saying otherwise. See `TabWindow.tabCount`.
    var tabCount = 0
    /// The last completed AX tab-bar read. `unknown` means no answer was obtained and must never be folded
    /// into `standalone`; the latter is an actual successful read which found no AXTabGroup.
    var tabGroupObservation = TabGroupObservation.unknown
    /// The last direct Space-membership answer. The displayed `spaceIds` may still be a borrowed tab Space,
    /// so this preserves whether CGS actually answered independently of the derived presentation value.
    var spaceMembershipObservation = SpaceMembershipObservation.unavailable
    /// **The MRU truth**: the uptime at which the OS last told us this window came forward (the event's own
    /// `now`, never a time we invent). 0 = never seen focused, which sorts behind every window that was.
    /// Stored rather than derived because it is the one thing that survives a LATE report: a window
    /// discovered 80ms after its order-in, or any event we could only apply once the wid was tracked, is
    /// placed by WHEN IT HAPPENED instead of when we got around to it (a late WeChat window would otherwise land last).
    var focusedAt: TimeInterval = 0
    /// DERIVED from `focusedAt` by `recomputeFocusRanks`: the dense MRU rank (0 = most recent). Never assign
    /// it to express a focus; call `noteFocus`.
    var lastFocusOrder = 0
    var creationOrder = 0
    /// whether a thumbnail exists (the reducer decides thumbnail BORROWING between siblings; the pixels stay
    /// in the shell — `ReducerEffect.copyThumbnail`)
    var hasThumbnail = false
    var lifecycle = WindowLifecycleState.alive
    /// The app ended the window's AX element and the WindowServer ordered its surface out: to the user it
    /// is closed, though the cross-source verdict is still 150ms+ away. Apps that retain the surface on
    /// close (Electron: Slack, Joplin) need that verdict to remove it, and an alt-tab in between drew the
    /// closed window (`testAxElementEndHidesTheWindowOnlyOnceItLeftTheScreen`). An AX end on a window still on
    /// screen proves nothing and keeps it.
    /// A hidden app can end its element without closing the window (WeChat).
    func isClosingOffScreen(appHidden: Bool) -> Bool {
        lifecycle == .axElementEnded && !isOrderedIn && !appHidden
    }

    /// The STORED kernel record: `isPhantom` carries the CGS latch and `isTabbed` is always false,
    /// because both live facts are derived by whoever holds the tab registry — `TrackedWindowState` for the
    /// reducer, the live `Window` for the shell. Feed this to `syncVerdict`; the derived record is
    /// `TrackedWindowState.windowState(_:)` on one side and `Window.state` on the other.
    var storedWindowState: WindowState {
        WindowState(isPhantom: cgsPhantomLatch, isWindowlessApp: isWindowlessApp,
            isFullscreen: isFullscreen, isMinimized: isMinimized, isTabbed: false,
            isOnAllSpaces: isOnAllSpaces, spaceIds: spaceIds, spaceIndexes: spaceIndexes,
            lastFocusOrder: lastFocusOrder, creationOrder: creationOrder, title: title)
    }

    /// DERIVED phantom verdict, computed at read time and never latched, so a window whose Space membership
    /// recovers shows again immediately. The ONE implementation behind both the live `Window.isPhantom`
    /// and the reducer's `TrackedWindowState.isPhantom(_:)`; each passes its own registry and window store.
    /// Composition, most specific first:
    /// - a HELD tab is never phantom: it just backgrounded as a new tab takes over, and must keep its tile
    ///   through the ~640ms discovery gap until the incoming tab's claim or the hold release settles it;
    /// - a tab-group member is never phantom while its group has a screen claim
    ///   (`TabGroupsTable.hasScreenClaim`): a background tab is legitimately Space-less, and visibility inside
    ///   a live group is the registry's decision. Without a claim the members fall to their own facts;
    /// - otherwise `PhantomWindowDetector.syncVerdict` over the stored record: the strong signal (no Space at
    ///   all — Joplin / Sprig / `show:false` Electron) evaluated live, OR'd with the latched CGS verdict
    ///   (`cgsPhantomLatch`, set by `WindowEventReducer`, the only source of the weak/alpha=0 case).
    func isPhantom(app: ApplicationState, held: Set<CGWindowID>, groups: TabGroupsTable,
                   spaceIdsOf: (CGWindowID) -> [UInt64]?) -> Bool {
        if let wid {
            if held.contains(wid) { return false }
            if let gid = groups.groupId(of: wid), groups.hasScreenClaim(gid, held: held, spaceIdsOf: spaceIdsOf) {
                return false
            }
        }
        return PhantomWindowDetector.syncVerdict(storedWindowState, app, isOrderedIn: isOrderedIn, alpha: alpha)
    }

    /// Writes a Space answer and what derives from it. Inactive tabs return no Space from
    /// `CGSCopySpacesForWindows`, so an empty answer falls back to `activeTabSpaces` (the active tab sibling's
    /// Spaces, nil when there is none or the answer must not borrow), MARKED borrowed. macOS bug: move a tab
    /// group to another Space and its other tabs stay on the old one, until the Dock focuses one and it
    /// teleports over; it behaves differently if the group was minimized after the move.
    mutating func setSpaces(_ answer: [UInt64], activeTabSpaces: [UInt64]?, spaceIndexById: [UInt64: Int]) {
        let borrowed = answer.isEmpty ? activeTabSpaces ?? [] : []
        let ids = answer.isEmpty ? borrowed : answer
        spaceIds = ids
        spaceIndexes = ids.compactMap { spaceIndexById[$0] }
        isOnAllSpaces = ids.count > 1
        spaceIsBorrowed = !borrowed.isEmpty
    }

    /// Takes `source`'s Spaces, marked borrowed: an annotation of where this window's tab group is shown, never OS
    /// evidence about this window.
    mutating func borrowSpaces(of source: TrackedWindow) {
        spaceIds = source.spaceIds
        spaceIndexes = source.spaceIndexes
        isOnAllSpaces = source.isOnAllSpaces
        spaceIsBorrowed = !source.spaceIds.isEmpty
    }
}

/// The per-app facts the orchestration reads: the kernel-facing `ApplicationState` plus `isActive`, whether
/// this app is the frontmost one, which several event decisions key on. The bridge derives it from
/// `frontmostPid`; it is never read from `NSRunningApplication` (see `TrackedWindowStateBridge.snapshot`).
struct TrackedApp: Equatable {
    var state: ApplicationState
    var isActive = false
}

enum TabGroupObservation: Equatable {
    case unknown
    case standalone
    case group(titles: [String], token: TabGroupToken?)

    var titles: [String]? {
        guard case .group(let titles, _) = self else { return nil }
        return titles
    }

    var token: TabGroupToken? {
        guard case .group(_, let token) = self else { return nil }
        return token
    }
}

enum SpaceMembershipObservation: Equatable {
    case unavailable
    case known([UInt64])

    var spaceIds: [UInt64]? {
        guard case .known(let ids) = self else { return nil }
        return ids
    }
}

/// The pure, replayable snapshot of the window model — everything the event-handling ORCHESTRATION reads
/// and writes, lifted off the live object graph (`Windows.list` / `Window` / `TabGroups` statics / the
/// held set on `Windows`) into one value type. `WindowEventReducer` evolves it as
/// `(TrackedWindowState, ReducerInput) -> [ReducerEffect]`; the adapters (`WindowServerEvents`, `Applications`,
/// `TabGroups`) shrink to an IO shell that snapshots, reduces, applies, and executes effects. A debug-log
/// recording then replays as a unit test: fixture = initial state + inputs, assertions = invariants after
/// every step (see `TestReducerRunner`).
///
/// It holds the window list (in `Windows.list` order — the title-match and geometry
/// passes are order-sensitive, "first compatible wins"), the app facts, the group registry, the held
/// set the shell keeps on `Windows`, and the Space topology the
/// decisions read. Plus the DERIVED reads (`isTabbed` / `isPhantom`) and the kernel projections
/// (`tabWindow` / `windowState`). The live `Window` shares the same implementations (`TrackedWindow.isPhantom`,
/// `TabGroupsTable`) and `TabGroups` re-picks through `tabWindow`, so live and replayed decisions see
/// identical facts.
struct TrackedWindowState: Equatable {
    var windows = [TrackedWindow]()
    var apps = [pid_t: TrackedApp]()
    var groups = TabGroupsTable()
    /// `Windows.windowsHeldVisibleForTab` — SYNTHETIC: a just-backgrounded tab kept visible through the
    /// new-tab discovery gap
    var held = Set<CGWindowID>()

    /// Physical promotion evidence held over the discovery gap, in one of two strengths.
    enum FocusPromotion: Equatable {
        /// The OS put an untracked window on the visible Space (1325). Applied as the front on arrival when
        /// birth/replacement evidence says it is a tab takeover, which is what the group machinery needs.
        case asserted
        /// An untracked window merely ordered in. It is eligible for rediscovery repair only if it belongs to
        /// the app that was FRONTMOST at that instant, and the pid is what an untracked wid cannot tell us —
        /// so the check waits for discovery. Applied at `at`, behind any newer confirmed attention: fronting
        /// it on arrival would hand the order to a window the user has already left.
        case circumstantial(at: TimeInterval, frontmostPid: pid_t)
    }

    /// Uptime of the input being reduced (`systemUptime`), stamped by the shell before each dispatch. An
    /// input fact like any other, not a clock read: it exists so the branches that move the MRU without an
    /// event of their own (a re-front after a close, a group's elected visible) can stamp `focusedAt` with
    /// the moment they ran. Branches whose input CARRIES a `now` pass that instead — it is the truer time.
    /// Deliberately NOT carried between dispatches: every dispatch stamps its own.
    var now: TimeInterval = 0

    /// One half of a Space HANDOVER, waiting for the other. See `TrackedWindow.replacedByWid`.
    struct SpaceHandoverHalf: Equatable {
        var wid: CGWindowID
        var at: TimeInterval
    }

    /// A handover edge whose other half was an UNTRACKED wid — Finder mints one per tab switch, with no
    /// create event — kept until that wid is discovered and can carry it. `pendingSideJoined` says which end
    /// the pending wid is: it JOINED the Space (so it replaced the partner) or it LEFT it (so the partner
    /// replaced it). Consumed at `discoveryLanded`, which is also where the pid can finally be compared.
    struct PendingHandoverEdge: Equatable {
        var partnerWid: CGWindowID
        var pendingSideJoined: Bool
    }

    /// **Everything the reducer remembers that has NO home in the live model.** The fields above are
    /// projections of a `Window` / `TabGroups` / `Spaces` fact, so the bridge can rebuild them from the model
    /// on every dispatch; these have nowhere to be rebuilt FROM. They exist only in between two inputs, which
    /// is precisely what makes them fragile: `TrackedWindowStateBridge.snapshot()` starts from a fresh
    /// `TrackedWindowState()`, so a field it does not carry is empty at the start of every single input and
    /// any set written by one event and read by the next silently never fires. No replay test can catch that:
    /// `TestReducerRunner` threads one state through a whole scenario and never round-trips it through the
    /// bridge, so the reducer's tests stay green while the feature does nothing in the app.
    ///
    /// They are grouped into ONE value so the bridge parks the whole thing in one assignment each way and a
    /// new field cannot be forgotten. Add fields HERE, not to `TrackedWindowState` — and if a new field truly
    /// belongs at the top level, `TrackedWindowStateFieldsTests` will fail until it is classified, because
    /// that is the only thing standing between this class of bug and a green test suite.
    struct Carried: Equatable {
        /// **Wids the WindowServer said were newly created, rather than existing surfaces shown again.** A create
        /// event (811) is the only thing that tells the two apart, and the difference decides whether an arrival
        /// may take the front: a wid that joins the visible Space with no create is a tab switch minting nothing,
        /// so the user went there, while a wid that was born joins that same Space just by existing. Read as
        /// attention, that join would front every new window whatever the user was doing, so `discoveryLanded`
        /// keeps the promotion for a created wid only when it took another window's place. A window that really
        /// did take keys is fronted by its app's own answer, not from here. Also gates tab-grouping's
        /// `activeIsNewlyDiscovered`. Cleared on focus, destroy and removal.
        var recentlyCreated = Set<CGWindowID>()
        /// wid → the Space a `windowRemovedFromSpace` (1326) took it off while it was still UNtracked — the delta was dropped because
        /// there was no `Window` to apply it to. During a rapid tab burst a new tab backgrounds (loses its Space)
        /// before its async discovery lands, so discovery would otherwise keep the wrong current-Space default and
        /// the background tab would show as a separate window until the next show. The reducer's
        /// `.discoveryLanded` consumes this to record the tab Space-less at discovery. Cleared if the wid is
        /// re-added to a Space, or on destroy/removal.
        /// The SPACE matters, not just the fact: a backgrounding tab leaves its Space and stays nowhere,
        /// but a window going FULLSCREEN also leaves its old Space — having just joined a new one — and must not
        /// be forced Space-less at discovery, or it goes phantom
        /// (`testMintedTabThatGoesFullscreenBeforeDiscoveryKeepsItsSpace`).
        var pendingSpaceRemoval = [CGWindowID: UInt64]()
        /// wids that received physical promotion evidence (a visible-Space join or an order-in in the front app)
        /// while still untracked, with the time it happened. `.discoveryLanded` consumes it as structural repair,
        /// so a rediscovered tab or re-shown window is neither stranded at the back nor wrongly given a front the
        /// user has since left. Cleared on destroy/removal. See `TrackedWindowState.FocusPromotion`.
        var pendingFocusPromotion = [CGWindowID: FocusPromotion]()
        /// Windows in no group still wearing a mirrored fullscreen flag, already asked about
        /// (`WindowEventReducer.mirrorActiveTabStateToInactiveTabs`). Rebuilt on every reconcile, so the next one
        /// after the answer clears its flag, it rejoins a group, or it is gone takes it out.
        var fullscreenRechecksAsked = Set<CGWindowID>()
        /// Leading move-discovery attempts, including those whose asynchronous admission has not landed yet.
        var moveDiscoveryAt = [CGWindowID: TimeInterval]()
        /// Wids the WindowServer took OFF screen (an 816) and has not put back yet. It exists to tell the two
        /// meanings of an order-in apart: a RAISE of a window that was on screen all along (Cmd+`), versus a
        /// RE-SHOW of one that had left it (Space switch, fullscreen exit, un-hide). Only the first is a focus
        /// signal — see `movedResizedOrOrderedIn`.
        var offScreen = Set<CGWindowID>()
        /// Untracked wids the WindowServer ordered in since their last order-out: not minimized, whatever the
        /// minimized tag their discovery reads says (`WindowEventReducer.discoveryLanded`).
        var orderedInUntracked = Set<CGWindowID>()
        /// How many times a window read on screen but fully transparent has been read again
        /// (`WindowEventReducer.windowServerStateRead`). Bounded, so a window that stays that way is not polled.
        var transparentRereads = [CGWindowID: Int]()
        /// uptime of the most recent `windowCreated`
        var lastWindowCreatedAt: TimeInterval = 0
        /// The wid of that most recent `windowCreated` (the pair to `lastWindowCreatedAt`, exactly as
        /// `lastUntrackedVisibleSpaceJoinWid` pairs with its `At`). A create is the OTHER way a mint can be
        /// superseded before discovery — opening a tab rather than switching to one.
        var lastWindowCreatedWid: CGWindowID?
        /// uptime of the most recent UNTRACKED window joining a visible Space — Finder's tab switch mints a
        /// brand-new wid with no create event, so this 1325 is its only replacement signal (feeds
        /// `shouldHoldVisibleThroughDiscovery` like `lastWindowCreatedAt` does for creations)
        var lastUntrackedVisibleSpaceJoinAt: TimeInterval = 0
        /// The UNTRACKED wid that most recently announced itself by joining a visible Space — the incoming half
        /// of a Finder-style minted tab switch, paired by time with the outgoing tab's leave where no handover
        /// edge exists (`WindowEventReducer.spaceMembershipChanged`).
        var lastUntrackedVisibleSpaceJoinWid: CGWindowID?
        /// The same pair for an untracked join of ANY Space, visible or not: a mint that leaves its Space before
        /// discovery hands its pending group to this wid (or to `lastWindowCreatedWid`, whichever is newer). A
        /// tab switch in a window on a Space the visible list does not name still mints a successor
        /// (`testSupersededMintOnASpaceNotListedVisibleHandsItsGroupOn`); the visible pair stays separate
        /// because it also drives the hold and promotion decisions.
        var lastUntrackedSpaceJoinWid: CGWindowID?
        var lastUntrackedSpaceJoinAt: TimeInterval = 0
        /// Minted wid → the group members it is taking over from, recorded when a tab handover is seen
        /// (`WindowEventReducer.spaceMembershipChanged`, `armInheritanceAfterJoin`) and consumed at the minted
        /// wid's discovery. Pure causality from the event stream; the drag-out verdict still rules
        /// asynchronously if the frames say the tab was actually torn out. Key lifetime: see `pendingHandoverEdge`.
        var pendingGroupInheritance = [CGWindowID: [CGWindowID]]()
        /// Superseded mint → the members its window had when it was superseded (its peers), written at the
        /// hand-on in `WindowEventReducer.spaceMembershipChanged`; at its own discovery the mint joins the group
        /// of a surviving peer. The key is ALREADY superseded, so a supersede never drains it: a tab
        /// backgrounded again is still a tab of the same window. Its first accepted landing consumes it;
        /// destroy, rejection by admission and `Windows.removeWindows` go through `dropGroupMembership`.
        var pendingGroupMembership = [CGWindowID: [CGWindowID]]()
        /// Untracked wid → the Space it last JOINED. An untracked wid leaving a Space means two different
        /// things: superseded before discovery ever reached it (drop what it had pending), or simply MOVED — it
        /// joined another Space first, which is what a fullscreen transition looks like. Only the Space it is
        /// leaving tells them apart.
        var untrackedJoinedSpace = [CGWindowID: UInt64]()
        /// Per Space, the most recent JOIN and LEAVE — the raw material of the handover edge. Two tables rather
        /// than one because the halves race: whichever lands first waits here for the other, so the pairing is
        /// order-independent by construction (the `HandoverOrder` fuzz axis keeps both directions honest).
        /// Keyed by Space, because that is what makes the two events one event: a window took another's PLACE.
        var lastSpaceJoin = [UInt64: SpaceHandoverHalf]()
        var lastSpaceLeave = [UInt64: SpaceHandoverHalf]()
        /// **Keys are untracked wids when written** — both writes in `recordHandover` are gated on
        /// `windowIndex(wid) == nil` — and the wid's first discovery landing consumes the entry: the `newlyTracked`
        /// one, or for a window exact attention admitted from its WindowServer row, the first landing after that
        /// (`WindowEventReducer.holdsUntrackedState`). The same holds for `pendingGroupInheritance` (keyed on an
        /// untracked joiner or successor). Between an attention admission and its landing the key IS tracked, so
        /// `Windows.removeWindows` drains both maps. A key of either that never becomes tracked at all is
        /// drained on the three paths where that is decided: superseded, destroyed, and rejected by admission.
        var pendingHandoverEdge = [CGWindowID: PendingHandoverEdge]()

        /// Drops the wid's own pending membership and strikes it from every entry's peers: an entry whose last
        /// peer is gone has no window left to join.
        mutating func dropGroupMembership(of wid: CGWindowID) {
            pendingGroupMembership.removeValue(forKey: wid)
            for (rider, peers) in pendingGroupMembership where peers.contains(wid) {
                let left = peers.filter { $0 != wid }
                pendingGroupMembership[rider] = left.isEmpty ? nil : left
            }
        }
    }
    var carried = Carried()

    var visibleSpaces = [UInt64]()
    /// Space topology (`Spaces.idsAndIndexes`), for deriving `spaceIndexes` from `spaceIds`
    var spaceIndexById = [UInt64: Int]()
    var frontmostPid: pid_t?

    // MARK: window access

    func window(_ wid: CGWindowID) -> TrackedWindow? {
        windows.first { $0.wid == wid }
    }

    func windowIndex(_ wid: CGWindowID) -> Int? {
        windows.firstIndex { $0.wid == wid }
    }

    func appState(_ pid: pid_t) -> ApplicationState {
        apps[pid]?.state ?? ApplicationState(pid: pid, bundleIdentifier: nil, localizedName: nil, isHidden: false)
    }

    // MARK: derived facts (mirroring the live `Window` computed properties)

    func isTabbed(_ w: TrackedWindow) -> Bool {
        w.wid.map { groups.isTabbed($0) } ?? false
    }

    func isPhantom(_ w: TrackedWindow) -> Bool {
        w.isPhantom(app: appState(w.pid), held: held, groups: groups, spaceIdsOf: { window($0)?.spaceIds })
    }

    // MARK: kernel projections

    /// The `TabWindow` snapshot the tab kernels see, for the reducer and the live `TabGroups` alike:
    /// fullscreen arrives as `genuineIsFullscreen`, the hold and the borrow as the first-class flags they are.
    func tabWindow(_ w: TrackedWindow) -> TabWindow {
        tabWindow(w, in: groups)
    }

    /// Same projection over an explicit (possibly mid-mutation) registry: the reducer's representative re-pick
    /// passes the mid-mutation table here.
    func tabWindow(_ w: TrackedWindow, in table: TabGroupsTable) -> TabWindow {
        let wid = w.wid ?? 0
        return TabWindow(pid: w.pid, wid: wid, size: w.size, position: w.position,
            spaceIds: w.spaceIds, title: w.title, isTabbed: table.isTabbed(wid),
            isFullscreen: w.genuineIsFullscreen,
            isMinimized: w.isMinimized, tabbedSiblingWids: table.siblingWids(of: wid),
            isHeld: held.contains(wid),
            spaceIsBorrowed: w.spaceIsBorrowed,
            isOrderedIn: w.isOrderedIn,
            lastFocusOrder: w.lastFocusOrder,
            lastLeftSpaceId: w.lastLeftSpaceId,
            replacedByWid: w.replacedByWid,
            replacedWid: w.replacedWid,
            tabCount: w.tabCount,
            tabGroupToken: table.tokenByWid[wid],
            groupFormedByTabCountOnly: table.groupId(of: wid).map { table.countOnlyGroups.contains($0) } ?? false)
    }

    /// The reducer's derived record: patches `isTabbed` and `isPhantom` only, leaving `isHeldVisibleForTab` at
    /// its default, so it is not the full `Window.state` record.
    func windowState(_ w: TrackedWindow) -> WindowState {
        var s = w.storedWindowState
        s.isTabbed = isTabbed(w)
        s.isPhantom = isPhantom(w)
        return s
    }

    // MARK: group mutations (wrappers around `TabGroupsTable`)

    /// The representative re-pick every group mutation shares: `TabGroupResolver.groupRepresentative` over
    /// snapshots taken against the mid-mutation registry — same data flow as the live `TabGroups`.
    private func repPicker(_ remaining: [CGWindowID], _ table: TabGroupsTable) -> CGWindowID? {
        TabGroupResolver.groupRepresentative(remaining.compactMap { wid in window(wid).map { tabWindow($0, in: table) } })
    }

    @discardableResult
    mutating func formGroup(_ wids: [CGWindowID], representative: CGWindowID, reason: String,
                            countOnly: Bool = false) -> (changed: Bool, logs: [String]) {
        var table = groups
        let m = table.form(wids, representative: representative, reason: reason, countOnly: countOnly,
                           repPicker: repPicker)
        groups = table
        return (m.changed, m.logs)
    }

    mutating func removeFromGroup(_ wid: CGWindowID, reason: String) -> [String] {
        var table = groups
        let m = table.remove(wid, reason: reason, repPicker: repPicker)
        groups = table
        return m.logs
    }

    mutating func setGroupRepresentative(_ wid: CGWindowID, reason: String) -> [String] {
        groups.setRepresentative(wid, reason: reason).logs
    }

    // MARK: MRU

    /// A placeholder represents the same app after its last window disappears. Inherit the existing
    /// evidence rather than inventing a new focus time; a close can land after the user switched away.
    mutating func inheritWindowlessFocus(_ id: String, replacing removed: [TrackedWindow] = []) {
        guard let i = windows.firstIndex(where: { $0.id == id && $0.isWindowlessApp }) else { return }
        let pid = windows[i].pid
        let departed = removed.filter { $0.pid == pid && !$0.isWindowlessApp }
        let candidates = departed.isEmpty ? windows.filter { $0.pid == pid && !$0.isWindowlessApp } : departed
        guard let previous = candidates.min(by: { $0.lastFocusOrder < $1.lastFocusOrder }) else { return }
        let removedBefore = departed.isEmpty ? 0 : removed.filter { $0.lastFocusOrder < previous.lastFocusOrder }.count
        // An earlier app replaced during the same bulk close still occupies one slot.
        let restoredBefore = departed.isEmpty ? 0 : windows.filter { w in
            w.id != id && w.isWindowlessApp && removed.contains {
                $0.pid == w.pid && !$0.isWindowlessApp && $0.lastFocusOrder < previous.lastFocusOrder
            }
        }.count
        let inheritedRank = min(max(0, previous.lastFocusOrder - removedBefore + restoredBefore), windows.count - 1)
        let appendedRank = windows[i].lastFocusOrder
        for j in windows.indices where j != i && windows[j].lastFocusOrder >= inheritedRank
            && windows[j].lastFocusOrder < appendedRank {
            windows[j].lastFocusOrder += 1
        }
        windows[i].focusedAt = previous.focusedAt
        windows[i].lastFocusOrder = inheritedRank
        _ = recomputeFocusRanks()
    }

    mutating func noteWindowlessFocus(_ pid: pid_t, at: TimeInterval) -> [CGWindowID]? {
        guard let i = windows.firstIndex(where: { $0.pid == pid && $0.isWindowlessApp }),
              !windows.contains(where: { $0.pid == pid && !$0.isWindowlessApp && !isPhantom($0) }) else { return nil }
        windows[i].focusedAt = max(windows[i].focusedAt, at)
        return recomputeFocusRanks()
    }

    /// Record that the OS brought `wid` forward at time `at`, then re-derive the ranks. Usually `at` is the
    /// newest time in the model and the window lands at the front.
    ///
    /// What differs is LATE news: a signal we could only apply after the fact slots in behind whatever the OS
    /// focused in the meantime, instead of jumping to the front (wrong — it steals a front the user has
    /// already left) or landing at the back (wrong — a WeChat window discovered 80ms late would go last).
    ///
    /// STRICTLY older news is refused: a report about T1 cannot undo what the OS said at T2 > T1.
    /// Returns the wids to re-render — this one, plus every window whose rank moved.
    mutating func noteFocus(_ wid: CGWindowID, at: TimeInterval) -> [CGWindowID] {
        guard let fi = windowIndex(wid), at >= windows[fi].focusedAt else { return [wid] }
        windows[fi].focusedAt = at
        return [wid] + recomputeFocusRanks(preferring: wid).filter { $0 != wid }
    }

    /// Re-derive every window's dense MRU rank from `focusedAt`, most recent first. Windows never seen
    /// focused (`focusedAt == 0`: freshly appended, or seeded from screen stacking on the first summon) sort
    /// behind the rest and keep their relative order, since the tiebreak is the rank they already held.
    /// `preferring` wins an exact tie, so two windows brought forward at the same instant end up in the order
    /// the reports arrived. Returns the wids whose rank changed.
    mutating func recomputeFocusRanks(preferring preferred: CGWindowID? = nil) -> [CGWindowID] {
        let ranked = windows.indices.sorted {
            guard windows[$0].focusedAt == windows[$1].focusedAt else {
                return windows[$0].focusedAt > windows[$1].focusedAt
            }
            if let preferred, windows[$0].wid == preferred || windows[$1].wid == preferred {
                return windows[$0].wid == preferred
            }
            return windows[$0].lastFocusOrder < windows[$1].lastFocusOrder
        }
        var changed = [CGWindowID]()
        for (rank, i) in ranked.enumerated() where windows[i].lastFocusOrder != rank {
            windows[i].lastFocusOrder = rank
            // a windowless placeholder holds a rank but has no wid and needs no re-render
            if let wid = windows[i].wid { changed.append(wid) }
        }
        return changed
    }

    /// Screen stacking, top-most first, as the MRU order for the windows we have no focus history for.
    /// Returns the wids whose rank changed.
    ///
    /// **It is written into the TIEBREAK, never over `focusedAt`, and that is the whole design.** Stacking is
    /// a guess about a past we did not watch, so it may only decide between windows nothing better is known
    /// about; `recomputeFocusRanks` orders by `focusedAt` first, so a window the OS told us was focused keeps
    /// its place whatever the screen looks like. The guess is also blind in a specific direction: the query
    /// lists the visible Spaces' windows, so a background tab, a minimized window and anything on another
    /// Space are simply absent — read literally, they all go last.
    ///
    /// The query blocks, so its answer lands AFTER the first render of the very first summon: written over the
    /// derivation, it would move the window the initial pick already highlighted.
    ///
    /// Windows the query cannot see keep their existing relative order behind the stacked ones: not being on
    /// screen says nothing about which of them the user touched last.
    mutating func seedFocusOrderFromZOrder(_ widsTopFirst: [CGWindowID]) -> [CGWindowID] {
        // **Diffed against the order from BEFORE the seed wrote, not against what the re-derivation moved.**
        // The seed's own write lands in `lastFocusOrder` first, so on a cold model — every `focusedAt` still
        // 0, which is exactly the launch case this runs in — `recomputeFocusRanks` re-derives, finds its
        // answer already in place and reports nothing changed, so the reducer would emit no log and no
        // `.refreshUi` for an order that did change, leaving an open switcher drawing the old list.
        let before = windows.map { $0.lastFocusOrder }
        var zOrder = [CGWindowID: Int]()
        for (i, wid) in widsTopFirst.enumerated() { zOrder[wid] = i }
        func stacking(_ i: Int) -> Int { windows[i].wid.flatMap { zOrder[$0] } ?? Int.max }
        let ordered = windows.indices.sorted { i, j in
            stacking(i) != stacking(j) ? stacking(i) < stacking(j)
                : windows[i].lastFocusOrder < windows[j].lastFocusOrder
        }
        for (i, index) in ordered.enumerated() { windows[index].lastFocusOrder = i }
        _ = recomputeFocusRanks()
        return windows.indices
            .filter { before[$0] != windows[$0].lastFocusOrder }
            .compactMap { windows[$0].wid }
    }

    /// The log fact every MRU bump emits, read before bumping.
    func mruBumpLog(_ wid: CGWindowID, _ source: AttentionWriteSource) -> String {
        let w = window(wid)
        let by = source == .attentionReducer ? "attention" : "repair"
        return "mru bump #\(wid) \(apps[w?.pid ?? 0]?.state.localizedName ?? "?") by=\(by) from=\(w?.lastFocusOrder ?? -1) sp\(w?.spaceIds ?? [])"
    }

    /// One line per window REMOVAL, naming the path that condemned it. Several paths can remove a window, and
    /// without this a capture shows one simply vanishing from the tile dump and reappearing later as a fresh
    /// discovery, with no way to tell which path ran. Carries the facts that
    /// separate a real close from a false verdict: its MRU slot and Space (both lost by the removal, which is
    /// why a re-discovered window comes back at the wrong position) and whether it was grouped or held.
    func removalLog(_ wid: CGWindowID, reason: String) -> String {
        let w = window(wid)
        return "remove #\(wid) \(apps[w?.pid ?? 0]?.state.localizedName ?? "?") reason=\(reason)"
            + " mru=\(w?.lastFocusOrder ?? -1) sp\(w?.spaceIds ?? []) tabbed=\(w.map { isTabbed($0) } ?? false)"
            + " held=\(held.contains(wid)) title='\(w?.title ?? "")'"
    }

    func activeTabSibling(of w: TrackedWindow) -> TrackedWindow? {
        w.wid.flatMap { groups.activeTabSibling(of: $0) }.flatMap { window($0) }
    }

    /// Apply a freshly-queried window→Spaces result for one window (`TrackedWindow.setSpaces` borrows for an
    /// empty one). Returns whether `spaceIds` changed, and whether a real window just un-phantomed (its app's
    /// stale windowless placeholder must be dropped — an effect).
    mutating func applyWindowSpaces(_ wid: CGWindowID, spaceIds queried: [UInt64])
        -> (changed: Bool, unphantomedRealWindow: Bool) {
        guard let i = windowIndex(wid) else { return (false, false) }
        let before = windows[i].spaceIds
        let wasEmpty = before.isEmpty
        let wasPhantom = isPhantom(windows[i])
        windows[i].spaceMembershipObservation = .known(queried)
        windows[i].setSpaces(queried, activeTabSpaces: activeTabSibling(of: windows[i])?.spaceIds,
            spaceIndexById: spaceIndexById)
        // A CGS verdict latched while this window's Spaces were briefly empty (mid Space-transition, e.g.
        // going fullscreen) is dropped once the window holds a Space again, a borrowed one included (see
        // WindowEventReducerPhantomSpecs.md); the live strong signal un-latches by
        // itself (isPhantom is derived). Safe: a weak-signal phantom always keeps a non-empty Space, so it
        // never recovers here.
        if wasEmpty, !windows[i].spaceIds.isEmpty { windows[i].cgsPhantomLatch = false }
        let unphantomed = wasPhantom && !isPhantom(windows[i]) && !windows[i].isWindowlessApp
        return (windows[i].spaceIds != before, unphantomed)
    }

    // MARK: Space-membership deltas

    /// Apply one 1325/1326 delta: mutate `spaceIds` directly
    /// from the payload — no CGS re-query — and re-derive `spaceIndexes`/`isOnAllSpaces`. A 1325 is genuine
    /// CGS evidence, so it replaces a borrowed membership and clears the marker; a 1326 on a borrowed window is
    /// a no-op, because the lent Space was never in its genuine membership. A latch taken while the window was
    /// briefly Space-less is dropped once membership recovers. Returns whether the membership or its provenance
    /// changed (a borrowed Space replaced by the same Space reported genuinely counts, since the kernels read the
    /// marker), and whether a real window just un-phantomed (its app's stale windowless placeholder must be
    /// dropped — an effect).
    mutating func applySpaceMembershipDelta(_ wid: CGWindowID, spaceId: UInt64, added: Bool)
        -> (changed: Bool, unphantomedRealWindow: Bool) {
        guard let i = windowIndex(wid) else { return (false, false) }
        let wasEmpty = windows[i].spaceIds.isEmpty
        let wasPhantom = isPhantom(windows[i])
        // The event replaces a borrowed membership, never merges with it. See TabGroupResolverSpecs.md
        // § "A borrowed membership is never merged with an event".
        var ids = windows[i].spaceIsBorrowed ? [] : windows[i].spaceIds
        if added {
            guard !ids.contains(spaceId) else { return (false, false) }
            ids.append(spaceId)
        } else {
            guard let j = ids.firstIndex(of: spaceId) else { return (false, false) }
            ids.remove(at: j)
        }
        windows[i].spaceMembershipObservation = .known(ids)
        windows[i].setSpaces(ids, activeTabSpaces: nil, spaceIndexById: spaceIndexById)
        // **Leaving every Space is leaving the screen, one-directional.** A window on no Space cannot be
        // composited on any display, so the ordered-in bit cannot still be true — and `PhantomWindowDetector`
        // reads that bit, so leaving it set would make a Space-less window claim to be on screen and exempt
        // itself from its own verdict. The
        // converse is NOT true and must not be written here: joining a Space says nothing about being shown,
        // which is exactly what a background tab and a minimized window are.
        if ids.isEmpty { windows[i].isOrderedIn = false }
        // Same latch drop as `applyWindowSpaces`, now that a Space delta restored membership.
        if wasEmpty, !ids.isEmpty { windows[i].cgsPhantomLatch = false }
        let unphantomed = wasPhantom && !isPhantom(windows[i]) && !windows[i].isWindowlessApp
        return (true, unphantomed)
    }

    /// **Focusing a window proves it is real.** The CGS verdict is only recomputed on a show, so a stale
    /// "phantom" latch can outlive the moment the window came to the front. Focus is genuine evidence, so it
    /// clears the latch exactly as a Space delta does — the "never clears a phantom" invariant governs the
    /// SYNCHRONOUS re-derivation, not new evidence. Returns whether a real window just un-phantomed, so the
    /// caller can drop the stale placeholder.
    mutating func clearPhantomOnFocus(_ wid: CGWindowID) -> Bool {
        guard let i = windowIndex(wid) else { return false }
        let wasPhantom = isPhantom(windows[i])
        windows[i].cgsPhantomLatch = false
        return wasPhantom && !isPhantom(windows[i]) && !windows[i].isWindowlessApp
    }
}

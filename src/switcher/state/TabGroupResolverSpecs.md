# TabGroupResolver — Specs

## Summary

`TabGroupResolver` holds the pure decisions behind macOS **OS-tab** detection — deciding which windows are
inactive tabs of one tabbed window, given the facts AltTab can read. macOS exposes no public API that maps
an inactive tab to its window (see **AX tab COUNT** below), so tabs must be matched to windows **by title**. Inactive tabs also appear in no per-Space CGS
list, so the WindowServer-driven discovery never sees them until the user focuses one. It is a pure kernel:
`WindowEventReducer` keeps the model reads/writes and the shell the AX/CGS side effects, so the brittle
matching is unit-testable without the `Window` graph. It operates on the flat `TabWindow` record — the tab analogue of
`WindowState`, carrying the `pid` / `wid` / `size` / `position` / `tabbedSiblingWids` that grouping needs and
`WindowState` omits.

Several independent signals locate tabs, used at different times:

- **AX group identity** (`TabGroupToken`, the strongest) — the `AXTabGroup` element's own `AXUIElementID`,
  read out of the same call the titles come from. Every window of a group hands out the SAME element while
  it is the selected tab, so two windows naming it are siblings by construction: no title has to match, no
  frame has to cluster, and nothing has to arrive within a time window. Measured across Cmd+T, tab switch,
  drag-reorder, Merge All Windows, tear-out, a cross-group drag and fullscreen, in Finder / Terminal /
  TextEdit. Its limits are what keep the other signals alive:
  only the SELECTED tab exposes a tab bar at all, Terminal's and TextEdit's fullscreen bars sit in a window
  no downward walk reaches, and the element is REPLACED by Merge All Windows and by every fullscreen
  transition — so it is a token windows agree on while it lives, never a durable id, and a window nobody has
  ever read as a selected tab has none. The tab BUTTONS are deliberately not used: they are rebuilt by
  ordinary operations (Finder rebuilds all of them on one Cmd+T) and none names its own window (see
  **AX tab COUNT**), so a button is neither stable nor self-naming.
- **AX titles** (`matchSiblings`) — authoritative but only available for the *active* tab (an inactive tab
  reports no AXTabGroup), read at discovery, on `AXMainWindowChanged` / `AXWindowCreated`
  (`AxObserverRegistry.windowCreated` and `resolveWid`), and on the per-show pass only for the windows `TabReadPolicy` elects
  (`TabReadPolicySpecs.md`). Matches by title, so it's fragile when titles
  are dynamic (Terminal renames tabs by cwd/command) or drift between the tab-button title and the window's
  own title. That drift can be TOTAL, not marginal: an app may compose its WINDOW title from components its
  TAB title has no setting for, which is what stock Terminal does (`"~/Documents — -zsh ▸ -zsh — 80×23"` as a
  window, `"~/Documents"` as a tab). Then nothing matches, ever, and this signal is simply absent.
- **AX tab COUNT** — the half of the same read that is never in doubt. macOS exposes no per-tab window
  handle (`_AXUIElementGetWindow`, `AXWindow`, `AXParent` and `AXTopLevelUIElement` on an AXTabButton all
  return the PARENT window's wid — re-probed on macOS 26, don't re-litigate), but the AXTabGroup's presence
  means tabbed and its button count is exact. So the count confirms a geometry cluster when titles can't,
  and bounds it.
- **Geometry** (`geometryGroups`) — reactive, triggered by CGS and Space events, and needing no title or token
  match (it does consume the AX tab count, to confirm and bound a fold): within one app, windows sharing a
  frame (size, then position) where one holds a Space and the others are Space-less are a tabbed window and
  its background tabs. Catches the tab switch that AX missed (the "pop-in"), and fullscreen tabs that expose
  no readable AXTabGroup. Geometry alone does not **create** a group (see the confirmation rule below);
  otherwise separate windows of one app that share a default size and go briefly Space-less (a Space
  transition, a flaky CGS read) get collapsed into a phantom tab group, hiding real windows.

## Functions

- **`geometryGroups(windows, newlyDiscovered: nil) -> [GeometryGroup]`** — group same-app, same-**frame**
  (size, then split by POSITION — `framePartitions`) candidates where the visible tab holds a Space and ≥ 1
  sibling is Space-less. Position belongs in the grouping (the `framePartitions` split, not the size key) even
  though a background tab's position goes stale while ordered out: size comes from the same frame and goes
  stale with it (`terminalFullscreenBackgroundTabs`: 757×543 vs. their fullscreen active's 1440×864), and
  without position two Finder windows at the default 920×436, one 29px cascade step apart, were one cluster
  and one annexed every tab of the other mid-burst. A cluster with ANY fullscreen member is left whole — a
  fullscreen window's tabs can't share its frame, and a new tab's `isFullscreen` LAGS, so the flag is only
  trustworthy cluster-wide; two fullscreen windows are separated by the per-Space partition instead. Minimized
  / size-less windows are excluded. Space-lessness alone does not collapse two visible same-size windows: a
  fold needs the confirmation below, and an on-screen member is never folded (see "An on-screen window is
  nobody's background tab").
  - **Confirmation.** The cluster must be CONFIRMED: the visible is already in a group
    (`tabbedSiblingWids != nil`) that something other than the tab count formed, OR any member is fullscreen
    (its tabs expose no readable AXTabGroup and a new active's own fullscreen flag lags discovery), OR a
    background candidate is already grouped **and its group has lost its visible** (no other member of it
    still holds a Space — a new tab taking over that group), OR the visible's own AXTabGroup COUNT says it has
    tabs (`tabCount > 1`). The count clause exists for the app whose titles never match: `tabbedSiblingWids`
    is written only by the title path, so without it the gate could never open and the tabs churned as
    separate tiles. Where titles match, `tabbedSiblingWids` already opened the gate, so the count
    clause cannot change those apps' behaviour.
  - **The count bound.** A fold confirmed ONLY by the count is BOUNDED by it: more background candidates than
    `tabCount - 1` means the cluster holds a non-tab (a separate same-frame window gone transiently
    Space-less, a second group at the same frame), which one is undecidable, and guessing would hide a real
    window — so the whole fold is refused. The bound is scoped to that clause because the model legitimately
    holds MORE candidates than the window has tabs while a wid-minting tab switch is in flight (retired wids
    aren't swept yet, generator seed 163). A group the count alone formed stays count-only
    (`TabGroupsTable.countOnlyGroups`, projected as `groupFormedByTabCountOnly`): its links are the count's
    guess, and taking them as confirmation would lift the bound on every later pass, folding in and hiding a
    separate same-frame window moved to another desktop (Space-less, ordered out). A group keeping a
    member of a group confirmed otherwise stays confirmed, and re-forming it on any other evidence clears the
    mark. An AX read whose titles and token name nobody, keeping members by the stability rule alone, is not
    such evidence (`SiblingMatch.namedBySomething`).
  - **A live group is never adopted.** A group whose own active tab is still on-screen is LIVE: geometry is a
    guess and must not overrule the AX read that linked it, or an unrelated same-size window annexes a tab
    that merely backgrounded inside another window. The test is Space-holding, not `newlyDiscovered` — that
    flag means newly TRACKED, and at launch everything is. Any Space counts, a held or borrowed one included,
    so a windowed group whose members all carry our annotation is not up for adoption either: a brand-new
    active that AX has neither linked nor given a tab count can stand as a second tile beside the held
    outgoing tab until a read links it.
  - **Picking the visible.** The visible parent is a BRAND-NEW active (on-screen, no link yet — a
    just-created tab that took over) else the ESTABLISHED visible (`!isTabbed` **and** holding a genuine Space)
    — **not** any Space-holder: `normalizeGroupVisibility` backfills the representative's Space onto every
    member, so several members hold a Space, and picking an arbitrary one flips which wid the group shows
    (thumbnail bouncing to the app icon and back). A held or borrowed-Space member never wins the pick while a
    genuine candidate exists, but stays the last fallback (hysteresis for a mid-gap group whose only
    Space-holder is its held rep), and it counts as BACKGROUND despite the Space it shows — the same rule
    `matchSiblings` applies. If no member is currently the visible tab, the group is skipped — the AX paths
    re-establish it. **`newlyDiscovered`** (the wid this pass discovered) overrides the pick: in fullscreen AX
    names nothing AND a brand-new tab is often momentarily Space-less — indistinguishable from an ungrouped
    background tab by facts alone — so only the caller can say which member just took over. Without it
    geometry picks the *held* old tab and the switcher shows the PREVIOUS tab, then flips to two tiles.
  - **Fullscreen: resolve per SPACE.** Every fullscreen window is SCREEN-sized, so one size-cluster can hold
    several fullscreen windows *plus all their tabs*. The invariant is about each Space, not the cluster: when
    a cluster is fullscreen and spans **several** Spaces it is partitioned, and each Space resolved on its own
    — one window and its tabs. A Space-less member goes to the partition of the Space it just LEFT
    (`lastLeftSpaceId`); dropping it instead costs the handover its thumbnail inheritance and flashes the app
    icon. The partition is skipped when the cluster spans ≤1 Space (a brand-new visible is momentarily
    Space-less and must still fold its old active in). Known gap: a brand-new tab that is Space-less and has
    left no Space belongs to no partition, so with two or more fullscreen windows of the app `newlyDiscovered`
    cannot make it the visible; the group keeps its previous visible until the tab's own Space join lands.
    Adding it to every partition is not a fix: it would win the pick in the other window's partition and can
    fold that window in.
  - **`foldEveryMember`** is the "one Space ⇒ one window" side: every non-visible member is a background tab,
    even one still holding the Space because its 1326 hasn't landed. Off for normal windows (a normal Space is
    shared by many), where only Space-less members are background, so a same-size standalone isn't swept in.
    An UNSETTLED visible (2+ Spaces, mid-transition) does not extend the fold to Space-holding members
    (`foldEveryMember` is suspended); its Space-less, ordered-out members are still its background tabs.
  - Output sorted by `visibleWid`.
- **`matchSiblings(active, axTitles, sameAppWindows, activeIsNewlyDiscovered = false) -> SiblingMatch`** —
  resolve the active tab's AXTabGroup titles to tracked windows. The active title is removed once (duplicates
  allowed); each remaining title matches the first compatible, not-yet-matched same-app window that is
  PLAUSIBLY an inactive tab: already `isTabbed`, Space-less, or holding a Space that is our annotation —
  `isHeld` (a backgrounding tab mid-swap) or `spaceIsBorrowed` (a Space COPIED from a sibling by the backfill /
  the representative borrow). A held/borrowed Space is not CGS evidence, so it must not count as on-screen
  protection; that leg is size-gated so a held/borrowed tab of a DIFFERENT same-position window isn't
  claimable across groups. A genuinely on-Space window is never claimed (it's on-screen, so by definition not
  an inactive tab; without this a new same-title window filled a title whose real tab has no window, Finder
  cmd-N). The borrow OUTLIVES the membership that justified it: stripping the lent Space on leaving a group
  states "CGS places this window nowhere" — the strong phantom signal — about a window nobody asked CGS about,
  and hides live ones. The marker alone keeps an orphaned ex-member from looking on-screen, and a
  genuinely-gone one is turned phantom by the next `spacesSynced`.
  - A GENUINELY-fullscreen candidate is never claimed (the fullscreen Space invariant: it is its own window on
    its own Space) — switching Spaces TO a fullscreen window makes it transiently Space-less, and
    `positionsCompatible`'s fullscreen waiver (there to claim a fullscreen window's frozen NON-fullscreen tabs)
    would otherwise let a windowed group annex the fullscreen WINDOW, whose links geometry's union then
    bridges into a mega-group hiding real windows.
  - **Second pass**, only when `activeIsNewlyDiscovered` (this active is a window the user JUST CREATED — a
    new tab that took over its group; newly CREATED, not merely newly tracked: at launch every window is newly
    tracked, and firing there would let two real windows sharing a tab title swallow each other): fill any
    still-unmatched title with a same-app, same-**size** on-screen sibling too. That sibling is the previous
    active tab, backgrounding as this new tab takes over, whose "removed from Space" event hasn't landed yet —
    claiming it now groups the pair atomically so it doesn't flash as a 2nd tile. Safe because a genuinely
    separate new window carries its OWN AXTabGroup as the active element and never reaches this path; still
    title-gated (coexisting same-app groups keep distinct titles) and bounded by the tab count. The previous
    active is on the new tab's Space by construction, so a candidate genuinely settled on another Space is
    refused (two maximized same-title windows on two Spaces pass size, position and title alike), and so is
    a tabbed one whose group is on another Space (`belongsToAWindowOnAnotherSpace`), as on the first pass.
  - **Kept without a title.** A window still tabbed into THIS group (`isTabbed` + `tabbedSiblingWids` ∋
    active) is **kept** even if no title named it, so a duplicate or renamed title can't flap an inactive tab
    out; each kept sibling also cancels one `untrackedTitle`. ALSO kept: an
    on-screen un-tabbed member of this group that is MORE RECENTLY FOCUSED than the reading active — AX reads
    are queued, so a read can land right after the user switched to another member, and treating the reader
    as the active would eject the REAL active from its own group, stranding it as a stray tile that
    successive stale reads fight over. Strict `<`, so a genuinely-departed window still reaches
    `toUntabWids`. The whole handover group is also kept while the reading active has NO FRAME OF ITS OWN: with
    the incoming window still 0×0, normalize leaves the previous active as the presentable representative, and
    ejecting that un-tabbed representative flashes a second tile during a fast Cmd+T burst. Keyed on the
    active's size rather than on `activeIsNewlyDiscovered` alone, because the discovery read and a plain
    `axMainWindow` read can land in the same millisecond and only the first carries the flag.
  - When duplicate titles leave fewer AX slots than compatible tracked windows, an existing member of this
    active's group is matched before an unattached candidate. Otherwise model order can spend the last slot on
    a newly adopted tab and eject the group's visible representative until geometry repairs it.
  - **Token claim.** A window that named the same `AXTabGroup` element as the active (`TabGroupToken`) is
    claimed with no title or position match. It still has to pass the two staleness gates, because a token
    outlives the read that recorded it: it must look like an inactive tab (already `isTabbed`, Space-less, or
    holding an annotated Space) and must not be on screen unless already tabbed (`isTabbed || !isOrderedIn`).
    A creation (`activeIsNewlyDiscovered`) waives both, as the second pass does. A fullscreen candidate is
    never token-claimed.
  - **Token-group expansion.** Each token-claimed window brings the rest of the group it is already in, since
    `form` is exact-set and naming one sibling would eject the others. An on-screen untabbed member is left out
    (`activeIsNewlyDiscovered || isTabbed || !isOrderedIn`).
  - Returns the group's wids (active first), the matched+kept wids, `untrackedTitles` (titles with no window →
    inactive tabs to discover; each kept, token or token-group match cancels one title, its own when listed),
    and `toUntabWids` (windows that were in this group but are no longer tabbed).
- **Merge All Windows: the tabs never converge on a frame.** "Tabs of one window share its frame" — the premise
  every position rule here rests on — is false after Window ▸ Merge All Windows. The merged window is a
  BRAND-NEW wid one cascade step past the last of the windows it absorbed, and those keep the positions they
  had, frozen (no geometry event reaches an ordered-out tab). Measured live 2026-07-30 in Finder and Terminal
  alike (the capture is `terminalMerge4Tabs`): four tabs, one shared SIZE, four positions 29px apart. A plain
  position split gives each tab a partition of one, so no merged group can form and the tabs stay Space-less
  and un-`isTabbed`, hence PHANTOM. That cascade is also exactly the offset the split exists to catch, so the
  two requirements collide on position and are settled with the fact that isn't position:
  `tabCountAccountsForEveryMember` leaves a cluster WHOLE when the visible's AXTabGroup COUNT equals the cluster
  size, because AX has then accounted for every member and no second window can be hiding in it. Conditions,
  each with teeth:
  - **EXACT equality, never a bound.** One member more than the declared tabs means the cluster holds a non-tab
    and across positions we cannot tell which — a measured Finder burst read 11 AX titles for 8 tracked wids
    (Finder destroys a backgrounded tab's window, so titles routinely outnumber wids). Fewer members than tabs
    is the ordinary mid-discovery state and stays split: an unclaimed background tab is hidden either way, and
    the next read re-decides.
  - **The count must be the ON-SCREEN member's**, and there must be exactly one such member. `tabCount` goes
    stale and a background tab's is stale by construction: only an ACTIVE tab reports an AXTabGroup, and the
    count is deliberately not retired while its window is still in a group (a nil read is transient, and
    retiring on it tears live groups apart). So a window that WAS a 3-tab active keeps `tabCount` 3 after a tab
    is dragged out of it: after Move Tab to New Window, with the drag-out already confirmed, that stale 3 would
    "account" for a 3-member cluster and fold the torn-out window straight back into the group. Holding a
    Space does not protect it: its Space is OUR annotation by then (normalize lends a group's members one),
    which is why the test is `hasGenuineSpace` on both counts.
  - **No member spoken for by another group** — every member unlinked, or in ONE group the cluster wholly
    contains. A size cluster routinely holds a SUBSET of each of two windows (a tabbed window's members drift
    apart in size as its tab bar resizes it) and totals one window's tab count by coincidence: generator seed 27
    folded window B's held ex-active into window A, the membership union bridged in the rest, and one group
    spanned two real windows with B showing ZERO tiles. The "geometry never merges two groups" filter does not
    save it — A's active was the most recently focused, so that filter waives itself as a sanctioned takeover,
    an exception written for members that SHARE a frame and worth nothing across positions.
  - **No other UNLINKED member declares an AXTabGroup from another position.** A linked member is already
    covered by the one-group rule above, and limiting this check to unlinked members is what lets the waiver
    stay true of the group it formed. Only an active tab reports an AXTabGroup, so such
    a member is a second tabbed window's active tab, and two same-size windows with equal tab counts are
    routine (two Finder windows, 3 tabs each, measured 2026-09-10). A merge is untouched (its absorbed windows
    were untabbed, count 0), as is an ordinary swap (the held outgoing tab sits at its successor's position).
  The waiver stays true of the group it formed, so it doesn't withdraw itself and re-split on the next pass. It
  is position-only: SIZE is what a merge leaves intact, so a differently-sized window is not in the cluster at
  all and no tab count pulls it in. Residual: merging a window that ALREADY had tabs leaves more members than
  the merged window has tabs (the absorbed group's own wids), so exactness refuses it and that shape stays
  split.
- **The merged active may initially be 0×0.** In that interval it cannot join the absorbed windows' size
  cluster, so `zeroSizedMergeClaim` applies the same exact-count proof on the title path: the active must be
  degenerate (a zero width or height), its AX count must equal every candidate plus itself, every candidate
  must be ordered out or hold a Space that is our annotation (held/borrowed, like the promoted
  representative), none may be fullscreen, and none may belong to another visible group. A normally sized
  active still obeys the strict position rule. What the claim proves also waives the SIZE test on the
  borrowed/held leg, for the same reason: against a 0×0 active that test can only ever fail, and the member it
  failed on is the one normalize promoted to representative.
- **`positionsCompatible(a, b) -> Bool`** — tabs share their parent's frame. An existing tab link wins (a
  stale position can't split an already-grouped pair). Unknown position or either fullscreen → title-only
  fallback (true). Otherwise positions must match EXACTLY (rounded): macOS cascades new windows by 29px, so
  any tolerance is precisely where a SECOND window lives — a tolerance lets two cascaded Finder windows swallow
  each other. Exact is the safe side of the asymmetry: a missed claim is invisible (an unclaimed background
  tab is hidden anyway), a false claim hides a real window. The link bypass is what makes exact affordable.
- **`groupRepresentative(members) -> CGWindowID?`** — which member a group shows: **the most recently FOCUSED
  presentable member**, full stop. Focusing a tab makes it the active tab by definition, so focus
  (`lastFocusOrder`) is the one authoritative signal; the derived `isTabbed` and backfilled Spaces are
  circular, and read-order-sensitive exactly when several members look on-screen mid-switch.
  Only a PRESENTABLE member (a usable, non-degenerate size) may represent the group — the OS publishes a new tab
  at 0×0 and sizes it ~640ms later, and handing it the group shows a tile of empty pixels. Skipping it keeps
  the outgoing tab — still sized and captured — as the tile until the new one can be drawn. Falls back to the
  full set when nothing is presentable (a stale tile beats none).
  **nil** ONLY for an INCOHERENT group — members DISAGREEING on `tabbedSiblingWids` (a wid re-homed into a new
  group while the old group's members still list it); forcing one of those visible spuriously un-hides a
  background tab as a 2nd tile. Note "every member tabbed" is NOT that test: a coherent group whose visible
  got lost must recover (via the focused member), not be abandoned.
  The reducer's `updateTabState` also asks this kernel (over the pre-mutation facts) which member to pass to
  `formGroup` as representative, so a queued stale read can't displace the member the user is on.
- **`dragOutVerdict(joiner, previousRepresentative, groupMembers, pairingWindowElapsed) -> Bool?`** — a group
  member that joined a Space is EITHER the group's new active tab (a switch — a pure representative move, no
  membership churn) or a tab DRAGGED OUT to stand alone. The adapter assumes a switch and re-checks this
  verdict on an interval.
  - **Fullscreen joiners or representatives, and a joiner no longer genuinely on a Space, are false before
    anything else** (a quick A→B→A switch back is a background tab). Otherwise **the handover decides** (see
    below), ahead of the frame test. A join that REPLACED the previous representative, or a wid
    that is a member of the group now, is a switch; a join that replaced someone outside the group is a
    drag-out. With no recorded replacement, once the pairing window has ELAPSED (a 1326 in flight also looks
    like no 1326 — the caller owns that clock, `dragOutCheck` passes `pairingWindowElapsed: attempt > 0`), a
    joiner sharing a Space with a previous representative that never left is a drag-out. "Never left" means a
    GENUINE Space: a switched-out tab is lent its group's Space (or held) once its leave lands. A member check is needed because a group whose tabs share one
    title ("Recents") can be formed before its visible tab is matched, so the representative at the join can
    be a background tab.
  - **Frames are the fallback**, because by frames alone the two are indistinguishable at event time (a
    dragged tab starts at the parent's frame, so one dropped back over its parent reads as a switch): nil =
    joiner's frame not settled/known yet (0×0 beat; re-check), or the same frame while the pairing window is
    still open (the no-leave test has not had its turn, and a real switch pairs its leave meanwhile); false =
    same frame as the previous representative after that (switch confirmed; stop); true = settled at another
    frame (it left; remove from the group, which re-picks its representative by focus). Judged against the
    PREVIOUS representative — live on-screen at the join — not the other members, whose stored frames go
    stale (a moved window leaves its background tabs frozen at the old frame). The adapter refreshes both
    frames from the WindowServer before the first check (the joiner's stored position is ~215ms stale after a
    switch, and a stale frame reads as a drag-out).
  - Fullscreen is excluded: frames are unreliable there and `membersThatLeftGroup` owns fullscreen departures.
- **`shouldHoldVisibleThroughDiscovery(isTabbed, becomesSpaceless, hadRecentWindowCreate,
  hadRecentUntrackedSpaceJoin) -> Bool`** — hold a backgrounding tab visible while the incoming tab is
  discovered (~640ms: the OS creates it at 0×0 and sizes it later), so the group never shows ZERO tiles.
  Gated on a REPLACEMENT SIGNAL, which separates "something is coming to take over" from a plain background
  (nothing is → hide normally). Two signals qualify: a recent create (811 — a new tab being made), or a
  recent UNTRACKED window joining the visible Space (Finder mints a brand-new wid per tab switch and emits no
  create, only that 1325, one beat before the outgoing tab's 1326). A switch between TRACKED tabs has neither
  signal and needs no hold — the representative swap covers it. The timer lives in the adapter; this is the
  decision.
- **`shouldReleaseHold(isTabbed, hasPresentableReplacement, attemptsExhausted) -> Bool`** — the hold's only job
  is "never ZERO tiles for a window mid tab-swap", so it ends once something else can show: the incoming tab
  CLAIMED it (`isTabbed` ⇒ hidden by the tab filter anyway), a replacement is drawable, or the safety cap.
  Every argument is observable state. A pending-discovery test (`!recentlyCreatedWindows.isEmpty`) is wrong
  twice: that set is GLOBAL (a Chrome create pins a Finder tab) and it LEAKS — a burst outruns discovery, so
  each tab's window is created/added/removed while never discovered or focused, and Finder's destroy event
  never fires. Once it never empties, no hold releases on its own and every one runs the 20s cap.
  Known gap: a tab held again while its hold is still in force (it rejoined and left a Space within the cap)
  starts a second re-check chain beside the first. The chains share the one held bit, so the first release
  stops both, and the older chain's cap can end the newer hold 20s after the first one began.
- **`hasPresentableReplacement(for:among:) -> Bool`** — is another window ready to take this tile? Same app,
  on-screen, un-tabbed, drawable, at the held tab's own FRAME. Frame, not just size: same-size windows of one
  app are the norm (29px cascade), and releasing because a DIFFERENT window has a tile re-creates the vanish.
  Self-timing, no delay to tune: the OS publishes a new tab at 0×0 and sizes it to the parent's frame ~640ms
  later, so "at my frame and drawable" IS "ready to show" — and a lagging fullscreen tab just isn't ready yet.
  In FULLSCREEN every window is screen-sized at 0,0, so the frame proves nothing there: a window SETTLED on a
  Space the held tab is not on is a different window, whatever its frame. The held tab is Space-less by
  definition (its 1326 just landed), so that Space test is asked against `lastLeftSpaceId`.
- **`isShownElsewhere(member, than: visible) -> Bool`** — a member the WindowServer shows (ordered in, genuine
  Space) at another frame than the visible is not its tab, whatever the links say: a background tab keeps the
  origin its window had when the tab was created, which can be another window's origin now. Fullscreen and
  frameless members stay undecided.
- **`membersThatLeftGroup(visible, members) -> [CGWindowID]`** — members that are separate windows still
  carrying a stale `tabbedSiblingWids`, to unlink. FULLSCREEN-only: two fullscreen windows can never share a
  Space, so a fullscreen member holding a Space the fullscreen visible doesn't is its own window (a tab dragged
  out of a fullscreen group — macOS puts it on a brand-new fullscreen Space), and AX exposes no tab titles for
  a fullscreen window to retire the link any other way. Requires the visible to SETTLE on one Space: a
  Space-less or transitioning visible proves nothing (against an empty visible Space every member looks
  disjoint), and judging then would unlink a live group's own tabs and explode it into a tile per tab.
  Deliberately NOT generalized to "holds a Space the visible doesn't": a real background tab's `spaceIds` can
  be non-empty AND disjoint from its visible's (captured live, `terminalVisibleWithForeignSpaceTabs`), and
  un-grouping on that explodes a live Terminal group into one tile per tab. Space-less members are never
  departed — that's exactly what a background tab looks like.

Group SHRINK/DISSOLVE is not a resolver decision: membership IS the group registry, so `TabGroupsTable.remove`
/ `shrinkAfterDetach` owns it: ≤ 1 surviving member ⇒ dissolve (a single window can't be a tab group, and a
group of one is what every `isTabbed` read would misread), otherwise shrink and re-pick the representative if
it left with the detached members.

The token store (`TabGroupsTable.recordToken`): a nil read never clears the stored token ("no token now" is
routine for a window that is still a tab — not selected, or a fullscreen bar the walk cannot reach); a
different token overwrites (a tab dragged into another window's bar reports the DESTINATION's group from then
on); leaving or dissolving a group clears the token. A window that has never been grouped may still hold the
token of the bar it last read, which is how membership accrues: `matchSiblings` claims by it.

## The handover edge

`replacedByWid` / `replacedWid` carry the **Space handover**: a leave and a join on ONE Space, by two wids,
paired within `recentPairingWindow`. It is the same kind of fact as `lastLeftSpaceId` — the events say it
outright, so the projection forwards it unmasked — but strictly stronger where it matters. `lastLeftSpaceId`
names the SPACE left, which identifies a WINDOW only where one window owns a Space: true in fullscreen, false
everywhere else. Two windowed windows of one app SHARE a Space, and Terminal stacks them at the same frame
with the same title, so every Space-based test is true of both at once. The handover names a wid.

Recorded by `WindowEventReducer.recordHandover` from whichever half lands first (the delivery order of two
WindowServer datagrams is not pinned — see the `HandoverOrder` fuzz axis), and deliberately narrow: both wids
of the same app, not during a Space transition, within the pairing window. A wrong edge would hide a real
window, which is the expensive direction. A half whose wid is not tracked yet (a MINTED switch: Finder's
brand-new wid, no create event) is parked in `pendingHandoverEdge` and applied, with its pid check, when that
wid is discovered. The group itself is carried separately, by `pendingGroupInheritance`.

Geometry uses it in `belongsToTheWindowThatReplacedIt`: a backgrounded tab whose successor is present in the
cluster and is not the visible belongs to the successor's window. Without it, a tab backgrounding inside
stacked window A, followed by a click on window B before A's AXTabGroup read lands, folds the tab into B.

## Split View — the one exception to the fullscreen Space invariant

*A fullscreen Space holds one window and its tabs* is the invariant every Space-based rule here rests on, and
macOS breaks it on purpose in exactly one place: two windows tiled side by side share a single fullscreen
Space. Measured live (macOS 26, two TextEdit windows via Window ▸ Full-Screen Tile):

    wid 12542  fullscreen=true  frame=(0,36 1022x1116)    spaces=[2267]
    wid 36133  fullscreen=true  frame=(1034,0 1014x1152)  spaces=[2267]

Both hold the Space, so the Space-less rule makes neither background — but the fullscreen fold deliberately
absorbs a member SETTLED on the fold Space, to catch the visible's outgoing tab whose 1326 has not landed.
That is what would swallow a split-view partner and hide a real window. The measured pair happens to differ
in size (one had a toolbar showing) so it never reaches one cluster, but two halves of equal size — two
Finder windows — do.

`isSplitViewPartner` gates it on the ORIGIN: a member genuinely holding the Space at a DIFFERENT origin than
the visible is a separate window. A lagging outgoing tab wears the visible's own frame; split halves sit side
by side and cannot share an origin. Both positions must be known — a brand-new tab is frameless for a beat,
and silence is not a verdict.

## `lastLeftSpaceId` — history as evidence

Every other fact the kernel reads is a snapshot of NOW. That is not always enough: a tab which just
backgrounded inside fullscreen window A and a brand-new tab of fullscreen window B are, at the instant
geometry looks, indistinguishable — both Space-less, same app, both screen-sized, neither linked yet. The
1326 that backgrounded the first one names the Space it left, so `lastLeftSpaceId` (set on a leave, cleared
on a join) carries exactly that, and `settledOnAnotherWindowsSpace` rejects a candidate whose last-left Space
is not one the visible is on. It is genuine CGS evidence, not an annotation, so — unlike `isHeld` and
`spaceIsBorrowed` — the projection forwards it unmasked.

It also answers: which fullscreen partition a Space-less member belongs to (the one it just left), and whether
a candidate replacement is really a held tab's next tab (asked against the Space the held tab left).

It guards the TITLE claim path too (`belongsToAWindowOnAnotherSpace`): an already-tabbed candidate passes the
plausibility test whatever its Space says — right for this window's own tabs, which carry a borrowed Space
equal to the active's, and wrong for another window's. With duplicate titles a fullscreen active claimed a
windowed window's tab and the membership union merged the two windows. A rule fixed on one claim path has to
be fixed on both.

## A borrowed membership is never merged with an event

`applySpaceMembershipDelta` must not UNION an incoming 1325 with a BORROWED `spaceIds` and then clear the
borrow marker: that launders our own guess into CGS evidence. A tab lent the windowed Space would end up
genuinely on both it and its window's fullscreen Space, read as on-screen, and become unclaimable by its own
group. A borrowed membership is replaced by the event, not merged with it.

## Geometry never merges two established groups

Claiming a wid already linked to a group the visible is not in means MERGING TWO GROUPS, and geometry is a
guess that must not overrule the AX or causal link that built them. This is reachable in ordinary use: when a
window's members are all transiently Space-less — a Spaces re-query issued before that window's new active
was tracked lists none of them — its whole group folded into an unrelated fullscreen window sharing the size
cluster, and the window lost its tile.

The exception is the sanctioned takeover: a tab that just became active adopting the group it belongs to.
It is identified by FOCUS, which is already the authoritative "which member is the active tab" signal — the
visible must be the cluster's most recently focused member. `newlyDiscovered` is too narrow a test: one of
the two interleavings of the fullscreen new-tab race has it nil. Outside that exception, a member focused
more recently than the visible, at a different position, is not its background tab, whatever its links say.
Under the exception no member outranks the visible, so that rule cannot apply.

## Every member of a group carries its Space

Membership can come from geometry, from AX titles, or from the minted-switch handover, but geometry only
backfills the members it saw. `normalizeGroupVisibility` backfills every member from the representative,
marked borrowed because it is our inference and not CGS evidence; otherwise members linked by the other two
paths stay Space-less until some later pass re-runs geometry, which is not a reconcile fixed point.

## An on-screen window is nobody's background tab

Geometry infers a background tab from Space-lessness, and Space-lessness lies whenever our own Space data is
wrong. The WindowServer's ordered-in bit settles it, and the two facts were measured against a real macOS tab
group on macOS 26: a background tab reads ordered-OUT, `spaceTypeMask` 0, and no CGS Space, while its selected
sibling and an unrelated window both read ordered-IN with a Space. So a member that reads Space-less while the
WindowServer still shows it on screen is a real window whose membership we lost, never somebody's tab, and
`TabWindow.isOrderedIn` is forwarded to both fold paths to refuse exactly those. A genuine background tab,
ordered out and Space-less, still folds: the bit is read alongside the Space, not instead of it.

The reporter's case: four Firefox windows at one frame, one entering fullscreen, three folded behind it, so
the switcher showed one of the four and rotated which one. Firefox exposes no `AXTabGroup` (probed live), so
the fullscreen clause was the only confirmation available and no AX read could ever dissolve the result.

## Same-frame windows on two Spaces

Two tabbed windows sharing one frame, one per Space: their background tabs are all Space-less at that frame,
so nothing in a frame or a Space says whose an unlinked one is. Geometry leaves such a tab unlinked when the
visible has a same-frame twin genuinely settled on another Space; the title path treats a title shared by more
unlinked Space-less tabs than the active lists as naming none of them. Each is linked once selected, by its own
window's tab bar. And the stability rule does not keep a linked member last read in ANOTHER `AXTabGroup` than
the active's: that member is a different window, and keeping it fuses both windows into one group whose single
tile is on one Space only.

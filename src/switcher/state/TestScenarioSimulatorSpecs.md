# Test model + simulator — Specs

## Why this exists

Pinning one captured failure at a time is example-based and reactive: each capture is one point in a huge
space of event interleavings, and it never says what CORRECT behavior is. This layer states correctness as
properties (N real windows ⇒ N tiles, no tile ever vanishes, the model converges) and checks them over
generated event interleavings, so a race can be reproduced without a live capture.

## The pieces (all `Test`-prefixed = test-only, used together)

- **`TestUserAction`** — one thing the user does (`newWindow` / `openTab` / `switchTab` / `enterFullscreen`
  / `switchToSpace` / `minimize` / `restoreFromDock` / `show`). A **`TestScenario`** is a `[TestUserAction]`;
  a test IS that sequence.
- **`TestInteractionModel`** — THE model of OS behavior: `[TestUserAction ⇒ OS events]`. Holds GROUND TRUTH
  (real windows, their tabs, which is active, per-tab frame/Space/fullscreen) and, per action, emits the
  WindowServer/AX event sequence AltTab would observe as `TestReducerRunner.Step`s: `ordered` steps that
  happen synchronously, and async read UNITS whose landing order is free. Performs nothing itself, so the same
  action can be replayed under different event ORDERINGS. Four OS-behaviour switches, each observed live:
  `duplicateTitles` (Finder names every window after its folder), `reusesTabWindows` (a switch reuses the
  tab's own window — the default — instead of minting a fresh wid with no create event),
  `tabBarResizesWindow` and `composedWindowTitles` (both off by default because they change the
  geometry and titles other scenarios assert on).
- **`TestReducerRunner`** — feeds the steps to `WindowEventReducer` and checks its invariants after every step
  (`TestReducerRunnerSpecs.md`).
- **`TestScenarioSimulator`** — the driver. Checks, at steady state, the GROUND-TRUTH property no raw-state
  test can — **N real windows ⇒ N tiles**, each shown by its own active tab, no group spanning two windows —
  plus, after every read UNIT:
  - **a tile never vanishes or doubles.** These bugs are TRANSIENTS (the tile came back ~800ms later), so the
    settled end state looks perfect and only a per-unit check sees them. Deliberately weaker than the
    end-of-run property — mid-switch the HELD outgoing tab is legitimately the tile — so it demands one tile,
    not the active one. A window that has never shown a tile is still being discovered, not vanishing; the
    DOUBLING half is never gated.
  - **a tile never falls back to the app icon once its window had pixels.** `TileView` draws the icon exactly
    when `thumbnail == nil`, so a tile handed to a wid whose capture hasn't landed FLASHES even though every
    count stays right. New windows arrive with no pixels; captures land as their own read unit.
  - `groundTruthFailures(requireCompleteGroups:)` adds a third property: every tracked tab of one window is in
    ONE group. Off by default, because the tile count is satisfied either way — an ungrouped background tab is
    Space-less, therefore phantom, therefore hidden — so the count is BLIND to whether tab detection worked.
- **`TestScenarioGenerator`** — random-but-valid scenarios from a seeded LCG, plus a delta-debug shrinker.

## The testing layers

1. **Kernel tests** (`TabGroupResolverTests`, the `RealWorldScenariosTests` corpus) — one decision, exact
   output, hand-built or captured states; race unrolling; `frameCorpus` sweeps.
2. **Runner invariants** (`TestReducerRunner`) — per-frame + convergence, checked after every step.
3. **The model + simulator** — `TestScenario`s (CORE detection: steady states) fuzzed over event
   interleavings (EDGE cases: races).

Pin rule: a wrong RULE → kernel test; a wrong CHAIN or a correctness property (count / no-hidden /
convergence) → a `TestScenario`. The model checks COARSE properties over whole event sequences — strictly
weaker per decision — so kernel pins are never migrated up to it, and the captured corpus stays.

**Verify teeth**: revert the fix a scenario pins and confirm it FAILS. Re-run the teeth checks after any model
change — a scenario can pass for a reason that has quietly stopped being the reason, and a teeth check that
doesn't bite is a finding (usually a faithfulness gap).

## Faithfulness

**Rule out the model first.** When a fuzz or generator failure looks like an app bug, check that the model is
not asserting something the OS never does. Mistakes of that kind already made (each fixed) — every one
produced failures that looked exactly like app bugs:

| model mistake | what it wrongly claimed |
| --- | --- |
| `switchToSpace` onto the Space you are already on emitted a transition | a whole Space transition |
| the deferred settle used the wid captured at transition START | that the tab active when it FINISHED was elsewhere |
| convergence demanded between the two halves of a Space swap | that an atomic pair was churn |
| generating actions on a window on a NON-VISIBLE Space | that you can click a tab you cannot see |
| `newWindow` leaving you on a fullscreen Space | that a new window opens without taking you to it |
| `switchToSpace` to a WINDOWED target emitting the Space-less transient | that a still window had left its Space |
| adoption of an inactive tab landing before its active's discovery | an interleaving the app cannot produce |

### Measured facts the model rests on (live capture, 2026-07-18 unless noted)

- **A tab switch REUSES the tab's own window** — every one of eight windowed and fullscreen switches announced
  `added tracked#<wid> isTabbed=true`. Minting (`added untracked#<wid>`, no create event) is the rare case:
  the tab's window no longer exists. A minted switch's prior wid LINGERS alive + AX-reachable; stale wids
  accumulate, stay tracked, and reconcile folds them.
- **The reducer's window list is MRU, not creation order** — `TrackedWindowStateBridge.snapshot` hands it the
  windows by focus whatever order the switcher displays, so after a switch the new representative is at index
  0, ahead of its own tabs (`.sortByMru`). Several reducer rules are first-wins over list order.
- **CGS returns an empty Space list for a backgrounded tab** — every per-window probe in the capture was
  `#<wid>→[]`. The model leaves background tabs out of its Space re-query instead of answering `[]` for them
  as the app's backfill does, so the reducer's borrow path for an empty answer (`TrackedWindow.setSpaces`)
  runs in no scenario.
- **Fullscreen resizes only the ACTIVE tab** — background tabs stayed at 920x436 while the active was
  1440x900, and a tab backgrounded WHILE fullscreen freezes at 1440x900. A tab freezes at the frame it last
  had while active.
- **Tab creation order** (captured logs, and a per-window probe on macOS 26): create → JOIN(new tab) →
  816(old tab) → LEAVE(old tab). The join names the successor; the 816 is what separates a background tab
  from a real window whose Space we lost. The create→leave order is guaranteed (the new tab is what
  backgrounds the old).
- **The tab bar grows the window** with the SECOND tab (Terminal 757x547 → active 757x583, background
  757x543, via `SLSWindowQueryWindows`; a reporter's capture is 1017x610 against 1017x565), so the
  pair disagrees on size for as long as it lives. Not in fullscreen: a screen-sized window takes the room from
  its content.
- **Terminal composes its window title** from more than the tab title (`"~/Documents — -zsh ▸ -zsh — 80×23"`
  vs `"~/Documents"`), so titles match NOTHING — distinct from `duplicateTitles`, where they all match.

### Model rules that keep scenarios honest

- **A beat between actions** (+1s). Events within an action are ms apart; the reducer's recency windows
  (`hadRecentWindowCreate`, 0.5s) key off that difference, and without the gap holds stay armed that real
  usage would release — a held window is exempt from claims, which hides the very races being tested.
- **Holds are released** with the `holdReleaseCheck` the app schedules once the replacement lands — each in
  its own window's discovery, since a check landing earlier re-schedules and the model never fires the
  re-scheduled one. A hold left armed keeps a borrowed Space, and the authoritative Space re-query can then
  never wipe anything.
- **Reads are issued before they land.** A `show` snapshots tracked-ness (and the queried wid set) when it
  issues its reads, so the Space re-query never names a wid the same show is still discovering.
- **No all-empty Space map**: unreachable live, since `syncSpacesState` backfills any tracked wid the
  enumeration missed.
- **Adoption is downstream of discovery.** `Applications.discoverInactiveTabs` is driven by `untrackedTitles`
  from `matchSiblings`, which needs the active tracked and its AXTabGroup read, so a pre-existing group
  converges over TWO shows.
- **Fullscreen tabs are not read** (`TestInteractionModel.tabsReadable`): `tabGroupObservation` reads direct
  children only, and grouping a fullscreen window is geometry's job. A fullscreen tab bar IS reachable —
  Finder and Script Editor list the containing AXGroup as a child, Terminal and TextEdit host it in a separate
  `NSToolbarFullScreenWindow` reachable only by hit-test — but reading it for SOME apps lets a fullscreen
  active reach `matchSiblings`, where nothing stops it claiming a windowed window's tab.
- **Slow OS work straddles the next action** (`ActionEvents.settlingWindow`). Most reads land in ~ms and belong
  to their own action; a Space transition settles over ~500ms, so its settle lands at the END of the
  following action, outside the ordering — summon mid-Space-switch and every read sees the transitioning
  window as Space-less. The settle steps are built when they fire, since the window's active wid can change
  in between. While a transition is in flight the model OMITS the window from the Space re-query and the
  phantom pass's visible set: CGS does not list it, which is WHY it reads as Space-less. Bounded to ONE action
  deep: deferring everything is unfaithful (a discovery lands in ~ms) and produces false failures.

## The interleaving fuzz

THREE axes, run as a cross product in `fuzzFailure` — one written scenario, twelve interleavings. Bounded on
purpose: a fixed, named set, so failures reproduce.

- **`Ordering`** — how an action's read UNITS land: `.inOrder`, `.reversed`, `.settleFirst` (the Space
  re-query + phantom pass before the discovery/title reads, picked by content; everything else, the
  thumbnails included, keeps its order). Each action's reads land before the next action.
- **`HandoverOrder`** — which half of a Space HANDOVER arrives first. The 1326 and 1325 are separate
  WindowServer datagrams, delivered on whichever thread snarfs each and then hopped to main
  (`WindowServerEvents.notifyProc`), so nothing pins their order. Every handover captured so far was
  join-first (`fullscreenTabSwitchEvents`, the per-window probe), and the model emits them so; a leave-first
  one has not been captured, so `.swapped` rests on the delivery path alone and a `.swapped`-only failure
  needs the model ruled out first. A handover is defined narrowly: **a join, and the first LATER leave of a
  different wid from the same Space.** `.swapped` moves the join to right after that leave, so each wid keeps
  its own order (the outgoing tab's measured 816 → 1326, a new tab's create → join) and timestamps stay in
  their slots, since `now` is stamped at delivery. The same wid leaving one Space and joining another is a
  window MOVING (entering fullscreen), and swapping it fakes a Space-less window; the guaranteed create→leave
  order of a new tab is never permuted; a MINTED switch is not reordered at all (see holes in coverage).
- **`LateRead`** — holds an action's TITLES read back and lands it at the END of the next action, against a
  model the user has moved on from (live, a queued titles read landed ~800ms after the click that superseded
  it). Bounded to the titles read, the one genuinely queued behind `AXCallScheduler`.

## Cold start

`TestScenarioSimulator(preexisting:)` seeds a world AltTab never saw being built and emits **no event for
it**: the first `show` is the launch discovery, and the only facts available are the ones readable NOW (the
AXTabGroup, the frames). Watching a window from birth is the one condition under which a history-based
detector cannot fail; events report CHANGES in Space occupancy and cannot be integrated without an initial
condition. Cold-start scenarios assert `requireCompleteGroups`, since the tile count is blind there — all but
the accepted gap under "Holes in coverage".

`tabsFrozenAtWindowedFrame` chooses what a pre-existing fullscreen window's background tabs wear: the
fullscreen frame if the user switched tabs since fullscreening, the windowed frame if not.

## The generator

Seed N always yields the same scenario, so `testGeneratedScenariosStayCorrect` sweeps a FIXED seed range as an
ordinary regression test, and a failure prints a repro already shrunk to a few readable actions. The
OS-behaviour flags are part of the generated input, because they decide which races are reachable at all.
Only VALID actions are generated, and `shrink` rejects any candidate failing `isReachable`: a repro is only
evidence if a user could have performed it.

- **`TestScenarioGenerator.knownFailingSeeds`** is a backlog meant to stay EMPTY; each entry says what it is.
  Recompute it after ANY edit to `scenario(seed:)`: it names scenarios, not bugs, and changing generation
  reshuffles which seed produces what. Seed numbers quoted anywhere go stale the same way.
- **A fix whose scenario still fails for other reasons needs its own pin** — the sweep skips a known-failing
  seed wholesale, so nothing else exercises the fix. Pin it at runner level.

## Design facts the generator forced (don't re-simplify)

- **`lastLeftSpaceId`.** A tab that just backgrounded inside fullscreen window A is, by every CURRENT fact,
  identical to a brand-new tab of fullscreen window B (Space-less, same app, screen-sized, unlinked).
  Requiring `newlyDiscovered` in the fullscreen confirmation clause breaks the corpus tests that need a
  fullscreen visible to group without it. HISTORY separates them: the 1326 names the Space the window left,
  carried as `lastLeftSpaceId` (set on a leave, cleared on a join) and read by `settledOnAnotherWindowsSpace`.
  It is genuine CGS evidence, so the projection forwards it rather than masking it. Pinned by
  `testFullscreenTabBackgroundingIsNotStolenByAnotherFullscreenWindow`.
- **`pendingGroupInheritance` is armed from the handover EDGE while the outgoing tab is held**: join-first
  in the hold branch of `spaceMembershipChanged` (`exactUntrackedSuccessor`), leave-first after a create in
  `armInheritanceAfterJoin`. Where no edge is recorded (during a Space transition) the hold branch pairs by time
  with an untracked join of the same Space. Pinned by
  `testFullscreenHandoverInheritsItsGroupWhileVisibleSpacesAreStale`,
  `testFullscreenNewTabInheritsItsGroupWhenLeaveArrivesFirst` and
  `testMintedTabSwitchDuringASpaceTransitionInheritsTheGroup`. The generator never emits a transition flag or a
  stale visible-Space list, so those two paths are pinned only by named tests.
- **A minted wid's pending membership survives losing the active.** When it is superseded by another brand-new
  wid, it is handed ON to that successor (confirmed by pid at consumption); with no successor it STAYS (a Space
  transition drops the active's Space for the animation). Dropping it splits one window across two groups,
  and the orphan's held representative stands as a second tile until the 20s hold cap. Releasing the hold
  instead does not work: while the generation is split off, nothing tells a redundant orphan from the
  window's only group. Keeping one group makes the stale wids derive `isTabbed` and hide by themselves.
- **A superseded mint joins its window's group at its OWN discovery.** It rides along in the handed-on
  membership, but when the successor is discovered first the superseded wid is still untracked, so it waits in
  `pendingGroupMembership` with the members its window had, and joins their group as a member (never the representative) once discovered, usually adopted
  as a background tab. Nothing else links it: it arrives with no token, and the AX title read finds its title
  already accounted for by the retired wid it replaced, which keeps the same title and stays a member. Pinned
  by `testSupersededMintJoinsItsGroupWhenAdoptedAfterANewTab` and
  `testSupersededMintJoinsItsGroupWhenAdoptedAfterAnotherMintedSwitch`.
  The group is found through those members, so the successor closing or leaving for another window does not
  matter. The supersede is paired by time, so the join is dropped when the mint lands on screen in its own
  right, or when its own landing already grouped it. The entry ends when its window's last member does.

## Holes in coverage

- **Focus never moves the order in generated scenarios.** The model sends a focus as `.windowFocused`, which
  the reducer does not treat as attention, and never sends `.attentionCommitted`, so focusing a window (a Space
  switch, a new window) does not front it as it does live; the MRU moves only through structural repairs.
  Emitting the commit would re-rank every scenario, so it needs the whole corpus re-checked.
- **A tab that appears in a window mid-transition is placed at once.** While a fullscreen window's Space
  transition is in flight, `openTab`, `switchTab` and a `show`'s discovery still announce the new wid joining
  the window's Space and discover it there, so the Space-less state the transition models ends partway through
  that action. A rule that breaks only when a tab appears in a still-Space-less window is never exercised.
  Left as is until a capture shows what the WindowServer emits for a tab created during the animation.

- **A pre-existing FULLSCREEN window's unswitched tabs are grouped by nothing** — accepted. It self-heals on
  first visit (the tab joins the fullscreen Space, is discovered and resized) and only "separate window for
  each tab" shows it. `tabCount` cannot help: it is written only from `tabGroupObservation`, and a cold-start
  fullscreen window has never had a windowed read, so its count is 0. Descending into AXGroup children is not
  the way in either: it reaches the tab bar for Finder and Script Editor, not Terminal or TextEdit, and that
  app-dependent asymmetry lets a fullscreen active reach `matchSiblings`. Closing it means the toolbar hit-test
  chain (`SLSCopyAssociatedWindows` → the toolbar wid → its bounds → hit-tests → walk up to an AXWindow →
  require the wid to be ours): the window must be on screen, and it costs one CGS call plus up to a dozen AX
  hit-tests per fullscreen window per read.
- **A minted tab switch delivered leave-first loses its group** — not reordered by `.swapped`, since every
  capture of one is join-first. Leave-first, the outgoing tab's 1326 finds no replacement signal, so nothing
  holds it, and every path that hands the group to the minted wid requires that hold (the reducer supports
  leave-first only where an 811 create armed it). Possible fix if it is ever captured: on an untracked join
  of the visible Space, hold the tracked, non-tabbed wid that left the same Space within
  `recentPairingWindow`. Repro: `[newWindow, openTab(0), switchTab(0, tab: 0), show]` with duplicate titles
  and no reused tab windows, under `.swapped` with the minted exclusion removed.
- **Storms are routing-only.** `removedFromSpaceStorm` is asserted against `WsEventRouting.notification` and
  never driven through the reducer, so a Space switch or Mission Control burst — many adds and leaves on one
  Space, where handover pairing is ambiguous — is untested end to end.
- Gestures not modeled: drag-tab-out, window close + 804-lag timing, Space moves via Mission Control,
  multi-monitor, hidden apps.
- Non-Finder tab lifecycles beyond the two modelled switch behaviours (Safari/Terminal mint wids differently).

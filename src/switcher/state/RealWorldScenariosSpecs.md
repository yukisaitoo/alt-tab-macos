# RealWorldScenarios — Specs

## Summary

A durable corpus of **real data captured from a live machine** (macOS 26, from the #5830 investigation on),
fed to the pure decision kernels (`TabGroupResolver`, `PhantomWindowDetector`, `WsEventRouting`). The messy
facts that break tab detection — duplicate `~` titles, identical tab geometry, Space-less background tabs,
the removed-from-Space event storm — are captured ONCE as `CapturedWindow` / raw-event fixtures, so heuristics
can keep changing while the ground truth stays fixed.

`CapturedWindow` holds only RAW API output (AXTitle / AXSubrole / AXTabGroup titles / WindowServer bounds /
`CGSCopySpacesForWindows` / minimized / fullscreen). Nothing derived (`isTabbed`, grouping) is stored — each
test projects a capture onto the record its kernel needs (`TabWindow` / `WindowState`) and supplies the
algorithm state for the step under test. So a kernel refactor moves the projections, not the captures.
`CapturedWindow.tabWindow` DERIVES `tabCount` from `axTabTitles`, the same relationship the live reducer
records; a test overrides it only to model a count read at a different instant than the titles.

## How to add a scenario

Run the app with `--logs=debug` (one line per event: the input, then every decision the reducer made for it,
plus the per-show tile dump with frames/spaceIds/flags), reproduce ONCE on a real machine, then transcribe the
raw values into a new `static let` capture with a provenance comment (app, macOS version, date, gesture) and
iterate offline against it. Extend `frameCorpus` when the capture has 2+ windows and means something without
per-test state, so the cross-cutting frame invariants cover it too. Never hand-tune the numbers to make a test pass — if behavior changed, change the
expectation. When a capture samples a RACE, don't trust the one order it caught: write down the partial
order and unroll the free pairs as input states (see the "Race interleavings" section in the test file).

Pin every real-world scenario at the level where its bug lived: a wrong RULE gets a kernel test here (exact
expectations, race unrolling, the `frameCorpus` sweeps); a wrong CHAIN (event orchestration, synthetic-fact
projections, cross-pass sequencing) gets a `TestScenario` (`TestScenarioSimulatorSpecs.md`). Kernel pins never
move up to the coarser layer.

## Corpus

- **`terminalMerge4Tabs`** — Terminal "Merge All Windows" over 4 windows. All `~`, 757×583; active (29328)
  holds Space 3 + AXTabGroup `["~"×4]`, three background tabs Space-less, no AXTabGroup. A merge never
  converges the tabs' frames: the merged window is a brand-new wid one cascade step past the windows it
  absorbed, and those keep their positions, frozen, so the group spans four origins 29px apart and only the
  SIZE is shared (re-measured live 2026-07-30: Terminal `757x543@942,277 / @913,248 / @884,219 / @855,190`,
  active first; Finder is the same shape at 920×436). The cascade is exactly what `framePartitions` splits on,
  so the AXTabGroup count accounting for every member is what lets the group form.
- **`finderTabDraggedOutStillClaimsThreeTabs`** — Finder, Window ▸ Move Tab to New Window (live 2026-07-30).
  The torn-out window at (290,712) still reports the 3 tabs it had as the group's active, beside the group it
  left at (1116,683). The capture of a stale `tabCount`: a background member's stale count must not fold the
  escaped window back while the genuine on-screen member reads a smaller one.
- **`finderTabLyingAboutItsWindow*`** — live 2026-08-02 and 2026-08-26: two same-size Finder windows, each
  declaring its own 3-tab AXTabGroup, whose B background tabs report A's origin. Position is the only fact
  separating two same-size windows, so tolerance cannot rescue the split; no group may hold more than three.
- **`finderTabSwitchInASecondSameSizeWindow`** — live 2026-09-10: two same-size 3-tab Finder windows parked
  apart; after a tab switch in the top one, the second window's active tab declares an AXTabGroup of its own
  from another position, so the first window's count cannot sweep it in.
- **`finderTabSwitchBesideAnotherWindow`** — live 2026-08-02: a tab switch in one Finder window must not fold
  it into the neighbour's cluster: the switching window outranks the neighbour in MRU, which beats the count
  waiver.
- **`terminalActive9Titles` / `terminal9TabsTracked`** — mid-creation of a 9-tab group: active reports 9 `~`,
  only 5 background siblings tracked yet (3 tabs not yet discovered).
- **`finderActive4Tabs`** — Finder 4-tab window, AXTabGroup `["QRHYWK4QHQ","lwouis","lwouis","lwouis"]`; only
  the active tab is a tracked window.
- **`terminalSeparate4Windows`** — DEFAULT tabbing: 4 genuinely separate Terminal windows, same size/position,
  all hold a Space, none exposes an AXTabGroup. The "must never group" ground truth.
- **`removedFromSpaceStorm`** — the raw SkyLight (id, wid) burst when Terminal windows left a Space at once
  (807 resized / 816 orderedOut / 1326 removedFromSpace).
- **`terminalFullscreenActive` / `terminalFullscreenBackgroundTabs`** — a 3-tab group fullscreened: active on
  fullscreen Space 2 at 1440×864, background tabs frozen at 757×543 (Space-less), AXTabGroup unreadable (nil).
- **`dragOut*`** — "Move Tab to New Window": the leaving tab shrinks 757×543 → 757×527 (tab bar gone) and goes
  standalone; the 3 survivors stay 757×543. Pre-drag group `[30238, 30236, 30231, 30230]`.
- **`finderGitActive` / `finderLwouisInactiveTab` / `finderMoviesStandalone`** — Finder tabs
  "lwouis"(inactive)/"git"(active) + a same-app standalone "Movies". Distinct titles, so a clean match.
- **`tabbedWindowMovedBetweenSpaces`** — a tabbed window changing Space: 1326 (leave old) + 1325 (join new),
  each carrying (spaceId, wid). The events that fire reconcile so the group follows the move.
- **`missionControlAxCycle`** — MC begin/end from the Dock AX stream (`AXExposeShowAllWindows` / `AXExposeExit`).
  Reference only: MC has no pure-kernel consumer and moves no window between Spaces (it orders thumbnails in/out);
  the ids it fires (818, 1327, 1328) are intentionally not routed. `AXExposeExit` is the clean end-of-transition hook.
- **`terminalLiveGroupActive` / `BackgroundTab`** — a live 2-tab group whose ACTIVE transiently reported a nil
  AXTabGroup. A nil read is routine churn; it must never dissolve a group.
- **`terminalAfterDissolutionActive` / `Orphans`** — the aftermath of a wrongful dissolution: orphans hold a
  STALE Space and aren't tabbed ⇒ unclaimable. Un-tabbing is irreversible, hence never dissolve on nil.
- **`terminalNewTabActive` / `StaleOldActive` / `SettledTabs`** — the creation race: the old active's 1326 lags
  the new tab's discovery ⇒ 2 tiles unless the new active claims it (`activeIsNewlyDiscovered`). The claim
  fires exactly when the active is newly CREATED, never on a plain review.
- **`fullscreenTerminalNewTab` / `OldActive` / `SettledTabs`** — fullscreen Cmd-T: no AX titles, the new tab's
  own fullscreen flag lags, both actives hold the ONE fullscreen Space for a beat.
- **`fullscreenTabSwitchEvents`** — a fullscreen tab switch emits NO focus event and no add-for-a-tracked-wid;
  the incoming tab is re-DISCOVERED and must be fronted explicitly.
- **`fullscreenFinderAddTabNewTab` / `HeldOldActive` / `FrozenSibling`** — the visible-pick inversion: the held
  old tab had a borrowed Space while the brand-new tab was Space-less; only `newlyDiscovered` can say which
  member took over.
- **`fullscreenFinderSwitchHeldVisible` / `BackgroundTabs`** — a Space-less held visible: any rule phrased as
  "holds a Space the visible doesn't" degenerates against an empty visible Space.
- **`twoFullscreenFinderWindowsWithTabs`** — every fullscreen window is screen-sized ⇒ ONE size cluster
  spanning TWO Spaces; the fullscreen invariant is per SPACE, not per cluster.
- **`twoFullscreenFinderWindowsMidSpaceSwitch`** — mid-transition EVERY window reports BOTH Spaces ⇒ no
  member's Space is evidence ⇒ form no group.
- **`fullscreenFinderDragOutWindows`** — 3 extracted fullscreen windows on 3 Spaces, all carrying the original
  group's stale link ⇒ the two holding their own fullscreen Space have LEFT (unlink).
- **`terminalVisibleWithForeignSpaceTabs`** — background tabs reporting a FOREIGN Space disjoint from their
  visible's, yet genuinely tabs. Disproves "disjoint Space ⇒ not a tab" outside fullscreen.
- **`finderTwoWindowsSharingATabTitleActive` / `Other`** — "the void": at launch everything is newly TRACKED,
  so the on-screen claim must not fire, or a real window sharing a tab title is swallowed and hidden.
- **`finderFocusedWindowWronglyTabbed`** — the focused window can never be a background tab; the focus signal
  recovers a coherent group whose visible got wrongly tabbed (`groupRepresentative`). Reference only: no test
  reads the fixture; `testCoherentGroupThatLostItsVisibleRecoversViaTheFocusedMember` is modelled on it.
- **`finderDuplicateTabTitlesActiveA/B` / `TabsOfB` / `Standalone`** — two groups sharing tab titles; the
  frames are the ground truth (one window's tabs agree on the frame; the standalone sits at its own).
- **`finderSelfOnlyLinkNewTabGapVisible` / `Backgrounding`** — a window linked only to ITSELF (its tabs
  untracked) confirms no cluster; a self-only link must never be written or trusted.
- **`finderTwoCascadedWindowsActiveA` / `TabsA` / `TabsB`** — two windows 29px apart (the macOS cascade
  offset), same size, every tab titled "lwouis" — position is the ONLY fact separating them. The AX title
  COUNT bounds nothing here (11 titles for 8 tracked wids). Its burst's last tab read back `0x0@0,0`, and a
  0×0 incoming tab never represents its group.
- **`finderTabSwitchIncomingStale` / `IncomingSettled` / `Outgoing`** — the windowed tab-switch handover. The
  incoming tab's own position is STALE at claim time and settles ~215ms later, which is why the drag-out
  verdict is re-checked (with WindowServer-refreshed frames) rather than trusted once.
- **`finderStaleRead*`** — live 2026-07-16, rapid tab switching: a QUEUED AX read landed as from window 78103
  right after the user had switched to 78111, ejected the real active from its own group and made the reader
  the representative. Ground truth: focus is authoritative — a read from a less recently focused member
  neither ejects nor displaces the fresher one.
- **`finderOrphanedExRep*`** — live 2026-07-16: Finder mints a new wid per tab switch; when the tracked
  outgoing window died, the representative fell back to an older member and normalize lent it a Space, then
  the next incoming tab re-formed the group without it and it stood as a permanent stray tile holding the
  Space WE lent it. Hence `spaceIsBorrowed` is a first-class fact: claim-plausible like the hold, and dropped
  when the membership that justified it ends; the same shape with a genuine Space stays protected.
- **`terminalSameFrameBurst*`** — live 2026-07-16: 3 separate Terminal windows stacked at ONE position + a tab
  burst + a switch to a burst tab. The held outgoing tab, carrying a BORROWED Space, was rejected by the
  claim's on-screen protection and stood as a ghost 4th tile for ~200ms. Ground truth: a held window is
  claimable (its Space is ours); the two genuinely separate windows (4px taller — no tab bar) stay unclaimed.
  The separate-window ambiguity Terminal poses is decided by SIZE (tab bar) + the hold, never by position.
- **`finderFullscreenedWindow*` / `finderOtherWindowActiveAfterFullscreen`** — live 2026-07-16: one of three
  Finder windows fullscreened. Its background tabs stay frozen at the windowed frame and are NOT fullscreen
  per the OS; the projection hands the kernel only GENUINE fullscreen, so another window's read cannot claim
  them across frames (the mirrored flag would waive the frame test and merge 25 windows across three frames).
- **`twoGroupsSameApp`** — live: the user hand-dragged tabs between two real TextEdit groups (and closed one
  window mid-way). A = ["Untitled", "Untitled 2", "Untitled 3"], B = ["Untitled 7", "Untitled 9"], plus 3
  standalone windows. Each group's `matchSiblings` resolves ONLY its own tabs. `textEditGroup6` is a separate
  single-group capture (distinct titles, the clean-match contrast to `~`).

## Composed window titles (#5785: `composedTitle*`, `reporterComposedTitle*`)

Captured 2026-07-26 on macOS 26 by restoring the reporter's Terminal profile (dimensions and active process in
the title, which is the macOS DEFAULT), plus their own numbers from the #5785 logs. The whole title signal can
be **absent**, not merely noisy: Terminal composes its WINDOW title from components the TAB title has no
setting for, so the two strings are never equal.

    WINDOW "~/Documents — -zsh ▸ -zsh — 80×23"     TAB "~/Documents"

Logged live: `titles=[…3…] matched=[] untracked=[…3…]` — a title comparison cannot discover these tabs at all,
which is why the AXTabGroup's COUNT confirms the geometry cluster instead (`TabGroupResolverSpecs.md`). Without
the count, the same two windows are the #5830 case (same app, same size, one briefly Space-less) and stay
ungrouped. The reporter's capture holds only what their logs contain (size, no position, no AX tab titles), so
its test supplies `tabCount: 2` itself, justified by the Space-swap signature in their log.

## The cross-cutting frame invariant

Every theft this corpus captures was ONE bug — a window at frame F grouped with a window at frame F'. A
per-scenario test pins only the path its scenario took, so `frameCorpus` + `testNoGeometryGroupEverMixesDistinctFrames`
+ `testNoTitleMatchEverClaimsAcrossFrames` pin the rule over a curated subset of the multi-window captures and
BOTH claim paths, and the next claim path added has to satisfy it too. The title sweep runs `matchSiblings`
with `activeIsNewlyDiscovered` false only, so the creation-claim passes are pinned by their own tests, not by
the sweep. A capture that only means something with per-test state (held, MRU, borrowed Space) stays out of
`frameCorpus`; the count waiver cannot catch a cross-window group whose size coincides with the visible's
count, which the dedicated tests pin.

**The one exception, forced by the OS (measured 2026-07-30).** Merge All Windows never converges the tabs'
frames, so a merged group spans a 29px cascade for as long as it lives. On the GEOMETRY path frames may differ
where AX itself accounted for every member — the visible's AXTabGroup count equals the cluster size — and the
SIZE still matches. A count that merely coincides is not an account: a second window's active tab, reporting an
AXTabGroup of its own from another position, is never swept in by it (`finderTabSwitchInASecondSameSizeWindow`). The TITLE path
keeps the invariant unconditionally: waiving position there admits `finderTwoCascadedWindows`, and it doesn't
need waiving because geometry writes the link that `positionsCompatible` already honours.

## Known gaps (capture when reproducible)

- Dragging a window (with tabs) to another Space's thumbnail in Mission Control. The resulting event pair is
  captured in `tabbedWindowMovedBetweenSpaces`; the live end-to-end drag is not.
- The atomic single-tab drag BETWEEN two groups (the before/after states are in `twoGroupsSameApp`; the drag
  itself was interleaved with other gestures, and automating it is impractical: TextEdit Cmd-T is Show Fonts,
  and a torn-off tab detaches into a new window unless dropped exactly on a tab bar).

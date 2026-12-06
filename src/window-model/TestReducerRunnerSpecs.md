# TestReducerRunner — Specs

## Summary

A harness over the pure orchestration reducer. The `RealWorldScenariosTests` corpus pins KERNEL decisions, but
most regressions live in ADAPTER seams — event-handler choices, synthetic-fact projections, cross-pass
orchestration — which one-shot kernel calls can't execute. The orchestration lives in
`WindowEventReducer.reduce(inout TrackedWindowState, ReducerInput) -> [ReducerEffect]` (the adapters are an IO
shell around it — see `TrackedWindowStateBridge`), so a sequence of inputs runs as a unit test: initial
`TrackedWindowState` + step sequence, assertions = invariants checked after each step.
`TestScenarioSimulator` is its main caller; a test can also drive it directly with hand-written steps.

## The architecture the harness rides on

- **`TrackedWindowState`** (pure, both targets): the whole orchestration state — the window list in `Windows.list`
  order (title/geometry matching is order-sensitive), app facts, the `TabGroupsTable` registry, the
  hold/pending sets, the activation entries, Space topology. Synthetic facts (`held`, `spaceIsBorrowed`,
  `isFullscreenMirrored`) are first-class fields. Tab grouping and admission read fullscreen through
  `TrackedWindow.genuineIsFullscreen`; the filters read the mirrored value on purpose.
  `TrackedWindowState.tabWindow` is the only projection to the tab kernels: the live model's last group
  mutation (`TabGroups.repPicker`) goes through it rather than a copy.
- **`ReducerInput`**: one WindowServer event (create/destroy/move/resize/order/focus/Space add-remove/Space
  change), one async read RESULT landing (discovery, title+tabs, WS state, the Spaces re-query, liveness,
  the CGS window lists), or one timer check firing (hold release, drag-out, standalone tab). Each case carries
  the payload plus the ambient facts the live handler read at that instant (uptime, in-Space-transition) — so
  a live capture transcribes input by input.
- **`ReducerEffect`**: every side effect of a reduction (AX reads, WS queries, captures, UI refreshes, timers,
  log facts). The live shell executes them verbatim; the harness records requests/timers and applies a pure
  twin of `removeWindow`. The windowless placeholder is not modelled: live, the shell adds one to
  `Windows.list` (taking an MRU slot) when an app's last real window goes or turns phantom, so after that the
  harness's list and `lastFocusOrder` ranks are not the ones live has.

## Driving it

- `.input` runs one reduction. Its clock is the input's own `now` (an attention commit's `at`) where it carries one, else the previous
  step plus a tick — always above zero, since zero means "never focused".
- The shell actions the reducer does not own are steps of their own: `.track` (the shell appending a
  discovered window, which precedes its `.discoveryLanded`), `.setAppActive`, `.setFrontmost`,
  `.setSpaces` (topology), `.thumbnailCaptured` (the shell now has pixels), and `.sortByMru`
  (`Windows.sort()` before a show — not cosmetic, several reducer rules are first-wins over list order).
- Timer effects land in `pendingTimers` and fire only when a test feeds the matching check input
  (`holdReleaseCheck` / `dragOutCheck` / `standaloneTabCheck`), so a test picks every ordering — races are
  data. Async requests are logged in `requests`; the test supplies their results as later inputs.
- The per-frame invariants run after every step but `.setSpaces` and `.thumbnailCaptured`, which change
  nothing they read.
- Read back `state`, `violations` (empty = clean), `trace` (every log fact, tagged with its step),
  `refreshes` (every `.refreshUi`, the only way to repaint an OPEN switcher) and `deferredCaptures`.
- `widsInSpaceTransition` exempts windows the OS is moving between Spaces from invariant 3 (the focused window
  is never hidden); the simulator keeps it in step with its model.

Verify TEETH: reverting the fix a test pins must make it fail.

## Which level pins what (THE RULE)

Every real-world scenario gets pinned at the level where its bug lived:

- **A wrong RULE gets a kernel test** — exact expectations (`matched=`, `untracked=`, a verdict) against
  `TabWindow` snapshots. This is the level for iterating on a fix (a failure names the broken rule), for
  unrolling races as input states (a capture only samples one side), and for property sweeps
  (`frameCorpus` runs the frame invariant over every capture × both claim paths — inexpressible as replays).
- **A wrong CHAIN gets a `TestScenario`** (`TestScenarioSimulatorSpecs.md`) — the bug was in sequencing,
  synthetic-fact plumbing, or cross-pass orchestration. The scenario runs end-to-end through this runner and the
  step invariants police it, plus every OTHER scenario — the "fix one, regress nowhere" property.
- Usually a chain fix also yields a small kernel test documenting the rule that fell out of it; write both.

Don't move kernel pins up to the scenario level: scenarios assert coarse invariants, kernels assert exact
outputs over many orderings — different axes, both needed.

Each invariant has a harness test feeding it the bug shape it exists to catch: an invariant that cannot fail
is decoration. Add one when adding an invariant.

## The step invariants

1. **A group with a screen claim shows a tile** — its representative is a tracked member. At most one member
   ever derives untabbed, so "≤ 1 tile" holds by construction; a group with no claim falls to its members' own
   phantom verdicts and is not checked here.
2. **A group's members must agree on their frame — as much as the way it was formed justifies.** Stated as
   "same frame" it asserts something FALSE about real tab groups:
   - **Guessed** (geometry alone noticed these windows look alike) → the FULL frame must match. That is
     exactly where a window at one frame steals a window at another.
   - **Proven** (the OS reported this window has tabs — `tabCount > 1`) → only the WIDTH must match. A tab
     bar appearing changes the window's HEIGHT, and after "Merge All Windows" background tabs keep their
     pre-merge POSITION indefinitely; both measured live on macOS 26. Width held across every case measured.

   The design's sanctioned transitional states stay exempt either way: a pending drag-out or standalone-tab
   verdict, a held member, an unrenderable (0×0/nil) frame, and a group with a GENUINELY-fullscreen member.
   That last exemption is whole-group on purpose: fullscreen resizes only the ACTIVE tab, so a fullscreen
   window's tabs legitimately wear several frames at once (frozen before the transition vs frozen after it),
   and frames carry no theft signal there.
3. **The focused window is never hidden** — the window ranked first in focus order, when it belongs to the
   frontmost active app, unless it is minimized, windowless, its app hidden, or the OS is moving it between
   Spaces. While another app's window still ranks first, nothing is checked.
4. **A real on-Space window is never claimed** — tabbed ⇒ Space empty/borrowed/held; exempt while a
   creation is in flight (the sanctioned atomic claim) or while a drag-out or standalone-tab verdict is
   pending for the wid (its genuine Space outlives the swap by a few ms).
5. **Space-less ungrouped unheld windows are hidden.**
6. **The representative is the most recently focused presentable member** — focus is authoritative, read
   order is not evidence.
7. **Reconcile is at a fixed point** — running `reconcile` once more on a copy changes nothing (compared by a
   group-id-independent fingerprint). A reducer that re-forms a group with a fresh id every pass is valid
   frame by frame and still churns the open switcher forever. Not checked after a bare shell step (any step
   other than `.input`), whose reconcile is legitimately pending. A Space JOIN may be the first half
   of a swap whose leave lands a millisecond later, so its check is owed instead: a driver that knows no leave
   follows runs it with `checkConvergenceOwedByJoin` (`TestScenarioSimulator` does, at the end of every unit,
   since a unit never ends mid-handover).

## What stayed in the shell, and why

- **Acquisition + admission + attribute ingestion** (`WindowAdmissionResolver`, `findOrCreate`,
  `bestEffortTitle`): AX/CGS IPC and object creation; the reducer takes over at `discoveryLanded`.
- **IO scheduling/coalescing**: queue ownership and runloop batching stay in the live shell.
- **`Windows.removeWindows`**: view/scheduler/subscription cleanup stays live; the reducer decides WHEN
  (`removeWindow` effect) and the harness twins the model part. The MRU-shift semantics exist twice
  (live + harness twin) — the one accepted duplication.
- **Timers** (the `schedule…Check` effects, which `TrackedWindowStateBridge.execute` runs after `recheckInterval`), the
  NSWorkspace observers, the factless activation's bounded focused-window read, the Space-transition
  debounce, `Window.init`'s `checkIfFocused` seed, and the full-rescan sweeps (`discardDeadPhantomWindows`) —
  pure IO or init-time seeding.
- **Attention** (`AttentionEngine` / `AttentionDriver`): which window an activation, an AX focus answer or a
  click names, committed in the same dispatch as `.attentionCommitted`. The reducer does not treat
  `.windowFocused` as attention, so a replay that wants the MRU to move feeds `.attentionCommitted` itself.

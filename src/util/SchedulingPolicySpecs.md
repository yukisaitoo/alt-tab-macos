# SchedulingPolicy — Specs

## Summary

`SchedulingPolicy` holds the pure timing decisions behind the AX scheduling layer, testable without real
clocks or queues:

- **`ThrottleDecision`** — for one `throttleOrProceed` call: run on the leading edge, or (within the
  window) schedule a single trailing run and coalesce the rest. Used by `Throttler` and `ThrottlerWithKey`.
- **`RepaintCoalescingPolicy`** — when the open switcher repaints after an external event: a trailing
  edge one frame out that the whole burst collapses into, then a quiet period derived from what the paint
  actually cost. Used by `RepaintCoalescer`, which `App.refreshOpenUiAfterExternalEvent` owns.
- **`RetryPolicy`** — backoff schedule (200ms → 1s → 2s → 5s, then 5s) and the 60s give-up, for retrying
  an AX call against an unresponsive app. Used by `AXCallScheduler`.
- **`SurfaceAcquisitionPolicy`** — may the inventory sweep spend another brute-force acquisition on a
  WindowServer surface it has repeatedly failed to find an AX element for?
- **`InactiveTabScanPolicy`** — may we brute-force an app's AX tree for the inactive tabs its AXTabGroup named
  but we hold no window for, and WHERE should that sweep start? That walk is the ONLY way to adopt an inactive tab (it appears in no CGS list) and
  it is expensive, so it is gated per app on the SITUATION: the untracked titles plus the app's window count,
  which is what says whether anything has changed since we last looked. Used by
  `Applications.discoverInactiveTabs`.

## ThrottleDecision

- No prior fire, or the window has elapsed → run now (the window resets).
- Within the window with no tail pending → schedule one tail for the remaining time; with a tail pending →
  coalesce. A burst yields one leading run, one tail, and coalesces the rest.
- A clock that went backwards runs now.

## ThrottleSlot

One key's throttle state, holding the work its pending tail will run. The tail runs the LATEST work offered:
callers pass closures that carry values, and running the one that scheduled the tail would apply a burst's
second value and drop its last, leaving a window with a stale title (#6047).

- The tail counts as a run: the next call inside the window after it schedules a new tail.
- A tail with no work pending runs nothing and leaves the window alone.
- A leading-edge run empties the slot, so a tail its queue ran late cannot land older work over newer.
- A reset makes the next offer a leading edge again and drops the tail queued for the abandoned window.

## RepaintCoalescingPolicy

A fresh request waits 16ms so a burst can merge before drawing. If the previous paint left a later quiet
period, the request waits for that deadline instead; a nearer deadline never shortens the 16ms merge. Quiet
time is four times the measured paint cost, floored at 16ms and capped at 200ms (21ms of work buys 84ms; a
517ms paint buys 200ms). This targets one fifth of main-thread time until paint cost exceeds 50ms; the
ceiling then prioritizes freshness over the duty-cycle target. Main-queue stalls can delay any scheduled
repaint beyond its deadline. Committed attention bypasses this delay because painting also reconciles the
default selection that a modifier release commits.

Measured over 785 requests, trailing coalescing used 361 paints against 392 for leading-edge throttling. An
app quitting with 34 windows emitted its destruction burst within 14ms. Behaviour under delayed execution
and reentrant requests is in `CoalescedWorkSpecs.md`.

## RetryPolicy

Retry 0/1/2/3/4… waits 200ms / 1s / 2s / 5s / 5s; counts past the last step clamp to 5s and negative counts
floor to the first step. Elapsed ≥ 60s gives up.

## InactiveTabScanPolicy

The outcome of a scan is what gets recorded, and a situation (the untracked titles plus the app's window
count) gets a small budget rather than one shot: an app's AX tree that is not ready yet at launch makes the
first attempt fruitless. Measured live: with one shot, 82 tab reads named untracked tabs and the scan
adopted nothing, against 57 adoptions in a run whose first attempt happened to land.

- Three fruitless attempts on one situation are permitted. Past that cap the tree is left alone, because
  fruitless is ORDINARY, not an error: Finder destroys a backgrounded tab's window, so its AXTabGroup
  routinely names tabs with no window to find.
- Any change to the app's window set (a tab adopted, opened or closed) moves the titles or the count, and
  makes the app eligible again however exhausted the last situation was.
- A scan that adopted something spends no budget; only a fruitless attempt consumes it, and a fresh
  situation restarts it.
- The sweep starts near the app's own elements, not at 0. It walks AXUIElementIDs one by one under a
  wall-clock budget, so it covers a WINDOW of the id space. Measured live: three attempts from 0 covered
  ids `0..<30000` (~9.7k per 250ms) while Finder's window elements sat at ~31000. A tab's window element is
  minted when the tab is, so an app's windows cluster in a narrow band that a window we already track
  names; anchoring a margin below it finds them in a single attempt.
- A retry resumes from the cursor of the last fruitless attempt, which beats the anchor.
- A sweep stops once it has as many title matches as there are untracked tabs, and the caller drops the
  ones parked on another window of the same app. A deferred candidate rewinds the cursor onto itself:
  stepping past it makes two tab groups of one app uncrossable (measured on a cold launch with Finder
  holding two 3-tab groups: six tabs came back as the two active ones). The attempt budget still bounds it.

## SurfaceAcquisitionPolicy

The same bounded, situation-keyed budget over the OTHER brute-force: the inventory sweep acquiring AX
elements for WindowServer surfaces it holds none for. Other-Space acquisition uses a remote-token sweep
capped by WALL CLOCK; eligible surfaces of one process share that 250ms traversal, but an unresolved process
set does not fail fast and must have a finite retry budget. Measured on a 4-window desktop, twelve such
surfaces existed (Dock, Spotlight, Control Center, WallpaperAgent, BetterDisplay, CopyQ, a Chrome surface,
PAH_Extension) and none was a window.

- A surface with no failure on record is always attempted. A failure is not a verdict: the situation keeps
  three attempts, because an app still building its accessibility tree at launch fails transiently. Past
  the cap the sweep leaves it out of subsequent process batches.
- The app gaining or losing a window restarts the budget; the counter is per situation, not cumulative.
- **Only the periodic sweep is gated.** A surface that changes state reaches `Applications.discoverWindow`
  on its own event, through the cheap `kAXWindows` route with no brute-force, so refusing the sweep cannot
  make a window undiscoverable.
- **The caller owns the case a window set that never changes cannot judge**: it records no failure reached
  while the screen is locked, and drops a process's records once it starts answering accessibility again.
  Otherwise a wake writes off every window AltTab did not already hold an element for, and a quiescent
  background app never moves its window set to earn another attempt (#6031).

## Accessibility traversal

`AxTraversalPolicy.scan` visits candidates within a 250ms slice, with no numeric ID or candidate ceiling.
Callers that restart at zero can reach high, sparse IDs while time remains. If the deadline refuses an IPC,
the resume cursor names that unfinished candidate. A completed inspection, including a missing private
element, advances the cursor, up to the end of the UInt64 id range.

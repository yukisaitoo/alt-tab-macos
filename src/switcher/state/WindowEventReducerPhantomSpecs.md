# WindowEventReducer — phantom-pass effects — Specs

## Summary

Covers the effects the reducer emits when a window's DERIVED phantom flips, or may flip: the CGS phantom
pass (`WindowEventReducer.cgsWindowListsRead`), the order events, attention, and the re-read of a window read
on screen and fully transparent. Specs + Tests without a same-named kernel (like `RealWorldScenarios`): the
subject is the reducer's effect emission, not a pure function of its own.

Driven through `WindowEventReducer.reduce` directly rather than the replay harness, because
`TestReducerRunner` does not model the windowless placeholder (`TestReducerRunnerSpecs.md`), so a scenario
replay cannot observe `.removeWindowlessPlaceholder`.

## The windowless placeholder follows the verdict (#5849)

An app whose only window looks phantom is indistinguishable from an app with no windows, so a windowless
placeholder tile is added for it. When the window later un-phantoms, that placeholder is stale and must be
dropped — on every path that can un-phantom it, including the CGS-list pass, which owns the authoritative
verdict and is the path that actually clears an Electron app's latch. Otherwise Slack ends up with a real tile
AND a windowless tile, permanently ("it appears twice in the list and won't change even if I wait or switch
windows").

- Un-phantoming emits `.removeWindowlessPlaceholder`.
- Becoming phantom never emits a removal: the app is becoming windowless, which is exactly when the
  placeholder is legitimate.
- A steady-state pass emits nothing, so repeated CGS reads don't churn the list.

An app whose LAST real window turns phantom gets its placeholder in the SAME pass. The shell's per-app sweep
runs in the same block as the CGS fetch but BEFORE the verdicts are applied, so it judges "does this app still
have a real window?" against the previous latch; left to it, closing Slack's window gave three different
switchers in three consecutive summons (the corpse as an open window, then nothing for that app, then the
closed-app icon). One window of several turning phantom leaves the app something to show, so no placeholder;
un-phantoming never adds one.

## Snapshot scope

The two CGS lists are a bulk answer about the wid set captured when the scan was issued. A window appended
while the calls are in flight was never queried, so its absence is silence rather than the strong phantom
signal, and it keeps its existing verdict. Positive list membership may still apply outside the captured set.
The scan also carries an issue sequence, and an older whole answer is dropped before it can replace a newer
one or erase targeted inventory updates.

## An on-screen window is never a phantom

Slack, reopened from the Dock, keeps its window tagged invisible by CGS for seconds after it is already
composited. The WindowServer ordered-in bit states that physical fact directly, so the weak CGS tag cannot
flag an on-screen surface — with no dependence on MRU order or on which app is frontmost. The same window
while the WindowServer is not showing it is a phantom, frontmost app or not.

The order-in carries the un-phantom edge, ~250ms before the CGS pass would run, so the placeholder is dropped
from there, and it clears the CGS latch the bit just beat. The reverse is deliberately NOT symmetric: going
off screen is not evidence on its own (a minimize, a Space move and an app-hide all look like it), so an
order-out alone never phantoms a window that still holds a Space, including one an earlier pass had latched;
only the authoritative pass may latch a phantom.

## Attention clears a stale verdict immediately

The CGS pass runs on a show, landing a beat AFTER the switcher appears, so it does not cover the fast path:
open Slack, tap the shortcut straight away, and the switcher is built while the stale verdict still hides the
window that was just focused. A committed attention decision is proof the window is real, so the latch is
cleared at that moment (`TrackedWindowState.clearPhantomOnFocus`), and the app's stale placeholder is dropped
with it; an already-real window emits nothing, so ordinary switching doesn't churn. Attention on a window
cached at alpha zero requests a fresh WindowServer read but keeps the cached value until that read answers,
so a genuinely transparent window stays phantom.

Reopening Slack from the Dock reaches the front through an activation that names only the process; the
attention model uses Slack's cached focused-window fact, or requests one bounded `kAXFocusedWindow` read.
Every namer reaches the model through `.attentionCommitted`, so there is one path and one clear: the app's
answer fronts the window, clears its latch, and drops the placeholder its app grew.

Which answers are worth anything is not decided here. `kAXFocusedWindow` reports "which window WOULD take
keys", which every app has at all times, so an answer from an app the user is not in is a fact about that app
rather than a bid for the front (#5785). That gate lives in `AttentionModel`; the reducer only sees what it
committed.

## A refilled Space drops the latch

A Space answer that refills an empty membership drops the CGS latch (`TrackedWindowState.applyWindowSpaces`),
including a Space only borrowed from the window's active tab, which is not CGS placing it. Inside the group the
member exemption hides the difference. Known gap: a member that then leaves the group keeps the borrowed Space
without its latch, and shows until the next CGS pass decides again.

## A window read on screen and fully transparent is read again

On screen and at alpha 0 is how a window looks for the length of an animation: Finder fades the window a tab
is dragged out of, and no event reports the fade ending. Read once mid-fade, the value stayed, and the
torn-out window was hidden as a phantom (macOS 27.0.1). So a visible snapshot at alpha 0 schedules a later
WindowServer read of that window, at most `transparentRereadLimit` times; an opaque read resets the count, and
an off-screen window at alpha 0 is not an animation in progress and is not re-read. An invisible reminder
stays transparent, which is why the re-reads are bounded.

# Window lifecycle — Specs

WindowServer owns the physical surface; AX owns the app-side element; neither may silently stand in for the
other. The reducer records `unverified`, `alive`, `axElementEnded`, `replacementPending`, `surfaceEnded`, and
`confirmedClosed` so an element generation ending is separate from a user-facing window ending.

## AX element end

`AXUIElementDestroyed` moves the window to `axElementEnded` and requests reconciliation. A fresh element for
the same wid heals it to `alive`. Independent WindowServer absence, a scoped non-tab AX absence with a retained
surface, a positive tab-count shrink, or a tab group no published window hosts any more may confirm closure.
Unknown, other-Space, and incomplete answers remain `replacementPending`. The join is time-bounded and late
results cannot revive a completed verdict: a found replacement or physical absence can decide from partial
evidence; any other partial result stays inconclusive.

A tab needs positive evidence: a still-published sibling whose tab bar lost a tab, or no published window on a
Space the group was on still carrying the group's `AXTabGroup` (a whole-group close, where Finder keeps the
last surface). Every sibling is asked whether it is still published, even for a tab with no count of its own,
and a live sibling rules out the whole-group close.

While the join runs, a window whose surface was also ordered out is left out of the switcher: to the user it
is closed already, and an alt-tab right after closing an Electron window must not draw it. One still on screen
stays. A hidden app also keeps its window: WeChat ends its accessibility element on hide without closing
the window, so only WindowServer absence can condemn it until the app is shown again. An inconclusive
reconciliation restores ordinary filtering.

## WindowServer surface end

An 804 definitively retires that surface and removes its live `Window`, but keeps a two-second semantic
retirement record containing MRU time, creation order, thumbnail, group membership, and whether it represented
the app's focus. A new wid may inherit those facts only when it belongs to the same process and its AX element
is explicitly equal. Any window focused more recently than the retired window, in any app and whether before or
after the retirement, keeps the replacement from taking the front; the app's `focusedWindow` then stays empty
until its next focused-window read.

Process exit clears pending AX facts and surface retirements immediately.

## Observability ceiling

If a custom app retains both its AX element and WindowServer surface, posts no meaningful transition, and the
user action was not observed, AltTab cannot know that the user considers the window closed. No provider
priority or extra same-subsystem query can manufacture that fact.

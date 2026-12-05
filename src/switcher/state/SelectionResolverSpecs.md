# SelectionResolver — Specs

## Summary

`SelectionResolver` decides **which tile is highlighted** while the switcher is open. Every time the
window list changes (a window opens/closes, an app steals focus, a filter drops a window), the
switcher calls `SelectionResolver.decide(_:)` with a snapshot of the current state and gets back a
`SelectionDecision` enum; the wrapper (`Windows`) turns that into highlight redraws, scroll-to-visible,
target bookkeeping, and the preview. Pure data in, `Equatable` decision out — no globals, no AppKit.

### The core idea: a stable "target"

Once the user moves the highlight, the selected window's id is remembered as the **target**. On every
refresh the resolver tries to keep the highlight on that same window even as the list reorders — this is
#5665: a background app finishing its launch must not yank the highlight away mid-pick.

### Actions before a deferred repaint

`Windows.selectedWindow()` resolves the selected identity before focusing, closing, minimizing, hiding,
quitting, or displaying Preview. Its cached index is a fast path only while it still names that identity.
Removing a preceding window, inserting a window, or reordering the list cannot redirect an action to a
neighbor while the repaint is pending. A missing or no-longer-visible target yields no action. The next
selection refresh chooses a visible replacement and updates the target even when its index is unchanged.

## Behavior & edge cases (decision priority order)

1. **Empty visible list** → `clearTargetAndHover`.
2. **No target yet, or the user has not moved the selection** (`selectedTarget == nil` or
   `!userPickedSelection`) → "from scratch" initial pick.
3. **Target still present** → follow it to its new index (`selectAt`).
4. **Target gone after a shortcut action** (close, minimize, hide, quit, fullscreen) → the heir recorded at the
   press: after closing a native tab, a sibling tab that was hidden (the same window, now drawn by another
   tab); then the next drawn window, then the previous ones. Closing the frontmost window `[A1, A2, B]` makes
   the app focus A2, before or after the removal lands; following ids ends on B if the focus arrives first
   and on A2 if the removal does. Deciding from the list at the press ends on A2 either way. Any selection move by the user drops it.
   The heir is chosen on the first refresh that misses the target and is then followed by id like any target:
   a hidden tab sibling that is drawn only on a later refresh does not take the selection back.
5. **Target gone** otherwise → the nearest visible window before its position, else the first one after it.

`selectedTarget` means two different things, split by `userPickedSelection`: while the user hasn't moved the
selection it is merely where the DEFAULT landed, so step 2 re-derives it on every refresh; once the user
cycles horizontally or vertically, or hovers, it is a commitment and step 3 follows THAT window by id however
the list reorders (#5665). A successful vertical move records that commitment before updating the selected index.
Conflating them is a bug: the switcher opens while the window set is still settling (tabs grouping, Spaces
settling), so the default would lock onto whatever occupied the slot mid-churn and then trail that window
across the list as things resolved — the highlight ending up on an unrelated tile.

Initial-pick rules: with the last-focused rule, pick the visible non-windowless window with the lowest
`lastFocusOrder`; when the first two VISIBLE windows are both minimized, the first of them; otherwise the
default pick as of the summon (`defaultPickIndexAsOfSummon`, below): the SECOND visible window of the list as
it stood at the press (the one you were on before the current one), the first when the current window is not
drawn, wrapping to the only visible window when there is just one. When every drawn window arrived after the
summon, `secondVisibleIndex` over the list as drawn now is the fallback. All of these count VISIBLE windows,
not raw indices: hidden windows sit in the MRU too (a background tab is fronted when discovered, then hidden
once grouped), so index 0 can be hidden and index 1 be the CURRENT window — counting indices would select the
current window itself. `findTarget` only matches a target id that is currently visible.

**The front tile is stepped over because it is the window you are ON, so it is not stepped over when it
isn't.** `Apps to show: Non-active apps` removes the whole frontmost app from the list, and the same happens
whenever a filter excludes the current window (a blacklisted active app, a Space or screen scope it falls
outside of). The front tile is then already "the window you were on before", and stepping over it aims one
tile past what the user asked for: alt-tab hands them a window they never chose, and the two-window toggle
never comes back (#5941). `SelectionInputs.currentWindowIsDrawn` carries the answer; when it is false the
pick is the FIRST drawn tile as of the summon rather than the second, and every other rule is untouched.

When attention names an exact window that can still be the drawn front window, the answer is whether that
window is drawn. A minimized, phantom, windowless, or background-tab identity is stale by construction; the
shell then falls back to the frontmost application's windows. That covers the handoff after minimizing the
exact window and the brief tab-switch interval where attention still names the outgoing background tab.
Unknown attention keeps the ordinary rule: missing evidence never becomes evidence of absence.

The fallback, `SelectionResolver.currentWindowIsDrawn(_ frontmostAppWindows:)`, answers of the APP — "is a
window of the frontmost app that could BE the current one being kept out of the list" — not of the window.
`application.focusedWindow` can be stale or nil, and answering wrongly puts the default on the window the user
is already looking at.

Only windows that cannot be the one on screen are skipped: a windowless placeholder, a phantom, a minimized
window. An app owning nothing else is not having anything hidden from the user, so the ordinary rule applies.
Reading it as "does some drawn tile belong to the frontmost app" is #5960: closing the last window of the
frontmost app leaves it running and still frontmost with only a placeholder, `Windowless apps: Hide` drops
that, and the pick stops stepping over a front tile that is the very window on top of the screen — alt-tab
hands the user the window they are already looking at. An app left with only minimized windows under
`Minimized windows: Hide` has the same shape.

The fallback is exact for the filters that drop a whole app (`Non-active apps`, an Exceptions rule) and
deliberately coarse for the two that can drop the current window while a SIBLING window of the same app stays
drawn: `Spaces to show: other Spaces` and `Screens to show: screen showing AltTab`. With no exact attention
window, the pick still steps one tile too far under those. Guessing the window inside the fallback (the
frontmost app's lowest `lastFocusOrder` window) is no fix: it selects the current window itself in the
grouped-tab case above, where a hidden tab holds rank 0 while the current window sits behind it.

The pick counts the MRU **as of the summon**: windows flagged `appearedAfterSummon` are stepped
over. The drawn list keeps showing the truth — a window created and focused behind the switcher takes tile 0
and pushes everything along — but "the window you were on before" is a question about the moment the shortcut
was pressed, and it does not change because something else appeared afterwards. The flag means ABSENT FROM
THE LIST AT THE PRESS, not "focused since": a tab group re-electing a different member of itself is a focus
change with no newcomer, and a late read telling us who was already frontmost only re-orders windows that
were there all along, so the pick re-derives over both. Nothing is pinned: the answer is recomputed every
refresh, so a window that closes or stops being drawn drops out of it, and when stepping over leaves
nothing to land on the plain rule takes over.

**Only an ARRIVAL is stepped over, never a REPLACEMENT.** A newcomer can take the tile of a window that left
the drawn list in the same breath, and then nothing moved down for the pick to compensate for. Live case: two
Finder windows with tabs, switch a tab, summon — the incoming tab is a window the model had never tracked
(untracked inactive tabs are the norm), so it is a newcomer at tile 0, while the tab it replaced stops being
drawn. Tile 1 is still the other Finder window, and stepping over would aim one tile past it at an unrelated app.
The two are told apart by the length of the list: as many newcomers are stepped over, from the front, as there
are more visible windows than at the summon (`visibleCountAtSummon`). That is a count, not a match: if, in the
same session as a replacement at the front, a window already in the list starts being drawn or a newcomer is
appended at the back, the replacement is stepped over and the pick lands one tile too far. The count is measured on the summon's first selection pass — the same main-thread turn as the press,
so no event can land in between.

## Where the hover highlight goes when the list changes (`reanchorHover`)

- a list refresh leaves the hover alone; only the user dismisses it (keyboard selection, pointer leaving the tiles),
  and a dismissed hover stays dismissed until the pointer moves
- the hover follows the WINDOW it was on, not the position it occupied
- a window inserted or removed before it moves its index, and the highlight moves with the window
- a window that left the list or is no longer drawn takes its highlight with it: hover is cleared, never
  inherited by whoever took the slot
- no hover means no hover; there is nothing to re-anchor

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
the list reorders. A successful vertical move records that commitment before updating the selected index.
Conflating them is a bug: the switcher opens while the window set is still settling (tabs grouping, Spaces
settling), so the default would lock onto whatever occupied the slot mid-churn and then trail that window
across the list as things resolved — the highlight ending up on an unrelated tile.

Initial-pick rule: the switcher opens on the window the user is on, so a quick tap of the shortcut changes
nothing — the window order is fixed (Space or alphabetical), and the current window can sit on any tile. That
is the visible non-windowless window with the lowest `lastFocusOrder` while an app is frontmost, otherwise the
first visible window. It counts VISIBLE windows only: hidden windows keep their place in the focus order (a
background tab is fronted when discovered, then hidden once grouped). `findTarget` only matches a target id
that is currently visible.

## Where the hover highlight goes when the list changes (`Windows.reanchorHover`)

- only the user or the list changing moves the hover: a refresh re-anchors it to its window (below) and never
  moves it to a different window; only the user dismisses it (keyboard selection, pointer leaving the tiles),
  and a dismissed hover stays dismissed until the pointer moves
- the hover follows the WINDOW it was on, not the position it occupied
- a window inserted or removed before it moves its index, and the highlight moves with the window
- a window that left the list or is no longer drawn takes its highlight with it: hover is cleared, never
  inherited by whoever took the slot
- no hover means no hover; there is nothing to re-anchor

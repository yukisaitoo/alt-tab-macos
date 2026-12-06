# WindowEventReducer — un-minimize — Specs

## Summary

Covers the un-minimize: the 815 branch of `WindowEventReducer.movedResizedOrOrderedIn` that clears
`isMinimized`, the discovery-landing clear of a stale minimized tag (`discoveryLanded`,
`carried.orderedInUntracked`), and the plumbing of the WindowServer's ordered-in bit (`TrackedWindow.isOrderedIn`)
that tab-grouping reads. Clearing the flag moves nothing in the MRU.
Specs + Tests without a same-named kernel (like `WindowEventReducerFocus`): the subject is a reducer
decision, not a pure function of its own.

## The rule: an order-in of a window we believe is minimized IS the un-minimize

A minimized window is off-screen by definition, and the OS never orders one in for any other reason — a Space
re-show brings back the Space's on-screen windows and leaves its minimized ones minimized. So the event
settles it with no timing at all, and that same `true → false` transition is the one thing that distinguishes
a restore from a Space re-show. Keying on the flag keeps the rule from widening into Space re-shows (#5849).

Nothing a query can ask is prompt on this path. MEASURED live on 2026-08-04 (macOS 26, `AXPress` on the
Dock's `AXMinimizedWindowDockItem`, 8/8): the Dock press emits the 815 within ~30ms, but the app keeps
answering `kAXMinimized = true` for **~530ms**, and the WindowServer's own `tags` bit for ~644ms — later still.
The window genuinely is still minimized until the animation ends. Restoring the same window through AX instead
flips the flag in ~35ms. So the flag must clear from the event alone, and the WindowServer state query
believes a `true` only while `carried.offScreen` still holds the wid. Discovery reads the same tag and follows
the rule for a window AltTab does not track yet, below.

With `showMinimizedWindows == .showAtTheEnd` a stale flag drops the window into the end bucket, at the very
back of the list. Under the default `.show` the same staleness is invisible in the ordering.

A window AltTab does not track yet is created from that same tag, by the discovery its order-in asks for
(~80ms in) or by attention admitting it. So the reducer remembers an order-in of an untracked wid until its
next order-out (`carried.orderedInUntracked`), and the discovery landing clears a `true` the order-in
contradicts. So does the ordered-in bit of a window already tracked when it lands (admitted by attention, or
kept on WindowServer evidence and re-acquired), whose landing re-writes the tag. A window discovered minimized
with no order-in seen, such as one minimized before AltTab started, keeps the flag.
The landing's own row cannot help: during a restore it reads minimized and off screen, both stale. The cost is
a window minimized between its order-in and its landing: it lands unminimized until its 816, whose query
restores the flag (~500ms).

## Clearing the flag moves nothing

Clearing a state bit is not a claim about where the user is. An app deminiaturizing one of its windows while
another app is frontmost clears the flag (the window IS back on screen) and leaves the MRU alone. The restored
window reaches the front when its app says it has focus, not because it was ordered in.

## Repainting a switcher that is already open

Minimizing from the switcher's "m" shortcut does not close it, so the un-minimize that follows lands on a tile
the user is looking at, and clearing `isMinimized` in the model is only half the job. Nothing else on this
event repaints: the WS query it queues is a no-op (the window comes back to the frame it left, and its late
`isMinimized = true` is rejected the moment the wid leaves `carried.offScreen`), the title read reports no
change, and there is no MRU bump. So the un-minimize asks for the repaint itself. An order-in that is not an
un-minimize (a Space switch bringing windows back) repaints nothing.

## Captures wait for the restore animation

The OS draws a window scaled down for the whole restore animation (~0.65s, the genie), and the un-minimize is
precisely what sets off a re-capture — the WindowServer geometry query the order-in queues comes back changed
and asks for a fresh screenshot ~200ms in, deep inside the animation, returning a mini window in transparent
pixels. The reducer hands the wid to the shell (`WindowThumbnails.deferCaptureUntilRestoreEnds`), which holds
every capture of that window — the ones this event sets off and anything else asking meanwhile — and takes a
single one once the animation is over. A window merely brought back on screen was never scaled down, so its
captures are not held.

## The group half

Inactive tabs mirror their active tab's minimized state, so the un-minimize re-derives the group
(`reconcile`) instead of just writing the field; otherwise the background tabs stay flagged minimized behind a
window plainly on screen.

## The on-screen bit that tab-grouping reads (#5954)

`TrackedWindow.isOrderedIn` is the WindowServer's ordered-in bit, and `TabGroupResolver` reads it to refuse
folding a window the OS still shows (an on-screen window is nobody's background tab — a real background tab
is ordered OUT, measured). Every link carrying the bit from the OS to the kernel is plumbing a kernel test
cannot see:

- the 815/816 pair sets and clears it;
- a 806/807 shares that reducer branch with `orderedIn: false` meaning "not an order-in", and must not be read
  as "off screen" — entering fullscreen is a resize storm, which is precisely when the rule has to hold;
- the batched WindowServer query corrects a window whose order events were missed;
- discovery seeds it from the row it already holds, since no order event fires for windows that were open
  before AltTab started — except for a known background tab (an adopted inactive tab), whose row is stale;
- `tabWindow` forwards it to the kernels.

## What no unit test can cover

That the live Dock path emits the 815 at all, and that every queryable source lags it. Both are OS facts;
they were established by measurement (above) and are re-checked live.

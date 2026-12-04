# PhantomWindowDetector — Specs

## Summary

`PhantomWindowDetector` decides whether a window is a **phantom** — present in macOS APIs (AX returns it
as a live window with a valid `CGWindowID`) but not something the app means to show the user, so AltTab
shouldn't offer it as a switch target. The pixel content may be absent, black, or anything; that's the
symptom, not the definition. Producers: alpha=0 Outlook reminders (#5170/#5448), `orderOut:` /
`show:false` Electron windows (Codex/Slack #5714, Joplin #5495, Sprig #5496), WeChat/Teams/DingTalk
hidden windows (#5508). A pure kernel, so the "is this a phantom?" decision is unit-testable without CGS/AX.

CGS reports a window on **two orthogonal axes**:

- **Space assignment** (`CGSCopySpacesForWindows`) — which Space a window *belongs to*. `orderOut:` /
  `setAlphaValue:0` does **not** un-assign it.
- **On-screen membership** (`CGSCopyWindowsWithOptionsAndTags` with vs. without the invisible tags) — the
  `inVisibleList` vs `inAllList` pair.

A WID missing from *both* CGS lists is evicted entirely (its `spaceIds` come back `[]`). A WID in `inAllList`
but not `inVisibleList` is still tracked (so `spaceIds` is **non-empty**) but tagged invisible. **Non-empty
`spaceIds` therefore does not imply visibility.**

## The two exact facts

There are exactly two phantom families, and the batched WindowServer query AltTab already issues states both
of them outright rather than by inference:

| family | producer | the fact |
|---|---|---|
| ordered out | Electron `show:false` (#5714, #5495, #5496) | the ordered-in bit is clear |
| alpha 0 | Outlook reminders (#5170, #5448) | `alpha == 0` |

The split is real (measured on macOS 26): accessibility does NOT see the alpha-0 phantom (it lists it as an
ordinary `AXStandardWindow`), and only the ordered-out one is absent from `kAXWindows`.

Neither family is inferred. "Absent from every Space" is also what a live window looks like when our Space
data is wrong (#5791, #5954). "CGS tagged it invisible" is also what CGS says about a freshly reopened
Electron window for seconds after it is on screen and focused (#5849); such a window is ordered in, so the
exact fact needs no focus exemption.

Both CGS lists stay, and neither is redundant. `inAllList` answers the one question the WindowServer query
cannot: whether CGS has any record of the wid. `inVisibleList` is a CLEARING signal only — it can exempt a
window, never flag one — because the ordered-in bit is maintained by 815/816, the batched query and the Space
deltas, and a window whose Space becomes current again need not produce any of them. Without it, a fullscreen
window's own tile is hidden on the summon right after switching back to its Space.

## Two entry points

- **`syncVerdict`** — synchronous and cheap, evaluated on every read of the derived `Window.isPhantom`
  (through `TrackedWindow.isPhantom`). In order: a tabbed window is never a phantom; alpha 0 is one; an
  ordered-in window is not; otherwise it is the latched CGS verdict (`s.isPhantom`, from
  `TrackedWindow.cgsPhantomLatch`) OR the strong signal (no Space, not minimized, app not hidden).
  **Never clears the latch on a non-empty Space**: a weak-signal phantom keeps its Space, which this path
  can't see, and clearing there would undo `cgsVerdict` on every show (the #5714 bug). **`isTabbed` clears**:
  AX tab detection lands after a window is first seen, so an inactive tab is briefly Space-less and
  not-yet-known tabbed; once AX confirms the tab this path un-flags it (a real phantom is never part of an
  AXTabGroup). Without it the monotonic OR leaves inactive tabs stuck phantom and "separate window per tab"
  shows one per app.
- **`cgsVerdict`** — authoritative; the reducer's `.cgsWindowListsRead` runs it with the two CGS lists from
  `Applications.refreshWindowsViaWindowServer`, and its answer is latched. Owns the full verdict, including
  clearing. First match wins:
  1. minimized / hidden app / tabbed → not a phantom (CGS may list none of these in any Space — a background
     tab especially — so they must clear *before* the strong signal or they'd trip it)
  2. not in `inAllList` → **phantom** (CGS forgot it, whatever else says otherwise; a stale ordered-in bit
     must not resurrect it, #5714)
  3. alpha 0 → **phantom**, even when ordered in on a visible Space — no accessibility signal catches this
  4. ordered in, or in `inVisibleList` → not a phantom (on screen by either account)
  5. non-empty `spaceIds` ∩ visible Spaces == ∅ → not a phantom (parked on another Space)
  6. else → **phantom** (the `orderOut:` / `show:false` family)

# WindowEventReducer — what may move the window order — Specs

## Summary

Three things move MRU slot 0 inside the reducer: a decision from `AttentionModel` arriving as
`.attentionCommitted`, a structural repair, and the activation of an app shown only by its windowless entry,
which moves only that entry. On a cold model, where no window has a focus time yet, the z-order seed
(`.zOrderRead`) also orders the never-focused windows. `window-tracking/AttentionOrderSpecs.md` states the same
rule for the whole app; this covers the reducer's half of it. Everything the WindowServer says about order and
focus is kept for what it is authoritative about — a window exists, is on screen, moved, changed Space — and is
refused as a statement about the user.

Specs + Tests without a same-named kernel (like `WindowEventReducerPhantom`): the subject is a set of reducer
decisions, not a pure function of its own. Sequence-shaped scenarios are driven through `TestReducerRunner`;
rule-level ones drive `WindowEventReducer.reduce` directly, except windowless continuity, whose kernel is
`TrackedWindowState.inheritWindowlessFocus` (called by the shell, not the reducer) and is tested on the state
directly.

## Why the physical events do not move the order

Measured across twelve focus scenarios, all four signal sources on one clock:

- accessibility names the window in 10 of 12 and is the earliest window-naming source in 8, including the
  Space-switch follow-up and every healthy in-app case
- the WindowServer is never the best source in any scenario where anything else speaks, and has no exclusive
  scenario at all
- on an activation it fires once per on-Space window, which is a set rather than an answer
- on an in-app raise it emits no 808 at all, and its 815 trails the app's own notification by 0.5-4ms

So an 808 or an 815 read as "the user went here" would reconstruct, later and less reliably, something the
app had already said. There is one engine, no mode and no runtime switch: an 808 and an 815 leave the order
exactly as they found them, with one exception. An 815 on a wid we do not track yet, while its app is frontmost,
is remembered as a circumstantial promotion, and once discovery confirms the window is that app's it is placed
at its order-in time, never ahead of later attention (a discovery-gap repair: a window re-shown under the same
wid, #5785; see "A promotion held over the discovery gap"). A wake or Mission Control re-showing every window
at once (#5936) and an app raising all of its windows (#5974) are bursts of those events, so they need no rule
of their own.

A committed attention decision moves the order and asks for immediate selection reconciliation and painting:
a modifier release can arrive before a trailing repaint, and must not commit the stale default selection. A
decision naming a window nobody tracks is dropped, never fabricated into one. Structural repairs are not
claims about the user, so they are never gated, and they keep the coalesced repaint path.

## The removal repair (#5346)

**macOS never moves focus to another app because a window closed.** When the removed window held slot 0, the
front goes to the frontmost app's own next window, not to the global runner-up. The reporter's REAPER window
stopped moving in the switcher because closing a dialog handed slot 0 to a Finder window they had left
minutes ago, and nothing afterwards corrected it: re-focusing the already-focused window of the
already-frontmost app emits nothing at all.

- A window below slot 0 closing re-fronts nothing, so an ordinary close does not churn the MRU.
- With no sibling left in the frontmost app, the repair promotes nothing and never reaches into another app.
- Minimized windows, inactive tabs and phantom windows are not successors: the user cannot see them.
- Minimizing slot 0 is the same structural vacancy as removing it; a background app's minimize does not
  trigger the repair.

## Windowless app continuity (#6154)

With `Show apps with no open window: Show`, the running-app entry keeps the most recent position of the
windows it replaces. This transfers the existing focus time, never the time the close was processed, so a
close processed after switching away cannot promote the app ahead of a newer focus. The shell passes the
removed records before discarding them; the most recent of them supplies the history, regardless of
removal-array order. The same kernel handles a placeholder created while all remaining windows are phantom,
without duplicating a rank. Cold-start ranks stay dense and keep relative position, including across several
apps replaced in one batch. An app without its own history stays at the end.

A confirmed activation of an app represented only by that entry updates its focus time and refreshes an open
switcher; a later real-window focus still moves ahead of it. A leftover placeholder cannot turn a process-only
activation into a claim about which real window of an app that has one is focused. Display filtering still
owns `Hide` and `Show at the end`; preserving focus history does not bypass those preferences.

## A window being born

A window being born does not take the front — neither an app finishing its launch behind the user, nor a
burst of new windows in the app the user is already in (which a frontmost-app test alone cannot catch). The
app's own focused-window notification names a new window when it really took keys.

## A promotion held over the discovery gap

An untracked wid keeps the first circumstantial promotion it earns (`pendingFocusPromotion`) until it is
destroyed, superseded on its Space, replaced by a visible-Space join's `.asserted`, or lands tracked. A later
order-in does not restamp it, and a rejected discovery does not drain it, so a window rejected while it is still
being set up is placed at its real order-in time once a later discovery admits it. Known gaps, left as is: a move
or resize arms one too, stamped at time 0, which then blocks the stamp of a later order-in; such a window of the
frontmost app gets `.applyFocus` when it lands and wins the tie among windows with no focus history, so it takes
slot 0 only when no window has any. And a wid rejected for a long time and admitted much later still lands at
its old stamp.

## Tabs — the app naming one of its own tabs

- An app answering with one of its background tabs moves the group's representative to that tab, because the
  tile is what the switcher draws. A window in no group just moves the order.
- When fullscreen Finder publishes two joining surfaces for one tab and the physical handover pairs the wrong
  one, the semantic focus answer names the real destination while the outgoing group is still held. The
  outgoing tab is already Space-less, so its `lastLeftSpaceId` proves the shared Space and carries the whole
  group to the destination. A held group whose recorded departure names another Space stays separate: timing
  and app identity alone cannot merge it.
- The held side must bring tab evidence of its own; the hold is not any. A window ENTERING FULLSCREEN is held
  by accident (it goes Space-less while the transition mints its own surfaces, which arms the recent-create
  hold), and the app then answers the activation with its other window on the Space the held one just left —
  so every other clause passes, and two SEPARATE windows would become one group. Nothing re-splits an
  established group, so the window that went fullscreen would stay hidden.
- The second form that evidence takes, for when no group exists yet: a cmd+T burst mints a wid per tab and
  hands the membership down `pendingGroupInheritance`, so a chain member adopted mid-burst has both wids in
  one chain. Without it the adopted wid stands as a second tile until the burst's last mint is discovered. A
  chain naming only the held window is what the fullscreen transition arms, so it links nothing.

## App Exposé — the re-show around a pick

The pick is a click naming one window, and the re-show that puts every window of the app back lands either
side of it. Only the picked window may move.

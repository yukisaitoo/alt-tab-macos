# AxObserverHealth — Specs

`AxObserverHealth` is the pure retry policy behind `AxObserverRegistry`: one entry per live process
generation, holding its observer's state and each notification's state. It imports no Accessibility API and
infers nothing about focus; the registry makes the calls and obeys the decisions.

## Capabilities

Every app is subscribed to exactly five notifications: focused-window changed, main-window changed,
title changed, window created, and element destroyed. Focused-UI-element changed is not representable: it
harmed JetBrains-derived apps, LibreOffice and MATLAB. The two focus notifications are the baseline; the
other three replace work AltTab would otherwise do itself:

- title changed replaces re-reading every app's titles on every order event; it registered on every app
  owning user-facing windows in a 52-app probe;
- element destroyed is the only prompt signal for a close while minimized, app-hidden, on another Space, or
  as a background tab (~175ms across 11 closes in 6 apps; the WindowServer's destroy arrives 57-231s later).
  A delivered destroy suppresses only the matching wid's next order-out probe, once, within two seconds;
- window created carries a live element and its tab group, which the WindowServer's create cannot.

Registering more notifications is close to free: the first registration on a process pays the handshake
(~25ms), each further one ~0.1ms.

## Retry rules

Each notification is independently unattempted, subscribing, subscribed, unsupported, or in a cooldown with
a deadline. Only subscribed notifications count as capabilities.

- Unsupported (or not implemented) is permanent for that notification and touches nothing else.
- Cannot-complete is a busy app. Each notification has its own refusal tier: a short exponential backoff
  (100ms doubling to 800ms, four tries), then a sparse tier of timed retries doubling from 1s to 256s
  (~8.5 minutes in all, so a login item still busy launching answers on its own). A wait that would reach 5
  minutes schedules nothing: the cooldown is released at once and only a trigger (below) asks again. One notification's success never resets another's tier. `kAXErrorAPIDisabled` counts as
  cannot-complete: some apps answer it with Accessibility granted, and AltTab losing its own permission
  restarts the process instead.
- An invalid element or invalid observer means the observer outlived what it named. The observer is rebuilt
  under a new generation; capabilities already known unsupported stay so, the rest are attempted again, each
  keeping its cannot-complete tier. The old observer's subscription calls not yet started are dropped.
  Only the first rebuild since a notification last subscribed is immediate; each further one releases the
  observer and creates the next after a cooldown on the sparse schedule (1s doubling, then trigger-only), so
  an app that answers every new observer with an invalid element is not rebuilt as fast as it answers.
- The registry's whole-machine rescan (with the app's acquisition give-ups forgotten) is owed only the first
  time a process answers; a rebuild re-subscribes an app that already has.
- Any other failure shares the refusal tier but skips its short backoff, starting on the sparse tier.
- A failed `AXObserverCreate` puts the observer itself in a cooldown on the sparse schedule; a success resets
  that schedule.

These tiers are the observer's own. The retry and quarantine rules `AXCallScheduler` applies to AX calls in
general are in `SchedulingPolicySpecs.md` (RetryPolicy).

A notification's cooldown is released by `recover`, and the observer's by `beginObserverCreation`, each only
once its deadline has passed. A timed cooldown schedules its own release. The triggers are activation of the
app, wake and unlock; they also try, and past the timed tiers they are the only retries, so an app that never
answers costs nothing while the machine is idle. A released notification keeps its tier, so another refusal
backs off further.

## Generations

The table is keyed by pid, so it never holds two states for one process. A new `ProcessGeneration` for a pid
replaces the old entry. Subscription results and callbacks carry the observer generation; anything from a
replaced, rebuilt or torn-down observer is ignored. A callback for a notification still subscribing is
accepted: it proves the registration succeeded, and can arrive before the result. Teardown is generation-checked, and a reused pid starts
from a fresh entry.

## Window-node end reconciliation

`AxElementEndPolicy` (in `TrackedWindowState.swift`). `AXUIElementDestroyed` ends one app-side element; it
does not by itself end the window. The reducer moves the window to `axElementEnded` and joins two reads:

- a fresh AX lookup can heal the cached element in place;
- WindowServer absence confirms that the surface ended;
- a retained surface plus a completed current-Space AX absence confirms a non-tab close; a non-tab window
  the AX query did not cover stays `replacementPending`;
- a tab needs positive evidence: a still-published sibling whose tab bar lost a tab, or no published window
  on a Space the group was on still carrying the group's `AXTabGroup` (a whole-group close, where Finder
  keeps the last surface). Every sibling is asked whether it is still published, even for a tab with no
  count of its own, and a live sibling rules out the whole-group close. Without that evidence a tab stays
  `replacementPending`;
- a hidden app's AX absence is never a close: WeChat ends its window's element on ⌘H while the surface stays
  (#6020). Only WindowServer absence can condemn it until the app is shown again.

The join has a timeout. A found replacement or physical absence can decide from partial evidence; any other
partial result stays inconclusive.

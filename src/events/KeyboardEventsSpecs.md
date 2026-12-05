# KeyboardEvents (sequencing) — Specs

## Summary

Global hotkey handling has to make sense of a *stream* of key-down / key-up / modifier events that the
OS doesn't always deliver cleanly. `handleKeyboardEvent` interprets those sequences — deciding when to
summon the switcher, cycle, act on a window, or dismiss — and stays robust when events are missing or
arrive out of order.

## Behavior & edge cases

- The common flows (hold modifier → press next-window key → release) resolve to the expected
  summon/cycle/focus actions.
- **Missing modifier-up**: on the shortcut's key-up, a hold release that never arrived is inferred from the
  live modifier state. While the modifier still reads as held, nothing is inferred.
- **Out-of-order events**: a modifier-up that arrives before the shortcut's key-down doesn't stop that
  key-down from summoning while the modifier reads as held; the release is then inferred on its key-up.
- **Lost hold release**: a session still open because its modifier-up never arrived is settled on the
  tile the user saw, before the next summon's key-down cycles the selection.
- **Delayed Carbon hotkeys** (`ModifierReleaseLog`): a hotkey delayed behind main-thread work still
  commits its own physically completed gesture. Two complete hold+Tab pairs stay two sessions; two Tab
  taps under one held modifier stay one. Only the registered switching chord is recorded, auto-repeats
  are not, a registration change resets the log, and a key-down Carbon never reports is forgotten so the
  next gesture doesn't pair with its release (#6091). It is forgotten only after main has had a second free
  to deliver it: a wait that a second stall overran starts over. Caps Lock does not stop a hotkey pairing
  with its key-down.
- In-switcher shortcuts (close window) act on the selection.
- `doNothingOnRelease` doesn't focus on release.
- **Escape**: while the switcher is active, Escape fires the cancel shortcut; when the switcher is closed,
  Escape does nothing (AltTab doesn't swallow it).
- Dismissal ends logical session state immediately, but postpones AppKit and event-tap cleanup until
  the panel has released the keyboard, including when focus is still pending. A new summon
  cancels stale cleanup; its preference refresh uses the new session's state.
- Once dismissal starts, AltTab silently discards keys still delivered to its panel, including a key that
  itself settles a delayed shortcut release. It neither acts on those keys nor sends them to the target.
  Keys that macOS delivers to another app are outside AltTab's local monitor. A new summon or an AltTab
  secondary window ends the dismissal state so their own input works normally.

# CustomRecorderControl (shortcut acceptance) — Specs

> **Line coverage:** `CustomRecorderControlTestable.swift` 98% · _refreshed 2026-12-01 by `/coverage-explore`_

## Summary

When the user records a shortcut in Settings, `CustomRecorderControlTestable.isShortcutAcceptable`
decides whether the recorded combination is allowed. It rejects unusable or conflicting combinations
before they're persisted, so the user can't bind something that won't work or that collides with an
existing AltTab shortcut or a macOS-reserved one.

## Behavior & edge cases

- A normal key+modifier combo is **accepted**.
- A "modifiers only" recording is rejected — *unless* it actually carries a keycode (the
  modifiers-only-but-contains-keycode case is accepted).
- A combo that **conflicts** with an already-bound AltTab shortcut is rejected.
- A press (`nextWindowShortcut`) candidate is checked against the local shortcuts (arrow keys, vim
  keys, statics like Space) combined with its **own** hold — not just the other shortcuts' holds.
  A press edit replaces only the press, so the same-index hold's combinations stay in the "old"
  set; only a hold candidate excludes the hold it replaces.
- Only a collision the edit **introduces** is reported. A saved configuration is never re-validated,
  so it can already double-assign a chord (written before a validation hole was plugged, or via
  "Unassign existing shortcut and continue", which clears the one conflict it named and then applies
  the edit without re-checking, letting a second conflict from that edit land silently); recomputing
  that same pair while editing something else must not block the edit, since the dialog would name a
  shortcut the user isn't touching and offer to unassign it (#5455). "Already collided" is decided
  with the same `chordsCollide` rule used to report, so it covers the modifiers-only superset case too.
- A combo **reserved by macOS** is rejected.
- Regression (#5585): a Cmd-based hold shortcut is **no longer blocked** by the macOS 26 Game Overlay
  reservation — that specific over-broad rejection was removed.

## Test scenarios

Mirrors `CustomRecorderControlTests.swift` 1:1.

### isShortcutAcceptable
- **testIsShortcutAcceptable_accepted** — a valid key+modifier combo is accepted.
- **testIsShortcutAcceptable_modifiersOnlyButContainsKeycode** — modifiers-only flags but with a real keycode → accepted.
- **testIsShortcutAcceptable_conflictWithExistingShortcut** — collides with an existing shortcut → rejected.
- **testIsShortcutAcceptable_pressConflictsWithLocalShortcutsUnderItsOwnHold** — recording a press that collides with a local shortcut (arrow keys, statics like Space) under the trigger's own hold is rejected (⌃+→ used to record with no conflict dialog after the arrow-keys toggle had unassigned it).
- **testIsShortcutAcceptable_reservedByMacos** — a macOS-reserved combo → rejected.
- **testIsShortcutAcceptable_cmdHoldShortcutNoLongerBlockedByGameOverlay** — regression #5585: a Cmd hold shortcut is accepted (Game Overlay no longer blocks it).

# CustomRecorderControl (shortcut acceptance) — Specs

When the user records a shortcut in Settings, `CustomRecorderControlTestable.isShortcutAcceptable` decides whether
it can be saved, so nothing is bound that won't work or that collides with another AltTab shortcut or a
macOS-reserved one.

- **Re-recording the current value** of a shortcut is always accepted.
- **The hold must be modifiers only.** A hold recording that carries a key is refused.
- **Chords combine with the hold.** A hold candidate is checked by combining its modifiers with every local
  shortcut (arrow keys, statics like Space) and with the press, whose saved value carries the current hold, which
  is stripped first. A press candidate, or any local one, is combined with the saved hold. A press edit keeps the
  hold, so the hold's combinations with the local shortcuts stay in play: → as the press conflicts with the arrows
  under its own hold.
- **Two chords collide** when they are the same key and modifiers, or when both are modifiers only and one's
  modifiers contain the other's (pressing ⇧ while holding ⌘⌥ satisfies both ⌥+⇧ and ⌘⌥+⇧).
- **Only a collision the edit introduces is reported.** A saved configuration is never re-validated, so it can
  already double-assign a chord (written before a validation hole was plugged, or left by "Unassign existing
  shortcut and continue", which clears only the conflict it named). Re-reporting that pair while the user edits
  something else would name a shortcut they aren't touching (#5455). "Already collided" uses the same collision
  rule.
- **The Force-Quit chords are refused** (⌘⌥⎋, ⌘⌥⇧⎋, and ⌘⌥⇧⌃⎋), including when they arise from combining with the
  hold. ⌘⎋ (Game Overlay on macOS 26) is allowed: the event tap takes Esc at HID level, before Game Overlay's hook
  (#5585).
- When an edit both conflicts and lands on a reserved chord, the conflict is reported.

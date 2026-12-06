# CustomRecorderControl (shortcut acceptance) — Specs

When the user records a shortcut in Settings, `CustomRecorderControlTestable.isShortcutAcceptable` decides whether
it can be saved, so nothing is bound that won't work or that collides with another AltTab shortcut or a
macOS-reserved one.

- **Re-recording the current value** of a shortcut is always accepted. The press is saved combined with the hold, so
  it is compared with the hold stripped, as its recorder shows it.
- **The hold must be modifiers only.** A hold recording that carries a key is refused.
- **Chords combine with the hold.** A hold candidate is checked by combining its modifiers with every local
  shortcut (arrow keys, statics like Space) and with the press, whose saved value carries the current hold, which
  is stripped first. A press candidate, or any local one, is combined with the saved hold. A press edit keeps the
  hold, so the hold's combinations with the local shortcuts stay in play: → as the press conflicts with the arrows
  under its own hold.
- **A hold change moves every chord at once**, so its new chords are also checked against each other: under a ⌃
  hold, Close window = w and Minimize = ⌃w both become ⌃w. Of such a pair, the one named is a local before the press,
  and the press before an arrow (the arrows can't be unassigned).
- **Two chords collide** when they are the same key and modifiers, or when both are modifiers only and one's
  modifiers contain the other's (pressing ⇧ while holding ⌘⌥ satisfies both ⌥+⇧ and ⌘⌥+⇧).
- **Only a collision the edit introduces is reported.** A saved configuration is never re-validated, so it can
  already double-assign a chord (written before a validation hole was plugged). Re-reporting that pair while the
  user edits something else would name a shortcut they aren't touching. "Already collided" uses the same
  collision rule.
- **The Force-Quit chords are refused** (⌘⌥⎋, ⌘⌥⇧⎋, and ⌘⌥⇧⌃⎋), including when they arise from combining with the
  hold. ⌘⎋ (Game Overlay on macOS 26) is allowed: the event tap takes Esc at HID level, before Game Overlay's hook.
- **One dialog per problem.** A conflict is reported before a reserved chord. After each "Unassign existing shortcut
  and continue" the edit is checked again and the next problem gets its own dialog; the edit is saved only once
  nothing is left. Cancel on any dialog refuses the edit, keeping the unassigns already made. The arrows and a
  candidate that is itself on a reserved chord can't be unassigned, so their dialog has OK alone and the edit is
  refused.
- **A click on blank page space doesn't end recording.** Checked on screen with and without the page refusing first
  responder: AppKit leaves the recorder recording either way. Accepted as is.

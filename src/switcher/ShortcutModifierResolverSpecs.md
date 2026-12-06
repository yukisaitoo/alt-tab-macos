# ShortcutModifierResolver — Specs

## Summary

`ShortcutModifierResolver.matches` answers whether a keyboard event's modifier set matches a configured
shortcut's modifiers, given the hold modifiers, whether the shortcut is the hold or the next-window shortcut,
and whether a switcher session is active. `ShortcutModifierResolver.firesWithBareArrow` answers whether an
arrow-key shortcut shares a press with the bare arrow that moves the selection.

All modifier arguments are *cleaned* Carbon bitmasks (`CarbonModifierFlags.cleaned()`). The kernel
only compares bits, so tests use opaque bit values.

## Branch order (matters — tested)

1. **holdShortcut** — the event must contain *at least* the shortcut's modifiers (`event == event | shortcut`).
   This is the "is the activation modifier held" check, so extra modifiers don't disqualify it.
2. **nextWindowShortcut while a session is active** — also match the base key with the hold modifiers
   stripped (`event == shortcut & ~hold`), so a configured ⌥⇥ keeps cycling on bare ⇥ once the switcher
   is already showing. Only consulted when `sessionActive`; falls through otherwise.
3. **default** — exact match, or exact + hold (`event == shortcut || event == shortcut | hold`), so a
   modifier-less shortcut (closeWindow = W) still fires as ⌥W while the hold modifier is down. Any other
   extra modifier disqualifies it.

## `firesWithBareArrow`

An arrow-key shortcut fires on the same press as the bare arrow that moves the selection exactly when its
modifiers are within the hold's (`shortcut & ~hold == 0`). The bare arrow matches with no modifiers or with the
hold alone, so this must agree with `matches`; a test checks that over every modifier combination.

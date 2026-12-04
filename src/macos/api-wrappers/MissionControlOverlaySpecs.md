# MissionControlOverlay — Specs

## Summary

`MissionControlOverlay.gesture` works out which gesture is on screen from the window manager's surfaces.
`MissionControl.overlayState` feeds it the on-screen window list and the display sizes. The result is
the only gesture signal on macOS 27, where the Dock no longer posts the `AXExpose*` notifications.
`Windows.updatesBeforeShowing` aborts a summon while Mission Control or App Exposé is reported, so a false
positive here stops the switcher from appearing at all.

## Behavior & edge cases

- Only surfaces owned by the `WindowManager` process count.
- A shield (level 19) counts only when it is at least as large as one of the screens, any screen
  including a smaller secondary one. On some machines with macOS 27, a Stage Manager stage icon (66×82,
  off-screen while the strip is hidden) sits at that level while an app window is focused, one per stage.
  Counting it would make every summon abort.
- Shield plus Spaces bar (level 14) is Mission Control. Shield alone is App Exposé.
- With no shield, the Show Desktop overlay (level 18) is Show Desktop.
- A shield with no bounds is not a gesture.
- AltTab's own surface events do not invalidate the overlay cache. Its panel IDs cover events before
  the inventory knows their owner; other known AltTab surfaces use the inventory. Unknown owners still
  invalidate it, and destroyed surfaces are checked before their ownership is removed. This avoids a
  window-list round trip between releasing the switcher shortcut and handing back the keyboard.

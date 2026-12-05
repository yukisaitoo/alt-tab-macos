# ExceptionMatcher — Specs

## Summary

The Exceptions tab lets the user add per-app rules. `ExceptionMatcher` answers the three questions those
rules drive, all pure:

- **`hidesWindow`** — should this window be hidden from the switcher? (the exception's `hide` rule)
- **`disablesShortcuts`** — should AltTab's global shortcuts be turned off while this app is frontmost?
  (the exception's `ignore` rule)
- **`hidesDockPreview`** — should hovering this app's Dock icon show nothing? (the exception's
  `hideDockPreview` switch; independent of `hide`)

All share a **bundle-id gate**: an exception applies to an app iff it *covers* the app's bundle id.

## Behavior & edge cases

- **Hide rules**: `.none` never hides; `.always` always hides; `.whenNoOpenWindow` hides only the
  windowless placeholder row; `.windowTitleContains` hides when any non-empty pattern is a substring of
  the window title (nil / empty / empty-string patterns never match).
- **Active-app override (#5810)**: when `activeAppOverride` is set (filter is "Active app" and this is
  the active app), the blanket `.always` / `.whenNoOpenWindow` rules are ignored — the shortcut intent
  beats the Exceptions list. The narrower `.windowTitleContains` still fires (it hides only some windows).
- **Ignore rules**: `.always` disables shortcuts whenever the app is frontmost; `.whenFullscreen` only
  while the app is in a fullscreen context (see Fullscreen context below); `.none` never.
- **Bundle-id gate**: an entry covers the bundle id equal to it and every id under it at a component boundary:
  `com.foo` covers `com.foo` and `com.foo.bar`, not `com.foobar`. An entry ending in `.` (the default
  `com.parallels.`) covers every id that starts with it.
- **Icon in Settings**: when neither LaunchServices nor a running app has exactly the entry's bundle id, the
  entry shows the icon of an app it covers only when it covers exactly one bundle id among running apps and the
  apps in the standard folders. A broad entry such as `com.apple` covers many, so it shows the generic app icon
  rather than one arbitrary app's.
- **Gate guards**: an empty exception `bundleIdentifier` must not match every app; a nil app bundle-id
  never matches; any matching exception in the list is enough.
- **Fullscreen context**: exact attention reads the named window's own flag, which counts it even outside the
  current-Space cache. It also counts a fullscreen window of the app that its display is showing, on the
  display of the named window: a shown native fullscreen window has that display to itself. The fact can be
  stale: after a swipe back to Remote Desktop's fullscreen session it can still name the windowed Connection
  Center, because the app was already frontmost (no activation) and the session window may give no AX answer
  (#5842). The display is the one whose Spaces include the window's observed Space, not
  `Spaces.currentSpaceId`, which follows the main screen and can lag a click across displays. So a fullscreen
  window shown on another display does not count, and neither does one whose Space membership was never
  observed (`Window.init` guesses the current Space). App-only, unknown, or an exact identity not yet
  represented read the active window's flag, or a fullscreen window of the app on the current Space.

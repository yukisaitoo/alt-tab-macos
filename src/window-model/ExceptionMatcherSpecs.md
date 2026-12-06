# ExceptionMatcher — Specs

## Summary

The Exceptions tab lets the user add per-app rules. `ExceptionMatcher` answers the three questions those
rules drive, all pure:

- **`hidesWindow`** — should this window be hidden from the switcher? (the exception's `hide` rule)
- **`disablesShortcuts`** — should AltTab's global shortcuts be turned off while this app is frontmost?
  (the exception's `ignore` rule)
- **`hidesDockPreview`** — should hovering this app's Dock icon show nothing? (the exception's
  `hideDockPreview` setting; independent of `hide`)

All share a **bundle-id gate**: an exception applies to an app iff it *covers* the app's bundle id.

## Behavior & edge cases

- **Hide rules**: `.none` never hides; `.always` always hides; `.whenNoOpenWindow` hides only the
  windowless placeholder row.
- **Active-app override**: when `activeAppOverride` is set (filter is "Active app" and this is the active
  app), no hide rule applies: the shortcut intent beats the Exceptions list.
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
  Center, because the app was already frontmost (no activation) and the session window may give no AX answer.
  The display is the one whose Spaces include the window's observed Space, not
  `Spaces.currentSpaceId`, which follows the main screen and can lag a click across displays. So a fullscreen
  window shown on another display does not count, and neither does one whose Space membership was never
  observed (`Window.init` guesses the current Space). App-only, unknown, or an exact identity not yet
  represented read the active window's flag, or a fullscreen window of the app on the current Space.

## Not yet checked live

The two Remote Desktop cases above are pinned only by unit tests. With a Remote Desktop app and two displays,
run a Debug build with `--logs=debug` and keep the app's default exception (Ignore shortcuts: When fullscreen):
- Start a fullscreen session, swipe to another Space, swipe back. The log shows `disabled:true` and ⌘⇥ goes to
  the remote machine.
- With the session fullscreen on one display, click a windowed Remote Desktop window on the other. The log
  shows `disabled:false` and AltTab's switcher opens there.

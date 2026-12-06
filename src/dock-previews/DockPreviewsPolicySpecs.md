# DockPreviewsPolicy — Specs

Hovering an app's icon in the Dock shows the per-app window panel (`AppWindowsPanel`) beside it.
`DockPreviews` (main thread) drives it; the Dock tells it about hovers through an accessibility notification
on its icon list (`DockEvents`). `DockPreviewsPolicy` holds the timings, geometry and decisions as pure
functions, so they are testable without the Dock. The shell's behaviour is listed here too.

### Showing
- The Dock's "selected children changed" notification restarts a 0.2s wait. When it ends, the Dock is read
  once (off the main thread): the hovered item, its frame, the list's frame, and Mission Control's state.
- A panel shows only for a running app's item (subrole `AXApplicationDockItem`): never Trash, folders,
  separators or minimized-window tiles. Not while Mission Control or Show Desktop is active, nor while the
  switcher is open.
- The item maps to a tracked app by bundle path, so two copies of one app (Xcode and Xcode-beta) each show their
  own windows, then by bundle id (some apps run from a different path than the Dock's URL). With several
  processes of one path, the first wins, even when each has its own Dock icon: the Dock's accessibility item
  carries no process id, so nothing ties an icon to one of them. An app launched under 250ms ago is not tracked yet; the next hover
  finds it.
- The read is ignored when the pointer is no longer on the item (8pt slop), when the app is already shown
  (the Dock repeats its notification), or when the app is dismissed (below).
- A mouse-down during the wait (plus 0.3s, as the Dock can repeat its notification after a click), or a
  button held (a drag onto the Dock), dismisses the app instead of showing it.
- An app covered by an exception with "Hide in Dock previews" set to "Always" is treated like a non-app item: nothing shows, and
  the panel of the app shown before it closes through the usual leave check.
- An app with no window to list shows nothing, and hides the panel of the app shown before it without dismissing
  that app.

### Placement
- Accessibility frames are flipped against the primary screen. The Dock's edge comes from its list's shape:
  taller than wide is a side Dock, left or right by which half of the screen it is in. This holds while an
  auto-hidden Dock is hidden or sliding.
- The panel opens away from the Dock edge, 8pt from the icon, kept inside the visible frame of the screen
  with the pointer.

### Hiding
- While the panel is open, a 0.2s check of the pointer keeps it while the pointer is in the panel, on the
  shown icon, in the strip between them, or while a new hover is pending (at most 1s). Otherwise the panel
  hides after 0.25s unless one of those comes back.
- That check polls on purpose: the Dock icon and the strip belong to another process, so no tracking area sees
  the pointer there; it runs only while the panel is open or a dismissed icon is under the pointer; and the 1s
  pending limit must expire even when the pointer is still.
- Moving to another icon keeps the panel until the new one is ready, then it moves and refills in place.
- Any click in another app, a tile click, the app quitting, or the switcher opening hides it
  (`AppWindowsPanelSpecs.md`).
- Once hidden, the app it showed is dismissed: it won't show again until the pointer leaves its icon.
- With an auto-hidden Dock, moving into the panel lets the Dock hide; the panel stays until the pointer
  leaves it.

### Settings and lifecycle
- General → Dock previews: an on/off switch (on by default) and which Spaces' windows to list.
- The list is subscribed when the Dock is discovered (also after a Dock restart). While previews are on it is
  re-checked on every app activation, and on Dock launch, wake and screen change both at once and 3s later
  (the Dock may still be building its list), never on a repeating timer; a rebuilt list (display or
  Dock-setting changes, wake) is subscribed again. A Dock-setting change is picked up at the next activation,
  usually leaving System Settings.

## Checking

The shell is checked end to end by the Debug snapshot mode (`--benchmark snapshot <dir>`), which moves the
pointer over the Dock: reveal, hover an app, the panel's placement, moving to a neighbouring icon without the
panel disappearing, into the panel, then away.

# DockPreviewsRules — Specs

## Summary

Hovering an app's icon in the Dock shows the per-app window panel (`AppWindowsPanel`) beside it.
`DockPreviews` (main thread) drives it; the Dock tells it about hovers through an accessibility notification
on its icon list (`DockEvents`). `DockPreviewsRules` holds the timings, geometry and decisions as pure
functions, so they are testable without the Dock. The shell behaviour is listed here too.

## Behavior & edge cases

### Showing
- The Dock's "selected children changed" notification restarts a 0.2s wait. When it ends, the Dock is read
  once (off the main thread): the hovered item, its frame, the list's frame, and Mission Control's state.
- A panel shows only for a running app's item (subrole `AXApplicationDockItem`): never Trash, folders,
  separators or minimized-window tiles. Not while Mission Control or Show Desktop is active, nor while the
  switcher is open.
- The item maps to a tracked app by bundle id, then by bundle path (some apps run from a different path than
  the Dock's URL). With several instances of one app, the first wins. An app launched under 250ms ago is not
  tracked yet; the next hover finds it.
- The read is ignored when the pointer is no longer on the item (8pt slop), when the app is already shown
  (the Dock repeats its notification), or when the app is dismissed (below).
- A mouse-down during the wait (plus 0.3s, as the Dock can repeat its notification after a click), or a
  button held (a drag onto the Dock), dismisses the app instead of showing it.
- An app with no window to list shows nothing.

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
- Moving to another icon keeps the panel until the new one is ready, then it moves and refills in place.
- Any click outside the panel, a tile click, the app quitting, or the switcher opening hides it.
- Once hidden, the app it showed is dismissed: it won't show again until the pointer leaves its icon.
- With an auto-hidden Dock, moving into the panel lets the Dock hide; the panel stays until the pointer
  leaves it.

### Settings and lifecycle
- General → Dock previews: an on/off switch (on by default) and which Spaces' windows to list.
- The list is subscribed when the Dock is discovered (also after a Dock restart) and checked every 5s while
  previews are on; a rebuilt list (display or Dock-setting changes, wake) is subscribed again.

## Test scenarios

Mirrors `DockPreviewsRulesTests.swift` 1:1. The shell is checked end to end by the Debug snapshot mode
(`--benchmark snapshot <dir>`), which moves the pointer over the Dock: reveal, hover an app, the panel's
placement, moving to a neighbouring icon without the panel disappearing, into the panel, then away.

### A. Coordinates

- **testAccessibilityFrameIsFlippedAgainstThePrimaryScreen** — a top-left frame becomes bottom-left.

### B. Dock edge

- **testWideDockIsAtTheBottom** — a wider-than-tall list is a bottom Dock.
- **testTallDockOnTheLeftHalfIsLeft** — a tall list on the left half is a left Dock.
- **testTallDockOnTheRightHalfIsRight** — a tall list on the right half is a right Dock.
- **testHiddenSideDocksKeepTheirEdge** — a hidden side Dock, off screen, keeps its edge.

### C. Pointer on an icon

- **testPointerWithinTheSlopIsOnTheIcon** — up to 8pt outside the icon still counts.
- **testPointerBeyondTheSlopIsOff** — farther out does not.

### D. Keeping the panel open

- **testPointerInThePanelKeepsItOpen** — the pointer in the panel keeps it.
- **testPointerInTheGapBesideTheIconKeepsItOpen** — the gap between a left Dock's icon and the panel keeps it.
- **testGapStripsForBottomAndRightDocks** — the gap strip works for bottom and right Docks too.
- **testPointerElsewhereLetsItClose** — elsewhere, including another Dock icon, lets it close.
- **testPendingHoverKeepsItOpen** — a pending hover keeps it wherever the pointer is.

### E. Read outcome

- **testRunningAppUnderThePointerShows** — the plain case shows.
- **testNothingHoveredIsIgnored** — no hovered app is ignored.
- **testStaleReadIsIgnored** — a read the pointer has left is ignored.
- **testAlreadyShownAppIsIgnored** — the shown app is ignored, another app shows.
- **testDismissedAppIsIgnored** — the dismissed app is ignored, another app shows.
- **testRecentClickDismisses** — a mouse-down within the wait plus 0.3s dismisses.
- **testHeldButtonDismisses** — a held button dismisses.

### F. Dismissed app

- **testDismissedAppIsKeptWhileThePointerStaysOnItsIcon** — forgotten once the pointer is off its icon.

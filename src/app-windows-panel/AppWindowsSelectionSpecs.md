# AppWindowsSelection — Specs

## Summary

The per-app window panel lists one app's windows. `AppWindowsSelection.select` decides which of the tracked
windows appear and in what order, over value snapshots (`WindowState`, `ApplicationState`), so it is testable
without live windows. It reuses `WindowFilterResolver.shouldShow` with no per-shortcut filters, which brings
the switcher's handling of phantom windows, tabs and held tabs.

## Behavior & edge cases

- Only windows whose application pid matches are listed.
- Phantom windows and non-representative tabs are dropped (by `WindowFilterResolver`).
- By default, windows on every Space are listed, including minimized windows and a hidden app's windows.
- With the current-Space option, windows on no visible Space are dropped. "Visible" means every display's
  current Space. Minimized windows are kept, because macOS doesn't reliably report a minimized window's Space.
- Order: most recently focused first (`lastFocusOrder`), then creation order for ties. Minimized windows and a
  hidden app's windows go after the others, in the same order among themselves.
- An app with no window is represented by its windowless placeholder; the placeholder is dropped as soon as
  the app has a real window.

## Test scenarios

Mirrors `AppWindowsSelectionTests.swift` 1:1.

### A. Which app

- **testOnlyTheRequestedAppsWindows** — windows of other apps are left out.
- **testUnknownAppGivesNothing** — a pid with no windows gives an empty list.

### B. Filtering

- **testPhantomAndNonRepresentativeTabsAreDropped** — phantom windows and background tabs are left out.
- **testAllSpacesKeepsWindowsOnOtherSpaces** — by default, a window on another Space is listed.

### C. Current Space

- **testCurrentSpaceDropsWindowsOnOtherSpaces** — the current-Space option drops a window on another Space.
- **testCurrentSpaceKeepsMinimizedWindowsWithoutASpace** — a minimized window with no Space stays listed.
- **testCurrentSpaceCountsEveryDisplaysVisibleSpace** — with two displays, both displays' current Spaces count.

### D. Order

- **testMostRecentlyFocusedFirst** — windows are ordered by last focus.
- **testMinimizedWindowsGoLast** — minimized windows follow the others even when focused more recently.
- **testHiddenAppKeepsFocusOrder** — a hidden app's windows keep focus order among themselves.
- **testCreationOrderBreaksFocusTies** — equal focus order falls back to creation order.

### E. Windowless placeholder

- **testPlaceholderShownWhenTheAppHasNoWindow** — an app with no window shows its placeholder.
- **testPlaceholderDroppedWhenTheAppHasAWindow** — the placeholder is dropped when a real window exists.

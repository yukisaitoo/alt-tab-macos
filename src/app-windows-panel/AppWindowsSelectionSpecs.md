# AppWindowsSelection — Specs

The per-app window panel lists one app's windows. `AppWindowsSelection.select` decides which tracked windows
appear and in what order, over value snapshots (`WindowState`, `ApplicationState`). It reuses
`WindowFilterResolver.shouldShow` with the Controls filters left open, which brings the switcher's handling of
phantom windows, tabs and held tabs.

- Only windows whose application pid matches are listed; an unknown pid gives an empty list.
- Phantom windows and non-representative tabs are dropped.
- By default, windows on every Space are listed, including minimized windows and a hidden app's windows.
- With the current-Space option, windows on no visible Space are dropped. "Visible" means every display's
  current Space. Minimized windows are kept, because macOS doesn't reliably report a minimized window's Space.
- Order: most recently focused first (`lastFocusOrder`), then creation order for ties. Minimized windows and a
  hidden app's windows go after the others, in the same order among themselves.
- The windowless placeholder is never listed: an app with no window gets an empty list, and the panel shows
  nothing for it.

# AppWindowsPanel — Specs

## Summary

A floating panel that lists one app's windows as live thumbnails: a header with the app's icon, name, hide
and quit buttons, then one tile per window (title, then the thumbnail with close / minimize / fullscreen over
its top-left corner). Its trigger is Dock hover previews (`DockPreviewsRulesSpecs.md`). It shares the switcher's
look (`NativeLookSpecs.md`).

Which windows are listed and in what order: `AppWindowsSelectionSpecs.md`. Sizes and placement:
`AppWindowsPanelLayoutSpecs.md`.

## Behavior & edge cases

- **Focus.** The panel never activates AltTab and never becomes key, so the user's app keeps focus. Its
  tiles and buttons accept the first click.
- **Tiles.** A click on a tile focuses that window (`Window.focus`) and hides the panel. Close and minimize
  keep the panel open; it updates when the window events arrive. Minimized windows and a hidden app's
  windows are drawn dimmed. A window not captured yet shows the app's icon until its thumbnail arrives, with
  no shadow or hairline. Hovering a tile fills it softly; the window buttons are always shown, and show their
  symbols while hovered.
- **Nothing to list.** An app with no window to list shows no panel, and the panel hides once its list
  becomes empty.
- **Header.** Hide toggles the app's hidden state; quit is shown only for apps that can be quit. Both are
  gray; quit turns red while hovered.
- **Fading.** The panel fades in when it comes on screen, not when it moves from one Dock icon to the next.
  It fades out when "Fade out animation" is on; meanwhile it ignores the mouse, and its images are released
  once it is gone. A show during a fade-out brings it back.
- **Thumbnails.** On show, cached thumbnails are drawn at once, then the listed windows are captured. Every
  new thumbnail of the panel's app repaints it (`Window.thumbnail` `didSet`). Captures are sized for the
  larger of the switcher's thumbnails and the panel's box, so panel thumbnails stay sharp.
- **Refresh.** Window-list changes (`App.refreshOpenUiAfterExternalEvent`) and window events the switcher
  skips while closed, when they name a listed window or name none, repaint the panel through one
  coalescer. The panel resizes and moves only when its frame changes. It hides once its app is gone.
- **Background capture off.** While the panel is open, captures still run for the panel's app only.
- **Dismissal.** Hiding when the pointer leaves belongs to the trigger (`DockPreviews`), which the panel tells
  whenever it hides. Any click outside AltTab hides it. Summoning the switcher hides it first: while a switcher session is
  open, `CursorEvents` swallows every click outside `TilesPanel`. Screen, system appearance and
  appearance-preference changes hide it.
- **Not a switcher window.** The panel's untitled, floating, `.unknown`-subrole window is never admitted
  as a window in the switcher.

## Test scenarios

The shell is AppKit and window events, so it has no unit tests; its pure parts do
(`AppWindowsSelectionTests.swift`, `AppWindowsPanelLayoutTests.swift`). The Debug snapshot mode
(`--benchmark snapshot <dir>`) shows the panel for the app with the most listed windows, in both Space
scopes, saves a picture of each, and logs an error if the panel stays visible once the switcher opens or
is listed as a switcher window.

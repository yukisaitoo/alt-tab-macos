# AppWindowsPanel — Specs

A floating panel that lists one app's windows as live thumbnails, one tile per window, laid out like a switcher
tile: a row with close / minimize / fullscreen, the app icon and the window's title, then the thumbnail. There is
no header. Its trigger is Dock hover previews (`DockPreviewsRulesSpecs.md`). It shares the switcher's
look (`NativeLookSpecs.md`).

Which windows are listed and in what order: `AppWindowsSelectionSpecs.md`. Sizes and placement:
`AppWindowsPanelLayoutSpecs.md`.

- **Focus.** The panel never activates AltTab and never becomes key, so the user's app keeps focus. Its
  tiles and buttons accept the first click.
- **Tiles.** A click on a tile focuses that window (`Window.focus`) and hides the panel. Close and minimize
  keep the panel open; it updates when the window events arrive. Minimized windows and a hidden app's
  windows are drawn dimmed. A window not captured yet shows the app's icon until its thumbnail arrives, with
  no shadow or hairline. Hovering a tile fills it softly. A tile shows the window buttons its window supports
  (no minimize or fullscreen for a tab, none while the window has no accessibility element yet), with their
  symbols while hovered.
- **Nothing to list.** An app with no window to list shows no panel, and the panel hides once its list
  becomes empty.
- **Too many windows.** The panel stops at the screen's height (see `AppWindowsPanelLayoutSpecs.md`). The
  windows that don't fit are the last in the panel's order, so the least recently used, minimized ones and a
  hidden app's first; a "+N more" label takes the last slot. The label can't be clicked: no action fits, and
  opening the switcher is what hides the panel. The panel asks for captures of the windows it shows: on show,
  and for a window that moves into a slot later (when one before it is closed or minimized). Closing a window
  that isn't shown still updates the count.
- **Buttons.** Close, minimize and fullscreen only.
- **Fading.** The panel fades in when it comes on screen, not when it moves from one Dock icon to the next.
  It hides at once, and releases its images then.
- **Thumbnails.** Coming on screen, the panel is ordered front at alpha 0 (so the hover tracking sees it at
  once) and fades in when the captures of the windows it shows have landed, at most 100ms; a window that
  changed since its last capture would otherwise open stale and jump. Hovering another app's icon during the
  wait restarts it for that app's windows. Once the panel is up, every new thumbnail of its app repaints it
  (`Window.thumbnail` `didSet`). Captures are sized for the larger of the switcher's thumbnails and the panel's
  box, so panel thumbnails stay sharp.
- **Refresh.** Window-list changes (`App.refreshOpenUiAfterExternalEvent`) and window events the switcher
  skips while closed, when they name a listed window or name none, repaint the panel through one
  coalescer. The panel resizes and moves only when its frame changes. It hides once its app is gone.
- **Background capture off.** While the panel is open, captures still run for the panel's app only.
- **Dismissal.** Hiding when the pointer leaves belongs to the trigger (`DockPreviews`), which the panel tells
  whenever it hides. Any click outside AltTab hides it. Summoning the switcher hides it first, and it doesn't show
  while a switcher session is open. Screen, system appearance and appearance-preference changes hide it.
- **Not a switcher window.** The panel's untitled, floating, `.unknown`-subrole window is never admitted
  as a window in the switcher.

## Checking

The shell is AppKit and window events, so it has no unit tests; its pure parts do
(`AppWindowsSelectionTests.swift`, `AppWindowsPanelLayoutTests.swift`). The Debug snapshot mode
(`--benchmark snapshot <dir>`) shows the panel for the app with the most listed windows, in both Space
scopes, then squeezed into a one-row room (`app-windows-panel-overflow`: an app whose windows don't fit in one
row shows "+N more"), saves a picture of each, and logs an error if the squeezed panel is taller than its room,
if the panel stays visible once the switcher opens, or if it is listed as a switcher window.

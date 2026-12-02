# Fork handoff

This is a personal fork of [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos), forked at `950c1a4e` (upstream v11.10.2). This note carries every decision, finding and piece of work-in-progress so a new session can continue without the earlier conversations. Read it all before starting.

## Read this first: where things stand

**Commits.** On top of upstream, oldest first:
- `8cd57620` identity, updates off, security fixes
- `981acf9f` the removal work (about 830 files, roughly 108k lines deleted)
- `68a5e5d7` Settings search removed, Debug snapshot mode added
- `39016c3e` About's Usage section and the summon counter removed
- `72b083fb` the per-app window panel (step 1 below)
- `484032b4` polish: Troubleshooting moved into Settings, About sized to its content, unused illustrations, shortcut slots and settings entries removed, stale comments and upstream-only `AGENTS.md` rules removed
- `8ffeab49` the menubar trimmed to Settings / About / Quit, settings export/import removed, every "…" removed from labels, a red Reset button with a proper confirmation dialog, a red Quit button in Settings, the permissions window's Quit button and the panel's Debug menu items removed
- `05213f95` Reset moved into Troubleshooting ("All settings: Reset"), the menubar icon only opens its menu, ⌘Q off the menubar menu, `ai/snapshot.sh`
- `c6e634f7` Release signed with the local certificate and installed to `/Applications` (`ai/install.sh`), Debug builds kept off the login item, four low-severity security fixes
- `25492ac5` step 2, the Dock hover previews
- `25cfab29` library validation back on, the unused strings file and `scripts/l10n/` removed
- `9c1def54` one shortcut only (Cmd+Tab): Option+Tab, the Controls shortcut list and recycled editor, the per-shortcut appearance overrides and the shortcut index removed (about 1,870 lines deleted)

Nothing was uncommitted at the time of writing (2026-11-30); check `git status` and `git log -1` first. The installed copy in `/Applications` is built from `9c1def54`, and the owner confirmed Cmd+Tab opens AltTab's switcher.

**Verified (for everything above):** `ai/build.sh` succeeds; `ai/test.sh` passes (1,165 tests); the Release configuration compiles (`CODE_SIGNING_ALLOWED=NO`). An Opus review of the removal commit found no broken wiring. The snapshot mode (see "Working in this codebase") covers the switcher for both shortcuts, every Settings section, sheet and shortcut-editor tab, the per-app window panel in both Space scopes, the windows the two Troubleshooting buttons open (pressed like a click), the Reset confirmation (cancelled), and About. All render correctly; the panel hides when the switcher opens and is never listed as a switcher window. Step 2 (2026-11-30): 1,185 tests pass, Release compiles, and the snapshot run's Dock check passed on the owner's left, auto-hidden Dock with no errors (Firefox hovered, preview placed beside the icon, switched to Terminal without vanishing, stayed with the pointer inside, closed after it left; the Dock also cleared its hovered item). The `snapshot:` layout lines matched the baseline; the Settings scroll document is taller (1965pt) because of the Dock previews box. One shortcut (`9c1def54`): 1,166 tests pass, Release compiles, and a before/after snapshot comparison showed only the expected differences (the editor-tab steps gone, the Settings document 2126pt tall); the Dock check passed again; the pictures show Controls as three tables and Appearance with no override icons.

**Not verified (saved for one owner check at the very end):** the real keys, clicking a switcher tile, the switcher's hover buttons, how it feels, left- and right-click on the menubar icon both open the menu, the step 1 manual list below (panel clicks and buttons), and the native-look pass's own items (the always-shown window buttons on switcher and panel tiles, their hover symbols, quit turning red, the panel fading), the step 2 list (sweeping quickly along the Dock shows no stale preview and no flicker; hovering then clicking an icon doesn't bring the preview back; moving from an icon into the preview while the auto-hidden Dock hides; an app with windows on several Spaces under each "Windows from" choice; a hidden app; Mission Control open). **The owner prefers not to test until the end;** verify by reading the code, unit tests and the snapshot mode instead. On the owner's Mac every open app had one window at the time, so the panel's multi-window ordering was only checked by unit tests.

**Where we are:** the core features are done. Step 2 (Dock hover previews) is built, step 3 (the two-level Cmd+Tab) was dropped (see "3. Two-level Cmd+Tab: dropped"), and the fork has a single switcher shortcut, Cmd+Tab. The native-look pass is under way (see "Native-look pass" below): the plan is approved and Part 0 is done.

**Next steps:**
1. **The native-look pass**, Parts 1 to 3 (see "Native-look pass" below).
2. **Refresh `src/coverage.md`** with the `coverage-explore` skill (stale after the removals; no visible change).
3. **Polish requests** whenever the owner has them.
4. At the very end, one owner check: the "Not verified" list above (do it after the native-look pass, so it covers the final look).

**Snapshot comparisons:** to compare before and after a change without stopping the owner twice, build the unchanged tree, copy `DerivedData/Build/Products/Debug/AltTab.app` to the scratch directory (it is self-contained), make the change, then run both snapshots back to back with one quit of the installed copy: `open -n --stdout <dir>.log --stderr <dir>.log -a <copied app> --args --logs=debug --benchmark snapshot <dir>` for the old one, `bash ai/snapshot.sh <dir>` for the new. Diff the sorted `snapshot:` lines. Always ask before quitting the installed copy, and relaunch it after (`open /Applications/AltTab.app`).

## Native-look pass (in progress)

The owner finds AltTab's UI "a little dated" and wants it to feel like a built-in macOS feature. Planned 2026-11-30 (three Opus investigators compared each surface with its macOS counterpart; an Opus review checked the plan against the code); the owner approved it. **The full plan, with file and symbol pointers and the review's corrections, is at `~/.claude/plans/read-docs-fork-handoff-md-in-f-jaunty-twilight-of-02cb4919-1cd3-42ec-8739-357d15eba38c.md`. Read it before continuing.** One commit per part; each part ends with build, tests, the Release compile check, a snapshot run compared with the previous part's build, and an Opus review of the diff.

- **Part 0, done (`3f633977`, installed):** the snapshot mode also saves `<name>-screen.png`, the real screen around each window (glass, shadows, Dark mode), and runs the switcher and panel once more in light mode (`-light`). Its first pictures exposed a real bug, confirmed by the owner: **the switcher showed no window titles** on macOS 27.2. The title fields were never drawn on screen; marking them `needsDisplay` after the panel was ordered front didn't help, drawing them directly did. Fix: `TilesView.redisplayTitles(force:)`, called from `TilesPanel.show()` (every title) and after `updateContents` while the panel is visible (only titles that need it). Checked in dark and light `-screen` pictures; a title changing while the switcher is open is covered by code reading only. Suggested message: "Fix missing window titles in the switcher, and make snapshot mode capture the real screen".
- **Part 1, done (`3c64b668`):** built as planned; the shared values live in `src/kit/NativeLook.swift` (+ `NativeLookSpecs.md`). The switcher draws each tile's window buttons at rest from cached images (`TrafficLightButton.restingImage`, drawn flipped and in sRGB) and lays the live hover buttons over them via `TileOverView.buttonOrigins`; a windowless app's tile offers quit on hover only. Thumbnail shadows take their direction from `CALayer.contentsAreFlipped()` (checked in zoomed `-screen` crops: both fall downward). An Opus review found and the session fixed: panel buttons never got hover (a tooltip already owns a tracking area, so `trackingAreas.isEmpty` was never true), the resting quit glyph upside down, hover stuck on reused panel tiles, shadows showing through dimmed thumbnails. 1,166 tests pass, Release compiles; snapshot warnings match Part 0 minus the Customize sheet, Settings document 2081pt tall. Not checked on screen: the panel's hover states (symbols, red quit), the fade, light-mode Settings. Suggested message: "Give the switcher and Dock previews a native macOS look". Original scope: soft neutral selection fill without the blue ring, concentric continuous corners, soft thumbnail shadows, the app icon moved **below** the thumbnail with the title kept **above**, a smaller windowless-app icon without the gray pill, status icons replaced by dimming, flat native window buttons **always shown** (not only on hover) on both surfaces, quit gray and red on hover, a tighter panel header, a panel fade. Removes the Theme option (follow the system), the "Customize more" sheet (its "Show titles" choice moves into Appearance), `hideColoredCircles`, `titleTruncation`, the status-icon preferences.
- **Part 2, done (uncommitted at the time of writing, installed 2026-12-01):** `SettingsWindow` shows one page per section (the scroll view's document is swapped; the scroll-spy and the #5792 RTL inset are gone), the section name is the window title in a unified toolbar (delegate: only `.sidebarTrackingSeparator`), automatic scroll insets (a page opens at minus the clip view's top inset), `contentWidth` 600, a compact sidebar header (32pt icon, name and version in one two-line label), sidebar icons drawn as white SF Symbols on coloured rounded squares, `NSSwitch` (`controlSize .mini`) instead of the custom `Switch` (its state setter used to send the action; every code path that flips a switch already saves the value itself), descriptions in `secondaryLabelColor`, the shortcut recorder drawing a rounded field in its alignment rect (`focusRingType = .none`; the accent stroke marks recording), sheets with an `NSBox` separator and a default Done button. **Exceptions list: the compact version** (220pt list, 38pt rows, 24pt icons, no "›") instead of the planned `NSTableView` rewrite, which stays an option. Opus review: nothing serious; its fixes applied (recorder ring, separator height, stale comments, `autorecalculatesKeyViewLoop`); its "window 1pt too narrow" premise was wrong (the thin divider takes no width, measured). 1,166 tests pass, Release compiles. Suggested message: "Make Settings look like System Settings". Original scope: one page per section with the title in the toolbar (no scroll-spy), a narrower window, coloured sidebar icons, `NSSwitch`, native-looking shortcut fields, an `NSTableView` Exceptions list, native sheet buttons.
- **Part 3:** the standard About panel (credits plus the "Based on AltTab" link), all illustrations removed (the owner confirmed: the "Customize more" previews and the two permission pictures; the app icon stays), native permission-window badges, the menubar's purple callout replaced by standard menu items, system colours in Debug Logs.
- **Owner decisions (2026-11-30):** icon below and title above; Size (Small/Medium/Large) stays; window buttons always shown and restyled; Theme, Customize more (keeping Show titles), illustrations and the custom About window removed.
- **Baselines:** compare each part with the previous part's Debug build (copy `DerivedData/Build/Products/Debug/AltTab.app` to a name ending in `.app`, or `open -a` refuses it). The session scratch directory may be gone in a new session; rebuild the previous commit then.

## About the owner and how to work with them

- They want **less code**: anything not needed for the goal can go. They don't mind breaking merges with upstream (see Git below).
- They asked several times for things "in plain language". Explain decisions without jargon, say why something matters, and keep questions concrete.
- They want to avoid "bad blood" with upstream's author. Upstream's paid (Pro) code was deleted, not unlocked, and is never ported. **Reimplementing a paid feature is allowed only with the fork's own code, sparingly, and only after the owner explicitly approves that feature** (2026-11-30). Before building anything resembling an upstream Pro feature (`git show upstream/master:src/pro/ProFeature.swift`), name the overlap and ask. Upstream sold extra shortcuts; the fork now has one, so that overlap is gone.
- Their global instructions (in `~/.claude/CLAUDE.md`): use an Opus subagent for investigation that needs judgment; in plan mode, don't restate the plan in chat, don't call ExitPlanMode, and ask clarifying questions in chat rather than with AskUserQuestion.
- **Testing:** they don't want to test until the very end. Prove changes with the build, unit tests, the snapshot mode (look at the pictures) and code reading. Say before each snapshot run that windows will pop up for about 30 seconds.
- **Installing:** when a fix or chunk of work is finished and verified with nothing left to do, quit the installed copy, run `bash ai/install.sh` and reopen it, without asking (2026-12-01). They test with the installed copy. Snapshot runs still need their go-ahead.
- **Commits:** they commit themselves. Propose **one short, plain, one-line message** when a chunk is done. Before proposing, check `git log -1` and `git status`: they sometimes commit with an earlier suggested message, and then only the later work is left.
- **When they leave choices to your judgement**, decide and say briefly why; don't re-ask. Off-limits even then: **don't rename the app and don't change its icon.**
- **UI taste learned so far:** no "…" on any button or menu label; destructive actions are red (filled red button for Reset, red text for Quit) and confirm first; a minimal menubar menu (Settings, About, Quit; Settings has no keyboard shortcut); they don't use settings export/import. One switcher shortcut, Cmd+Tab, overriding the system one (they prefer the "which window" thumbnail switcher and dislike "one stop per app").

## Goal

Add two things to AltTab, reusing its window tracking, thumbnails and window actions:

1. **Dock hover previews.** Hovering an app's Dock icon shows a panel with that app's windows as thumbnails. Built.
2. ~~**A DockDoor-style Cmd+Tab.**~~ Dropped on 2026-11-30 (see step 3). Cmd+Tab is the existing thumbnail switcher.

The visual reference is [DockDoor](https://github.com/ejbills/DockDoor), checked out at `../DockDoor` (same GPL-3.0 licence, so its approach and code can be borrowed with its copyright notices kept).

## Decisions already made

- **Base:** AltTab, for its tracking and switching reliability. DockDoor's SwiftUI views are not ported: they read 93 preference keys directly and are tied to DockDoor's own window model and Dock observer.
- **UI framework:** AppKit everywhere, including the new panel (`AGENTS.md` forbids SwiftUI).
- **Out of scope:** live video previews (snapshots are fine), Dock widgets, window snapping, trackpad and scroll gestures, drag interactions on previews, Dock indicator and Dock locking, AppleScript and the command-line interface.
- **Shortcuts:** exactly one, Cmd+Tab (`holdShortcut` ⌘ + `nextWindowShortcut` ⇥; the key names keep upstream's index-0 spelling). Option+Tab was removed on 2026-11-30, with the shortcut index everywhere (`SwitcherSession.shortcutIndex`, `ATShortcut.index`, per-shortcut preference arrays), the Settings list and recycled editor, and the per-shortcut Size / Theme / "After keys are released" overrides. `Preferences.indexToName` / `nameToIndex` survive only for the recorder conflict checker. AltTab switches the system ⌘⇥ / ⌘⇧⇥ off itself while it runs (`ControlsTab.toggleNativeCommandTabIfNeeded` → `NativeHotkeyResolver`) and back on at quit (`App.applicationWillTerminate`) and on SIGTERM/SIGINT/SIGHUP/SIGTRAP and uncaught exceptions (`emergencyExit` in `src/main.swift`). Only a SIGKILL leaves it off, until AltTab runs and quits normally again. Nothing needs unbinding in System Settings (macOS doesn't list ⌘⇥ there anyway).
- **No trackpad gesture.** The owner likes Mission Control and keeps every swipe for it. Overriding Mission Control's window area was investigated and isn't possible (it is drawn by the Dock process and takes all input while open).
- **Git:** work on `master`; pushing to `origin` (`github.com/yukisaitoo/alt-tab-macos`) is allowed. `upstream` is fetch-only (push URL `DISABLED`). **The fork no longer merges upstream**: too much was removed. To pick up an upstream fix, `git fetch upstream`, read the commit with `git show <sha>`, and write an equivalent change here. Nothing is ever proposed upstream.

## Build order

Build the shared panel first; both features depend on it.

### 1. Per-app window panel (shared): built

Built in `src/app-windows-panel/` as planned below, with these differences found while checking the code:
- `Window.thumbnail` is set *before* `capturedArea` at all three assignment sites, so its `didSet` only requests a coalesced repaint, which reads everything later.
- Two reducer refreshes (un-minimize, Spaces sync) name no windows, so `AppWindowsPanel.wantsRefresh(for: [])` returns true while the panel is visible.
- Capture size: `capturePixelSize` runs off the main thread, so instead of feeding it a live value, `TilesPanel.updateMaxPossibleThumbnailSize` takes the larger of the switcher's thumbnail size and the panel's 280×180pt box.
- `TrafficLightButton` got `acceptsFirstMouse → true`, an `application_` target for `.hide` / `.quit`, and a `.hide` type. Tiles drive the buttons' hover state.
- Hook 7 (own-window exclusion) was not needed: admission already rejects the panel (the snapshot run checks it).
- The panel's API is static (`AppWindowsPanel.show/hide/refreshIfVisible/thumbnailDidChange/wantsRefresh/visiblePid`); `shared` is created on first show.
- The Debug menubar items that opened it were removed at the owner's request; the snapshot mode is the only way to open it until the Dock trigger exists.

The original plan, for reference:

**What it is.** `AppWindowsPanel.shared.show(app, anchor:)` shows a non-activating floating panel listing one app's windows with live thumbnails. Clicking a tile focuses that window. Buttons close, minimize, fullscreen, hide or quit. The panel follows window-list changes while open. Until step 2 adds the Dock trigger, a Debug-only menubar item opens it (the owner agreed).

**Decisions for this step, and why:**
- **A dedicated tile view, not `TileView`.** `TileView` and `TileOverView` read `SwitcherSession`, `TilesView` statics, `TilesPanel.shared` and `Appearance` statics in dozens of places. They are index-aligned with `Windows.list` (`TilesView.recycledViews[i]` is `Windows.list[i]`) and route hover and clicks through the `CursorEvents` tap into `App.focusSelectedWindow`, which does nothing without a switcher session. A one-app tile in DockDoor's style (title and buttons over the thumbnail) is about 150 lines. The owner agreed. Reuse only the leaf pieces: `LightImageLayer`, `TrafficLightButton` (`src/kit/`), `TileGridLayout` (pure, tested), `makeEffectView(for:)` / `requiredEffectViewKind()` (`TilesPanelBackgroundView.swift`), `applyFloatingPanelChrome()` (`HelperExtensions.swift`).
- **Direct calls, not NotificationCenter.** The codebase wires calls directly.
- **The panel and the switcher are never shown together.** Summoning the switcher hides the panel. Reason: while a switcher session is open, the `CursorEvents` event tap swallows every click outside `TilesPanel` and a click outside closes the switcher, so panel clicks would never arrive. Making both coexist was planned for step 3, which was dropped; nothing needs it now.
- **Which windows:** by default all of the app's windows across all Spaces, including minimized and hidden ones (dimmed, at the end), ordered by `lastFocusOrder`. The owner also wants an option to show **only the current Space's windows**, where minimized windows still show because macOS doesn't reliably say which Space they belong to. "Current Space" means any Space currently shown on a display (the same as the switcher's "Visible Spaces").

**New folder `src/app-windows-panel/`** (add files to the Xcode project with `scripts/xcodeproj/pbx_add.py`; see "Working in this codebase"):

| File | Role |
|---|---|
| `AppWindowsPanel.swift` | `NSPanel` subclass with a static `shared`. API: `show(_ app: Application, anchor: AppWindowsPanelAnchor)`, `hide()`, `isVisible`, `pid`, `refreshIfVisible()` (coalesced through its own `RepaintCoalescer`, `src/util/CoalescedWork.swift`), `thumbnailDidChange(_ window:)`, `wantsRefresh(for wids:)`. Configure: `.nonactivatingPanel`, `canBecomeKey`/`canBecomeMain` return false, `applyFloatingPanelChrome()`, level `.statusBar` (above the Dock, below `TilesPanel`'s `.popUpMenu`), show with `orderFrontRegardless`, never `makeKey`. On show, draw the cached `Window.thumbnail` at once, then call `WindowThumbnails.refreshAsync(appWindows, .refreshUiAfterExternalEvent, force: true)`. |
| `AppWindowsView.swift` | Content: effect-view background, a header (app icon, app name, hide and quit buttons), then the tiles placed with `TileGridLayout.compute`. Keeps its own small tile array. A tracking area (`.activeAlways`, `.mouseEnteredAndExited`) for dismissal. |
| `AppWindowTile.swift` | `NSView` with `acceptsFirstMouse → true`, a `LightImageLayer` thumbnail, a title label, and `TrafficLightButton`s (close, minimize, fullscreen) shown on hover through its own tracking area. Minimized or hidden windows drawn dimmed. A windowless app gets one tile showing `Application.icon`. `mouseUp` calls `window.focus()` then hides the panel. |
| `AppWindowsPanelLayout.swift` + `Specs.md` + `Tests.swift` | Pure Foundation. `thumbnailSize(windowSize, maxBox, minWidth)` (aspect fit) and `panelOrigin(panelSize, anchor, visibleFrame)` for `.centered(screenFrame)` now and `.dockItem(rect, edge, gap)` for step 2 (DockDoor's `calculateWindowPosition`: center on the item, offset from the Dock edge, clamp to the screen). Add `.above(rect)` in step 3. |
| `AppWindowsSelection.swift` + `Specs.md` + `Tests.swift` | Pure, over value snapshots (`WindowState`, `ApplicationState`). Picks the app's windows by pid, orders by `lastFocusOrder`, minimized and hidden at the end, windowless placeholder fallback. Takes `scope: .allSpaces / .currentSpace` and runs each window through `WindowFilterResolver.shouldShow` (`src/switcher/state/WindowFilterResolver.swift`) with `onlyVisibleSpaces: scope == .currentSpace`, `visibleSpaceIds: Spaces.visibleSpaces`, no exceptions, `isOnPreferredScreen: true`, which reuses the switcher's handling of phantom windows, tabs and Space-less held tabs. Minimized windows bypass the Space check. Don't use `Window.shouldShowTheUser` or `Windows.shouldDisplay`: those are switcher state computed with per-shortcut filters. |
| `AppWindowsPanelSpecs.md` | Behaviour specs for the shell (refresh, capture gating, dismissal, hiding when the switcher opens). |

Sizes are constants for now (thumbnail box about 280×180pt, 12pt title, DockDoor-like padding), not taken from `Appearance`, whose statics belong to the switcher and are rewritten on every summon. Theme follows the system appearance.

**Hooks in existing code** (one or two lines each; found by symbol, since line numbers move):
1. **Thumbnails:** in `Window.thumbnail`'s `didSet` (`src/switcher/state/Window.swift`), call `AppWindowsPanel.thumbnailDidChange(self)`, which returns at once unless the panel is visible and the window is the panel's pid. Hooking `didSet` rather than `Window.refreshThumbnail` also catches the reducer's `.copyThumbnail` effect (`TrackedWindowStateBridge`) and surface continuity in `Windows`. Today `refreshThumbnail` only pushes images into `TilesView.recycledViews`, and only while a session is open.
2. **Window-list changes:** in `App.refreshOpenUiAfterExternalEvent`, call `AppWindowsPanel.refreshIfVisible()` before the switcher's `isActive` guard. Every list change passes through there (window removal, app hide/unhide, termination, windowless placeholders, screen changes).
3. **Reducer events dropped while the switcher is closed:** in `TrackedWindowStateBridge`'s `.refreshUi(wids, onlyWhileSwitcherOpen)` case, extend the condition `!onlyWhileSwitcherOpen || SwitcherSession.isActive` with `|| AppWindowsPanel.wantsRefresh(for: wids)`. Most `WindowEventReducer` refresh effects (resize, title change, minimize/restore, Space change) are `onlyWhileSwitcherOpen: true`; without this the panel never hears about them.
4. **Capture gating:** `WindowThumbnails.refreshAsync` returns early unless `Preferences.captureWindowsInBackground || SwitcherSession.isActive || force` (background capture is on by default). Add the panel to that condition, and when it passes only because of the panel, keep only the panel's pid in `eligibleWindows` so the panel never triggers captures of every window. Captures are throttled per window (`Applications.screenshotThrottler`, 200ms) and limited in flight (`ActiveWindowCaptures`).
5. **Capture size:** `WindowThumbnails.capturePixelSize(size, scaleFactor)` caps captures at `TilesPanel.maxPossibleThumbnailSize` (macOS 26+, ScreenCaptureKit path; older macOS captures full size). Take the larger of that and the panel's thumbnail box × the screen's backing scale, or panel thumbnails look soft.
6. **Lifecycle:** call `AppWindowsPanel.shared.hide()` in `App.showUiOrCycleSelection` (before the session is created) and in `App.resetPreferencesDependentComponents` (preference, screen, theme changes).
7. **Own-window exclusion:** add the panel's window id next to `TilesPanel.windowIdSnapshot` in the discovery guards in `Applications.swift` (two places) and in `WindowServerEvents.missionControlSurfaceChanged`.
8. **Hide button:** add `.hide` to `TrafficLightButtonType` (`src/kit/TrafficLightButton.swift`), dispatching to `application.hideOrShow()`, with a colour and symbol in `colors()`/`drawSymbol()`. `TrafficLightButton` is an `NSButton` with target/action, so it works in a normal (tap-free) panel. Its `window_` targets a window; the header's app-level buttons need an `application` property or a representative window.
9. **Space preference:** add one key, e.g. `appWindowsPanelSpaces` (all / current Space), to `Preferences.defaultValues` and a getter. Its Settings control comes with step 2 (a "Dock previews" section); until then a Debug menu toggle.
10. **Debug trigger:** in `Menubar.swift`, under `#if DEBUG`, add "Show App Windows Panel": read `NSWorkspace.shared.frontmostApplication` (it stays the previous app because AltTab is `LSUIElement`), find its `Application`, and call `show(app, anchor: .centered(screen with the mouse))` after the menu closes.

**Dismissal for step 1** (step 2 adds "the mouse left both the panel and the Dock icon"):
- The mouse leaves the panel after having entered it: hide after about 250ms unless it returns.
- A click anywhere outside: hide (an `NSEvent` global monitor for mouse-down, installed on show, removed on hide).
- A tile click focuses and hides. Close and minimize keep the panel open; it refreshes via hook 2.
- The list becomes empty and the app is gone: hide.

**Useful facts from the investigation:**
- `Window.focus(_:)` fronts other apps' windows without activating AltTab. `WindowAttentionEvents` ignores AltTab's own pid, so the panel never counts as user attention.
- A non-activating panel that can't become key still receives mouse events. Use `acceptsFirstMouse` and `.activeAlways` tracking areas. "Clicks not registering in a non-activating panel after macOS updates" is a known DockDoor bug class, so test clicks on macOS 27.
- AX/Quartz coordinates are top-left; flip to Cocoa with `NSScreen.screens.first!.frame.maxY - rect.maxY`.
- `Window.thumbnail` is `CALayerContents?` (a `CGImage` or `CVPixelBuffer`); `Window.thumbnailArea` is the area it shows. Windowless placeholders have no window id and are never captured.
- App icons: `Application.icon` is filled asynchronously and nobody is told; re-read it on each refresh.
- `Windows.removeWindows` releases images from switcher tiles; the panel should release images of removed windows on refresh too.
- Dock badges are only read during a switcher session (`Applications.refreshBadgesAsync`).

**Verification for step 1:** `ai/build.sh` and `ai/test.sh` pass (with the new layout and selection tests). Then manually, once a trigger exists (the Dock trigger in step 2):
- an app with windows on several Spaces, one minimized and one fullscreen (all shown, last-focused order, minimized dimmed at the end)
- the current-Space option (other Spaces' windows disappear, minimized stay; with two displays, both displays' current Spaces count)
- a windowless app (icon tile) and a hidden app (dimmed tiles)
- a click focuses the window, AltTab doesn't activate, the panel hides
- close and minimize from the panel update it without reopening
- resizing a window while the panel is open updates its thumbnail
- with "Capture windows in the background" off, the panel's app still refreshes and no other app is captured
- summoning the switcher hides the panel, and the switcher itself is unchanged

### 2. Dock hover trigger: built

Built in `src/dock-previews/` (`DockPreviews.swift`, the main-thread controller; `DockPreviewsRules.swift` + `Specs.md` + `Tests.swift`, the pure timings, geometry and decisions; the Specs file also holds the shell behaviour). The owner's Mac has the Dock on the **left** with **auto-hide on** (`autohide-delay` 0), magnification off, one display.
- **Trigger:** `DockEvents` (the existing Dock observer, on `missionControlThread`) also subscribes the Dock's `AXList` to `kAXSelectedChildrenChangedNotification` (`subscribeHover`, off main through `AXCallScheduler`; the list is kept in `DockEvents.list`). Its callback only signals main. A 5s health check (`checkHoverSubscription`) subscribes again when the Dock rebuilds its list. `DockEvents.observe` calls `DockPreviews.dockLaunched()`, also after a Dock restart.
- **Showing:** every notification restarts a 0.2s wait; then one off-main read (selected item, its frame, the list's frame, `MissionControl.state()`, the bundle id from the item's URL). Apps match by bundle id, then by path. `DockPreviewsRules.outcome` ignores stale reads (pointer off the icon), the shown app (duplicate notifications) and the dismissed app, and turns a recent mouse-down or a held button into "dismissed". The Dock's edge comes from the list's shape, not a private API.
- **Hiding:** a 0.2s pointer-only check keeps the panel while the pointer is in it, on the icon, in the strip between, or while a new hover is pending; otherwise it hides after 0.25s. Once hidden, the app is "dismissed" until the pointer leaves its icon (no reappearing after a click). The panel's own mouse-leave timer was removed; `AppWindowsPanel.dismiss` calls `DockPreviews.panelDidHide()`.
- **Empty means nothing:** the panel no longer shows a windowless app's icon tile; an app with nothing to list gets no panel. (The owner had also decided step 3 would show nothing above a windowless app, before step 3 was dropped.)
- **Settings:** General → "Dock previews": "Show previews when hovering Dock icons" (`dockPreviews`, on by default) and "Windows from" (`appWindowsPanelSpaces`).
- **Owner decisions:** 0.2s delay like DockDoor; no preview for apps without windows; on by default; the snapshot check never clicks (too intrusive).
- **Dropped:** keeping an auto-hidden Dock revealed while the panel is open (DockDoor's `keepDockRevealed`). The owner doesn't mind the Dock sliding away (2026-11-30).
- **Follow-ups not done:** picking the right instance when one app runs as two separate processes, each with its own Dock icon (DockDoor's `findDockItemInstanceIndex`; today the first instance wins; a tab dragged into its own window is the same process and is fine); `DockEvents.observe` overwrites its statics on a Dock restart without removing the old run-loop source (pre-existing).

The notes used to plan it:

`src/events/DockEvents.swift` only watched the Dock for Mission Control then. `Applications.refreshBadgesAsync` already walks the Dock's accessibility list (Dock pid → `AXList` → `AXApplicationDockItem`), a starting point for identifying Dock items; read their `AXPosition`/`AXSize` for the anchor.

DockDoor's approach, to re-implement rather than copy wholesale (its observer is entangled with unrelated features):
- `setupSelectedDockItemObserver` in `../DockDoor/DockDoor/Utilities/DockObserver.swift`: an `AXObserver` on the Dock process, subscribed to `kAXSelectedChildrenChangedNotification` on the Dock's `AXList`. Hover comes from accessibility notifications, not a mouse event tap.
- `showPreviewForHoveredDockApp` in the same file: resolves the hovered item's `kAXURLAttribute` to a running app, shows cached windows at once, then refreshes.
- `calculateWindowPosition` in `../DockDoor/DockDoor/Views/Hover Window/Shared Components/SharedPreviewWindowCoordinator.swift`: centers the panel on the icon by Dock edge, adds a gap, clamps to the screen. DockDoor's panel uses `[.nonactivatingPanel, .fullSizeContentView, .borderless]`, level `.floating` or `.statusBar`, `collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]`, `becomesKeyOnlyIfNeeded = true`.
- `WindowDismissalContainer.swift` under `../DockDoor/DockDoor/Views/Hover Window/WindowPreview Supporting/`: hides the panel when the mouse leaves both the panel and the icon.
- Search DockDoor for `keepDockRevealed` for keeping an auto-hidden Dock visible while the panel is open.
- With Dock auto-hide, `NSScreen.visibleFrame` does not exclude the Dock.

### 3. Two-level Cmd+Tab: dropped

Planned and reviewed on 2026-11-30 (an app icon row with the highlighted app's windows in the step 1 panel above it), then dropped by the owner: they prefer the existing "which window" thumbnail switcher, every window one press away, and don't want "one stop per app". With both shortcuts then opening the same switcher, they kept Cmd+Tab and removed Option+Tab.

If something like it ever comes back, two findings from the review still hold: while a switcher session is open, `CursorEvents` swallows every click outside `TilesPanel` (so a second panel needs explicit pass-through), and `App.showUiOrCycleSelection` hides `AppWindowsPanel` on every press. Upstream's App Icons style was a paid feature: don't read or port it.

## Bugs to expect

- **From the hover design** (where most of DockDoor's recent fixes were): a preview appearing for an icon the mouse already left, wrong position on side Docks and multiple displays, glitches with an auto-hidden Dock, clicks not registering in a non-activating panel after macOS updates, duplicate accessibility notifications making the panel bounce.
- **From AltTab's side:** hover previews need thumbnails outside a switcher session (hooks 1–5 above); closed windows leave the list only when the OS confirms it.

## Remaining cleanup

**Smaller leftovers:**
- `src/coverage.md` predates the removals (regenerate with the `coverage-explore` skill).
- `src/MainMenu.swift` builds a standard main menu (Preferences… ⌘,, Find…, Print…) that is never visible because AltTab is an agent app (`LSUIElement`); it exists for key equivalents such as copy/paste in Settings text fields. Left as is; its labels keep their "…".
- The Debug build folder can keep stale JPEGs in `AltTab.app/Contents/Resources/native-illustrations` after illustrations are removed (the folder copy doesn't delete). Harmless; a clean build drops them.
- Don't rename the app or change its icon (the owner's decision).

## State of the fork

Security and identity changes (commit `8cd57620`):
- **Identity:** bundle id `com.yukisaitoo.alt-tab-macos` (`config/base.xcconfig`). The app name and icon are still AltTab's.
- **No URL scheme:** the licence-activation link is gone with the paid tier; it activated a key without confirmation and sent the Mac's fingerprint and name to the licence server.
- **No shell:** `Bash.swift` was deleted; nothing spawns a shell. Don't reintroduce one when porting upstream code.
- **Accessibility type checks:** `AXUIElement.castSafely`, `onlyElements` and `id()` verify CoreFoundation types by hand, because `as?` to a CF type always succeeds.
- **Certificate scripts:** `scripts/codesign/` uses `/usr/bin/openssl`, makes a 10-year certificate, refuses duplicates and deletes key files afterwards.

### Removed in this fork

Everything that only served upstream's releases, its paid tier, or features the owner doesn't use was deleted outright (no stand-ins, no compatibility shims). `git log upstream/master -- <path>` finds the original of anything below.
- **Paid tier:** `src/pro/` (trial, licence server, keychain licence, prompts, badges), `UpgradeTab`, `EmailLineWrap`, the Upgrade button and Pro menu items, the licence URL scheme, `PreferenceDefinition` (the Pro preference gates).
- **Upstream services:** Sparkle (auto-update), AppCenter (crash reporting), the feedback window, `DebugProfile`, `Endpoints` and the `DOMAIN`/`API_DOMAIN` settings. `ExceptionGuardApplication` (formerly `AppCenterApplication`, the `NSPrincipalClass`) keeps only the `@try/@catch` around event dispatch.
- **Developer and release tooling:** the command-line port, the QA menus and scripted QA lifecycle, the live queue graph, `.github/`, notarize/appcast/website scripts, npm and Python tooling, `appcast.xml`, `changelog.md`, readme assets, `MoveToApplicationsFolder`, `StapledTicket`. Kept: `Benchmark` (used by `ai/run.sh`), `MainThreadStall`, `MainThreadWatchdog`, `TrackingTelemetry`, the Debug Logs window, the test scenario simulator (the safety net for window tracking).
- **About's Usage section** and `UsageStats`, the summon counter behind it (its own `<bundle id>.usage` defaults suite).
- **Settings export/import.**
- **The second shortcut (Option+Tab)** and everything that served several shortcuts: the Controls sidebar list, `ShortcutEditor` (the recycled per-shortcut editor), the per-shortcut appearance overrides (`effectiveAppearance*`, `OverrideClickResolver`, the override icons in Appearance), the shortcut index in the session and matching code, and the cross-shortcut switch mid-session (2026-11-30).
- **Preferences history:** `PreferencesMigrations`. `Preferences.initialize` records `preferencesVersion` and the fresh-install flag (`Preferences.isFreshInstall`, read by the first-launch welcome popover).
- **Translations:** English only; the language picker is gone. No string table ships (2026-11-30): every entry in `en.lproj/Localizable.strings` equalled its key, and `NSLocalizedString` falls back to the key, so the file, the top-level extraction copy and `scripts/l10n/` were deleted. `en.lproj/InfoPlist.strings` stays (the copyright line, and it keeps English as the bundle's localization).
- **Switcher features:** search (with search-on-release, the search shortcut, the discovery hint), window preview (and the full-resolution capture path it needed), drag-and-drop onto tiles, the App Icons and Titles styles, Auto size, the trackpad trigger, extra shortcuts (+/- buttons), menubar icon variants. Thumbnails is the only style. `CursorEvents` still lets through the mouse-up of a drag that started in another app before the switcher showed (#5350).
- **Settings simplified:** General has Start at login, Menubar icon on/off, Capture windows in the background, and a Troubleshooting box (Permissions: Check, Debug logs: Show, All settings: a red Reset that asks for confirmation, then restarts). The sidebar's "Quit AltTab" is red. No button or menu label ends in "…" (the owner's preference). The permissions window has no Quit button; Cmd-W before the permissions pass quits. Appearance has Size (Small/Medium/Large), Theme, After keys are released (Focus/Hold), Customize more, Multiple screens, Animations. Controls shows the one shortcut's settings as three tables (Trigger: hold and press; Filtering; Ordering & Grouping) plus the "Additional controls" and "Shortcuts when active" sheets. The menubar menu has Settings, About, Quit, none with a keyboard shortcut (the hidden main menu in `MainMenu.swift` keeps ⌘Q so it quits while Settings is in front; the owner wants that). Any click on the menubar icon opens the menu (`statusItem.menu` is assigned); nothing opens the switcher from the icon. Opening the app again while it runs shows Settings (`applicationShouldHandleReopen`). Settings export/import was removed (the owner never uses it). The "Screen Recording missing" menubar callout shows whenever the permission is off. The About window links to the upstream source ("Based on AltTab").
- **Kept on purpose:** the Exceptions list, the welcome popover and permissions window, window tracking.

## Working in this codebase

**Rules:** follow `AGENTS.md` (compact AppKit code, no SwiftUI, specs and tests beside the source as `Foo.swift` / `FooSpecs.md` / `FooTests.swift`, main-thread IPC cautions, comment rules). Its upstream-only sections were removed.

**Build and test:**
- Build: `bash ai/build.sh`. Tests: `bash ai/test.sh`. Both are noisy; filter, for example: `bash ai/test.sh 2>&1 | grep -E "^\S+:[0-9]+: error|error: |with [1-9][0-9]* failures|Executed [0-9]{3,} tests|\*\* (BUILD|TEST)" | grep -v "\[Connection\]\|\[xpc\]" | sort -u`. Lines mentioning `com.apple.linkd.autoShortcut` are harmless noise.
- Warnings are errors (`-warnings-as-errors`): an unused variable or a "will never be executed" closure fails the build.
- The `unit-tests` target has its **own source list** and never builds the app target. App-only symbols it needs are stubbed in `src/_test-support/` (`Mocks.swift`, `ExceptionModel.swift`). When a test-target file references something app-only, add a small stub there. Always run `ai/build.sh` too; `ai/test.sh` alone doesn't check the app.
- **Daily use is the installed Release copy** at `/Applications/AltTab.app`; the login item (`~/Library/LaunchAgents/<bundle id>.plist`) points at it. To update it: quit AltTab, `bash ai/install.sh` (builds Release into `DerivedData`, verifies the signature, replaces the installed copy), then open it once. Debug builds never touch the login item (`LoginItem.applyCurrentPreference` is `#if !DEBUG`), so dev and snapshot runs don't steal it; their "Start at login" switch does nothing. Debug and Release share the bundle id, preferences and the signing certificate, yet the first launch from `/Applications` (2026-11-29) asked for permissions again. Reinstalling at the same path with `ai/install.sh` keeps them (checked 2026-11-29). Quit the installed copy before smoke or snapshot runs, or two copies fight over the shortcuts.
- Release compile check: `xcodebuild -project alt-tab-macos.xcodeproj -scheme Release -configuration Release -derivedDataPath <scratch dir> CODE_SIGNING_ALLOWED=NO`.
- **Snapshot mode (Debug only):** `bash ai/build.sh && bash ai/snapshot.sh <dir>` (use a scratch directory). `src/debug/UiSnapshots.swift` (started by `--benchmark snapshot <dir>`, see `src/debug/Benchmark.swift`) walks a fixed list of steps 0.8s apart: the switcher (also once in light mode, with `NSApp.appearance = .aqua`); the app windows panel for the app with the most listed windows, in both Space scopes, then summons the switcher and logs an error if the panel stayed visible or became a switcher window; every Settings section; the four sheets; presses General's "Check" and "Show" buttons and captures the permissions window and Debug Logs; opens the Reset confirmation and answers Cancel; About. Dock previews are checked end to end by posting real mouse moves (never clicks): the pointer is parked near the top of the screen, clear of the centred windows (no hover effects), then reveals the Dock, hovers a running app with windows (Safari if it's in the Dock), checks the panel's place against `AppWindowsPanelLayout`, moves to a neighbouring app's icon (the panel must not vanish and must switch), into the panel (stays), then away (hides), parks the pointer again, and restores it at the end. Errors name the failure ("no Dock hover notification arrived" means the Dock is silent, not a logic bug). Quit the installed copy first, and don't touch the trackpad during the run. Each step saves `<name>.png` (drawn by the app with `cacheDisplay`, for the layout checks) and `<name>-screen.png` (ScreenCaptureKit, the real screen around the window with a 30pt margin for the shadow, no pointer), logs `snapshot:` lines (ambiguous layout, zero-size controls, errors), then quits.
  - Read the PNGs (the Read tool shows images). Compare the `snapshot:` lines with a run made **before** your change. Keep that baseline under its own name and don't rerun it after editing (an earlier session overwrote its baseline that way).
  - Current baseline (2026-12-01, after native-look Part 2): one ambiguous-layout line per Settings page (`SettingsFlippedView`, 640pt wide; Appearance 283pt, Controls 645, General 499, Exceptions 490 tall), `FlippedView` in About, one `NSStackView` in the permissions window, `NSStackView`s in the Animations (2), Additional controls (7) and Shortcuts when active (8) sheets. They predate this fork's changes. Treat new lines as regressions. The log also carries main-thread watchdog stacks from closing the sheets (`NSSheetMoveHelper closeSheet`, about 10 per run); they come from the snapshot's own sheet handling and predate the native-look pass.
  - In the `cacheDisplay` pictures, Settings, sheets and About are drawn in light mode (`cacheDisplay` leaves the window background out, so dark-mode text would vanish), and glass, blur, shadows and some layer contents come out blank. Judge the look from the `-screen` pictures.
  - When adding a step that presses a button by title, match plain `NSButton`s only (`type(of:) == NSButton.self`): dropdowns are `NSButton`s too, and one of them shows "Show".
  - It writes `appWindowsPanelSpaces` to exercise both scopes and restores the original value.
- Smoke run: `open -n --stdout <log> --stderr <log> -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" --args --logs=debug`, wait for "Finished launching AltTab" in the log, then `kill -TERM <pid>` (the signal handler restores the system Cmd+Tab). Launching takes over Option+Tab and Cmd+Tab on the owner's Mac while it runs.

**Xcode project edits:** the project lists every file explicitly, so adding or deleting a source file means editing `alt-tab-macos.xcodeproj/project.pbxproj`. Two helpers do it:
- `python3 scripts/xcodeproj/pbx_add.py alt-tab-macos.xcodeproj/project.pbxproj [--app] [--test] src/path/File.swift ...` adds files to the app and/or unit-test target, creating groups along the path. `--test` is for test files and for pure sources the tests compile.
- `python3 scripts/xcodeproj/pbx_remove.py alt-tab-macos.xcodeproj/project.pbxproj File.swift ... [--group path] [--id OBJECTID]` removes file references by basename, their build entries and any group left empty. `*Specs.md` files aren't in the project ("NOT FOUND" for them is fine).

**Shell gotchas:** the shell is zsh. An unquoted `$VAR` holding several words is not split (use `${=VAR}` or list the arguments), and `--include=*.swift` must be quoted. `git rm` refuses files with local edits; use `git rm -f` when deleting a file you edited.

**Local setup not in git:**
- A code-signing certificate named `Local Self-Signed` in the login keychain (created by `scripts/codesign/setup_local.sh`).
- `config/local.xcconfig` containing `CURRENT_PROJECT_VERSION = 11.10.2`. Without it the app crashes at launch (the version key is dropped from `Info.plist`). Copy it into any new worktree before building.

## Still open

Hardening, from the security review:
- **Library validation is on** (2026-11-30): `com.apple.security.cs.disable-library-validation` was removed from `alt_tab_macos.entitlements`. Both builds link only system libraries (ShortcutRecorder is static; no `Contents/Frameworks`), and the only `dlopen` targets are Apple frameworks, so nothing needs the exemption. The Debug and the installed Release build both launched with it on. Don't add a dynamic framework without signing it with the same certificate.
- **The signing key** can be used by any process of this user if "Always Allow" was chosen in the keychain prompt.
- **Low-severity findings, fixed (2026-11-29):** the Dock must also run from `/System/Library/CoreServices/Dock.app` (`DockEvents.isDock`, and `DockEvents.dockPid` is the one Dock pid; step 2 should use it); a "screen locked" notification is confirmed with `CGSessionCopyCurrentDictionary` (unlock stays trusted on purpose); `SwitcherSession.isActive` is a stored flag so off-main readers never touch `current`; `kAXTrustedCheckOptionPrompt` is unretained.

Fork housekeeping:
- The app name and icon stay AltTab's (the owner's decision). Release is signed with `Local Self-Signed` (`config/release.xcconfig`), with the hardened runtime and no `get-task-allow`; no notarization or timestamp.

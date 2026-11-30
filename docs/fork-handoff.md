# Fork handoff

This is a personal fork of [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos), forked at `950c1a4e` (upstream v11.10.2). This note carries every decision, finding and piece of work-in-progress so a new session can continue without the earlier conversations. Read it all before starting.

## Read this first: where things stand

**Commits.** On top of upstream: `8cd57620` (identity, updates off, security fixes), `981acf9f` (the removal work: about 830 files, roughly 108k lines deleted), `68a5e5d7` (Settings search removed, Debug snapshot mode added), `39016c3e` (About's Usage section and the summon counter removed). After that, uncommitted unless the owner has committed it: the per-app window panel (step 1 below). **Ask the owner before committing**, or ask them to commit.

**Verified:** `ai/build.sh` succeeds; `ai/test.sh` passes (1,166 tests); the Release configuration compiles (`CODE_SIGNING_ALLOWED=NO`). An Opus review of the removal commit found no broken wiring. The snapshot mode (see "Working in this codebase") shows the switcher for both shortcuts, every Settings section, sheet and shortcut-editor tab, the per-app window panel in both Space scopes, and About; all render correctly, the panel hides when the switcher opens and is never listed as a switcher window.

**Not verified (saved for one owner check at the very end):** the real keys, clicking a switcher tile, the hover buttons, info-button popovers, how it feels, and the step 1 manual list below (panel clicks and buttons). **The owner prefers not to test until the end;** verify by reading the code, tests and the snapshot mode instead. On the owner's Mac every open app had one window at the time, so the panel's multi-window ordering was only checked by unit tests.

**Next steps, in order:**
1. Step 2, the Dock hover trigger (below), as its own commit. The panel already has `.dockItem(item:edge:gap:screen:)` placement; add a Settings control for `appWindowsPanelSpaces` in a "Dock previews" section and drop the Debug menu toggle.
2. At the very end, one owner check: the "Not verified" list above.

## About the owner and how to work with them

- They want **less code**: anything not needed for the goal can go. They don't mind breaking merges with upstream (see Git below).
- They asked several times for things "in plain language". Explain decisions without jargon, say why something matters, and keep questions concrete.
- They want to avoid "bad blood" with upstream's author: **no upstream Pro feature may be made available in the fork**, including in what gets pushed to GitHub. The paid features were deleted, not unlocked. The one overlap they accepted is a second shortcut (Cmd+Tab).
- Their global instructions (in `~/.claude/CLAUDE.md`): use an Opus subagent for investigation that needs judgment; in plan mode, don't restate the plan in chat, don't call ExitPlanMode, and ask clarifying questions in chat rather than with AskUserQuestion.

## Goal

Add two things to AltTab, reusing its window tracking, thumbnails and window actions:

1. **Dock hover previews.** Hovering an app's Dock icon shows a panel with that app's windows as thumbnails.
2. **A DockDoor-style Cmd+Tab.** A row of app icons, with the highlighted app's window thumbnails shown above it.

The visual reference is [DockDoor](https://github.com/ejbills/DockDoor), checked out at `../DockDoor` (same GPL-3.0 licence, so its approach and code can be borrowed with its copyright notices kept).

## Decisions already made

- **Base:** AltTab, for its tracking and switching reliability. DockDoor's SwiftUI views are not ported: they read 93 preference keys directly and are tied to DockDoor's own window model and Dock observer.
- **UI framework:** AppKit everywhere, including the new panel (`AGENTS.md` forbids SwiftUI).
- **Out of scope:** live video previews (snapshots are fine), Dock widgets, window snapping, trackpad and scroll gestures, drag interactions on previews, Dock indicator and Dock locking, AppleScript and the command-line interface.
- **Shortcuts:** exactly two. Option+Tab (shortcut 1) opens today's window grid. Cmd+Tab (shortcut 2) opens the grid until step 3, then the two-level switcher. `Preferences.shortcutCount` is a constant 2; shortcut 2 defaults to ⌘⇥ over all apps (set in `Preferences.defaultValues`). `NativeHotkeyResolver` disables the system Cmd+Tab while AltTab owns it; the emergency-exit path in `main.swift` restores it on SIGTERM.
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
- Debug menubar items, above Quit: "Show App Windows Panel" (frontmost app) and "App Windows Panel: Current Space Only".

The original plan, for reference:

**What it is.** `AppWindowsPanel.shared.show(app, anchor:)` shows a non-activating floating panel listing one app's windows with live thumbnails. Clicking a tile focuses that window. Buttons close, minimize, fullscreen, hide or quit. The panel follows window-list changes while open. Until step 2 adds the Dock trigger, a Debug-only menubar item opens it (the owner agreed).

**Decisions for this step, and why:**
- **A dedicated tile view, not `TileView`.** `TileView` and `TileOverView` read `SwitcherSession`, `TilesView` statics, `TilesPanel.shared` and `Appearance` statics in dozens of places. They are index-aligned with `Windows.list` (`TilesView.recycledViews[i]` is `Windows.list[i]`) and route hover and clicks through the `CursorEvents` tap into `App.focusSelectedWindow`, which does nothing without a switcher session. A one-app tile in DockDoor's style (title and buttons over the thumbnail) is about 150 lines. The owner agreed. Reuse only the leaf pieces: `LightImageLayer`, `TrafficLightButton` (`src/kit/`), `TileGridLayout` (pure, tested), `makeEffectView(for:)` / `requiredEffectViewKind()` (`TilesPanelBackgroundView.swift`), `applyFloatingPanelChrome()` (`HelperExtensions.swift`).
- **Direct calls, not NotificationCenter.** The codebase wires calls directly.
- **The panel and the switcher are never shown together.** Summoning the switcher hides the panel. Reason: while a switcher session is open, the `CursorEvents` event tap swallows every click outside `TilesPanel` and a click outside closes the switcher, so panel clicks would never arrive. Making both coexist is deferred to step 3.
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

**Verification for step 1:** `ai/build.sh` and `ai/test.sh` pass (with the new layout and selection tests). Then manually, from the Debug menu item:
- an app with windows on several Spaces, one minimized and one fullscreen (all shown, last-focused order, minimized dimmed at the end)
- the current-Space option (other Spaces' windows disappear, minimized stay; with two displays, both displays' current Spaces count)
- a windowless app (icon tile) and a hidden app (dimmed tiles)
- a click focuses the window, AltTab doesn't activate, the panel hides
- close and minimize from the panel update it without reopening
- resizing a window while the panel is open updates its thumbnail
- with "Capture windows in the background" off, the panel's app still refreshes and no other app is captured
- summoning the switcher hides the panel, and the switcher itself is unchanged

### 2. Dock hover trigger

`src/events/DockEvents.swift` only watches the Dock for Mission Control today. `Applications.refreshBadgesAsync` already walks the Dock's accessibility list (Dock pid → `AXList` → `AXApplicationDockItem`), a starting point for identifying Dock items; read their `AXPosition`/`AXSize` for the anchor.

DockDoor's approach, to re-implement rather than copy wholesale (its observer is entangled with unrelated features):
- `setupSelectedDockItemObserver` in `../DockDoor/DockDoor/Utilities/DockObserver.swift`: an `AXObserver` on the Dock process, subscribed to `kAXSelectedChildrenChangedNotification` on the Dock's `AXList`. Hover comes from accessibility notifications, not a mouse event tap.
- `showPreviewForHoveredDockApp` in the same file: resolves the hovered item's `kAXURLAttribute` to a running app, shows cached windows at once, then refreshes.
- `calculateWindowPosition` in `../DockDoor/DockDoor/Views/Hover Window/Shared Components/SharedPreviewWindowCoordinator.swift`: centers the panel on the icon by Dock edge, adds a gap, clamps to the screen. DockDoor's panel uses `[.nonactivatingPanel, .fullSizeContentView, .borderless]`, level `.floating` or `.statusBar`, `collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]`, `becomesKeyOnlyIfNeeded = true`.
- `WindowDismissalContainer.swift` under `../DockDoor/DockDoor/Views/Hover Window/WindowPreview Supporting/`: hides the panel when the mouse leaves both the panel and the icon.
- Search DockDoor for `keepDockRevealed` for keeping an auto-hidden Dock visible while the panel is open.
- With Dock auto-hide, `NSScreen.visibleFrame` does not exclude the Dock.

### 3. Two-level Cmd+Tab

Build it as shortcut 2's switcher mode, reusing the existing shortcut, session, hold/release and key-repeat machinery (`ATShortcut`, `KeyboardEvents`, `KeyRepeatTimer`, `SwitcherSession`) rather than a new trigger. The new parts are the layout and a second level of selection: app icons in a row, the selected app's windows above (the step 1 panel, anchored `.above(rect)`), and keys to step into the windows. Things deferred to this step: generalising `SwitcherSession` (its invariant is "non-nil iff the switcher panel is shown"), making the step 1 panel coexist with a session (`CursorEvents` pass-through for the panel, z-order, keyness), and the dismissal pipeline (`App.beginHideUi`/`endHideUi`/`finishHideUi`) coordinating two panels.

The App Icons style (a row of icons with keyboard navigation) was deleted from the fork; upstream's version is in git history (`git show upstream/master:src/switcher/main-window/TileView.swift`, `Appearance.swift`) if it helps.

DockDoor's own Cmd+Tab feature overlays the *system* switcher by reading the Dock's accessibility tree. Don't port that: it can't coexist with AltTab owning Cmd+Tab, and it broke on macOS 27.

## Bugs to expect

- **From the hover design** (where most of DockDoor's recent fixes were): a preview appearing for an icon the mouse already left, wrong position on side Docks and multiple displays, glitches with an auto-hidden Dock, clicks not registering in a non-activating panel after macOS updates, duplicate accessibility notifications making the panel bounce.
- **From AltTab's side:** hover previews need thumbnails outside a switcher session (hooks 1–5 above); closed windows leave the list only when the OS confirms it.

## Remaining cleanup

**Smaller leftovers worth removing:**
- Illustrations for the deleted styles and features: `resources/svg-illustrations/settings-app-icons*.svg`, `settings-titles*.svg`, and the `*-comparison.svg` files (only `LocalizedIllustrationTests` uses `search-comparison`). They are compiled into `resources/native-illustrations/` by `scripts/assets/compile_illustrations.py`, and `ai/build.sh` runs it with `--check`, so removing SVGs means regenerating (run the script without `--check`) and adjusting that test.
- Per-shortcut preference arrays still span `0...maxShortcutCount` (9) although only 2 shortcuts exist; `Preferences.maxShortcutCount` could become 2. The shortcut editor's per-shortcut overrides (size, theme, release behaviour) still work and are kept.
- `src/coverage.md` predates the removals (regenerate with the `coverage-explore` skill).
- `Preferences.defaultValues` still registers `shortcutCount` and `hideThumbnails`, which nothing reads; `PreferencesEvents` still matches `appearanceStyle` and `menubarIcon`, which nothing writes.
- `LocalizedIllustrationTests.testSearchHighlightTracksTranslatedWordOrderAndGlyphBounds` and the illustration `highlightQuery` support belong to the comparison illustrations, not Settings search; remove them with those SVGs.
- `AGENTS.md`'s "License / Keychain invariant" section and commit-message rule are upstream's and no longer apply.

## State of the fork

Changes in commit `8cd57620` and the uncommitted work:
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
- **Preferences history:** `PreferencesMigrations`. `Preferences.initialize` records `preferencesVersion` and the fresh-install flag (`Preferences.isFreshInstall`, read by the first-launch welcome popover).
- **Translations:** English only; the language picker is gone.
- **Switcher features:** search (with search-on-release, the search shortcut, the discovery hint), window preview (and the full-resolution capture path it needed), drag-and-drop onto tiles, the App Icons and Titles styles, Auto size, the trackpad trigger, extra shortcuts (+/- buttons), menubar icon variants. Thumbnails is the only style. `CursorEvents` still lets through the mouse-up of a drag that started in another app before the switcher showed (#5350).
- **Settings simplified:** General has Start at login, Menubar icon on/off, Capture windows in the background, export/import/reset. Appearance has Size (Small/Medium/Large), Theme, After keys are released (Focus/Hold), Customize more…, Multiple screens, Animations. Controls lists the two shortcuts. The menubar has Show, Settings, Check permissions, About, Debug Logs, Quit. The "Screen Recording missing" menubar callout shows whenever the permission is off. The About window links to the upstream source ("Based on AltTab").
- **Kept on purpose:** the Exceptions list, the welcome popover and permissions window, window tracking.

## Working in this codebase

**Rules:** follow `AGENTS.md` (compact AppKit code, no SwiftUI, specs and tests beside the source as `Foo.swift` / `FooSpecs.md` / `FooTests.swift`, main-thread IPC cautions, comment rules). Ignore its upstream-only sections (see Remaining cleanup).

**Build and test:**
- Build: `bash ai/build.sh`. Tests: `bash ai/test.sh`. Both are noisy; filter, for example: `bash ai/test.sh 2>&1 | grep -E "^\S+:[0-9]+: error|error: |with [1-9][0-9]* failures|Executed [0-9]{3,} tests|\*\* (BUILD|TEST)" | grep -v "\[Connection\]\|\[xpc\]" | sort -u`. Lines mentioning `com.apple.linkd.autoShortcut` are harmless noise.
- Warnings are errors (`-warnings-as-errors`): an unused variable or a "will never be executed" closure fails the build.
- The `unit-tests` target has its **own source list** and never builds the app target. App-only symbols it needs are stubbed in `src/_test-support/` (`Mocks.swift`, `ExceptionModel.swift`). When a test-target file references something app-only, add a small stub there. Always run `ai/build.sh` too; `ai/test.sh` alone doesn't check the app.
- Release compile check: `xcodebuild -project alt-tab-macos.xcodeproj -scheme Release -configuration Release -derivedDataPath <scratch dir> CODE_SIGNING_ALLOWED=NO`.
- **Snapshot mode (Debug only):** `open -n --stdout <log> --stderr <log> -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" --args --logs=debug --benchmark snapshot <dir>` opens the switcher for each shortcut, every Settings section, sheet and shortcut-editor tab, saves a PNG of each into `<dir>`, logs `snapshot:` warnings (ambiguous layout, zero-size controls), then quits. Settings pictures are drawn in light mode (the capture can't draw the window background); thumbnails and blur can come out blank. Today's baseline warnings: `SettingsFlippedView` per section, and a few `NSStackView`s in the sheets; compare before and after a UI change. It shows windows on the owner's screen for about 20 seconds, so say so first.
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
- **Daily use should be a Release build copied to `/Applications`,** not the Debug build in Xcode's folder. Debug builds allow debugger attachment and load frameworks from a build folder any user process can overwrite. The login item should point at the installed copy. The Release scheme still names upstream's Developer ID; build it with `CODE_SIGN_IDENTITY="Local Self-Signed"`.
- **Library validation is disabled** in `alt_tab_macos.entitlements`. Whether it can be re-enabled with a self-signed certificate is untested.
- **The signing key** can be used by any process of this user if "Always Allow" was chosen in the keychain prompt.
- **Low-severity findings not yet fixed:** the Dock is recognised by bundle id alone (`Applications.swift`, `DockEvents.observe`), the screen-lock state trusts a spoofable distributed notification (`ScreenLockEvents.swift`), the input-tap thread reads `SwitcherSession.current` while main replaces it (`KeyboardEvents.swift`), and `kAXTrustedCheckOptionPrompt.takeRetainedValue()` in `SystemPermissions.swift` should be unretained.

Fork housekeeping:
- **Rename:** the app name, icon and Release signing identity are still upstream's.

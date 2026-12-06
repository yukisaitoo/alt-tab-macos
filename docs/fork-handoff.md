# Fork handoff

A personal fork of [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos), forked at `950c1a4e` (upstream
v11.10.2). This note is what a new session needs to continue; history lives in `git log`.

## Where things stand

Done: the Cmd+Tab thumbnail switcher with a native macOS look, Dock hover previews (`src/dock-previews/`, using
the per-app window panel in `src/app-windows-panel/`), Settings trimmed to what the owner uses.

Check `git status` and `git log -1` first: the owner commits, sometimes with an earlier suggested message.

**Fresh previews on summon**: captures put the selected window first, then the
rest in tile order (`CaptureOrder`); Cmd+Tab orders the switcher front and key at alpha 0 and `TilesPanel.reveal()` shows it once the
selected window's capture lands, at most 100ms (`App.revealPanelAfterCapture`). The Dock panel does the same: ordered
front at alpha 0 (so `DockPreviews` sees `visiblePid`), it fades in once its shown windows' captures land, at most
100ms (`AppWindowsPanel.fadeInAfterCaptures`). A crossfade for later captures was tried and rejected by the owner
(2026-12-04): new captures just replace the image. Rules in `WindowCaptureEventsSpecs.md` "Summon"; the debug log
line `show[reveal] capture|timeout|nothing to wait for after Nms` says how the wait went, and `fadeIn[reveal]` the same
for the Dock panel.

**Dock previews hug portrait windows**: the minimum tile width is the title row's buttons
and icon (86pt), so a narrow window's title truncates.

## Remaining tasks

Every open item lives here and nowhere else. Strike an item by deleting it when it's done.

### On-screen checks not done yet
The owner prefers one check session over testing piecemeal.
- **Switcher and menubar:** the real keys; clicking a switcher tile and its window buttons (gray at rest, coloured on
  the selected or hovered tile); left- and right-click on the menubar icon open the menu; an app with windows on
  several Spaces under each "Windows from" choice; a hidden app; Mission Control open; a playing video's tile opening
  on the current frame (and how often `show[reveal]` says `timeout`), and the same in a Dock preview.
- **Dock previews:** the panel's clicks, buttons, fade-in and "+N more" label (every app had one window); sweeping
  quickly along the Dock shows no stale preview; hovering then clicking an icon doesn't bring the preview back; moving
  into the preview while an auto-hidden Dock hides; a narrow portrait window's tile (title truncates at 86pt).
- **Windows and menubar items:** About opened from the menubar then closed hides AltTab; the menubar's Screen
  Recording items when that permission is off; the Exceptions table with keyboard, + and −; ⌘, from About or Debug
  Logs.
- **Shortcuts:** launch with an ignore=.always app frontmost → AltTab's shortcut is dead there, alive after switching
  away; Settings › General › Reset restarts cleanly and ⌘⇥ shows only AltTab; hold ⌥→⌘⌥ with Cancel=⎋ and Close
  window=⇧⎋ shows two alerts in turn (also from "Shortcuts in switcher"); recording ⌘⌥⎋ for Cancel shows an OK-only
  alert.
- **Switcher details:** Shift + mouse wheel scrolls vertically; clicking a tile focuses it; window-button tooltips
  show; Up/Down from a middle tile lands toward the centre; App Name titles + windowless app → full-tile highlight; a
  Hebrew title "מה חדש?" puts "?" at the left, next to the icon; a "WWWW" or emoji badge is fully visible; drop shadow
  appears when a first capture lands; key repeat follows a System Settings change without relaunch.
- **Tabs and windows:** Finder tabs A→B→A quickly → no second tile; tear a tab out and drop it at the parent's frame →
  it leaves the group; stock Terminal second tab, then move a separate same-frame Terminal window to another desktop →
  it keeps its own tile; Finder Cmd+T bursts → one tile per window; restore from the Dock a minimized window AltTab
  wasn't tracking → no minimized indicator; a window opened over a fullscreen app shows up.
- **Fullscreen exceptions:** Remote Desktop fullscreen with the default exception, swipe back → Cmd-Tab goes to the
  remote; two displays, RDP fullscreen on one, click its windowed window on the other → AltTab works there.
- **Resilience:** `killall Dock` while busy → Mission Control detection, Dock previews and badges still work; lock
  >60s, unlock → windows listed and switching immediate; close repeatedly on a beach-balling app, switch away →
  instant.
- **Settings:** Exceptions summaries ("Hide: When no open window", "Ignore shortcuts: When fullscreen"), Bundle ID
  field (clear → beep + revert; another entry's id → that entry selected), `com.apple` shows the generic icon, a stored
  entry with `"hide":"9"` keeps the others and `defaults read` still shows the original JSON; the Exceptions divider
  spans the card; Appearance spacing matches General; Reset dialog: Cancel is default, Return and Escape cancel; change Show scroll bars to Always with
  Settings open → thin bars and layout kept; permission cards centred, the window resizes downward, Grant after Skip
  shows "Grant permission" at once.
- **Debug logs:** an other-Space window of a long-running app beyond AX id ~10k is acquired on attempt 2; on macOS
  26+, `frameStatus:` lines from fullscreen windows on an inactive Space show whether a capture status filter would
  be safe.

### Code tasks
Details and reasoning for the doc:N items are in
`~/.claude/plans/i-m-using-you-as-replicated-bengio-of-1a2b52d3-e0e8-457d-b1be-2f446d169ef2.md`.
- **Stale fullscreen mirror on a window that stops being a tab:** `mirrorActiveTabStateToInactiveTabs` only updates
  tabs, so a window that leaves a group to stand alone, or becomes the representative, keeps its mirrored fullscreen
  flag until a WindowServer geometry snapshot clears it. The reconcile fixed-point check can't see this. Clearing the
  mirror on every non-tab is wrong (a tab just selected inside the same fullscreen window really is fullscreen), so it
  needs a real design. `testTitleReadThatChangesMembershipLeavesAFixedPoint` covers the tab-to-tab move.
- **Generator-seed citations in comments:** about a dozen comments in `WindowEventReducer.swift` justify a rule with
  "(generator seed N)". Seeds reshuffle whenever the generator changes, so these likely no longer point at the
  scenario they name. Replace each with the test that pins the rule, or with the rule itself.
- **One highlight redraw per change (doc:959/1869):** `Windows` calls `highlight(_:)` several times per mutation, and
  `highlightStartView` highlights twice. Any single-redraw version changes edge cases (a stale index after the list
  shrinks, zero-frame tiles, no selected window with a hovered tile), so it needs an on-screen session: Tab,
  Shift-Tab, hover, and closing a window while the switcher is open.
- **When Dock code next changes (doc:252b):** a pure, tested Dock-item matcher shared by badges and Dock previews, so
  badges also match symlinked or translocated app paths.
- **When selection code next changes (doc:1962):** move the cycling wrap/row rule from
  `Windows.cycleSelectedWindowIndex` into `SelectionResolver` with tests. Keep the caller's clamp until then: the
  function reads `list[selectedIndex]`.
- **Optional (doc:1120):** give `AxChildrenTraversal` its own file pair instead of living in the TabReadPolicy files.

### Open behaviour questions
- After Reset the app restarts without reopening Settings (`settingsWindowShownOnFirstLaunch` survives Reset); reopen
  it if the owner wants that.
- Dock previews pick the first instance when one app runs as two processes with two Dock icons.

### Known gaps, left by decision
- A minted tab switch delivered leave-first would show two tiles (every capture is join-first; repro: generator seed
  139 shrunk; possible live fix in `TestScenarioSimulatorSpecs.md`).
- A borrowed Space still counts as a group's screen claim (the obvious fix makes the ghost flicker; needs a redesign).
- A corpse of an app that pushes titles is only probed by the 5-per-pass backstop.
- The inactive-tab gate waves candidates through when the requester has no surface row.
- The Debug Logs buffer grows without limit while the window is open (needs a size decision).
- After a standalone tab read the reducer issues a WindowServer query nothing reads.
- Generator seed 94 still fails (two tiles for a 3-tab window; `TestScenarioGenerator.knownFailingSeeds`).

### Parked until the owner revisits
- One simpler attention model (`src/window-tracking/Attention*`).
- One AX scheduling model: two serial queues per app instead of `AXCallScheduler` lanes and caps.

### Last: retire this file
The owner considers the fork nearly feature complete and plans to delete this note once the tasks above are done.
Before deleting it, move what must outlive it:
- **"Working in this codebase"** (build/test commands and filters, snapshot mode, pbxproj scripts, the shell gotchas,
  the Release compile check, the local signing setup) → `AGENTS.md` or a short `ai/README.md`.
- **"The owner and how to work with them"**, the owner decisions not to re-propose, and the UI taste rules → the
  Claude memory directory (one memory per fact; update `MEMORY.md`, and delete the `fork-handoff-doc` memory).
- **Facts still true about the code** ("What the fork is", the Release optimizer workaround, the Settings probe
  results, the Known gaps if not fixed) → the code comment or `*Specs.md` beside the code they describe, unless they
  are already there.
- **History** (Recent rounds, Cleanup round) → nothing; it is in `git log`.
Then delete `docs/fork-handoff.md` and any reference to it (grep for `fork-handoff`).

## Recent rounds

**Adversarial review round (2026-12-05).** The owner asked for a skeptical whole-project review: what can
be cut or simplified without hurting speed or correctness. Three Opus reviewers each read one area; every bug claim
was checked against the code (two were wrong), and each batch got an independent Opus review whose findings were fixed.
Done:
- Apps that never answer an AX subscription are no longer retried every 30s forever while idle: timed retries double
  from 1s to 256s (~8.5 min, so a slow login item still answers on its own), then only activation, wake or unlock
  retry (`AxObserverRetryPolicy`). The 30s recovery tick is gone.
- Dock previews no longer poll the Dock every 5s: the hover subscription is re-checked on app activation, and on
  Dock launch, wake and screen change (once more 3s later).
- `Windows.removeWindows` removes by identity, not by MRU rank. VoiceOver focus runs only with VoiceOver on; the
  reveal draws only shown titles.
- Removed by owner decision: the "Group tabs" setting (one tile per tabbed window is the only behaviour), the
  preferences symlink/writability warning, ⌘-drag removal of the menubar icon (the Settings switch stays), the
  `WsEventRouting.Action` middle layer, the PDF diff scripts.

Owner decisions (2026-12-05), don't re-propose: keep editable shortcuts (no fixed ⌘⇥, ShortcutRecorder stays), keep
`ModifierReleaseLog`, keep every filter and "Order windows by" (Space or alphabetical only; no recency orders), keep the "Shortcuts in switcher" sheet, keep the
custom Settings controls; a summon right after a switch keeps waiting (up to 100ms) for the new capture rather than
revealing on the previous one, even when the throttle delays it (a reveal-early shortcut was built and reverted).
**Tab grouping stays:** replacing it with the phantom rule (hide Space-less background tabs)
was tested against the real captures first and fails `terminalForeignSpaceBackgroundTabs`, where five background
tabs report a foreign Space and would show as five extra tiles. Considered and kept on the merits: the Mission
Control background look (keeps a window-list read off main at summon and focus), the two small call schedulers, the
adaptive repaint backoff, `WindowLifecycleState`, the Specs files that state real rules.

**Cleanup-review round, simple fixes (2026-12-05).** The owner had Claude act as an adversarial reviewer of the
automated cleanup review in `~/.claude/plans/optimized-rolling-cloud-of-b05d8969-ad8d-4acd-b855-40d72f0e2980.md`
(686 findings), working bottom up, simple fixes only. The plan with per-item verdicts is
`~/.claude/plans/i-m-using-you-as-replicated-bengio-of-1a2b52d3-e0e8-457d-b1be-2f446d169ef2.md`. About 50 of the
review's suggested fixes were wrong as written (one would crash, three didn't compile, several deleted the only test
pinning a rule) and were corrected or skipped there. Done: stale and false comments, issue numbers and history
removed; dead code, parameters and defaults dropped; access narrowed; vacuous test asserts made real. Plus these fixes:
- The Light/Dark observer listened on the in-process center (`DistributedNotificationCenter.default` without parens
  is `NotificationCenter.default`), so it never ran and tile titles kept the old colour. The handler now also repaints
  an open switcher, since the reset replaces its scroll view.
- `removeWindows` clears `focusedWindow` by identity; one bad CGWindowList row no longer empties
  `rawExistingWindowIds`; LoginItem no longer falls back to a literal `~/Library`; Carbon hotkey handlers stay
  installed once added (`removeHandlerIfNeeded` almost never fired).

Light/Dark switching was checked on screen by the owner and the titles follow.

**Cleanup-review round 2 (2026-12-06):** the review's architecture items, round 1's deferred items and its
"Uncertain" section, planned in the same plan file (decisions D1-D9 approved as recommended). Fixes:
- Apps created before the permission gate (the WindowServer tap runs first) never got an AX observer: work queued
  on `AxObserverRegistry` before `BackgroundWork.start()` makes its thread is dropped. Known apps are registered
  right after `start()`.
- Settings: `showSecondaryWindow` unhides AltTab and deminiaturizes the window before ordering it front, so the
  fallback that built a second `SettingsWindow` is gone; the first-launch frame is centered and saved in init.
- One app-icon fetch path that drops results for a stale size; the pre-macOS 26 private-API capture no longer
  reads `Window.tracked` off main.
- Also: shared focused-window read, one `Locked` wrapper, taps re-enable through one helper, the permissions window
  sizes its cards itself, the exception enums live in `ExceptionEntry.swift` for both targets, shared xcconfig
  settings, unused rpath and codesign flags dropped, and tests moved beside their specs.

Swift 6.4.2's Release optimizer crashed (CopyPropagation ownership error) compiling `AppWindowsSelection.select`
once file batching changed; `ExceptionMatcher.hidesWindow` is `@inline(never)` to avoid it. Debug builds and the
unit tests never hit it, so run `bash ai/install.sh` (Release) after changes that move files.

**Checked on screen by the owner (round 2):** live title updates for an app activated before permissions were
granted; Settings opens once after ⌘W and after minimizing; the Exceptions separators and the permissions window;
icons after several size changes; ⌘H hides AltTab and picking Settings in the switcher brings it back. ⌘H is new:
neither upstream nor the fork had it. AppKit disables the standard `hide:` item for an accessory app (measured with a
standalone probe: disabled under `.accessory`, enabled under `.regular`), so the menu item calls `App.hideApp`.

First launch (saved frame and `settingsWindowShownOnFirstLaunch` deleted) opens Settings centered and alone,
checked by the owner. Settings AppKit probes, settled on screen with each workaround switched off: the sidebar's
`makeFirstResponder` subclass, the live-resize x pinning and `TableGroupSetView.acceptsFirstResponder` changed
nothing on screen and are gone (a click on blank page space doesn't end shortcut recording either way; the owner
accepts that). The per-tile `_windowChangedKeyState`/`_layoutSubtreeWithOldSize:` no-ops were never called (logged
during summon, cycle, hover and app switches) and are gone; `TilesDocumentView` stops both walks.

**Full-review fix round (2026-12-04/05).** A full review (998 confirmed findings) was worked through in five phases: the two highs, the mediums, the owner's
decisions, the lows, then architecture/style/slop by folder. Every batch was built and tested, every risky batch got an
independent Opus review, and the reviews' findings were fixed before the next batch (several real regressions were
caught that way: an A→B→A tab-switch ghost, focus waiting behind a per-app cap, a 5s quit hang, an anchored AX sweep
that couldn't reach old other-Space windows).

Verified at the end: `ai/build.sh`, `ai/test.sh`, the Release compile; installed and relaunched. Nothing in this round
was checked on screen.

Owner decisions taken (2026-12-04): keep `_exit(0)`; unreadable exception entries are skipped in memory and the stored
JSON is kept; bundle-id exceptions match at a dot boundary; the 2020 login-item migration is deleted; Settings keeps
overlay scroll bars (following the system squeezes its fixed-width pages by 17pt) and re-forces them; RTL titles take
their natural direction; native ⌘⇥ is turned off only for global shortcuts; Cancel is the reset dialog's default;
key repeat follows System Settings live; no change to the Mission Control read on dismissal.

## The owner and how to work with them

- They want **less code**: anything not needed can go. Upstream merges don't matter; the fork no longer merges
  upstream. To pick up an upstream fix, `git fetch upstream`, read it with `git show`, and write an equivalent change.
  Nothing is proposed upstream. Work on `master`; pushing to `origin` is allowed, `upstream` is fetch-only.
- Explain things **in plain language**, say why they matter, keep questions concrete.
- **Paid upstream features:** upstream's Pro code was deleted, never ported. Reimplementing a Pro feature is allowed
  only with the fork's own code, sparingly, after the owner approves that specific feature
  (`git show upstream/master:src/pro/ProFeature.swift` lists them).
- **Testing:** prove changes with the build, unit tests, snapshot mode (look at the pictures) and code reading. Say
  before each snapshot run that windows will pop up for about a minute, and ask before quitting the installed copy.
- **Installing:** when a chunk of work is finished and verified, quit the installed copy, run `bash ai/install.sh`
  and reopen it, without asking.
- **Commits:** they commit. Propose one short, plain, one-line message per chunk.
- When they leave a choice to you, decide and say why; don't re-ask. **Never rename the app or change its icon.**
- **UI taste:** no "…" on any label; destructive actions are red and confirm first; no animation options; a minimal
  menubar menu (Settings, About, Quit; any click on the icon opens it); one switcher shortcut, Cmd+Tab, overriding
  the system one; every window one press away (no "one stop per app"); Mission Control keeps every trackpad swipe.
- **Out of scope:** live video previews, Dock widgets, window snapping, trackpad gestures, drag on previews, keeping
  an auto-hidden Dock revealed, AppleScript, a command-line interface, a two-level Cmd+Tab (planned and dropped).

## What the fork is

- **Kept:** the thumbnail switcher (one style; Size Small/Medium/Large; Show titles incl. None), window tracking, the
  Exceptions list (prefix matching on bundle ID, at a dot boundary, is intended; the Dock panel follows only each
  entry's "Hide in Dock previews" setting), Dock previews (General → "Dock previews": on/off and "Windows from"), the permissions window, Debug Logs,
  Reset (in General → Troubleshooting), `Benchmark`, `MainThreadStall`, `MainThreadWatchdog`, snapshot mode, the
  test scenario simulator (the safety net for window tracking). `Preferences.migrateWindowOrder` moves the old
  `windowOrder` value to `switcherOrder`; keep it until old installs are gone.
- **Removed** (find originals with `git log upstream/master -- <path>`): the paid tier, Sparkle, AppCenter,
  translations, settings export/import, upstream's preference migrations, search, window preview, drag and drop, other
  switcher styles, extra shortcuts and Option+Tab, the preferences symlink warning, "Window title contains", the
  recency window orders (recently focused, recently created), ⌘-drag icon removal, select-previous, vim keys, select-on-hover, cursor-follows-focus,
  "Group apps", the "Group tabs" setting, the under-cursor filters, Theme, animations, hide/quit buttons and quitting apps, the custom About
  window, illustrations, the welcome popover, the bundled SF Pro font, QA hooks, telemetry, the CLI.
- **Shortcuts:** `holdShortcut` (⌘) + `nextWindowShortcut` (⇥). AltTab switches the system ⌘⇥ off while it runs
  (`ControlsTab.toggleNativeCommandTabIfNeeded`) and back on at quit and on SIGTERM/SIGINT/SIGHUP/SIGTRAP and
  uncaught exceptions (`emergencyExit` in `src/main.swift`). Only a SIGKILL leaves it off until the next normal quit.
- **Identity and security:** bundle id `com.yukisaitoo.alt-tab-macos`; name and icon stay AltTab's. No URL scheme,
  nothing spawns a shell (don't reintroduce one). `AXUIElement.castSafely` checks CF types by hand because `as?` to a
  CF type always succeeds. Library validation is on: don't add a dynamic framework without signing it with the same
  certificate. Release is signed with `Local Self-Signed`, hardened runtime, no `get-task-allow`, not notarized.
- **Vendored ShortcutRecorder** (`vendor/ShortcutRecorder`) is locally modified (see its `UPSTREAM`); don't replace
  it wholesale. Its bezel images look unused but must stay: a missing one crashes the Controls page.

## Working in this codebase

**Rules:** `AGENTS.md`.

**Build and test:**
- `bash ai/build.sh` (Debug app) and `bash ai/test.sh` (unit tests). Filter the noise:
  `bash ai/test.sh 2>&1 | grep -E "^\S+:[0-9]+: error|error: |with [1-9][0-9]* failures|Executed [0-9]{3,} tests|\*\* (BUILD|TEST)" | grep -v "\[Connection\]\|\[xpc\]" | sort -u`.
- Warnings are errors. The `unit-tests` target has its own source list and never builds the app; app-only symbols it
  needs are stubbed in `src/_test-support/`.
- Release compile check: `xcodebuild -project alt-tab-macos.xcodeproj -scheme Release -configuration Release -derivedDataPath <scratch dir> CODE_SIGNING_ALLOWED=NO`.
- Daily use is the installed Release copy at `/Applications/AltTab.app` (the login item points at it). Debug builds
  never touch the login item. Quit the installed copy before smoke or snapshot runs, or two copies fight over the
  shortcuts. Reinstalling at the same path with `ai/install.sh` keeps the permissions.
- Smoke run: `open -n --stdout <log> --stderr <log> -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" --args --logs=debug`,
  wait for "Finished launching AltTab", then `kill -TERM <pid>` (restores the system Cmd+Tab).

**Snapshot mode (Debug only):** `bash ai/build.sh && bash ai/snapshot.sh <scratch dir>`. `src/debug/UiSnapshots.swift`
walks the switcher (dark and light), the app windows panel in both Space scopes and squeezed to one row, every
Settings page, the Shortcuts in switcher sheet, the permissions window, Debug Logs, the Reset confirmation (cancelled) and About, then checks
Dock previews end to end with real mouse moves (never clicks). Don't touch the trackpad during the run. Each step
saves `<name>.png` (layout) and `<name>-screen.png` (the real screen; judge the look from these), logs `snapshot:`
lines, then quits.
- To compare before and after: copy the unchanged build's `DerivedData/Build/Products/Debug/AltTab.app` to a scratch
  directory (name ending in `.app`), make the change, then run
  `open -n --stdout <dir>.log --stderr <dir>.log -a <copied app> --args --logs=debug --benchmark snapshot <dir>` and
  `bash ai/snapshot.sh <dir2>`, and diff the sorted `snapshot:` lines. Keep the baseline; don't rerun it after editing.
- Expected lines: one ambiguous-layout line per Settings page (`SettingsFlippedView`), `FlippedView` in About, one
  `NSStackView` in the permissions window, `NSStackView`s in the Shortcuts in switcher sheet, and about 10
  main-thread watchdog stacks from closing sheets. Treat new lines as regressions.
- When adding a step that presses a button by title, match plain `NSButton`s only (`type(of:) == NSButton.self`).

**Xcode project:** every file is listed explicitly. `python3 scripts/xcodeproj/pbx_add.py alt-tab-macos.xcodeproj/project.pbxproj [--app] [--test] src/path/File.swift`
adds files, or an existing file to a target it's missing from (at least one flag); `pbx_remove.py ... File.swift [--group path] [--all-matches]` removes by basename
from every target. `*Specs.md` files aren't in the project.

**Shell:** zsh. An unquoted `$VAR` holding several words is not split, and `--include=*.swift` must be quoted.
`git rm` refuses files with local edits; use `git rm -f`.

**Local setup not in git:** a code-signing certificate named `Local Self-Signed` in the login keychain (created by
`scripts/codesign/setup_local.sh`). The version number lives in `config/base.xcconfig`.

## Cleanup round (2026-12-03)

Still in force from it: a refused event tap shows an alert (Try again / Quit) instead of restarting on its own, and
losing Accessibility mid-session restarts once (`StartupRecoverySpecs.md`); `config/local.xcconfig` is not used; the
vendored ShortcutRecorder carries no unused classes, non-English translations, pre-Mojave images or `vendor/scripts`.

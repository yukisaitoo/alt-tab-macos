# Fork handoff

A personal fork of [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos), forked at `950c1a4e` (upstream
v11.10.2). This note is what a new session needs to continue; history lives in `git log`.

## Where things stand

Done: the Cmd+Tab thumbnail switcher with a native macOS look, Dock hover previews (`src/dock-previews/`, using
the per-app window panel in `src/app-windows-panel/`), Settings trimmed to what the owner uses.

Check `git status` and `git log -1` first: the owner commits, sometimes with an earlier suggested message.

**Fresh previews on summon** (committed in `5846313a`): captures go in tile order (front window first,
`CaptureOrder`); Cmd+Tab orders the switcher front and key at alpha 0 and `TilesPanel.reveal()` shows it once the
front window's capture lands, at most 100ms (`App.revealPanelAfterCapture`). The Dock panel does the same: ordered
front at alpha 0 (so `DockPreviews` sees `visiblePid`), it fades in once its shown windows' captures land, at most
100ms (`AppWindowsPanel.fadeInAfterCaptures`). A crossfade for later captures was tried and rejected by the owner
(2026-12-04): new captures just replace the image. Rules in `WindowCaptureEventsSpecs.md` "Summon"; the debug log
line `show[reveal] capture|timeout|nothing to wait for after Nms` says how the wait went.

**Dock previews hug portrait windows** (committed in `a5ce0910`): the minimum tile width is the title row's buttons
and icon (86pt), so a narrow window's title truncates. Not checked on screen.

**Adversarial review round (2026-12-05, uncommitted).** The owner asked for a skeptical whole-project review: what can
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
- Suggested message: "Stop idle retries and Dock polling, and remove the Group tabs setting, the symlink warning and
  ⌘-drag icon removal".

Owner decisions (2026-12-05), don't re-propose: keep editable shortcuts (no fixed ⌘⇥, ShortcutRecorder stays), keep
`ModifierReleaseLog`, keep every filter and "Order windows by" (Space or alphabetical only; no recency orders), keep the "Shortcuts in switcher" sheet, keep the
custom Settings controls; a summon right after a switch keeps waiting (up to 100ms) for the new capture rather than
revealing on the previous one, even when the throttle delays it (a reveal-early shortcut was built and reverted).
**Tab grouping stays:** replacing it with the phantom rule (hide Space-less background tabs)
was tested against the real captures first and fails `terminalForeignSpaceBackgroundTabs`, where five background
tabs report a foreign Space and would show as five extra tiles. Considered and kept on the merits: the Mission
Control background look (keeps a window-list read off main at summon and focus), the two small call schedulers, the
adaptive repaint backoff, `WindowLifecycleState`, the Specs files that state real rules. Parked until the owner
revisits: one simpler attention model (`src/window-tracking/Attention*`) and one AX scheduling model (two serial
queues per app instead of `AXCallScheduler` lanes and caps).

**Not verified on screen (saved for one owner check at the end; the owner prefers not to test until then):** the
real keys; clicking a switcher tile and its window buttons (gray at rest, coloured on the selected or hovered tile);
left- and right-click on the menubar icon open the menu; the Dock panel's clicks, buttons, fade-in and "+N more"
label (every app had one window); sweeping quickly along the Dock shows no stale preview; hovering then clicking an
icon doesn't bring the preview back; moving into the preview while an auto-hidden Dock hides; an app with windows
on several Spaces under each "Windows from" choice; a hidden app; Mission Control open; About opened from the
menubar then closed hides AltTab; the menubar's Screen Recording items when that permission is off; the Exceptions
table with keyboard, + and −; ⌘, from About or Debug Logs; a playing video's tile opening on the current frame
(and how often `show[reveal]` says `timeout`), and the same in a Dock preview.

**Open:** after Reset the app restarts without reopening Settings (`settingsWindowShownOnFirstLaunch` survives
Reset); reopen it if the owner wants that. Dock previews pick the first instance when one app runs as two processes
with two Dock icons.

## Full-review fix round (2026-12-04/05, committed in 5846313a)

A full review (998 confirmed findings) was worked through in five phases: the two highs, the mediums, the owner's
decisions, the lows, then architecture/style/slop by folder. Every batch was built and tested, every risky batch got an
independent Opus review, and the reviews' findings were fixed before the next batch (several real regressions were
caught that way: an A→B→A tab-switch ghost, focus waiting behind a per-app cap, a 5s quit hang, an anchored AX sweep
that couldn't reach old other-Space windows). The tree holds all of it on top of the uncommitted fresh-previews work
above; files are shared, so commit with `git add -p` if the batches should stay separate. Suggested messages, in order:

1. "Fix snapshot.sh deleting parent folders and AltTab's shortcut staying active in excluded apps at launch"
2. "Fix a Settings crash, keep arrow shortcuts that have their own modifiers, wait for a screen at launch, and restore ⌘⇥ before restarting"
3. "Fix switcher selection with hidden minimized windows, tile widths on big TVs, Shift-scroll, Dock preview centering and raising the Permissions window"
4. "Check hold changes for shortcut conflicts, re-check after each Unassign, and count only global shortcuts for native Cmd+Tab"
5. "Keep log lines on a crash, fix a Debug Logs race, report skipped snapshot steps, and harden the PDF diff and pbxproj scripts"
6. "Fix AX calls that never ran again after an app quit, activation reads that never reported back, and a screen lock slowing healthy apps"
7. "Stop hiding separate windows as tabs, keep never-selected tabs whose element ends, and catch torn-out tabs at the parent's frame"
8. "Make the window-model test harness fuzz the event orders it claims to and give three tests real teeth"
9. "Fix window tracking edge cases around attention-admitted tabs, Dock restores, hidden-window flags, fullscreen exceptions and focus read timing"
10. "Keep exceptions when one entry can't be read, match bundle IDs at a dot boundary, and show each rule's condition in the Exceptions list"
11. "Drop the legacy login-item migration, follow key-repeat changes live, and tidy the Appearance page, reset dialog, permission cards and windowless highlight"
12. "Fix small Settings, permissions window, Dock preview and window panel bugs found in review"
13. "Stop a click on another window from folding it into a held tab group, which could hide it for the session after fullscreen"
14. "Keep Settings' overlay scroll bars after the system scroll-bar setting changes"
15. "Fix a batch of small window-tracking bugs and document the remaining edge cases"
16. "Fix small capture, input, window-tracking, switcher layout and script bugs found in review"
17. "Clean up Settings, Debug Logs, permissions window, Dock previews and menubar code without changing behaviour"
18. "Clean up comments, dead code and naming in the events, window-tracking, switcher and system wrapper code, with no behaviour change"
19. "Fix the inactive-tab sweep restarting at id 0, an unthrottled observer rebuild loop, and off-main AX reads on AltTab's own windows"
20. "Bring window-model comments and Specs in line with the code, and pin a few untested rules"
21. "Clean up comments, names and dead code in the switcher's window model"

Or one message for all: "Fix the bugs a full code review found, apply the owner's review decisions, and clean up comments and dead code".

Verified at the end: `ai/build.sh`, `ai/test.sh` (1,191 tests, was 1,055), the Release compile; installed and relaunched
(3.8 MB). Nothing in this round was checked on screen.

Owner decisions taken (2026-12-04): keep `_exit(0)`; unreadable exception entries are skipped in memory and the stored
JSON is kept; bundle-id exceptions match at a dot boundary; the 2020 login-item migration is deleted; Settings keeps
overlay scroll bars (following the system squeezes its fixed-width pages by 17pt) and re-forces them; RTL titles take
their natural direction; native ⌘⇥ is turned off only for global shortcuts; Cancel is the reset dialog's default;
key repeat follows System Settings live; no change to the Mission Control read on dismissal.

**On-screen checks for this round** (on top of the list above):
- Shortcuts: launch with an ignore=.always app frontmost → AltTab's shortcut is dead there, alive after switching away;
  Settings › General › Reset restarts cleanly and ⌘⇥ shows only AltTab; hold ⌥→⌘⌥ with Cancel=⎋ and Close window=⇧⎋
  shows two alerts in turn (also from "Shortcuts in switcher"); recording ⌘⌥⎋ for Cancel shows an OK-only alert.
- Switcher: Shift + mouse wheel scrolls vertically; clicking a tile focuses it; window-button tooltips show; Up/Down
  from a middle tile lands toward the centre; App Name titles + windowless app → full-tile highlight; a Hebrew title
  "מה חדש?" puts "?" at the left, next to the icon; a "WWWW" or emoji badge is fully visible; drop shadow appears when
  a first capture lands; key repeat follows a System Settings change without relaunch.
- Tabs and windows: Finder tabs A→B→A quickly → no second tile; tear a tab out and drop it at the parent's frame → it
  leaves the group; stock Terminal second tab, then move a separate same-frame Terminal window to another desktop → it
  keeps its own tile; Finder Cmd+T bursts → one tile per window; restore from the Dock a minimized window AltTab wasn't
  tracking → no minimized indicator; a window opened over a fullscreen app shows up.
- Fullscreen exceptions: Remote Desktop fullscreen with the default exception, swipe back → Cmd-Tab goes to the
  remote; two displays, RDP fullscreen on one, click its windowed window on the other → AltTab works there.
- Resilience: `killall Dock` while busy → Mission Control detection, Dock previews and badges still work; lock >60s,
  unlock → windows listed and switching immediate; close repeatedly on a beach-balling app, switch away → instant.
- Settings: Exceptions summaries ("Hide: When no open window", "Ignore shortcuts: When fullscreen"), Bundle ID field
  (clear → beep + revert; another entry's id → that entry selected), `com.apple` shows the generic icon, a stored
  entry with `"hide":"9"` keeps the others and `defaults read` still shows the original JSON; the Exceptions divider
  spans the card; Appearance spacing matches General; Reset dialog: Cancel is default, Return and Escape cancel;
  change Show scroll bars to Always with Settings open → thin bars and layout kept; permission cards centred, the
  window resizes downward, Grant after Skip shows "Grant permission" at once.
- Debug logs: an other-Space window of a long-running app beyond AX id ~10k is acquired on attempt 2; on macOS 26+,
  `frameStatus:` lines from fullscreen windows on an inactive Space show whether a capture status filter would be safe.

**Known gaps, left by decision:** a minted tab switch delivered leave-first would show two tiles (every capture is
join-first; repro: generator seed 139 shrunk; possible live fix in `TestScenarioSimulatorSpecs.md`); a borrowed Space
still counts as a group's screen claim (the obvious fix makes the ghost flicker; needs a redesign); a corpse of an app
that pushes titles is only probed by the 5-per-pass backstop; the inactive-tab gate waves candidates through when the
requester has no surface row; the Debug Logs buffer grows without limit while the window is open (needs a size
decision); after a standalone tab read the reducer issues a WindowServer query nothing reads; generator seed 94 still
fails (two tiles for a 3-tab window).

## The owner and how to work with them

- They want **less code**: anything not needed can go. Upstream merges don't matter; the fork no longer merges
  upstream. To pick up an upstream fix, `git fetch upstream`, read it with `git show`, and write an equivalent change.
  Nothing is proposed upstream. Work on `master`; pushing to `origin` is allowed, `upstream` is fetch-only.
- Explain things **in plain language**, say why they matter, keep questions concrete.
- **Paid upstream features:** upstream's Pro code was deleted, never ported. Reimplementing a Pro feature is allowed
  only with the fork's own code, sparingly, after the owner approves that specific feature
  (`git show upstream/master:src/pro/ProFeature.swift` lists them).
- **Testing:** prove changes with the build, unit tests, snapshot mode (look at the pictures) and code reading. Say
  before each snapshot run that windows will pop up for about 30 seconds, and ask before quitting the installed copy.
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
  test scenario simulator (the safety net for window tracking).
- **Removed** (find originals with `git log upstream/master -- <path>`): the paid tier, Sparkle, AppCenter,
  translations, settings export/import, preference migrations, search, window preview, drag and drop, other
  switcher styles, extra shortcuts and Option+Tab, the preferences symlink warning, ⌘-drag icon removal, select-previous, vim keys, select-on-hover, cursor-follows-focus,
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
Settings page and sheet, the permissions window, Debug Logs, the Reset confirmation (cancelled) and About, then checks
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

## Cleanup round (2026-12-03, committed in 6fe90836)

An adversarial review ranked what to cut; the owner approved the list.
- **Claude guidance:** `AGENTS.md` trimmed (the triad rule became "a spec only where there are behaviour rules, no
  test-name lists"; the wrong `local.xcconfig` advice removed); `src/main-thread-ipc.md` cut to the call sites that
  still exist; the `audit-specs-tests` and `coverage-explore` skills, `src/coverage.md` and the coverage badges
  deleted; the `rework-comments` skill's unverifiable citations removed; this doc rewritten from 60 KB.
- **Config:** `CURRENT_PROJECT_VERSION` moved into `config/base.xcconfig`; `config/local.xcconfig` is no longer used.
- **Features removed (owner's choice):** the welcome popover (and the fresh-install record), the "Under cursor" and
  "App under cursor" filters, the bundled SF Pro font (Settings glyphs are system SF Symbols; the tile badge is
  `DockBadgeView`).
- **Startup recovery:** a refused event tap shows an alert (Try again / Quit) instead of auto-restarting with a
  persisted budget; losing Accessibility mid-session restarts once (see `StartupRecoverySpecs.md`).
- **ShortcutRecorder trimmed:** unused classes, non-English translations, pre-Mojave images and `vendor/scripts`.
- **Dead code and simplifications:** the CLI thread and crash-report queue, the focused-tab probe, most of
  `AxObserverHealth`'s unread state, `AttentionSettlePolicy` (folded into `AttentionDriver`), `AxQueryRouting`,
  live/pure duplicates in `Window`/`TrackedWindowState` (shared helpers now), multi-shortcut leftovers,
  unused `TableGroupView`/`LabelAndControl` API, the per-summon background-view swap, test-only app code.
- **Comments and specs:** stale comments fixed across `src/` (recording labels, removed symbols, history); specs
  reduced to prose rules.
- **Bugs fixed along the way:** a wake while the startup-failure alert is up no longer crashes (`CursorEvents`);
  `DockEvents.observe` no longer force-unwraps a failed `AXObserverCreate`.

Verified: `ai/build.sh`, `ai/test.sh` (1,054 tests), the Release compile check, and an independent Opus review of the
code changes (its one real finding, the wake crash, is fixed). A snapshot run matched the build from before the
round (identical `snapshot:` lines; Settings, Exceptions and the switcher look the same, the size glyphs sit about
1pt further from their labels), and the Dock hover check passed. Installed (3.7 MB, was 4.3 MB).

**Known, not fixed:** generator seed 94 is listed as known-failing in `TestScenarioGenerator` (132 passes since the
2026-12-04 round).

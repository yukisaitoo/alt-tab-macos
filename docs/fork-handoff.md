# Fork handoff

A personal fork of [lwouis/alt-tab-macos](https://github.com/lwouis/alt-tab-macos), forked at `950c1a4e` (upstream
v11.10.2). This note is what a new session needs to continue; history lives in `git log`.

## Where things stand

Done: the Cmd+Tab thumbnail switcher with a native macOS look, Dock hover previews (`src/dock-previews/`, using
the per-app window panel in `src/app-windows-panel/`), Settings trimmed to what the owner uses.

Check `git status` and `git log -1` first: the owner commits, sometimes with an earlier suggested message.

**Uncommitted at the time of writing (2026-12-03),** two rounds, with suggested messages:
1. Full-review follow-up: "Remove the leftover QA hooks and the unread tracking telemetry", "Limit the Dock preview
   to the screen's height and show how many windows didn't fit", "Keep onboarding done after Reset, make ⌘, open
   Settings, and remove dead menu and hover code", "Rewrite the README for the fork", "Remove the inert SwiftFormat
   config and make the font, project and snapshot scripts fail safely".
2. Cleanup round (see "Cleanup round" below).

**Not verified on screen (saved for one owner check at the end; the owner prefers not to test until then):** the
real keys; clicking a switcher tile and its window buttons (gray at rest, coloured on the selected or hovered tile);
left- and right-click on the menubar icon open the menu; the Dock panel's clicks, buttons, fade-in and "+N more"
label (every app had one window); sweeping quickly along the Dock shows no stale preview; hovering then clicking an
icon doesn't bring the preview back; moving into the preview while an auto-hidden Dock hides; an app with windows
on several Spaces under each "Windows from" choice; a hidden app; Mission Control open; About opened from the
menubar then closed hides AltTab; the menubar's Screen Recording items when that permission is off; the Exceptions
table with keyboard, + and −; ⌘, from About or Debug Logs.

**Open:** after Reset the app restarts without reopening Settings (`settingsWindowShownOnFirstLaunch` survives
Reset); reopen it if the owner wants that. Dock previews pick the first instance when one app runs as two processes
with two Dock icons. `DockEvents.observe` overwrites its statics on a Dock restart without removing the old
run-loop source.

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
  Exceptions list (prefix matching on bundle ID is intended; the Dock panel ignores the list on purpose), Dock
  previews (General → "Dock previews": on/off and "Windows from"), the permissions window, Debug Logs, Reset (in
  General → Troubleshooting), `Benchmark`, `MainThreadStall`, `MainThreadWatchdog`, snapshot mode, the test scenario
  simulator (the safety net for window tracking).
- **Removed** (find originals with `git log upstream/master -- <path>`): the paid tier, Sparkle, AppCenter,
  translations, settings export/import, preference migrations, search, window preview, drag and drop, other
  switcher styles, extra shortcuts and Option+Tab, select-previous, vim keys, select-on-hover, cursor-follows-focus,
  "Group apps", the under-cursor filters, Theme, animations, hide/quit buttons and quitting apps, the custom About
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
  `NSStackView` in the permissions window, `NSStackView`s in the Shortcuts when active sheet, and about 10
  main-thread watchdog stacks from closing sheets. Treat new lines as regressions.
- When adding a step that presses a button by title, match plain `NSButton`s only (`type(of:) == NSButton.self`).

**Xcode project:** every file is listed explicitly. `python3 scripts/xcodeproj/pbx_add.py alt-tab-macos.xcodeproj/project.pbxproj [--app] [--test] src/path/File.swift`
adds files (at least one flag); `pbx_remove.py ... File.swift [--group path] [--all-matches]` removes by basename
from every target. `*Specs.md` files aren't in the project.

**Shell:** zsh. An unquoted `$VAR` holding several words is not split, and `--include=*.swift` must be quoted.
`git rm` refuses files with local edits; use `git rm -f`.

**Local setup not in git:** a code-signing certificate named `Local Self-Signed` in the login keychain (created by
`scripts/codesign/setup_local.sh`). The version number lives in `config/base.xcconfig`.

## Cleanup round (2026-12-03, uncommitted)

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

**Known, not fixed:** generator seeds 94 and 132 are listed as known-failing in `TestScenarioGenerator`;
`TestInteractionModel.show()` says the per-window Space query reports a backgrounded tab's old Space, while the
measured capture in `TestScenarioSimulatorSpecs.md` says it returns `[]` (one of them is wrong).

Suggested messages, one per part: "Trim the Claude guidance and docs, and move the version number into the
committed config", "Remove the welcome popover, the under-cursor filters and the bundled SF Pro font", "Replace
the startup restart budget with a simple alert", "Remove unused ShortcutRecorder files, translations and the vendor
update script", "Remove dead code and simplify window tracking", "Fix stale comments and trim specs to behaviour
rules".

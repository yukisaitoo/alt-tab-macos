# Working in this codebase

The code rules are in `AGENTS.md`. This file is the how-to.

## Build and test

- `bash scripts/build.sh` builds the Debug app; `bash scripts/test.sh` runs the unit tests. Run both after a change: the
  `unit-tests` target has its own source list and never builds the app. App-only symbols it needs are stubbed in
  `src/_test-support/`. Warnings are errors.
- Filter the test output:
  `bash scripts/test.sh 2>&1 | grep -E "^\S+:[0-9]+: error|error: |with [1-9][0-9]* failures|Executed [0-9]{3,} tests|\*\* (BUILD|TEST)" | grep -v "\[Connection\]\|\[xpc\]" | sort -u`.
- `bash scripts/install.sh` builds Release and installs it as `/Applications/AltTab.app`, the copy in daily use (the
  login item points at it). Quit it first. Reinstalling at the same path keeps the permissions. Run it after any
  change that moves files: Release batches files differently from Debug, and its optimizer has crashed where
  Debug and the tests compiled fine (see `ExceptionMatcher.hidesWindow`).
- Release compile check without installing:
  `xcodebuild -project alt-tab-macos.xcodeproj -scheme Release -configuration Release -derivedDataPath <scratch dir> CODE_SIGNING_ALLOWED=NO`.
- **Debug and Release share the bundle id, so a Debug run reads and writes the real settings.** Before a check
  that changes them, back them up with `defaults export com.yukisaitoo.alt-tab-macos <file>` and restore with
  `defaults import`.
- Quit the installed copy before running a Debug build, or the two fight over the shortcuts. Smoke run:
  `open -n --stdout <log> --stderr <log> -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" --args --logs=debug`,
  wait for "Finished launching AltTab", then `kill -TERM <pid>` (a clean quit, which switches the system Cmd+Tab
  back on when the trigger is set to ⌘⇥ and had replaced it).
  `bash scripts/run.sh` does the same and streams the log.

## Snapshot mode (Debug only)

`bash scripts/build.sh && bash scripts/snapshot.sh <dir outside the repo>`. `src/debug/UiSnapshots.swift` walks the
switcher (dark and light), the app windows panel, every Settings page, the Shortcuts in switcher sheet, the
permissions window, Debug Logs, the Reset confirmation (never confirmed) and About, then checks Dock previews with
real pointer moves (never clicks). It takes about two minutes: windows pop up, it briefly hides the Dock-hovered
app, and beeps once. Don't touch the mouse while it runs.

- Each step saves `<name>.png` (layout) and `<name>-screen.png` (the real screen; judge the look from these).
- Self-checks log `snapshot: check <name>: ok`, `FAILED <facts>` or `skipped: <reason>`. To have none skipped,
  leave open: an app with 3+ windows, enough windows that the switcher scrolls and has 2+ rows, a running app with
  no window (not Finder), 5+ app icons in the Dock, and Dock previews on.
- Other expected `snapshot:` lines: one ambiguous-layout line per Settings page (`SettingsFlippedView`), an
  `NSTextField` one in About, one `NSStackView` in the permissions window, `NSStackView`s in the Shortcuts in
  switcher sheet, and some main-thread watchdog stacks from closing sheets. Treat new lines as regressions.
- Compare before and after: copy the unchanged build's `DerivedData/Build/Products/Debug/AltTab.app` to a scratch
  directory (name ending in `.app`), make the change, run
  `open -n --stdout <dir>.log --stderr <dir>.log -a <copied app> --args --logs=debug --benchmark snapshot <dir>`
  and `bash scripts/snapshot.sh <dir2>`, and diff the sorted `snapshot:` lines.
- A new step that presses a button by title must match plain `NSButton`s only (`type(of:) == NSButton.self`).
  Keys go to AltTab's own windows through `NSApp.sendEvent`, never as global events. Never signal another process:
  on macOS 27 a Dock sent SIGTERM exits cleanly and launchd does not restart it. To restart the Dock by hand, use
  `launchctl kickstart -k gui/$(id -u)/com.apple.Dock.agent`.

## Window-tracking scenarios

`testGeneratedScenariosStayCorrect` sweeps seeds `0..<150` of `TestScenarioGenerator` through every event
ordering. Changing the generator reshuffles what each seed produces, so name a scenario by its actions, never by
its seed. For a wider sweep, temporarily loop seeds `0..<1000` calling `TestScenarioGenerator.failure(_:_:)` and
list the failing ones; `shrink` reduces one to its smallest failing form. `knownFailingSeeds` is meant to stay
empty.

## Xcode project

Every file is listed explicitly. `python3 scripts/xcodeproj/pbx_add.py alt-tab-macos.xcodeproj/project.pbxproj [--app] [--test] src/path/File.swift`
adds a file, or an existing file to a target it's missing from (at least one flag);
`pbx_remove.py ... File.swift [--group path] [--all-matches]` removes by basename from every target. `*Specs.md`
files aren't in the project.

## Shell and local setup

- zsh: an unquoted `$VAR` holding several words is not split, and `--include=*.swift` must be quoted. `git rm`
  refuses files with local edits; use `git rm -f`.
- Not in git: a code-signing certificate named `Local Self-Signed` in the login keychain, created by
  `scripts/codesign/setup_local.sh`. The version number lives in `config/base.xcconfig`.

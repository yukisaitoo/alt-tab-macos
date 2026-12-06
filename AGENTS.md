# macOS development
- Don't use xcode directly to develop
- Use pure swift 5.8 code to make the app. No interface builder. No SwiftUI.
- Aim for compact code. Within methods, don't have groups of statements separated with newlines. When a block needs a comment to be followable, split it into a named sub-method instead, but don't wrap a single call in a one-caller helper.
- Use guard closes as much as possible to separate the happy-path under them
- Organize source files into folders. Folders should group files that change together, at the same pace (e.g. one feature)
- Put decision logic in pure, dependency-free code tested in a sibling `*Tests.swift`. Write a `*Specs.md` beside it only when the feature has behaviour rules or edge cases worth stating in prose; don't list test names in it.
- Favor low latency and responsiveness. Reuse objects, avoid wasting memory or I/O. Use observer APIs; don't poll.

# Main-thread IPC
Ordinary AppKit calls can be a synchronous XPC round trip: making a text field resign first responder froze a user's main thread for 3.0s. Assume any AppKit call that changes first responder, orders a window, or resizes one talks to another process. Evidence and audited call sites: `src/main-thread-ipc.md`.
- `NSResponder`/`NSCell` subclasses and `NSTextInputContext` are main-thread-only (AppKit asserts it), so the levers are ordering and deferral, not the off-main schedulers. `NSWorkspace` and `NSRunningApplication` are documented thread-safe and may run off-main; don't move them back.
- On the latency-critical paths (summoning, a keystroke while cycling, dismissal with focus), put the visible work first and the bookkeeping after it.
- A CoreAnimation transaction commits when the runloop turn ends, so `alphaValue`/`orderOut` don't reach the screen before that. Defer anything that can stall with `DispatchQueue.main.async` and re-check the state in the block.
- `MainThreadStall.step()` at the top of a main-thread function names it in the log when it runs long. Measure with it rather than guessing.

# Comments
The general rules are in the user-level instructions. In this repo, the outside-world facts worth a comment are macOS, CGS, SkyLight and AppKit behaviour; prefer measured evidence over recollection.

# Naming
- A file is named for the main type in it. Its tests are `<Type>Tests.swift` and its spec `<Type>Specs.md`, in the same folder.
- A type is named for what it is or decides, never for how it is built or tested, and carries no project prefix.
- Pure decision code ends in `Layout` (sizes and positions), `Policy` (whether, when or how often to do something) or `Resolver` (works out an answer from facts), unless a more exact noun exists (`ExceptionMatcher`, `PhantomWindowDetector`, `PermissionFlow`).
- Apple's types keep Apple's spelling (`AXUIElement`, `CGSSpaceID`). Our own types write the abbreviation as a word: `Ax`, `Ws`, `Cgs`.
- "Focus" means bringing a window forward. The highlighted tile is "selected".

# Identity and security
- The bundle id is `com.yukisaitoo.alt-tab-macos`. Never rename the app or change its icon: they stay AltTab's.
- No URL scheme, and nothing spawns a shell; don't reintroduce either.
- Library validation is on: a dynamic framework must be signed with the same certificate. Release is signed with
  `Local Self-Signed`, hardened runtime, no `get-task-allow`, not notarized.
- The vendored ShortcutRecorder (`vendor/ShortcutRecorder`) is locally modified (see its `UPSTREAM`); don't
  replace it wholesale.
- The fork no longer merges upstream. To pick up an upstream fix, `git fetch upstream`, read it with `git show`,
  and write an equivalent change. `upstream` is fetch-only.

# Workflow
- How to build, test, install, run snapshot mode and edit the Xcode project: `scripts/README.md`.
- After a change, run `bash scripts/build.sh` (the app) and `bash scripts/test.sh` (unit tests). Run both: the `unit-tests` target has its own source list and never builds the app target.
- Commit messages are one short, plain line describing the change for a user (e.g. "Remove Settings search and add a Debug snapshot mode for checking the UI"). The owner makes the commits; propose a message rather than committing

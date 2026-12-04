# macOS development
- Don't use xcode directly to develop
- Use pure swift 5.8 code to make the app. No interface builder. No SwiftUI.
- Aim for compact code. Within methods, don't have groups of statements separated with newlines. When a block needs a comment to be followable, split it into a named sub-method instead, but don't wrap a single call in a one-caller helper.
- Use guard closes as much as possible to separate the happy-path under them
- Organize source files into folders. Folders should group files that change together, at the same pace (e.g. one feature)
- Put decision logic in pure, dependency-free code tested in a sibling `*Tests.swift`. Write a `*Specs.md` beside it only when the feature has behaviour rules or edge cases worth stating in prose; don't list test names in it.
- Favor low latency and responsiveness. Reuse objects, avoid wasting memory or I/O. Use observer APIs; don't poll.

# Main-thread IPC
Ordinary AppKit calls can be a synchronous XPC round trip: `searchField.stringValue = ""` froze a user's main thread for 3.0s (#5981) by resigning first responder. Assume any AppKit call that changes first responder, orders a window, or resizes one talks to another process. Evidence and audited call sites: `src/main-thread-ipc.md`.
- `NSResponder`/`NSCell` subclasses and `NSTextInputContext` are main-thread-only (AppKit asserts it), so the levers are ordering and deferral, not the off-main schedulers. `NSWorkspace` and `NSRunningApplication` are documented thread-safe and may run off-main; don't move them back.
- On the latency-critical paths (summoning, a keystroke while cycling, dismissal with focus), put the visible work first and the bookkeeping after it.
- A CoreAnimation transaction commits when the runloop turn ends, so `alphaValue`/`orderOut` don't reach the screen before that. Defer anything that can stall with `DispatchQueue.main.async` and re-check the state in the block.
- `MainThreadStall.step()` at the top of a main-thread function names it in the log when it runs long. Measure with it rather than guessing.

# Comments
A wrong comment costs several times more than a missing one, for humans and agents alike. So write for low drift, not for low line count. A correct, non-obvious comment can be as long as it needs to be.
- Comment what the code cannot show: OS/API behaviour (macOS, CGS, SkyLight, AppKit), measured timings, private-API notes, invariants, and why a guard that looks removable isn't. Prefer measured evidence over recollection.
- Don't comment what the code already says. Don't narrate history: no "this used to be X", no reverted approaches, no commentary on earlier comments. If a past bug is the reason a constraint exists, name the test that pins it instead.
- State each rule once, at the widest scope it applies to. Restating it further down is what makes two copies drift apart.
- One intent per comment, and keep it short. Split a paragraph that mixes a rule, its history, and an aside.
- When you change code, re-read the comments around it. Updating them is part of the change, not a follow-up.
- Run `/rework-comments` to audit or rework comments across a file, a folder, or all of `src/`.

# Workflow
- After a change, run `bash ai/build.sh` (the app) and `bash ai/test.sh` (unit tests). Run both: the `unit-tests` target has its own source list and never builds the app target.
- Commit messages are one short, plain line describing the change for a user (e.g. "Remove Settings search and add a Debug snapshot mode for checking the UI"). The owner makes the commits; propose a message rather than committing

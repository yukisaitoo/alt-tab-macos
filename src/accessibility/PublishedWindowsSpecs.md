# PublishedWindows — Specs

## Summary

`PublishedWindows` is the pure kernel behind `AXUIElement.windowsIncludingKeyAndMain`, the ONE batched AX
read `WindowElementAcquisition` makes per process before it falls back to `windowsByBruteForce`. It owns two
things: the attribute list that read asks for, and how the three answers fold into one list of window
elements.

## Why the app hides other-Space windows, and where it does not

`-[NSApplication accessibilityWindowsAttribute]` (read off the macOS 26.6.2 disassembly) is:

1. if the app is hidden, enumerate `_hiddenWindows` — no Space involved;
2. otherwise ask the WindowServer
   `windowsWithOptions:0x2a2 onSpaces:(currentManagedSpaces ∪ allUnmanagedSpaces) forConnectionID:<own cid>`,
   and map each returned wid back through `-[NSApplication windowWithWindowNumber:]`;
3. either way, append every `isMiniaturized` window from the app's complete `[self windows]` list;
4. `NSAccessibilityUnignoredChildren`, which is where the AX ids get minted.

So the omission of other-Space windows is not an accessibility policy and nothing in a request can influence
it — not the requester class, not a parameterized attribute, not a bulk hierarchy call (~30 candidate
reverse brokers were surveyed and all failed). It is step 2's space list, and that is all.

`kAXFocusedWindow` and `kAXMainWindow` do not go through step 2. Each is an `objc_loadWeak` of
`NSApplication._keyWindow` / `._mainWindow`, a `respondsToSelector` check, and a return: no Space query, no
`isVisible` test, no WindowServer call.

The public getter it resembles disagrees with it, which makes it look like it cannot work. Measured on the
same build:

```text
after deactivate: active=false keyWindow=nil mainWindow=nil
                  AXFocusedWindow="keyalive fixture" AXMainWindow="keyalive fixture"
```

`-[NSApplication keyWindow]` guards on the app being active and returns nil for a background app; the AX
attribute reads the same ivar unguarded. And with the window moved off-Space:

```text
target wid=115299 spaces=[3] currentSpaces=[4]
kAXWindows      = [115300]                     <- filtered out
AXFocusedWindow = wid=115299 role=AXWindow title="TARGET (moved off-Space)"
```

That is a genuine other-Space `AXWindow` root obtained by one attribute read: no AXUIElementID enumeration,
no cached element from an earlier process, no state change of any kind.

## What it is worth

**One window per app**, since `_keyWindow` and `_mainWindow` are usually the same window and there is no
third ivar. It shrinks the brute-force sweep; it does not replace it. It is free: the same
`AXUIElementCopyMultipleAttributeValues` round trip that already fetched `kAXWindows` fetches all three.

Two more exemptions in the filter above need no code, because they already land in the `kAXWindows` half of
this same read: an other-Space **minimized** window (step 3 is unconditional) and every window of a **hidden**
app (step 1). Neither should ever reach the sweep.

## The rules

`merge(windows:focused:main:)`:

1. **Order is `kAXWindows` first, then focused, then main**, so the result is deterministic and the
   Space-filtered answer keeps priority when a wid is reachable both ways.
2. **Duplicates are dropped**, keeping first occurrence. `kAXWindows` really does repeat elements (Mail
   starting at login), and focused/main are normally already in it for a current-Space app, so the common
   case must not grow the list at all.
3. **A nil `windows` is "the app did not answer that attribute", not "no windows"** — focused/main still
   count.
4. **An empty `windows` is not an empty answer.** An app with every window on another Space returns `[]`
   there and still names its key window. Returning early on empty would silently delete this whole feature.
5. **All three nil** → `[]`, and the caller falls through to the brute-force.

`attributes` must hold exactly `kAXWindows`, `kAXFocusedWindow` and `kAXMainWindow`. Their order does not
matter: the read maps each answer back by its key.

## Why there is no wid → AXUIElement shortcut (and what we do instead)

The AX↔wid bridge is strictly one-directional (`_AXUIElementGetWindow` is element→wid, a Mach MIG call
resolved by the target app; there is no reverse routine, no window-by-id parameterized attribute, and the
remote token carries an opaque app-internal id, not a wid — all RE-confirmed). So an AX element for an
other-Space window can generally only be obtained by enumerate-and-match (the
`_AXUIElementCreateWithRemoteToken` brute-force). Elements are therefore acquired lazily and cached. The
inventory sweep (`Applications.refreshWindowsViaWindowServer`) groups every missing wid by process: one batched attribute read resolves its current-Space
subset plus the app's key/main window — `kAXFocusedWindow` and `kAXMainWindow` are the two window attributes
AppKit does NOT put behind the Space filter, so they name an other-Space root for free — then one targeted
brute-force shares a 250ms budget across whatever is left. Exact event-driven discovery still asks for one
wid. A window backed only by an exact attention signal plus its WindowServer row can still be shown and
focused; actions needing an AX element self-heal after acquisition succeeds.

There is one route that is not a lookup at all. Every AX notification arrives holding the element of the
window it is about, and nothing in AppKit's posting path consults a Space, so a window `kAXWindows` hides
still hands its element over when the app announces it (measured cross-process).
`Applications.applyObservedElement` adopts that element for a window
that has none, after a role check — a notification may name a descendant, whose wid is its window's. It is a
push, so it only reaches windows that speak: it shrinks the brute-force population rather than replacing it.

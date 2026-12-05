# Main-thread IPC

The rule is in `AGENTS.md`; this file is the evidence behind it and the audited call sites. Audit and probes
from macOS 26.6.2 (2026-09-02).

## What is thread-safe

**Main-thread-only, enforced at runtime.** `NS_SWIFT_UI_ACTOR` sits on `NSResponder`, so `NSWindow`, `NSView`,
`NSControl`, `NSTextField` and `NSApplication` are `@MainActor`. Apple's Main Thread Checker swizzles every
method on classes descending from `NSResponder`, `NSCell` and `NSTextInputContext`, minus a short whitelist
(`postEvent:atStart:`, `stopModal`, `lockFocus`, …) that nothing here calls on a critical path.

**Documented thread-safe.** `NSRunningApplication` is `NS_SWIFT_SENDABLE` and its header says its properties
are returned atomically; `NSWorkspace.runningApplications` says it may be called from background threads.
Neither is swizzled by the checker. So LaunchServices reads off main (`Application.fetchAppIcon` on
`screenshotsQueue`) are correct by contract. Moving them back onto main would be the mistake.

**Probe** (a standalone `swiftc` app with a live `NSSearchField`, each call from a background queue, one per
process):
- `field.stringValue = "hello"` deadlocks: an ABBA inversion between the text-storage lock and the
  CoreAnimation commit on main. AppKit's internal text locking builds the deadlock rather than preventing it.
- `window.makeFirstResponder(...)` throws `NSInternalInconsistencyException` inside
  `-[NSTextView resignFirstResponder]` (the #5981 path).
- `window.orderOut(nil)` traps: `NSWMWindowCoordinator` calls `_os_crash("Must only be used from the main
  thread")`.
- `NSWorkspace.frontmostApplication` (0.58ms), `runningApplications` (0.10ms),
  `NSRunningApplication(processIdentifier:)` (0.14ms), `bundleURL` + `isHidden` + `icon` (56ms) and
  `activate(options:)` (8.5ms) all ran off main with no complaint.
- On main with a live input context, `makeFirstResponder(nil)` took 62.9ms.

## Levers, in order of how often they apply

1. **Reorder** so the stall lands after the visible work: `App.beginHideUi` hides the panel and sends the focus
   request; `finishHideUi` runs AppKit and event-tap cleanup on a later main-queue turn, cancelled by a new
   summon.
2. **Defer one runloop turn** (`DispatchQueue.main.async`, re-checking state in the block).
3. **Cache** a value already maintained from notifications (`Applications.frontmostPid` instead of
   `NSWorkspace.shared.frontmostApplication`).
4. **Move off main**, only for Foundation, CoreGraphics, `CGS*` reads, AX calls and `NSWorkspace` /
   `NSRunningApplication`, through the three schedulers.

The first summon of a launch costs about 60ms more than later ones (first contact with real window content:
`updateItemsAndLayout` 22–29ms vs 2–6ms). Pre-laying out the recycled tiles at launch was measured and moved
none of it.

## Audited call sites on the critical paths

Cycling with the keyboard: no step over 1ms across 25 scripted cycles. The risk is in summon and dismissal.

| Call site | Path | Measured | Treatment |
|---|---|---|---|
| `TilesPanel.show`: `makeKeyAndOrderFront` (still at alpha 0; `reveal` sets `alphaValue` later) | summon | 14ms first, 7ms after (measured with both) | unavoidable: it gives the switcher the keyboard |
| `TilesPanel.updateContents`: `setContentSize`, `setFrameOrigin` | summon | under 4ms; the real cost is our own layout | a layout problem if it ever matters |
| `TilesPanel.orderOut` | dismissal | 3–9ms | unavoidable, visible work |
| `KeyboardEvents.updateEscapeAbsorptionTap`: `tapIsEnabled` + `tapEnable` | dismissal | 0–8ms | in `finishHideUi` |
| `CursorEvents.toggle`: `CGEvent.tapEnable` | summon, dismissal | under 1ms | fine |
| `Windows.voiceOverWindow`: `makeFirstResponder(tile)` | each refresh | 0.10–0.16ms (no input context on a tile) | already deferred 10ms; skipped unless VoiceOver is on |
| `Window.focus`: `NSWorkspace.shared.frontmostApplication` | dismissal, cross-Space only | 0.58ms | left on main: it must be sampled before the focus request for the #5586 origin-Space repair |
| `Windows.updatesBeforeShowing`: `Spaces.refresh` | summon, mid-Space-transition only | 0.1ms p50 (#5864) | bounded |
| `NSScreen.withActiveMenubar`: `CGSCopyActiveMenuBarDisplayIdentifier` | summon | one call | fine |
| `MissionControl.state()`: `CGWindowListCopyWindowInfo` | summon, dismissal (focus) | 0.245ms p50 per read, in isolation | cached; reads only while a surface change is settling or a gesture is up (`MissionControl.swift`) |

`CursorEvents` is the only event tap whose callback runs on main (it hit-tests views). When main stalls, macOS
can disable it with `tapDisabledByTimeout`, so hover and clicks go dead in the switcher. Its callback re-enables
the tap on `.tapDisabledByTimeout`/`.tapDisabledByUserInput` while it should be on; `reEnableTapIfNeeded` covers
wake, where the tap can be disabled without a callback.

**Allowed to block** (nothing the user is mid-gesture for waits on them): `SystemPermissions` checks on
`permissionsCheckQueue`; `Application.fetchAppIcon` / `Applications.updateAppIcons` on `screenshotsQueue` (56ms
first read per process, so it must stay there); thumbnail capture on `screenshotsQueue`; window commands on
`accessibilityCommandsQueue`; `UserDefaults` reads through `CachedUserDefaults`; Settings UI.

## Measuring

`MainThreadStall.step()` at the top of a main-thread function logs it when it runs past
`MainThreadStall.thresholdInMs`. Every number above came from lowering the threshold to 1ms and adding marks
around single statements.

# windowserver — the physical window plane

This layer tracks the facts the **WindowServer (SkyLight/CGS)** owns. It does not track attention. The split
is deliberate: the WindowServer remains available when an app is wedged and is authoritative for physical
window state, while AppKit is the only component that knows which window inside a process is key. The
attention plane is documented in [`../window-tracking/AttentionOrderSpecs.md`](../window-tracking/AttentionOrderSpecs.md).

## The boundary (what comes from where)

- **Physical plane → WindowServer.** Existence, geometry, z-order/level, Space membership, ordered-in,
  minimize, fullscreen, and a fallback title come from SLS events plus batched queries. Notification 808
  reports a focused/front-window change, but it is not attention: it lags accessibility, never names a window
  AX hadn't already named, and fires once per on-Space window on an activation, so it cannot move MRU (see
  `WindowEventReducer.windowFocused`).
- **Semantic plane → one app-level AX observer per process.** Focused/main-window notifications and title
  changes are push signals. There is no observer per window. AX reads remain for discovery-time subrole,
  user-visible title, tab detection, the initial per-app focus seed, and the one factless activation. AX
  actions (raise/minimize/close/fullscreen) also remain. Focused/main selects a known group's representative;
  it does not prove full tab membership, which remains a composite of AXTabGroup reads and physical fallback.
- **Focus order → the attention model.** `NSWorkspace` names the front process; AX and the type-13
  cross-app click name a window inside a process. AltTab's own switch names nothing until the OS reports it.
  Only a committed attention decision or a structural repair may write MRU. MRU picks the preselected tile and
  the tab a group draws; tiles are drawn by Space or by name.
- **Accessibility permission is still required** — focusing another app's window is permission-gated
  regardless of AX-vs-SLS. The win here is reliability and no observer churn, not fewer permissions.

## The pieces

| file | kind | role |
|---|---|---|
| `../events/WindowServerEvents.swift` | impure | installs the SLS notify-proc tap; the physical-state source; `route` turns each notification into a reducer input |
| `WsEventRouting` (triad) | pure | decode a raw notification id → `Notification`; `WsEventIngress` coalesces move/resize bursts per wid between semantic events |
| `WsWindowState` (triad) | pure | decode raw SLS fields (attrs/tags/spaceMask) → on-screen/minimized/fullscreen |
| `WindowServerQuery.swift` | impure | the "one big SLS call": batch-query the WindowServer → `[WsRawWindow]` |
| `WindowSurfaceInventory` (triad) | stateful, main thread | every WindowServer surface from the latest snapshot, including non-switchable ones, and which surface represents a window; its helpers (`WindowQueryGuard`, `WindowParentChain`, `CaptureArea`) are pure |
| `PublishedWindows` (triad) | pure | the attributes of the one batched AX window read per app, and how its three answers fold together |
| `WindowElementAcquisition.swift` | impure | resolves an AX element for a wid, current-Space or by brute force |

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

## Pure vs impure

Pure kernels are co-located triads (`Foo.swift` + `FooSpecs.md` + `FooTests.swift`), compiled into both the
app and `unit-tests` targets, holding no state and doing no IPC. `WindowSurfaceInventory` shares the layout but
holds the main-thread snapshot state; only its helpers are pure. Impure executors (the tap, the query, the
acquisition) do the IPC and are verified at runtime.

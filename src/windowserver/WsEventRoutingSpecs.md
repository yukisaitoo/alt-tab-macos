# WsEventRouting — Specs

## Summary

`WsEventRouting` is the pure decision layer for incoming WindowServer notifications: it decodes a raw
notification id into a known `Notification`, maps each to the model `Action` it implies, and exposes one
fact the dispatcher needs (whether the payload carries a Space id). It
holds no state and does no IPC — `WindowServerEvents` turns these decisions into model mutations. Any id
outside the confirmed map (heartbeats such as 1502/1503/1322) decodes to nil.

## Reverse-engineered id map (the evidence)

Established live on macOS 26 by registering `SLSRegisterConnectionNotifyProc` across a wide id range and
driving each change: 806 moved, 807 resized, 811 created, 804 destroyed, 815/816 ordered-in/out, **808 the
focused/front window changed (confirmed cross-app and intra-app)**, 1325/1326 added/removed-from-Space,
1329 current-Space, 1401 active-Space. Notes that shape the actions:
- **Minimize is not its own event** — minimizing emits 816 (ordered-out), same as hiding; the action is
  `refreshVisibility`, after which `WsWindowState` reads the minimized bit.
- **Space notifications (1325/1326) carry `(spaceId, wid)` in the payload** — membership is free, no query.
- **Created (811) ⇒ `acquireAndDiscriminate`** — the wid may be untracked; we must obtain its AX element
  and run `WindowAdmissionResolver` before showing it.

## Ingress coalescing (`WsEventIngress`)

- Repeated move/resize reports for one wid collapse to the latest report; another wid keeps its own slot.
- Focus, order, lifecycle and Space events split the coalescing segment, preserving the exact sequence on
  both sides: geometry never crosses a semantic edge.
- A drained batch cannot absorb a later event.
- A coalesced batch retains the resize classification with the last payload and time, so a following move
  cannot hide the discovery bypass a resize earns.

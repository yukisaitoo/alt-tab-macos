# Move-triggered discovery

An untracked surface can be a real window still being prepared, or an auxiliary popup that will never be
switchable. Moving the latter every display frame must not repeatedly enumerate its app's accessibility
windows (#6147). On macOS 27 the reporter's 300×200 nonactivating borderless panel reproduced an
`auxiliarySurface` rejection after almost every frame of a 350ms glide.

The first untracked move reserves discovery immediately. Further moves of that wid within one second
emit nothing, including while discovery is still in flight. Later movement retries with fresh evidence;
there is no timer or permanent rejection cache. Only move-triggered discovery is limited.

Rules:

- A rejected popup moving at 60Hz discovers three times in three seconds; in-flight requests have the same cap.
- Creation does not spend the first move, so a 0×0-created window can finish setup. Resize always bypasses
  the cap and re-arms the next move. Ingress preserves a resize even when a later move replaces its payload.
  Size is admission evidence: a 0×0 or undersized surface can grow into a destination on any frame of its
  opening animation, and the event carries no size for an untracked wid, so a growing window cannot be told
  from an animating popup here. The price is that a rejected surface animating its size is not capped: it
  discovers once per AX round trip while it resizes.
- Focus and order-in bypass the cap, allowing changed semantics to be observed immediately. Later movement
  alone can also discover changed semantics after the second has elapsed.
- Admission clears the entry. Tracked windows always refresh their WindowServer state on geometry events.
- Destroy and create clear the entry before wid reuse. A Space transition clears all entries, ignores
  transient geometry and leaves the first post-transition move eligible.
- Windows have independent entries. Expired entries are removed on the next eligible move, and a hard
  256-entry cap evicts the oldest attempt if destroy events are missing. Eviction only permits an earlier retry.

## Landing of a window already tracked

A window tracked before accessibility described it (kept on WindowServer evidence, or admitted by attention)
lands with `newlyTracked: false`. That landing reconciles only when it consumes untracked state or clears a
stale minimized flag. A tab membership or tab-count change it makes otherwise waits for the next WindowServer
event to run geometry and group normalization.

## Event-driven acquisition reaches the current Space only

`Applications.discoverWindow` acquires through the app's current-Space window list plus its key and main
windows, never the brute-force sweep. A window an app opens in the background on another Space is therefore not
acquired from its creation events, even though `AXWindowCreated` hands over its element (held 2s by
`Applications.applyObservedWindowCreated`, only to rebind after a successful acquisition): the bounded retries
fail and the window waits for the next inventory sweep, normally the next summon. The held element is not used
to acquire on its own, because an inactive tab created in the background can be missing from the current-Space
read in the same way, and adopting it outside `discoverInactiveTabs` would skip the Space override tab adoption
needs.

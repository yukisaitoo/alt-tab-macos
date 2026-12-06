# WindowCaptureEvents — Specs

## Summary

One-shot window screenshots for thumbnails. macOS 26+ captures through ScreenCaptureKit
(`WindowCaptureScreenshots`); older versions capture through the private `CGSHWCaptureWindowList`
(`WindowCaptureScreenshotsPrivateApi`). `WindowThumbnails.refreshAsync` says why.

## SCK API selection (macOS 26+)

Two public one-shot APIs exist, each broken differently:

- `captureSampleBuffer` returns a zero-copy IOSurface, but Apple implements each call by creating and
  destroying a capture stream. On some machines that churn leaks WindowServer memory until macOS
  force-logs-out the session (#5786). Each call also emits WindowServer `Creating sharing context` events
  and `Screenshots via streams are inefficient` warnings.
- `captureScreenshot` (new in macOS 26) creates no per-call stream (zero of the above events), but:
  - it fails with `SCStreamError -3811` for a fullscreen window whose Space is not frontmost (it succeeds
    when that Space is frontmost, and for minimized, other-Space, and partially-offscreen windows);
  - it fails with the same `-3811` for a background tab, the off-screen window behind a tab group's active tab
    (measured on macOS 27 with Terminal tabs; the active tab captures). So a tab's thumbnail has to be taken while
    it is the active one (`WindowThumbnails.captureFocusedInBackground`);
  - it returns a copied `CGImage` instead of an IOSurface, which measurably slows full-resolution captures
    of large windows (at thumbnail sizes it is slightly *faster* than `captureSampleBuffer`).

Routing: `captureScreenshot` for every non-fullscreen window. Fullscreen windows use `captureSampleBuffer`
because the screenshot API fails when their Space is inactive.

## Work bounds

- Only one non-expired discovery generation runs at a time. Requests arriving while it runs are deduplicated by
  wid. A request missing from a snapshot started before it arrived remains queued for the next discovery.
  A request already present at discovery start is drained even if absent, so nonexistent windows cannot
  trigger an endless retry. A late request present in the returned snapshot captures at once.
  The cache and request generations are published under the discovery lock before another read can start.
  Failed discovery uses the same generation rule, with no available windows. After five seconds without
  a completion, the watchdog expires that generation by the same rule. It does not retry covered requests
  indefinitely; late requests get their own generation, and a future ordinary refresh can retry expired
  requests. A late callback cannot publish a stale cache or finish a newer generation. Successful callbacks
  cancel their watchdog. At most one generation is live; calls the watchdog expired cannot be cancelled and can
  still be outstanding, so a wedged replayd can accumulate one per 5s.
- Repeated requests for a covered missing window merge without extending its retry; merging keeps the
  higher priority.
- A window that a successful discovery covered but didn't list (an app can make a window unshareable) is not
  sent to discovery again for 10 seconds, so each refresh that includes it doesn't start a full discovery. A
  discovery that lists it in the meantime fills the cache, and the cache is read first.
- Only discovery writes the cache. The Screen Recording check's own `SCShareableContent` call keeps its answer
  to itself: that call isn't cancelled at its timeout, so a late answer would replace a newer cache.
- The pending discovery set (covering both the in-flight and the next generation) and the asynchronous capture
  wait list each cap at 256 entries. A prioritized request can evict a non-prioritized pending discovery; excess work is logged
  and dropped, relying on the next ordinary refresh rather than allowing an exotic desktop to grow queues
  without limit.
- The quit drain waits for every capture sent and not answered. One the watchdog gave up on counts for 30s
  after that, so a late answer during a quit is still waited for while a capture lost for good doesn't make
  every later quit wait the full 5s.
- The capture gate permits at most 2 requests in flight (`ActiveWindowCaptures.maxInFlight` has the
  measurement). A thumbnail-only request is checked
  again when it reaches that gate, so work queued for a switcher session that has since ended does not
  reach the OS.

## Summon

- A burst is enqueued in the caller's order with the on-screen tiles first (`CaptureOrder`). The switcher passes
  its tile order, so the window the user was just in is captured first, unless ScreenCaptureKit doesn't know it
  yet (a new window waits for discovery behind the known ones) or its per-window 200ms throttle defers it.
- The switcher is ordered front and key at the press but stays invisible until that window's capture lands, at
  most 100ms, so keys pressed meanwhile reach it. A window that kept changing while
  the switcher was closed (a playing video) would otherwise open on the frame from the last summon and then
  jump. It shows at once when that window isn't sent for capture (windowless app, no Screen Recording, screen
  locked, mid-restore). A partial frame that is refused doesn't count; the timeout shows it. A summon right after
  a switch still waits, though the throttle may hold its capture back: the owner prefers the wait to a frame jump.
- Released before then, the switcher never appears; the focus still happens.
- Captures landing after the switcher is shown replace the tile's image at once, with no transition. The Dock
  previews wait the same way (`AppWindowsPanelSpecs.md`).

## Edge cases

- **Stale fullscreen state**: `isFullscreen` is snapshotted on the main thread when the burst is built, so
  a window mid-transition can be routed to `captureScreenshot` and fail with -3811. Deliberately no
  fallback/retry: the thumbnail keeps its previous contents and the next refresh re-routes
  (`captureScreenshot` says why).
- **The frame status is not trusted**: a `captureSampleBuffer` frame is shown whenever it has an image,
  whatever its `SCFrameStatus`. Upstream fell back to the image buffer when it moved from `captureImage` to
  this call (2bce0d2d), which suggests the strict complete-or-started check refused real frames, and a
  fullscreen window on an inactive Space (the one case this path serves) may plausibly report idle. A
  status of idle, blank or suspended is logged at debug level, so a real capture can show whether refusing
  those would be safe.
- **Privacy attribution cost is API-independent**: both APIs flip replayd's screen-capture attribution
  (~4 `updateScreenCaptureDidStart` events per capture) and cost systemstatusd the same CPU (measured
  within 2%). Switching APIs fixes the WindowServer leak, not the per-capture attribution overhead.

## Measurements (2026-07-11, macOS 26.5.1, M-series, 29-window payload, 10 switcher cycles per run)

| per run (~355 captures) | captureSampleBuffer | captureScreenshot |
|---|---|---|
| WindowServer sharing contexts / warnings | ~355 / ~355 | 0 / 0 |
| capture latency mean (thumbnail sizes) | 706 ms | 644 ms |
| capture latency mean (full-res, ≤5.2 MP) | 709 ms | 664 ms |
| replayd CPU | 2.0 s | 1.8 s |
| systemstatusd CPU | 4.8 s | 4.7 s |
| failures | 0 | only fullscreen-on-inactive-Space, always -3811 |

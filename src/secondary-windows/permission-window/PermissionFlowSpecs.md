# PermissionFlow — Specs

`PermissionFlow` turns the two `PermissionStatus` values into the permissions window's sequence: the live step,
each card's state, the waive option, the grant-after-skip offer, and the bottom bar's main button.
`PermissionStartup` decides what a queued pre-startup permission check does when it reaches the main thread.

## Rules

- **Accessibility is step 1, always**, and mandatory: nothing works without it. The window offers no quit button;
  closing it (Cmd-W) before the permissions pass quits AltTab.
- **Screen Recording is waivable.** `.skipped` ("Continue without thumbnails", persisted as
  `screenRecordingPermissionSkipped`) resolves the step exactly like `.granted`. Only the card tells them apart:
  "Skipped" with an orange minus badge instead of "Allowed" with a green checkmark, plus the grant-after-skip link
  (below).
- **`.skipped` never resolves Accessibility.** `AccessibilityPermission` never reports it, and `PermissionFlow.liveStep`
  treats any non-`.granted` Accessibility value as missing.
- **Card state is positional.** The live step is expanded; a step not reached yet is `.upcoming` even with the same
  status it has while live; a resolved step is `.done`, including while an earlier step is live again.
- **State is derived from status, never from a stored cursor**, so revoking Accessibility walks the window back to
  step 1 instead of stranding it.
- **Waiving is offered only while Screen Recording is the live step.**
- **A skip can be undone** from its card ("Grant permission" next to "Skipped") or the menubar callout, which makes
  the step live again at once, before the background permission check confirms it. Not offered while Accessibility
  is missing.
- **The window outlives launch.** At launch it closes by itself once complete; reopened from Settings (General →
  Troubleshooting → Permissions) or the menubar callout, its main button reads "Close" when nothing is live, "Grant
  permission" otherwise.

## Queued startup checks (`PermissionStartup`)

Permission reads and main-thread presentation finish in either order, so each queued action re-reads live state:

- Incomplete when checked: show the window, unless startup has begun or permissions completed meanwhile.
- Complete when checked: start, unless startup has begun; if permissions were revoked meanwhile, schedule a fresh
  check instead.
- The start action sets the startup latch before closing the window and continuing launch, so at most one start
  happens however many checks were queued. Revocation after startup belongs to `StartupRecovery`.

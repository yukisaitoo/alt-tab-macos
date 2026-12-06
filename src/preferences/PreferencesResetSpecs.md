# PreferencesReset — Specs

"Reset all settings" (Settings › General › Troubleshooting) wipes AltTab's preferences domain and restarts.

- **Every setting goes back to its default.** The whole domain is removed, so settings added later are reset
  too without being listed anywhere.
- **One marker is kept:** `screenRecordingPermissionSkipped`, so the permissions window doesn't ask again for a
  permission the user already declined.
- **The restart opens Settings, centred, like a first launch.** `settingsWindowShownOnFirstLaunch` and the saved
  window frame are wiped with everything else.
- **A marker never set stays unset.** Only saved values are written back, never a registered default.

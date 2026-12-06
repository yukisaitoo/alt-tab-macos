# Startup recovery

AltTab needs three event taps (keyboard, Escape, mouse). macOS can refuse one even while Accessibility is
granted; without the grant, launch stops earlier, at the permissions window.

- **A refused tap** stops the rest of startup (`App.continueAppLaunchAfterPermissionsAreGranted` checks
  `isRecovering` after each tap step), blocks the switcher, and shows an alert: Try again starts a fresh
  process, Quit exits. It never restarts on its own: when the failure persists, an automatic restart relaunches
  forever. The system Cmd+Tab is still on at that point: a ⌘⇥ trigger only switches it off later in startup.
- **Accessibility revoked while running** restarts at once. The new process stops at the permissions window
  before creating any tap, so it can't loop, and quitting switches the system Cmd+Tab back on if a ⌘⇥ trigger
  had switched it off.
- A second failure in the same process does nothing more.

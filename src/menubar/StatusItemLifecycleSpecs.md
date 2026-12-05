# Status-item lifetime

- **Hidden means no status item.** A launch with the icon hidden never creates one, even temporarily. Hiding an
  existing icon stops its visibility observation, calls `NSStatusBar.removeStatusItem`, and drops the reference.
  Only setting `isVisible = false` keeps the status-item window, which was reported to block Apple-menu clicks
  on macOS 15.8.1 (#6142).
- **Showing creates an item only when there is none**; an existing one is updated in place. A new item gets the
  menu and its image before its removal is observed. The image is applied while the item is being created:
  applied later, `button.image` lands after the WindowServer has laid the menubar out at its imageless default
  size, invalidating `NSStatusBarContentView` mid-update, and AppKit detects a layout recursion
  (`_NSDetectedLayoutRecursion`).
- **The menu outlives the item.** It is built once, whether or not the icon is shown, so Settings and preference
  callbacks work while hidden, and a recreated item gets the same menu, Screen Recording warning included.
  `Menubar.refreshPermissionCallout` shows or hides that warning after each permission check, and re-applies the
  cached status on each menu open.
- **⌘-dragging the icon off the menubar** hides it: the removal runs on the next main-queue turn, outside
  AppKit's KVO callback, then the hidden preference is saved and the Settings switch updated. A newer preference
  change or a replaced item cancels a queued removal. Removing the item ourselves stops the observation first,
  so it is never taken for a ⌘-drag.

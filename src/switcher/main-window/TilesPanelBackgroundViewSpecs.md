# Switcher panel background — Specs

No unit tests: `NSGlassEffectView` needs macOS 26 at runtime, and CI runs on macOS 15.

## Summary

The switcher panel's background is one of two effect views, picked by `requiredEffectViewKind()`: frosted
(`NSVisualEffectView` with the `.hudWindow` material, macOS 25 and earlier) or regular glass
(`NSGlassEffectView`, macOS 26+). Both follow the system's light or dark mode. `TilesView` caches one instance
per kind and calls `updateAppearance()` on reuse, so anything that varies with size has to be re-applied there
rather than at construction. The per-app window panel uses the same factory, with the `.popover` material below
macOS 26.

## Manual scenarios

- **Glass corners clip to the glass shape** — the backing layer clips to the same continuous corner
  radius as `NSGlassEffectView`, which bounds the rectangular corner artifacts of
  [#5757](https://github.com/lwouis/alt-tab-macos/issues/5757). Summon and dismiss the switcher repeatedly
  (36pt corners on macOS 26+, 20pt before) under each Size. Inspect all four corners in light and dark
  appearances, including against contrasting backgrounds. Selection and scrolling stay usable.
- **Recheck on later macOS builds** — this works around a rendering bug rather than identifying it.
  Disabling the window shadow, allowing glass layout, and clipping to a rectangle all failed to fix it.
  Confirm the artifact is still there before keeping the rounded clip.

# Switcher panel background — Specs

No unit tests: the glass branch needs `NSGlassEffectView`, which exists only on macOS 26+.

- **One of two effect views**, picked by `makeEffectView()` from the macOS version: regular glass
  (`NSGlassEffectView`) on macOS 26+, frosted (`NSVisualEffectView`, `.hudWindow` material) before. Both follow
  the system's light or dark mode. The per-app window panel uses the same factory, with the `.popover` material
  below macOS 26.
- **Made once, reused.** `TilesView` keeps one instance and calls `updateAppearance()` on reuse, so anything that
  varies with size is applied there, not at construction.
- **Glass corners clip to the glass shape.** The backing layer clips to the same continuous corner radius as
  `NSGlassEffectView`, which bounds the rectangular corner artifacts of #5757. This works around a rendering bug
  without identifying it: disabling the window shadow, allowing glass layout, and clipping to a rectangle all
  failed. On a later macOS, confirm the artifact is still there before keeping the rounded clip.

## Manual check

Summon and dismiss the switcher repeatedly under each Size (36pt corners on macOS 26+, 20pt before), and inspect
all four corners in light and dark appearances, against contrasting backgrounds. Selection and scrolling stay
usable.

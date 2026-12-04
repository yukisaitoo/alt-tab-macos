# WindowOrderResolver — Specs

## Summary

`WindowOrderResolver.isOrderedBefore` decides the order windows appear in the switcher. It's the
comparator behind `Windows.sort`, extracted as a pure kernel: the caller precomputes each window's
ordering facts once (`OrderWindow` — a window's `WindowState` + its `ApplicationState`) and the kernel
compares two of them; the sort-mode knobs (`windowlessAtEnd`, `hiddenAtEnd`, `minimizedAtEnd`,
`sortType`) are labeled parameters with defaults, hoisted once per sort by the caller and captured by the
comparator closure.

Decision order:
1. **Show-at-the-end buckets** → windows whose type is set to "show at the end" (windowless / hidden /
   minimized) sink below the rest.
2. **Sort type** → `recentlyFocused` (lowest `lastFocusOrder`), `recentlyCreated` (highest
   `creationOrder`), `alphabetical` (app name, then title; `localizedStandardCompare`), or `space`
   (all-spaces windows first, then lowest space index, then windows with no space index, then
   alphabetical).
3. **Tiebreak** → `lastFocusOrder` (for the alphabetical/space paths).

## Behavior & edge cases

- Buckets only separate when the relevant "show at the end" preference is set *and* the two windows
  differ on that trait; otherwise ordering falls through to the sort type.
- `recentlyFocused`/`recentlyCreated` return directly (no alphabetical tiebreak); the `lastFocusOrder`
  tiebreak applies to the alphabetical/space paths.
- `space`: windows on all spaces sort ahead of space-bound ones; windows with no space index sort after
  indexed ones whatever their names (comparing them alphabetically against indexed windows is not
  transitive); ties within a space fall back to alphabetical, then `lastFocusOrder`. The all-spaces rule
  must hold in both argument orders, or the comparator stops being a strict weak ordering.
- Equal facts → not ordered before each other (strict weak ordering, required by `Array.sort`).

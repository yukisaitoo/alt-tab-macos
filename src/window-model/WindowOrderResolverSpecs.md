# WindowOrderResolver — Specs

## Summary

`WindowOrderResolver.isOrderedBefore` decides the order windows appear in the switcher. It takes two
`OrderWindow` snapshots (a window's `WindowState` + its `ApplicationState`) plus the sort-mode parameters,
and returns a strict weak ordering; `Windows.sort` uses it as its comparator.

Decision order:
1. **Show-at-the-end buckets** → windows whose type is set to "show at the end" (windowless / hidden /
   minimized) sink below the rest.
2. **Sort type** → `space` (all-spaces windows first, then lowest space index, then windows with no space
   index, then alphabetical) or `alphabetical` (app name, then title; `localizedStandardCompare`).
3. **Tiebreak** → `creationOrder`, the older window first.

No key depends on focus, so using a window never moves it. A window moves when it changes: its title (a
Terminal tab running another command, a browser page), its Space (or the Spaces' order), being minimized or its
app hidden under "show at the end", or a tab group drawing a different tab (another title and creation order).
`creationOrder` counts from when AltTab first saw the window, so same-app same-title windows can swap after
AltTab relaunches.

## Behavior & edge cases

- Buckets only separate when the relevant "show at the end" preference is set *and* the two windows
  differ on that trait; otherwise ordering falls through to the sort type.
- `space`: windows on all spaces sort ahead of space-bound ones; windows with no space index sort after
  indexed ones whatever their names (comparing them alphabetically against indexed windows is not
  transitive); a held tab with no Space yet (`isSpacelessHold`) sorts as on the current Space, where the
  filter shows it; ties within a space fall back to alphabetical, then creation order. The all-spaces rule
  must hold in both argument orders, or the comparator stops being a strict weak ordering.
- Equal facts → not ordered before each other (strict weak ordering, required by `Array.sort`).

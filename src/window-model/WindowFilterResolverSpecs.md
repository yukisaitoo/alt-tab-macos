# WindowFilterResolver — Specs

`WindowFilterResolver.shouldShow` decides whether one window appears in the switcher, from its `WindowState`,
its app's `ApplicationState`, the Controls dropdowns and the runtime context (visible Spaces, exceptions).
Tests live in `WindowFilterResolverTests.swift`; each flips one knob from an all-permissive baseline.

## The predicate, in order

1. **Phantom** windows are always excluded, even a would-be-shown windowless row.
2. Windows matching a **hide-exception** (the exception covers the app's bundle id and its hide rule fires) are
   excluded.
3. **Hidden apps** (⌘H) are excluded when "hide hidden" is set.
4. **Windowless apps** show unless "hide windowless" is set (a ⌘H-hidden one is already handled by step 3), and
   bypass the window-only filters below.
5. **Real windows** are also excluded when fullscreen or minimized (if set), outside a visible Space
   (`.visible`) or inside one (`.nonVisible`), off the preferred screen (`.showingAltTab`), or a non-frontmost
   native tab.

## Held tabs

A tab kept visible through the new-tab discovery gap (`isHeldVisibleForTab`) has no Space yet, but it just
went to the background on the current Space. While it has no Space it counts as on the visible Space and on
the preferred screen: shown under `.visible`, hidden under `.nonVisible`, never dropped by the screen gate.
This is handled here rather than by lending the model a Space, which breaks reducer idempotence.

Only while it has no Space: a window entering fullscreen can be held for up to 20s, and once it joins its
fullscreen Space it is judged by that Space like any other window.

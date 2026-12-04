# WindowFilterResolver — Specs

`WindowFilterResolver.shouldShow` decides whether one window appears in the switcher, from its `WindowState`,
its app's `ApplicationState`, the Controls dropdowns and the runtime context (frontmost pid, visible Spaces,
exceptions). Tests live in `WindowFilterResolverTests.swift`; each flips one knob from an all-permissive
baseline.

## The predicate, in order

1. **Phantom** windows are always excluded, even a would-be-shown windowless row.
2. Windows matching a **hide-exception** (bundle-id prefix plus the exception's hide rule) are excluded, except
   the frontmost app's windows under "Active app" (#5810).
3. **App scope** (`appsToShow`): `.active` keeps only the frontmost app's windows; `.nonActive` excludes them.
4. **Hidden apps** (⌘H) are excluded when "hide hidden" is set.
5. **Windowless apps** show unless hidden, and bypass the window-only filters below.
6. **Real windows** are also excluded when fullscreen or minimized (if set), outside a visible Space
   (`.visible`) or inside one (`.nonVisible`), off the preferred screen (`.showingAltTab`), or a non-frontmost
   native tab (unless tabs show as separate windows).

## Held tabs

A tab kept visible through the new-tab discovery gap (`isHeldVisibleForTab`) has no Space yet, but it just
went to the background on the current Space. While it has no Space it counts as on the visible Space and on
the preferred screen: shown under `.visible`, hidden under `.nonVisible`, never dropped by the screen gate.
This is handled here rather than by lending the model a Space, which breaks reducer idempotence.

Only while it has no Space: a window entering fullscreen can be held for up to 20s, and once it joins its
fullscreen Space it is judged by that Space like any other window (#6087).

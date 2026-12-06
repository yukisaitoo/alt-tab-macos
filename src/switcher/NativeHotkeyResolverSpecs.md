# NativeHotkeyResolver — Specs

AltTab triggers its switcher through Carbon `RegisterEventHotKey`. The native ⌘⇥ / ⌘⇧⇥ symbolic hotkeys, when
enabled, are consumed by the Dock/WindowServer **before** any app-level Carbon hotkey, so binding ⌘⇥ to AltTab
requires disabling the native one. ⌘` is not in that set: the OS handles it inside the front app, after the
Carbon hotkey has already matched (see `CGSSymbolicHotKey`).

`NativeHotkeyResolver.resolve` takes the configured shortcuts (`ShortcutSnapshot`) and the hold shortcut's
modifier flags (nil when unset, which counts as no modifiers: an exact ⌘⇧⇥ still disables native ⌘⇧⇥), and returns disjoint `disable` / `enable` sets over `CGSSymbolicHotKey`.
`ShortcutRegistry.toggleNativeCommandTabIfNeeded` builds the inputs from `ShortcutRegistry.shortcuts` and applies the result.

- **Only global shortcuts count** (the Trigger's hold and press). The local ones (Cancel, Close window, …) work only
  while the switcher is open and don't change which native hotkeys are disabled. The adapter runs only when a global
  shortcut changes, so counting locals would make the result depend on whether one had changed since launch (opening
  Settings replays the Trigger).

- **Collect, don't pick.** A shortcut contributes to every native predicate it matches: ⌘⇥ matches `.commandTab`
  exactly *and* `.commandShiftTab` once the hold's modifiers are added, whenever the hold carries ⇧. Picking one
  would make the result vary per launch with dictionary iteration order, leaving native ⌘⇥ enabled for whole sessions.
- **`enable` is the complement** of `disable` over `CGSSymbolicHotKey.allCases`.
- **⌘⇥ pairs with ⌘⇧⇥.** Disabling `.commandTab` also disables `.commandShiftTab`, so the native reverse switcher
  doesn't fire while AltTab owns ⌘⇥.
- **No overlap, nothing disabled.** ⌘` alone, an ⌥⇥ trigger with an ⌥ hold, or no shortcuts at all leave every
  native hotkey enabled.

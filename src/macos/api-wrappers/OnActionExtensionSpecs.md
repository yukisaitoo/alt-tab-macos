# OnActionExtension — Specs

`NSControl.onAction` (in `HelperExtensionsTestable.swift`) replaces the target/action pair with a closure.
Assigning one wires `target`/`action` to a `SelectorWrapper` that calls it with the sender; the wrapper is held
by a retained associated object, because `NSControl.target` does not retain. Assigning again replaces the
closure; assigning nil clears `target`, `action` and the closure.

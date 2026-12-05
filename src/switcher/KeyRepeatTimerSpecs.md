# KeyRepeatTimer — Specs

Holding the next-window key keeps cycling the selection. Carbon hotkeys fire once per press and ignore the OS's
auto-repeat keyDowns (verified in the log: 14 auto-repeat keyDowns produced one `state:down`), so AltTab repeats
the shortcut itself. `KeyRepeatTimer` arms a timer with the user's `InitialKeyRepeat` delay and `KeyRepeat`
rate, and each tick asks `KeyRepeatTimerTestable` whether to stop and whether to advance.

- **The user's own rates.** Both come from the global defaults, in ticks of 1/60s, with macOS's defaults (25 and
  6) when unset. They are cached, and the cache is cleared when either changes, so a change in System Settings
  applies from the next hold.
- **Esc gets no artificial repeat.** As the next-window shortcut it arrives through the event tap (#5585) with
  real OS repeats, and the absorbed keyDown gives Carbon no release to stop the timer, so it would cycle to the
  end (#5742).
- **Stop** when the shortcut's state is `.up`, its key reads as physically up, or the hold modifier is released.
  The key read is there because Carbon's hotkey-released event can go missing, and while the hold modifier stays
  down it is the only thing that sets the state to `.up`: one tap then walked the selection to the last tile
  (#6075). A modifier-only shortcut has no key to read.
- **A late tick is refused**: one that reached the main thread a repeat interval (floored at 20ms, since
  `KeyRepeat 0` is legal) after it fired. The key-up that stops the timer is an event source, and the run loop
  drains the main dispatch queue before it reads the next event, so a backlog of ticks always lands before the
  release. A stall after the show walked the selection ~8 tiles on the first summon after idle minutes (#5977).
- **One tick in flight.** The timer is one-shot and re-arms from the main-thread handler, so a stall delays the
  next tick instead of queueing more. The interval drifts by the cost of one cycle (sub-millisecond against a
  33-500ms `KeyRepeat`).
- **The initial delay counts from when the panel could be seen**, not from arming. After a fullscreen/Space
  transition the WindowServer can present the panel ~500ms after the timer was armed; counting from arm time
  fires the queued repeats the instant it appears.
  - The anchor is `panelShownAt` (set by `TilesPanel.reveal()` once per session). The panel's WindowServer
    `orderedIn` would be exact, but order-in is only delivered for wids in the per-window opt-in set
    (`WindowServerEvents.wsWindows`, mandatory since Sequoia), and adding the panel there would feed its own
    events into the reducer.
  - `panelShownAt` is slightly early (the WindowServer paints after the reveal's runloop turn ends), so on a genuinely
    slow show one advance can land early.
  - With no `panelShownAt`, repeats start at arm + initial delay + 1s (`missedVisibleSignalBudget`), so a missing
    anchor can never wedge hold-to-cycle.

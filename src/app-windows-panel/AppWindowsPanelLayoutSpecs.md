# AppWindowsPanelLayout — Specs

The per-app window panel shows one tile per window: a title, then a thumbnail that fits a fixed box
(280×180pt). `AppWindowsPanelLayout` holds those sizes and the arithmetic for a thumbnail's size and the
panel's position. The tiles themselves are placed by `TileGridLayout`, like the switcher's. Corners are
concentric: the thumbnail's radius (`NativeLook`), the tile's (thumbnail plus the tile inset), then the panel's
(tile plus the grid padding).

- A thumbnail fills the box's height and keeps the window's aspect ratio. A window wider than the box's ratio
  is limited by the box's width instead, so its thumbnail is shorter.
- A window with no known size (a windowless app, or a window whose size hasn't been read) gets the whole box.
- A tile is never narrower than the minimum tile width, so a portrait window's title stays readable.
- The panel is never narrower than its minimum width (240pt). A narrower grid, such as one portrait window, is
  centered in it, so the tile sits over the Dock icon rather than against the panel's left edge.
- Centered (snapshot mode only): the panel is centered in the screen's visible frame, on any display.
- Dock: the panel is centered on the Dock icon along the Dock's edge and opens away from it, `gap` points from
  the icon (above a bottom Dock, to the right of a left Dock, to the left of a right Dock).
- **Width limit.** The tiles wrap to a new row rather than make the grid wider than 80% of the visible frame's width.
- **Height limit.** The panel shows as many rows as fit in its room, and always at least one window. Above a
  bottom Dock the room runs from `gap` above the icon to the top of the visible frame (the visible frame
  alone would reach under an auto-hidden Dock's icons); beside a side Dock or centered it is the visible
  frame's height. When windows don't fit, the last slot of the last row kept shows "+N more" instead of a
  tile, and N counts every window left out. The windows left out are the last in the panel's order. No tile
  is narrower than the label, so it never makes the panel taller, with one exception: when only one row fits
  and it holds a single window, the label goes after that window, and on a screen under 610pt wide (for a
  full-width tile; less for a narrower one) it takes a second row. The panel is then taller than its room.
- The panel is kept inside the screen, sticking to the screen's left and top edges when it is larger. Only the
  at-least-one-window case can outgrow its room: a screen shorter than one row, or the narrow-screen case above,
  where a panel above a bottom Dock moves down over the icon.


# TileGridLayout — Specs

The switcher draws its windows as a grid of tiles inside a scroll view. Every tile is the same height and has
its own width (its thumbnail's aspect ratio); tiles are placed along the writing direction until the next one
would cross the panel's maximum width, then a new row starts. `TilesView` keeps the AppKit half (measuring a
tile, assigning frames, sizing the panel and the document view); `TileGridLayout` owns where each tile goes,
which row it lands on, the two totals the panel is sized from, and how much each row moves to be centered.

The document view is flipped, so **y grows downward**. In LTR the origin is the top-left; in RTL it is the
top-right, `currentX` tracks the tile's *trailing* edge, and the frame's origin is one tile width before it.

- **A tile wraps when its far edge would pass `widthMax`**, measured with the padding that follows it. Both the
  projection and the row's y are floored, so a half-pixel of accumulated rounding doesn't push a row that fits
  onto the next one.
- **Every tile shares one height**, so changing `tileHeight` moves row n down by n times the difference and grows
  `maxY` by the row count times it, while which tile lands on which row stays the same.
- **`maxY` always counts at least one row**, even with no tiles, because the panel reserves a row's height
  before it knows what is in it.
- **`maxX` counts every tile, a row's opener included.** When rows hold one tile each (the per-app window
  panel on a narrow screen), a later tile can be wider than row 1's. A tile wider than the whole grid makes
  `maxX` exceed `widthMax`; the caller clamps it.
- **`rows` always holds at least one row**, and a first tile wider than the grid leaves row 0 empty (it wraps
  before it is placed). `TilesView.centerRows` leaves an empty row alone, and `TilesView.navigateUpOrDown` ignores
  a move whose target row is empty.
- **A row is centered only when it is narrower than the space it is given.** A full row's offset is zero, never
  negative, so no row is pulled backwards off the edge. Half-pixels round away from zero.
- **Centering is measured against a width the caller chooses** (`TilesView` passes the panel's final
  `thumbnailsWidth`, not the grid's `maxX`), so a short last row sits under the middle of the panel.
- **RTL origins are translated from the maximum layout width into the final viewport before centering**, so a
  short row stays fully visible when the panel shrinks, at its minimum width too.

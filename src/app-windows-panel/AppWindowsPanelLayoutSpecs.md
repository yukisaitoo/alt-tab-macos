# AppWindowsPanelLayout — Specs

## Summary

The per-app window panel shows one tile per window: a title, then a thumbnail that fits a fixed box
(280×180pt). `AppWindowsPanelLayout` holds those sizes and the arithmetic for a thumbnail's size and the
panel's position. The tiles themselves are placed by `TileGridLayout`, like the switcher's. Corners are
concentric: the thumbnail's radius (`NativeLook`), the tile's (thumbnail plus the tile inset), then the panel's
(tile plus the grid padding).

## Behavior & edge cases

- A thumbnail fills the box's height and keeps the window's aspect ratio. A window wider than the box's ratio
  is limited by the box's width instead, so its thumbnail is shorter.
- A window with no known size (a windowless app, or a window whose size hasn't been read) gets the whole box.
- A tile is never narrower than the minimum tile width, so a portrait window's title stays readable.
- Centered: the panel is centered in the screen's visible frame, on any display.
- Dock: the panel is centered on the Dock icon along the Dock's edge and opens away from it, `gap` points from
  the icon (above a bottom Dock, to the right of a left Dock, to the left of a right Dock).
- The panel is always kept inside the screen. One larger than the screen sticks to its left and top edges.

## Test scenarios

Mirrors `AppWindowsPanelLayoutTests.swift` 1:1.

### A. Thumbnail size

- **testLandscapeWindowFillsTheBoxHeight** — a 4:3 window gets the box's height.
- **testVeryWideWindowIsLimitedByTheBoxWidth** — a very wide window gets the box's width and a shorter height.
- **testPortraitWindowKeepsItsAspectRatio** — a portrait window is narrow and full height.
- **testUnknownOrEmptySizeGetsTheWholeBox** — no size, or a zero size, gives the whole box.

### B. Tile width

- **testNarrowThumbnailGetsTheMinimumTileWidth** — a narrow thumbnail still gets the minimum tile width.
- **testWideThumbnailSetsTheTileWidth** — a wide thumbnail sets the tile width, plus the insets.

### C. Centered placement

- **testCenteredInTheScreen** — the panel is centered in the screen.
- **testCenteredOnASecondDisplay** — centering works in a display that doesn't start at the origin.
- **testPanelLargerThanTheScreenSticksToTheTopLeft** — an oversized panel sticks to the left and top edges.

### D. Dock placement

- **testBottomDockCentersAboveTheIcon** — above a bottom Dock, centered on the icon.
- **testBottomDockIconNearTheEdgeIsClampedToTheScreen** — an icon near the screen edge doesn't push the panel off screen.
- **testLeftDockOpensToTheRight** — to the right of a left Dock, centered vertically on the icon.
- **testRightDockOpensToTheLeft** — to the left of a right Dock, centered vertically on the icon.

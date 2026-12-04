# TilePool — Specs

A tile bakes part of the switcher's appearance in when it is built (title font, thumbnail and icon shadows);
later shows refresh its content and frames, and only `TilesView.reset()` reapplies the rest. `Appearance` holds
visible placeholders (a 3pt font, red shadows) until launch applies the real values, right before it builds
the switcher UI, while windows can arrive earlier (see `TilePool`).

- **Nothing is built before the switcher UI.** A window discovered during the permission check gets no tile;
  one built then shows red shadows and a title clipped to a 3pt line.
- **The first pool covers every window already known**, with at least `minimumSize` (20) tiles, so the first
  windows opened after launch need no allocation.
- **Then the pool grows to the window count and never shrinks.** Tiles past the list hold no image or window
  (`TilesView.fillTiles` releases them), so a pool left over from a busy moment is cheap.

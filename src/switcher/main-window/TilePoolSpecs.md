# TilePool — Specs

When the switcher builds its pooled tiles. `TilePool`'s doc comment says why a tile built too early keeps the
placeholder appearance.

- **Nothing is built before the switcher UI.** A window discovered during the permission check gets no tile;
  one built then shows a title clipped to a 3pt line.
- **The first pool covers every window already known**, with at least `minimumSize` (20) tiles, so the first
  windows opened after launch need no allocation.
- **Then the pool grows to the window count and never shrinks.** Tiles past the list hold no image or window
  (`TilesView.fillTiles` releases them), so a pool left over from a busy moment is cheap.

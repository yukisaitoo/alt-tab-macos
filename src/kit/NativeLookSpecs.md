# NativeLook — Specs

## Summary

The switcher (`TileView`, `TileUnderLayer`) and the per-app window panel (`AppWindowTile`) share one look, so
they read as one family and close to macOS's own Cmd+Tab and Mission Control:

- **Selection and hover** are a soft neutral fill with no border: white over dark, black over light, hover at
  half the selection's strength. The fills are fixed sRGB values chosen by the view's light or dark mode,
  because a dynamic `NSColor`'s `cgColor` resolves against `NSAppearance.current` rather than the view.
- **Corners** are continuous. Inside a container they are concentric: the inner radius is the outer radius
  minus the padding between them (the switcher's tiles inside its panel; the panel's thumbnail, tile and panel).
- **Thumbnails** of captured windows are rounded and cast a soft drop shadow from an empty layer behind them,
  with a `shadowPath`, so CoreAnimation never renders the shadow offscreen from the image's alpha. An app icon
  standing in for a thumbnail gets neither shadow nor hairline.
- **Minimized windows and hidden apps' windows** are dimmed rather than badged.
- **Tile layout:** one row at the top, like a window's title bar — close, minimize and fullscreen
  (`TrafficLightButton`, flat discs in the titlebar colours, symbols shown on hover), then the app icon, then the
  title, which truncates to fit — and the thumbnail under it. Like the buttons of a window that isn't in front,
  they are gray, and in colour only on the selected tile (`TilesView.highlight`) or under the pointer (the hovered
  switcher tile's live buttons, a hovered Dock-panel tile). The buttons keep fixed slots, so a missing one
  leaves a gap. In the switcher every tile draws them at rest from cached images, and the hovered tile gets the
  live buttons on top in the same places (`TileOverView.buttonOrigins`).
- **Windowless apps** have no window buttons. They show their icon enlarged (about half the thumbnail box) and
  centred, with its badge scaled to it. Unless titles show app names, they have no title row; the name is the tile's tooltip and VoiceOver label.
  Without a title row, their selection and hover highlight is a square as wide as the tile, centred vertically
  (`TileView.highlightFrame`); with one, it covers the whole tile like a window's.

## Checking

No unit tests: these are drawing values. The Debug snapshot mode's `-screen` pictures show the switcher and the
panel in dark mode and again in light mode (`switcher-light`, `app-windows-panel-light`).

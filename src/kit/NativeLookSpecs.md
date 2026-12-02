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
- **Window buttons** (`TrafficLightButton`) are flat discs in the titlebar colours, always shown over a
  thumbnail's top-left corner, with their symbols shown on hover. Quit and hide are neutral gray with their
  symbol always shown; quit turns red on hover. In the switcher every tile draws them at rest from cached
  images, and the hovered tile gets the live buttons on top in the same places (`TileOverView.buttonOrigins`).
  A windowless app's tile offers quit on hover only.

## Test scenarios

No unit tests: these are drawing values. The Debug snapshot mode's `-screen` pictures show the switcher and the
panel in dark mode and again in light mode (`switcher-light`, `app-windows-panel-light`).

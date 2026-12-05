# Appearance (window sizing) — Specs

Pure functions in `AppearanceTestable` size the switcher on a given display, so it feels right from an 11"
laptop to a 60" TV. `AppearanceTests` pins them against a table of real device models (laptops, monitors,
ultrawides, TVs) with known pixel and physical dimensions, within `0.01`, naming the failing model.

- **`comfortableWidth`** is the fraction of the screen the switcher may occupy: about 60cm of physical width,
  clamped to [0.45, 0.9]. Bigger screens get a smaller fraction, so a 60" TV doesn't show a half-screen switcher.
  A screen that doesn't report its physical size gets 0.9, not the 0.45 floor.
- **`goodValuesForThumbnailsWidthMinMax`** gives the (min, max) thumbnail width as a fraction of the screen, for
  an aspect ratio and row count, so fullscreen windows fill their tile vertically and narrow ones keep a readable
  title. Landscape and portrait use different formulas; both values clamp to [0.09, 0.30], and min is then
  capped at max. Large TVs with few rows would otherwise get a min above 0.30, and every tile would be stretched
  wider than the box max allows.
- **Row count** comes from the Size preference: 4, 3 or 2 rows on a horizontal screen, 7, 6 or 5 on a vertical one.
- **Thumbnail placeholders.** While a new window's first capture is in flight, its tile reserves the window's
  aspect ratio, so the capture replacing the app-icon placeholder doesn't resize the switcher. Without Screen
  Recording, or without a valid window size, the tile stays square around the icon.

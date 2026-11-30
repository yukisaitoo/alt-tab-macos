# Localized native illustrations

Each illustration is one self-contained SVG, including English text, fonts, positions,
alignment, clipping, and optional `data-max-width` / `data-min-font-size` fit rules.
`data-i18n` is a stable text identifier. The build-time compiler preserves it in shared drawing
instructions. The app resolves the default English value through its string table; tests can
supply strings by identifier. No translated asset copies or native text overlays are required.
Embedded JPEG window content is allowed; frames, icons, switchers, and text remain vector artwork.

Repeated images and geometry are shared through local definitions and references within
each SVG. References must resolve to an existing ID, and an SVG must not repeat an embedded
JPEG payload. Native rendering of shared images must match inline images, including translated
and scaled placements inside clips. Photos are cropped and sized offline for their largest
native view at Retina density; `data-raster-width` records that scene-wide pixel budget.
The runtime loader does not preprocess or resize embedded JPEG data.

`scripts/assets/compile_illustrations.py` compiles the supported SVG subset into a binary
property list and separate, content-addressed JPEGs. It shares identical drawing nodes,
paths, gradients and JPEGs across all illustrations. Unsupported drawing features and
external resources fail compilation instead of silently disappearing. `--check` verifies
that the checked-in native resources still match the canonical SVGs; the local build and
test entry points run it. SVG authoring files are not copied into the application bundle.

`IllustrationDrawer` decodes the instructions once, creates reusable Core Graphics paths,
gradients and JPEG images, and prepares Core Text lines for each localized image. Drawing
replays those objects through NSCustomImageRep, preserving vector scaling at the requested
size. It does not load SVG, PDF, WebKit, or rasterize a complete illustration resource.

Translated strings are literal Core Text content. Fit rules shrink to the source's minimum
font size, then truncate at a Swift Character boundary with an ellipsis. The same font is
used for measuring and drawing. Font fallback and Unicode shaping remain native. Zero
kerning and centered offsets based on the floored half-width of the glyph outline bounds
preserve the approved native SVG placement.

Optional `data-rtl-transform` values move groups for right-to-left layouts without mirroring
window contents; they are compiled from the artwork, not hardcoded per illustration in Swift.
Prepared images are cached by bundle, resource, locale, direction and text overrides, bounded
at 48 entries. Shared drawer caches are bounded at four bundles. Drawing an existing image
does not repeat string substitution or fitting. Illustrations stay outside switcher input.

The Settings Thumbnails card, the Customize sheet's Show/Hide examples and the permission
scenes use these resources. The rabbit and app/menu icons remain branding; ordinary controls
remain native. Customize Show/Hide pairs keep the same scene: the visible state outlines the
affected accessory in red; the hidden state removes both the accessory and its outline. Status
and Space indicators are circled at the title's trailing edge. The recording permission scene
shows app icons and names before permission, then window previews and concrete window titles
afterward. English example titles fit at their authored font sizes without truncation.

Illustrations are decorative and excluded from the accessibility tree. Their surrounding headings,
instructions and interactive controls provide the meaning without narrating example window content.

Every example string has an entry in the shipped language table (English only) and fits its
text slot without truncation. The coverage test reads the language table and checks every
compiled text node.

# Settings window

## Layout

Laid out like System Settings:

- **Sidebar.** At the top: the app's icon, name and version. Then one row per section: a white symbol on a coloured rounded square, and the section's name. Quitting is in the menubar menu, not here.
- **Content pane.** Shows one section's page at a time. Choosing a sidebar row swaps the page and scrolls it to the top.
- **Page heading.** Each page starts with the section's name. The window has no toolbar and shows no title: on macOS 26 a title in the toolbar lights up the toolbar's backdrop under the pointer, like a button.
- **Scrolling.** A page taller than the window scrolls under the transparent title bar, with automatic insets.

## Sizing

- **Sidebar width.** 185 points.
- **Window width.** Fixed: the sidebar plus the content column plus its gutters. Only the height can be resized.
- **Content column.** `contentWidth`, 600 points. The Exceptions page splits it into the list (220 points) and the editor.

## Checking

The layout itself isn't unit-tested (it's AppKit). The segment glyph spacing rule is pure and pinned by `SegmentSymbolTests`. The Debug snapshot mode opens each section through `navigateToSection` and saves its page, its sheets, and the window as it is really on screen (`settings-<id>-screen.png`).

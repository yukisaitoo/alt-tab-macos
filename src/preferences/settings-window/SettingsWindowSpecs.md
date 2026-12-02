# Settings window

## Layout

Laid out like System Settings:

- **Sidebar.** At the top: the app's icon, name and version. Then one row per section: a white symbol on a coloured rounded square, and the section's name. At the bottom: the red "Quit AltTab" button.
- **Content pane.** Shows one section's page at a time. Choosing a sidebar row swaps the page and scrolls it to the top.
- **Window title.** The section's name, shown in the unified toolbar over the content pane. A sidebar-tracking separator keeps it beside the sidebar.
- **Scrolling.** A page scrolls under the toolbar, with automatic insets.
- **No search field.**

## Sizing

- **Sidebar width.** At least 185 points. It grows when needed to show the complete localized Quit button, including its native bezel and the sidebar's horizontal padding. A tooltip on the button is supplementary; it must not be the only way to discover the button's action.
- **Window width.** Fixed: the sidebar plus the content column plus its gutters. The content column stays the same width when the sidebar grows. Only the height can be resized.
- **Content column.** `contentWidth`, 600 points. The Exceptions page splits it into the list (220 points) and the editor.

## Test scenarios

No unit tests: this is AppKit layout. The Debug snapshot mode opens each section through `navigateToSection` and saves its page, its sheets, and the window as it is really on screen (`settings-<id>-screen.png`).

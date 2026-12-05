# AltTab (personal fork)

A personal fork of [AltTab](https://github.com/lwouis/alt-tab-macos) by lwouis, the macOS window switcher.
It is trimmed to one Cmd+Tab switcher with a native macOS look, and adds window previews when you hover an
app's Dock icon. It has no automatic updates and no paid tier, and it isn't distributed: build it yourself.

## Build

Requires macOS 12 or later and Xcode.

1. Create the signing certificate once: `bash scripts/codesign/setup_local.sh`.
2. Then:
   - `bash ai/build.sh` builds the Debug app into `DerivedData/`.
   - `bash ai/test.sh` runs the unit tests.
   - `bash ai/install.sh` builds Release and installs it as `/Applications/AltTab.app`. Quit AltTab first.

## Working on it

Start with `docs/fork-handoff.md` (what the fork changed, what's decided, what's open) and `AGENTS.md` (code
conventions and workflow).

## Credits

AltTab's developers are listed in [docs/contributors.md](docs/contributors.md), and the third-party code it uses
in [docs/acknowledgments.md](docs/acknowledgments.md).

## Licence

GPL-3.0, like AltTab; see `LICENCE.md`.

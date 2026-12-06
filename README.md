# AltTab (personal fork)

A personal fork of [AltTab](https://github.com/lwouis/alt-tab-macos) by lwouis, the macOS window switcher.
It is trimmed to one Cmd+Tab switcher, and adds window previews when you hover an
app's Dock icon. It has no automatic updates and no paid tier, and it isn't distributed so build it yourself.

## Build

Requires macOS 12 or later and Xcode.

1. Create the signing certificate once: `bash scripts/codesign/setup_local.sh`.
2. Then:
   - `bash scripts/build.sh` builds the Debug app into `DerivedData/`.
   - `bash scripts/test.sh` runs the unit tests.
   - `bash scripts/install.sh` builds Release and installs it as `/Applications/AltTab.app`. Quit AltTab first.

## What changed from upstream

Kept: the thumbnail switcher.
Added: Dock previews.
Removed: A lot. You are probably better off using the original application.

## Working on it

`AGENTS.md` has the code conventions and rules, and `scripts/README.md` the how-to (build, test, snapshot mode).

## Credits

AltTab's developers are listed in [docs/contributors.md](docs/contributors.md), and the third-party code it uses
in [docs/acknowledgments.md](docs/acknowledgments.md).

## Licence

GPL-3.0, like AltTab; see `LICENCE.md`.

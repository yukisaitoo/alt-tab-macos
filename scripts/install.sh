#!/bin/bash
# Builds Release (signed with "Local Self-Signed") and installs it as /Applications/AltTab.app.
# Quit AltTab before running. Launch the installed copy once so the login item points at it.
set -e
cd "$(dirname "$0")/.."
xcodebuild \
  -project alt-tab-macos.xcodeproj \
  -scheme Release \
  -configuration Release \
  -derivedDataPath DerivedData
app=DerivedData/Build/Products/Release/AltTab.app
codesign --verify --deep --strict "$app"
if pgrep -f '^/Applications/AltTab.app/Contents/MacOS/AltTab' >/dev/null; then
  echo "Quit the installed AltTab first" >&2; exit 1
fi
# Copied beside the old copy, then swapped in, so a failed copy leaves the installed app working.
rm -rf /Applications/AltTab.app.new
ditto "$app" /Applications/AltTab.app.new
rm -rf /Applications/AltTab.app
mv /Applications/AltTab.app.new /Applications/AltTab.app
echo "Installed /Applications/AltTab.app"

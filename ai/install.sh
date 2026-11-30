#!/bin/bash
# Builds Release (signed with "Local Self-Signed") and installs it as /Applications/AltTab.app.
# Quit AltTab before running. Launch the installed copy once so the login item points at it.
set -e
python3 scripts/assets/compile_illustrations.py --check
xcodebuild \
  -project alt-tab-macos.xcodeproj \
  -scheme Release \
  -configuration Release \
  -derivedDataPath DerivedData
app=DerivedData/Build/Products/Release/AltTab.app
codesign --verify --deep --strict "$app"
rm -rf /Applications/AltTab.app
ditto "$app" /Applications/AltTab.app
echo "Installed /Applications/AltTab.app"

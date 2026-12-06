#!/bin/bash

cd "$(dirname "$0")/.."
# Debug, not Release: Release means wholemodule + -Osize, so ANY edit to a shared source recompiles every file of
# the test target: measured 34s vs 1.3s here, to buy ~2s less runtime (8.8s vs 10.8s).
xcodebuild test \
  -project alt-tab-macos.xcodeproj \
  -scheme Test \
  -configuration Debug \
  -derivedDataPath DerivedData

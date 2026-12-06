#!/bin/bash
set -e
cd "$(dirname "$0")/.."
profileFile="/tmp/profile_$(date +%Y%m%d_%H%M%S)"

# Launched with `open` and attached to, not launched by xctrace: a process started from a shell is judged by the
# terminal's permissions (see scripts/run.sh) and never shows the switcher. Attaching needs the Debug build's
# get-task-allow. The benchmark waits 5s before its first show (`BenchmarkRunner.startupDelay`).
open -n -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" --args --benchmark showUi 3
for _ in $(seq 1 50); do pid=$(pgrep -n -f -- '--benchmark showUi 3') && break; sleep 0.1; done
[ -n "$pid" ] || { echo "AltTab didn't start" >&2; exit 1; }

xcrun xctrace record \
  --instrument 'Time Profiler' \
  --time-limit 20s \
  --no-prompt --quiet \
  --output "$profileFile".trace \
  --attach "$pid"

xcrun xctrace export \
  --input "$profileFile".trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' \
  --output "$profileFile".xml
echo "$profileFile.trace"
echo "$profileFile.xml"

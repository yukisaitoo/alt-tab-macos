#!/bin/zsh
# Runs the Debug build's snapshot mode (src/debug/UiSnapshots.swift) and waits for it to quit.
# usage: bash ai/snapshot.sh <output dir>   (build first with ai/build.sh)
# Writes <output dir>/*.png and <output dir>.log, then prints the pictures and the `snapshot:` warnings.
# Each step saves <name>.png (drawn by the app) and <name>-screen.png (what is really on screen).
# It puts the switcher, the app windows panel, Settings, its sheets, the permissions window, Debug Logs
# and About on screen for about a minute, moves the pointer over the Dock, and takes over Cmd+Tab while
# it runs. Quit the installed AltTab first.

out=${1:?usage: ai/snapshot.sh <output dir>}
# The app is launched by LaunchServices with `/` as its working directory, so it needs an absolute path.
case $out in /*) ;; *) out=$PWD/$out ;; esac
cd "$(dirname "$0")/.."
# `rm -rf` below must reach neither the repo's own folders nor a folder that holds the repo.
case $out/ in "$PWD"/*) echo "Pick an output dir outside the repo, e.g. a scratch directory" >&2; exit 1 ;; esac
case $PWD/ in "$out"/*) echo "Pick an output dir that doesn't contain the repo" >&2; exit 1 ;; esac
rm -rf "$out" "$out.log" && mkdir -p "$out"
open -n --stdout "$out.log" --stderr "$out.log" -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" \
  --args --logs=debug --benchmark snapshot "$out"
sleep 3
for i in $(seq 1 150); do pgrep -f "Debug/AltTab.app/Contents/MacOS" >/dev/null || break; sleep 1; done
pgrep -f "Debug/AltTab.app/Contents/MacOS" >/dev/null && echo "STILL RUNNING"
ls "$out" | tr '\n' ' '; echo
grep -E "snapshot:|ERROR" "$out.log" | grep -v "saved\|linkd\|\[xpc\]\|\[Connection\]" | sed 's/.*snapshot: /snapshot: /' | sort | uniq -c

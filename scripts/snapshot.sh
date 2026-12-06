#!/bin/bash
# Runs the Debug build's snapshot mode (src/debug/UiSnapshots.swift) and waits for it to quit.
# usage: bash scripts/snapshot.sh <output dir>   (build first with scripts/build.sh)
# Writes <output dir>/*.png and <output dir>.log, then prints the pictures and the `snapshot:` warnings and
# `snapshot: check` results. Each step saves <name>.png (drawn by the app) and <name>-screen.png (what is really
# on screen). It puts the switcher, the app windows panel, Settings, its sheets, the permissions window, Debug Logs
# and About on screen for about a minute and a half, moves the pointer over the switcher and the Dock, briefly hides
# the app it hovers, and takes over the switcher shortcut while it runs. Quit the installed AltTab first.

out=${1:?usage: scripts/snapshot.sh <output dir>}
# The app is launched by LaunchServices with `/` as its working directory, so it needs an absolute path.
case $out in /*) ;; *) out=$PWD/$out ;; esac
# `rm -rf` below must reach neither the repo's own folders nor a folder that holds the repo. The guards compare
# physical paths, so a trailing slash, a `..` inside the path or a symlink can't slip an ancestor past them.
while [ "$out" != / ] && [ "${out%/}" != "$out" ]; do out=${out%/}; done
case $out in */.|*/..) echo "Pick an output dir that doesn't end in . or .." >&2; exit 1 ;; esac
if [ -d "$out" ]; then out=$(cd "$out" && pwd -P); else mkdir -p "$(dirname "$out")" && out=$(cd "$(dirname "$out")" && pwd -P)/$(basename "$out"); fi
cd "$(dirname "$0")/.."
repo=$(pwd -P)
case $out in /|"") echo "Pick an output dir other than /" >&2; exit 1 ;; esac
case $out/ in "$repo"/*) echo "Pick an output dir outside the repo, e.g. a scratch directory" >&2; exit 1 ;; esac
case $repo/ in "$out"/*) echo "Pick an output dir that doesn't contain the repo" >&2; exit 1 ;; esac
# Only a folder this script made (marked by `.snapshot`) or an empty one is replaced, so a mistyped existing folder
# such as ~/Desktop survives.
if [ -d "$out" ] && [ -n "$(ls -A "$out")" ] && [ ! -e "$out/.snapshot" ]; then
  echo "$out isn't empty and wasn't made by this script; pick a new or empty dir" >&2; exit 1
fi
rm -rf "$out" "$out.log" && mkdir -p "$out" && touch "$out/.snapshot"
open -n --stdout "$out.log" --stderr "$out.log" -a "$PWD/DerivedData/Build/Products/Debug/AltTab.app" \
  --args --logs=debug --benchmark snapshot "$out"
# Only this run's copy, matched by its unique output dir (regex-escaped): another Debug AltTab still running
# would hold the loop for its whole length.
running() { pgrep -f -- "--benchmark snapshot $(printf '%s' "$out" | sed 's/[][\\.*^$+?(){}|]/\\&/g')\$" >/dev/null; }
sleep 3
for i in $(seq 1 240); do running || break; sleep 1; done
running && echo "STILL RUNNING"
ls "$out" | tr '\n' ' '; echo
grep -E "snapshot:|ERROR" "$out.log" | grep -v "saved\|linkd\|\[xpc\]\|\[Connection\]" | sed 's/.*snapshot: /snapshot: /' | sort | uniq -c

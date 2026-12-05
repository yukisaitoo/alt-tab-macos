#!/bin/sh
# External diff tool for PDFs, driven from IntelliJ.
#
# IntelliJ materialises each side of a diff into a temp file and hands us the two
# paths. We answer with the two things its own viewer can't show for a binary:
#
#   1. a side-by-side render at device resolution, plus the byte sizes, as an image tab
#   2. the decompressed PDF source of both sides, in IntelliJ's own diff viewer
#      (git textconv only applies to git's internal diff, never to an external tool)
#
# Setup, Settings > Tools > Diff & Merge > External Diff Tools:
#   1. Enable external tools, then add a tool in the "diff" group
#        Program path:      <repo>/scripts/assets/pdf_diff_intellij.sh
#        Argument pattern:  %1 %2
#   2. In "Configure external diff/merge tools associated with a file type", add a row
#        File Type: Native     Diff Tool: pdf_diff_intellij.sh
#      Native is where IntelliJ files .pdf by default (with doc, docx, hlp, mdb, odt,
#      ppt, pptx, vsd). That association is what makes a plain Show Diff / double-click
#      in the Git log open this instead of "Cannot show file". Leave "use by default"
#      off so ordinary code diffs keep the built-in viewer.
#
# Because Native is broader than PDF, anything that is not a PDF falls through to a
# plain text diff of the two files rather than failing.
#
# Requires: mutool, qpdf, python3 + pillow.
set -u

LEFT="$1"
RIGHT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
# A launcher that takes `idea diff <left> <right>`: IDEA_LAUNCHER (a different IDE, or a test stub), then the
# `idea` command (Toolbox, or Tools > Create Command-line Launcher), then an installed IntelliJ IDEA bundle,
# Ultimate or Community, wherever Spotlight finds it. macOS `open` has no diff mode, so it is no fallback.
if [ -n "${IDEA_LAUNCHER:-}" ]; then
  IDEA="$IDEA_LAUNCHER"
elif command -v idea >/dev/null 2>&1; then
  IDEA=idea
else
  APP="$(mdfind 'kMDItemCFBundleIdentifier == "com.jetbrains.intellij" || kMDItemCFBundleIdentifier == "com.jetbrains.intellij.ce"' 2>/dev/null | head -n 1)"
  IDEA="${APP:+$APP/Contents/MacOS/idea}"
fi
if [ -z "$IDEA" ]; then
  echo "pdf_diff_intellij.sh: IntelliJ IDEA not found; set IDEA_LAUNCHER to its launcher" >&2
  exit 1
fi
open_in_idea() { "$IDEA" "$@"; }

is_pdf() { [ "$(head -c 4 "$1" 2>/dev/null)" = "%PDF" ]; }

if ! is_pdf "$LEFT" && ! is_pdf "$RIGHT"; then
  open_in_idea diff "$LEFT" "$RIGHT"
  exit 0
fi

# The launcher returns before IntelliJ has read the files, so they can't be deleted on exit. Earlier runs'
# folders are removed once they are a day old instead.
find "${TMPDIR:-/tmp}" -maxdepth 1 -type d -name 'pdfdiff.*' -mtime +0 -exec rm -rf {} + 2>/dev/null
OUT="$(mktemp -d "${TMPDIR:-/tmp}/pdfdiff.XXXXXX")"

# Decompressed source of both sides. Suffixed .txt so IntelliJ treats them as text
# rather than handing them back to this same tool. qpdf exits 3 when it repaired the
# file with warnings and still wrote all of it; only other codes mean no usable output.
dump() {
  qpdf --qdf --decode-level=all --object-streams=disable --no-original-object-ids \
       "$1" - > "$2" 2>/dev/null
  case $? in 0|3) ;; *) echo "(not readable as a PDF)" > "$2" ;; esac
}
dump "$LEFT" "$OUT/before.pdf.txt"
dump "$RIGHT" "$OUT/after.pdf.txt"

# The render is best-effort: a broken or non-PDF side must not cost us the text diff.
if python3 "$HERE/pdf_visual_diff.py" "$LEFT" "$RIGHT" -o "$OUT/visual.png" >/dev/null 2>&1; then
  open_in_idea "$OUT/visual.png"
fi
open_in_idea diff "$OUT/before.pdf.txt" "$OUT/after.pdf.txt"

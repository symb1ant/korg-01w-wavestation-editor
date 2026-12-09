#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Saves a picture of the app's REAL window (the one SwiftUI creates, title bar included) and a layout
# report next to it, without needing a screen or any permission: a Debug build draws its own window
# to a file when KORG_WINDOW_SNAPSHOT is set (see `WindowConfigurator` in App/ChromeBar.swift), then
# quits. The tests host the views in windows they create themselves, which do not behave like
# SwiftUI's own (the first version of the top bar passed every render and was still hidden by an
# opaque title bar in the real app), so check this after changing anything about the window.
#
#   Tools/snapshot-window.sh [output.png]       default: build/screens/real-window.png
set -euo pipefail
cd "${0:A:h}/.."
out="${1:-build/screens/real-window.png}"
mkdir -p "${out:h}"
xcodegen generate >/dev/null
xcodebuild -scheme Korg01WEditor -destination 'platform=macOS' -derivedDataPath build/debug build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
if pgrep -x "01W FD and Wavestation SR Editor" >/dev/null; then echo "Quit the running app first." >&2; exit 1; fi
rm -f "$out" "$out.txt"
open -n --env "KORG_WINDOW_SNAPSHOT=${out:A}" "build/debug/Build/Products/Debug/01W FD and Wavestation SR Editor.app"
for _ in {1..20}; do [[ -f "$out.txt" ]] && break; sleep 1; done
[[ -f "$out.txt" ]] || { echo "No snapshot was written." >&2; exit 1; }
cat "$out.txt"
echo "Picture: ${out:A}"

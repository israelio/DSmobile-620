#!/bin/sh
# Regenerates the README screenshots in images/ from build/DS620 Scan.app using the app's DS620_DEMO sample mode.
# Needs Screen Recording permission for the terminal. Run scripts/bundle.sh first.
set -e
cd "$(dirname "$0")/.."
APP="build/DS620 Scan.app/Contents/MacOS/DS620Scan"
TMP=$(mktemp -d)
cat > "$TMP/ids.swift" <<'S'
import CoreGraphics
import Foundation
// Prints "id width height" for each on-screen window of the process whose name starts with the argument.
let owner = CommandLine.arguments[1]
for w in CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]] {
    guard (w["kCGWindowOwnerName"] as? String ?? "").hasPrefix(owner), let b = w["kCGWindowBounds"] as? [String: Double] else { continue }
    print(w["kCGWindowNumber"] as! Int, Int(b["Width"]!), Int(b["Height"]!))
}
S
swiftc -O -o "$TMP/ids" "$TMP/ids.swift"
osascript -e 'quit app "DS620 Scan"' 2>/dev/null || true
mkdir -p images
for screen in main crop editor finish adjust; do
    DS620_DEMO=$screen "$APP" >/dev/null 2>&1 &
    pid=$!
    sleep 7
    # main window: the biggest one; sheets and popovers are captured with the region below it
    "$TMP/ids" DS620 > "$TMP/win.txt"
    id=$(sort -k2 -n -r "$TMP/win.txt" | head -1 | cut -d' ' -f1)
    screencapture -x -o -l "$id" "images/$screen.png"
    if [ "$screen" = main ]; then
        menu=$(awk '$2 == 240 {print $1; exit}' "$TMP/win.txt")
        [ -n "$menu" ] && screencapture -x -o -l "$menu" images/menubar.png
    fi
    kill $pid 2>/dev/null || true
    wait $pid 2>/dev/null || true
done
rm -rf "$TMP"

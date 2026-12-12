#!/bin/bash
# Makes the designed installer disk image: Sidesnap on the left, an arrow,
# Applications on the right, on the background from tools/dmg/background.tiff.
#
# Finder lays out the window (it writes the hidden .DS_Store that remembers
# the background, icon size and positions), so the first run may ask to let
# Terminal control Finder.
#
# usage: tools/dmg/make_dmg.sh path/to/Sidesnap.app out.dmg
set -euo pipefail
APP="$1"; OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP=$(mktemp -d)
VOL="Sidesnap"

# Finder finds the disk by its name, and the saved background points at a
# disk named Sidesnap, so no other Sidesnap disk may be open meanwhile.
if mount | grep -q " on /Volumes/$VOL "; then
    echo "ERROR: a disk named $VOL is open (probably a downloaded Sidesnap.dmg). Eject it in Finder, then run this again."
    exit 1
fi
mkdir -p "$TMP/stage/.background"
cp -R "$APP" "$TMP/stage/"
ln -s /Applications "$TMP/stage/Applications"
cp "$HERE/background.tiff" "$TMP/stage/.background/background.tiff"

hdiutil create -quiet -volname "$VOL" -srcfolder "$TMP/stage" -fs HFS+ -format UDRW -ov "$TMP/rw.dmg"
# A normal mount: Finder only saves layouts there.
ATTACHED=$(hdiutil attach -readwrite -noverify -noautoopen "$TMP/rw.dmg" | grep /Volumes/)
DEV=$(echo "$ATTACHED" | awk '{print $1}')
MNT=$(echo "$ATTACHED" | awk -F'\t' '{print $NF}')
[ -d "$MNT" ] || { echo "ERROR: couldn't mount the disk image"; exit 1; }
trap 'hdiutil detach -quiet -force "$DEV" 2>/dev/null || true; rm -rf "$TMP"' EXIT

osascript <<APPLESCRIPT
tell application "Finder"
    set d to disk "$VOL"
    open d
    set w to container window of d
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set sidebar width of w to 0
    set bounds of w to {200, 120, 860, 548}      -- 660 x 400 inside, plus the title bar
    set o to icon view options of w
    set arrangement of o to not arranged
    set icon size of o to 128
    set text size of o to 13
    set background picture of o to (POSIX file "$MNT/.background/background.tiff" as alias)
    set position of item "Sidesnap.app" of d to {180, 210}
    set position of item "Applications" of d to {480, 210}
    update d without registering applications
    delay 2
    close w
    delay 1
    open d                                       -- reopen and close: makes Finder write the layout
    delay 1
    close container window of d
end tell
APPLESCRIPT

# Finder writes the layout (.DS_Store) a moment later; wait for it.
for _ in $(seq 1 30); do [ -s "$MNT/.DS_Store" ] && break; sleep 0.5; done
[ -s "$MNT/.DS_Store" ] || { echo "ERROR: Finder didn't save the window layout"; exit 1; }
rm -rf "$MNT/.fseventsd"
sync
hdiutil detach -quiet "$DEV"
trap 'rm -rf "$TMP"' EXIT
rm -f "$OUT"
hdiutil convert -quiet "$TMP/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT"
echo "Made $OUT"

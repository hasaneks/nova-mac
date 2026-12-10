#!/bin/zsh
# Builds Nova's drag-to-install DMG: the app on the left, Applications on the right, the arrow background
# from background.swift between them. Finder stores the layout in the volume's .DS_Store, so it is set
# through Finder itself (macOS may ask once to let the terminal control Finder).
# Usage: scripts/dmg/make_dmg.sh <Nova.app> <out.dmg> [signing identity]
set -euo pipefail
app=${1:?Nova.app}; out=${2:?out.dmg}; identity=${3:-}
here=${0:A:h}
work=$(mktemp -d)
trap 'hdiutil detach -quiet "$work/mount" 2>/dev/null || true; rm -rf "$work"' EXIT

mkdir -p "$work/stage/.background"
ditto "$app" "$work/stage/Nova.app"
ln -s /Applications "$work/stage/Applications"
swift "$here/background.swift" "$work/bg.png" 1
swift "$here/background.swift" "$work/bg@2x.png" 2
tiffutil -cathidpicheck "$work/bg.png" "$work/bg@2x.png" -out "$work/stage/.background/background.tiff" >/dev/null 2>&1

hdiutil create -quiet -volname Nova -srcfolder "$work/stage" -fs HFS+ -format UDRW -ov "$work/rw.dmg"
mkdir "$work/mount"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$work/mount" "$work/rw.dmg"
# Finder addresses the disk by its mount point, so a second "Nova" volume cannot be picked by mistake.
osascript - "$work/mount" <<'APPLESCRIPT'
on run argv
    set mountPoint to POSIX file (item 1 of argv) as alias
    tell application "Finder"
        tell disk (name of mountPoint)
            open
            set container window's current view to icon view
            set container window's toolbar visible to false
            set container window's statusbar visible to false
            set container window's bounds to {200, 140, 840, 568}
            set options to container window's icon view options
            set options's arrangement to not arranged
            set options's icon size to 128
            set options's text size to 13
            set options's background picture to file ".background:background.tiff"
            set position of item "Nova.app" to {170, 190}
            set position of item "Applications" to {470, 190}
            update without registering applications
            delay 1
            close
        end tell
    end tell
end run
APPLESCRIPT
chflags hidden "$work/mount/.background"
sync
hdiutil detach -quiet "$work/mount"
rm -f "$out"
hdiutil convert -quiet "$work/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$out"
[[ -n $identity ]] && codesign --timestamp -s "$identity" "$out"
echo "$out"

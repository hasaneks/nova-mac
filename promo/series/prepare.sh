#!/bin/bash
# Images the series films use beyond docs/media/<lang>: promo/series/assets/<lang>/ (generated, not in git).
#
#   promo/series/prepare.sh <gallery> <settings> <en|tr>
#
# <gallery>/<settings> are offscreen gallery renders (see promo/README.md). Notch renders get the camera debug
# outline filled black, as in promo/prepare_media.sh. Widget cards are cut out of the desktop render one by one.
set -euo pipefail
GALLERY="${1:?gallery folder}"; SETTINGS="${2:?settings folder}"; LANG_CODE="${3:?en|tr}"
OUT="$(cd "$(dirname "$0")" && pwd)/assets/$LANG_CODE"
mkdir -p "$OUT"
jpg() { ffmpeg -y -loglevel error -i "$1" -vf "$2" -q:v 2 "$OUT/$3.jpg"; }
CAMERA="format=rgb24,drawbox=x=704:y=0:w=392:h=64:color=black:t=fill"

# Music and overview come from a gallery rendered with --gallery-track (the song the films show); they override
# docs/media for the films only, so the README keeps its own sample track.
for name in system system-cpu system-memory music overview; do jpg "$GALLERY/notch-expanded-$name.png" "$CAMERA" "notch-$name"; done
for name in water eye breathing pomodoro; do jpg "$GALLERY/routine-session-$name.png" "scale=1920:-2" "routine-$name"; done
for stage in scanning results trashed; do jpg "$SETTINGS/settings-storagepage-$stage-dark.png" "scale=1620:-2,crop=1620:1110:0:0" "storage-$stage"; done
jpg "$SETTINGS/settings-notchpage-appearance-size-dark.png" "scale=1620:-2,crop=1620:1110:0:0" settings-notch-size
jpg "$SETTINGS/settings-notchpage-appearance-dark.png" "scale=1620:-2,crop=1620:1110:0:0" settings-notch-appearance

# Desktop widget cards (2880×1800 render): name x y w h.
while read -r name x y w h; do
  ffmpeg -y -loglevel error -i "$GALLERY/gallery-dark.png" -vf "crop=$w:$h:$x:$y" "$OUT/card-$name.png"
done <<'CARDS'
clock 114 114 1300 490
prayer 1466 114 624 490
weather 2142 114 624 490
system 114 654 624 490
pomodoro 792 654 622 490
todo 114 1196 1300 490
water 1466 1196 624 490
CARDS
du -sh "$OUT"

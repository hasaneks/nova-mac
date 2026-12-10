#!/bin/bash
# Turns offscreen gallery renders into the README and promo images: docs/media/<lang>/*.jpg
#
#   Nova --render-gallery <gallery> [--gallery-language en]
#   Nova --render-gallery <settings> --settings-only [--gallery-language en]
#   promo/prepare_media.sh <gallery> <settings> <en|tr>
#
# Gallery renders use fixture data only. The notch renders mark the camera housing with a dashed debug outline;
# it sits on the black notch, so it is filled black here.
set -euo pipefail
GALLERY="${1:?gallery folder}"; SETTINGS="${2:?settings folder}"; LANG_CODE="${3:?en|tr}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/docs/media/$LANG_CODE"
mkdir -p "$OUT"

jpg() { ffmpeg -y -loglevel error -i "$1" -vf "$2" -q:v 3 "$OUT/$3.jpg"; }
CAMERA="format=rgb24,drawbox=x=704:y=0:w=392:h=64:color=black:t=fill"

for name in overview music ai prayer routines shelf todo health home home-off home-detail-color shelf-drop shelf-actions-image ai-approval; do
  jpg "$GALLERY/notch-expanded-$name.png" "$CAMERA" "notch-$name"
done
# The compact notch on the same 1800×940 canvas as the expanded renders: the backdrop is a vertical gradient,
# so a stretched left strip of an expanded render rebuilds it behind the compact bar.
ffmpeg -y -loglevel error -i "$GALLERY/notch-expanded-overview.png" -i "$GALLERY/notch-compact-music.png" \
  -filter_complex "[0]crop=200:940:0:0,scale=1800:940[bg];[1]crop=1800:64:0:0[bar];[bg][bar]overlay=0:0,$CAMERA" -q:v 3 "$OUT/notch-compact.jpg"

for theme in light dark matte; do jpg "$GALLERY/gallery-$theme.png" "scale=1920:-2" "widgets-$theme"; done
jpg "$GALLERY/standby-clockPrayer-169.png" "scale=1920:-2" standby
jpg "$GALLERY/standby-weather-169.png" "scale=1920:-2" standby-weather
jpg "$GALLERY/standby-night-169.png" "scale=1920:-2" standby-night
jpg "$SETTINGS/settings-apps-detail-dark.png" "scale=1620:-2" settings-apps
jpg "$SETTINGS/settings-apps-list-dark.png" "scale=1620:-2" settings-apps-list
jpg "$SETTINGS/settings-storagepage-results-dark.png" "scale=1620:-2,crop=1620:1110:0:0" settings-storage
du -sh "$OUT"

#!/bin/bash
# Animatic queue: waits until the Mac is quiet, then builds, re-renders the gallery with the films' song, refreshes the
# film assets and geometry, and records the 540p drafts. Runs at low priority; safe to stop and run again.
#   promo/series/queue.sh <scratch-dir> [films…]      (default films: 01 04)
set -euo pipefail
S="${1:?scratch dir}"; shift || true
FILMS=("${@:-01 04}"); [ $# -eq 0 ] && FILMS=(01 04)
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
quiet() { while awk -v l="$(sysctl -n vm.loadavg | awk '{print $2}')" -v c="$(sysctl -n hw.ncpu)" 'BEGIN { exit !(l > c / 2) }'; do
  echo "$(date +%H:%M) waiting: load $(sysctl -n vm.loadavg)"; sleep 60; done; }
APP=build/DerivedData.noindex/Build/Products/Debug/Nova.app/Contents/MacOS/Nova
TRACK="Sevmemiş Gibi|Allame"

quiet; echo "build"
nice -n 15 make project >/dev/null
nice -n 15 xcodebuild -project Nova.xcodeproj -scheme Nova -configuration Debug -derivedDataPath build/DerivedData.noindex CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|BUILD" | tail -3

for lang in tr en; do
  extra=(); [ "$lang" = en ] && extra=(--gallery-language en)
  quiet; echo "gallery $lang"
  rm -rf "$S/song-$lang" && mkdir -p "$S/song-$lang"
  nice -n 15 "$APP" --render-gallery "$S/song-$lang" --gallery-track "$TRACK" ${extra[@]+"${extra[@]}"} >/dev/null 2>&1 || true
  settings="$S/settings"; [ "$lang" = en ] && settings="$S/settings-en"
  nice -n 15 promo/series/prepare.sh "$S/song-$lang" "$settings" "$lang"
done
(cd promo && nice -n 15 node measure.mjs)
for film in "${FILMS[@]}"; do
  quiet; echo "draft $film"
  (cd promo && nice -n 15 node series/render.mjs "$film" tr --draft)
done
echo done

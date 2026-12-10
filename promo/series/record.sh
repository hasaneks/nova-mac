#!/bin/bash
# Records the app's real notch animations for the films: plays scenarios on screen (Debug --film-stage) and records
# that window with macOS's own screen recording, at the display's refresh rate and Retina resolution.
#
#   promo/series/record.sh <out.mov> <scenario,scenario,…> [zoom] [tr|en]
#
# The Mac must not be used while it records (a window sits at the top left for the length printed below).
# macOS asks once for Screen Recording permission for the app that runs this script.
set -euo pipefail
OUT="${1:?output .mov}"; SCENES="${2:?comma-separated scenario names}"; ZOOM="${3:-}"; LANG_CODE="${4:-tr}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/build/DerivedData.noindex/Build/Products/Debug/Nova.app/Contents/MacOS/Nova"
LOG="${OUT%.*}.log"
TMP="$(mktemp -d)"
args=(--render-motion "$TMP" --film-stage --only "$SCENES" --gallery-track "Sevmemiş Gibi|Allame")
[ -n "$ZOOM" ] && args+=(--film-zoom "$ZOOM")
[ "$LANG_CODE" = en ] && args+=(--gallery-language en)

"$APP" "${args[@]}" > "$LOG" 2>/dev/null &
PID=$!
for _ in $(seq 1 100); do grep -q '^READY' "$LOG" 2>/dev/null && break; sleep 0.1; done
read -r _ X Y W H SECONDS < <(grep '^READY' "$LOG")
echo "recording ${W}×${H} pt at ${X},${Y} for ${SECONDS}s → $OUT"
screencapture -v -V "$SECONDS" -R "$X,$Y,$W,$H" -x "$OUT"
wait "$PID" || true
rm -rf "$TMP"
grep '^SCENE' "$LOG"

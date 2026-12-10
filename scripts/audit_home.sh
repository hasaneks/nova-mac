#!/bin/bash
# Full smart home check: tests, Debug build, gallery and native widget renders, then scripts/audit_home.py.
#
#   scripts/audit_home.sh <output-dir> [--skip-build]
#
# The images land in <output-dir> for a visual review; the run fails on any test, build or audit error.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: scripts/audit_home.sh <output-dir> [--skip-build]}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
cd "$ROOT"

if [[ "${2:-}" != "--skip-build" ]]; then
    swift test 2>&1 | tail -3
    make build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | tail -20
fi
APP="$ROOT/build/DerivedData.noindex/Build/Products/Debug/Nova.app/Contents/MacOS/Nova"
[[ -x "$APP" ]] || { echo "Nova Debug build missing"; exit 1; }

for flags in "--notch-only" "--settings-only" "--styles-only --kinds home"; do
    # shellcheck disable=SC2086
    "$APP" --render-gallery "$OUT/gallery" $flags >/dev/null 2>&1 || echo "gallery $flags exited with $?"
done
if grep -q 'case home' Sources/NovaCore/WidgetSnapshot.swift; then
    scripts/render_widgets.sh "$OUT/widgets" home >/dev/null
fi
python3 scripts/audit_home.py "$OUT"

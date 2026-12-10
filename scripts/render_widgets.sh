#!/bin/bash
# Renders every Nova native widget (Sources/NovaWidgets) offscreen to PNGs for design review.
#
#   scripts/render_widgets.sh <output-dir> [kind]
#
# kind: clock | prayer | weather | system | todo | routines | home (the four home widgets) or one of home, homeDevice,
# homeRoom, homeScenes (default: all). For each widget, fixture, family
# (small 170×170, medium 364×170, large 364×382 pt) and look (light, dark, vibrant-dark, vibrant-light) it writes
#   <output-dir>/<kind>/<fixture>-<lang>-<family>-<look>.png     one tile at 2x
#   <output-dir>/sheet-<kind>-<lang>-<look>.png                   a contact sheet of all fixtures and families
#   <output-dir>/report-<lang>.txt                                tiles whose content spills into the 16 pt margins
# in Turkish and English. The harness (scripts/WidgetRenderHarness/main.swift) compiles the extension's views with
# swiftc against the macOS SDK; it sets WidgetRenderOverrides so views draw static timers and their container
# background inside the margins. Times are rendered in Europe/Istanbul. Labels come from Resources/Localizable.xcstrings
# plus any keys listed in docs/handoff/*widget*-strings.tsv (optional) that the catalog does not have yet.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: scripts/render_widgets.sh <output-dir> [kind]}"
KIND="${2:-}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
BUILD="$ROOT/build/WidgetRenderHarness"
mkdir -p "$BUILD"

SOURCES=()
for file in "$ROOT"/Sources/NovaWidgets/*.swift; do
    [[ "$(basename "$file")" == "NovaWidgetsBundle.swift" ]] && continue
    SOURCES+=("$file")
done
SOURCES+=("$ROOT/Sources/NovaCore/WidgetSnapshot.swift" "$ROOT/Sources/NovaCore/WidgetSnapshotHome.swift" "$ROOT/Sources/NovaCore/WidgetCommand.swift" "$ROOT/Sources/NovaCore/PlaceName.swift")
SOURCES+=("$ROOT/scripts/WidgetRenderHarness/HomeFixtures.swift" "$ROOT/scripts/WidgetRenderHarness/main.swift")

xcrun swiftc -sdk "$(xcrun --show-sdk-path --sdk macosx)" -target arm64-apple-macos15.0 -swift-version 6 -Onone \
    -module-name WidgetRenderHarness -o "$BUILD/WidgetRenderHarness" "${SOURCES[@]}"

# Bundle.main of a command-line tool is its folder: the compiled catalog goes next to the binary.
rm -rf "$BUILD"/*.lproj
xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" --output-directory "$BUILD"
python3 - "$ROOT" "$BUILD" <<'PY'
import glob, json, plistlib, sys
root, build = sys.argv[1], sys.argv[2]
known = set(json.load(open(root + '/Resources/Localizable.xcstrings'))['strings'])
extra = {}
for path in sorted(glob.glob(root + '/docs/handoff/*widget*-strings.tsv')):
    for line in open(path, encoding='utf-8'):
        parts = line.rstrip('\n').split('\t')
        if len(parts) == 3 and parts[0] not in known:
            extra[parts[0]] = parts[1:]
for index, lang in ((0, 'en'), (1, 'tr')):
    path = f'{build}/{lang}.lproj/Localizable.strings'
    with open(path, 'rb') as f: table = plistlib.load(f)
    table.update({key: values[index] for key, values in extra.items()})
    with open(path, 'wb') as f: plistlib.dump(table, f)
PY

for lang in tr en; do
    TZ=Europe/Istanbul "$BUILD/WidgetRenderHarness" "$OUT" "$lang" $KIND -AppleLanguages "($lang)" -AppleLocale "$lang"
done
echo "Rendered to $OUT"

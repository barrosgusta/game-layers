#!/bin/bash
# Check the exact public bundle before distribution and again after mounting the download.
set -euo pipefail
app=$1
root=$(cd "$(dirname "$0")/.." && pwd -P)
"$root/Tools/verify-build.sh" "$app"
cmp "$root/LICENSE" "$app/Contents/Resources/LICENSE.txt"
binary="$app/Contents/MacOS/GameLayers"
if [[ "$(lipo -archs "$binary")" != arm64 ]] ||
    LC_ALL=C grep -aEq 'NFSHPR-launch\.py|stagein\.py|/usr/bin/python3|/Users/|/Volumes/' "$binary"; then
    echo "Expected a public arm64 executable without private helpers or local paths." >&2
    exit 1
fi
if [[ -n "$(find "$app" -type l -print -quit)" ]]; then
    echo "Unexpected symbolic link in the app." >&2
    exit 1
fi
diff -u - <(cd "$app" && find . ! -type d -print | sed 's,^\./,,' | LC_ALL=C sort) <<'FILES'
Contents/Info.plist
Contents/MacOS/GameLayers
Contents/Resources/Assets.car
Contents/Resources/GameLayers.icns
Contents/Resources/LICENSE.txt
Contents/_CodeSignature/CodeResources
FILES

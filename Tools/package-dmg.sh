#!/bin/bash
# Usage: Tools/package-dmg.sh "dist/Game Layers.app" <new output folder>
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=$1
"$root/Tools/verify-public.sh" "$app"
command -v dmgbuild >/dev/null || { echo "Install dmgbuild as described in RELEASING.md." >&2; exit 1; }
mkdir -p "$2"
out=$(cd "$2" && pwd -P)
target="$out/Game-Layers-macOS-arm64.dmg"
if [[ -e "$target" || -L "$target" ]]; then
    echo "Choose a new output folder." >&2
    exit 1
fi

work=$(mktemp -d "$out/.disk-image.XXXXXXXX")
export TMPDIR="$work/tmp/"
mkdir "$TMPDIR"
trap 'rm -rf "$work"' EXIT
ditto --norsrc --noextattr "$app" "$work/Game Layers.app"
xcrun swift "$root/Packaging/DiskBackground.swift" "$work"
dmgbuild -s "$root/Packaging/dmg.py" -D "stage=$work" "Game Layers" "$work/release.dmg"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign -s "$SIGN_IDENTITY" --timestamp -i io.github.barrosgusta.GameLayers.dmg "$work/release.dmg"
else
    codesign -s - -i io.github.barrosgusta.GameLayers.dmg "$work/release.dmg"
fi
"$root/Tools/verify-dmg.sh" "$work/release.dmg" "$app"
mv "$work/release.dmg" "$target"
shasum -a 256 "$target"

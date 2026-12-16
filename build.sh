#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=${1:-"$PWD/dist"}
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
app="$out/Game Layers.app"
if [[ -e "$app" || -L "$app" ]]; then
    echo "Output bundle already exists. Choose a new folder." >&2
    exit 1
fi
work=$(mktemp -d "$out/.packaging.XXXXXX")
trap 'rm -rf "$work"' EXIT
export CLANG_MODULE_CACHE_PATH="$out/modules" TMPDIR="$work/tmp/"
mkdir -p "$TMPDIR" "$work/GameLayers.iconset"
if [[ "${LOCAL_STAGEIN:-0}" == 1 ]]; then
    swift build -c release --scratch-path "$out/build" -Xswiftc -warnings-as-errors -Xswiftc -DLOCAL_STAGEIN
else
    swift build -c release --scratch-path "$out/build" -Xswiftc -warnings-as-errors
fi
bin=$(swift build -c release --scratch-path "$out/build" --show-bin-path)
bundle="$work/Game Layers.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$bin/GameLayers" "$bundle/Contents/MacOS/GameLayers"
# Strip SwiftPM's local object paths from the staged copy before signing.
xcrun strip -S -x "$bundle/Contents/MacOS/GameLayers"
cp Packaging/Info.plist "$bundle/Contents/"
cp LICENSE "$bundle/Contents/Resources/LICENSE.txt"
xcrun swiftc -swift-version 6 Tools/Icon.swift -o "$work/MakeIcon"
"$work/MakeIcon" "$work/GameLayers.iconset"
iconutil -c icns "$work/GameLayers.iconset" -o "$bundle/Contents/Resources/GameLayers.icns"
plutil -lint "$bundle/Contents/Info.plist"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$bundle"
else
    codesign --force --options runtime --sign - "$bundle"
fi
codesign --verify --deep --strict "$bundle"
mv "$bundle" "$app"
echo "Built $app"

#!/bin/bash
# Check the final, signed bundle. SwiftPM's deployment target alone doesn't establish the linked SDK.
set -euo pipefail
app=$1
binary="$app/Contents/MacOS/GameLayers"
sdk=$(xcrun --sdk macosx --show-sdk-version)
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
tag=$(plutil -extract GameLayersReleaseTag raw "$app/Contents/Info.plist")
number='(0|[1-9][0-9]{0,8})'
if [[ ! "$version" =~ ^$number\.$number\.$number$ ]] ||
    [[ "$tag" != "v$version" && ! "$tag" =~ ^v$number\.$number\.$number-beta\.[1-9][0-9]{0,8}$ ]] ||
    [[ "${tag%-beta.*}" != "v$version" ]]; then
    echo "Release tag and bundle version disagree." >&2
    exit 1
fi
echo "Game Layers $tag"

codesign --verify --strict --deep "$app"
test -s "$app/Contents/Resources/Assets.car"
test -s "$app/Contents/Resources/GameLayers.icns"
test "$(plutil -extract CFBundleIconName raw "$app/Contents/Info.plist")" = GameLayers
test "$minimum" = 27.0

for arch in $(lipo -archs "$binary"); do
    metadata=$(xcrun vtool -arch "$arch" -show-build "$binary")
    linked=$(awk '$1=="sdk" {print $2}' <<<"$metadata")
    target=$(awk '$1=="minos" {print $2}' <<<"$metadata")
    echo "$arch · minimum macOS $target · linked SDK $linked · selected SDK $sdk"
    if [[ "$target" != "$minimum" || "$linked" != "$sdk" || "$sdk" != [0-9]* || ${sdk%%.*} -lt 27 ]]; then
        echo "Expected macOS 27.0 deployment with the selected macOS SDK (27 or newer)." >&2
        exit 1
    fi
done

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
mkdir -p "$TMPDIR"
sdk=$(xcrun --sdk macosx --show-sdk-version)
target=$(plutil -extract LSMinimumSystemVersion raw Packaging/Info.plist)
export SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
# Pass both versions to ld. Some SwiftPM versions otherwise stamp the deployment target as the SDK.
options=(-c release --scratch-path "$out/build" --sdk "$SDKROOT" -Xswiftc -warnings-as-errors
    -Xlinker -platform_version -Xlinker macos -Xlinker "$target" -Xlinker "$sdk")
if [[ "${LOCAL_STAGEIN:-0}" == 1 ]]; then
    options+=(-Xswiftc -DLOCAL_STAGEIN)
fi
swift build "${options[@]}"
bin=$(swift build "${options[@]}" --show-bin-path)
bundle="$work/Game Layers.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$bin/GameLayers" "$bundle/Contents/MacOS/GameLayers"
# Strip SwiftPM's local object paths from the staged copy before signing.
xcrun strip -S -x "$bundle/Contents/MacOS/GameLayers"
cp Packaging/Info.plist "$bundle/Contents/"
cp LICENSE "$bundle/Contents/Resources/LICENSE.txt"
xcrun actool --output-format human-readable-text --notices --warnings --platform macosx \
    --minimum-deployment-target "$target" --target-device mac --app-icon GameLayers \
    --output-partial-info-plist "$work/icon.plist" --compile "$bundle/Contents/Resources" \
    "$PWD/Packaging/GameLayers.icon"
/usr/libexec/PlistBuddy -c "Merge '$work/icon.plist'" "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$bundle"
else
    codesign --force --options runtime --sign - "$bundle"
fi
./Tools/verify-build.sh "$bundle"
mv "$bundle" "$app"
echo "Built $app"

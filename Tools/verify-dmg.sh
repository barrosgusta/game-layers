#!/bin/bash
# Verify both signatures, the Finder contents, and the copy a user would install.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
image=$1
app=$2
codesign --verify --strict "$image"
hdiutil verify "$image" -quiet
test "$(diskutil image info --plist "$image" | plutil -extract 'Image Format' raw -)" = UDZO
work=$(mktemp -d "${TMPDIR:-/tmp}/verify-image.XXXXXXXX")
volume=""
cleanup() {
    if [[ -n "$volume" ]]; then
        diskutil eject "$volume"
    fi
    rm -rf "$work"
}
trap cleanup EXIT
diskutil image attach --readOnly --nobrowse --plist "$image" > "$work/mount.plist"
volume=$(python3 - "$work/mount.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as source:
    entries = plistlib.load(source)["system-entities"]
[path] = [entry["mount-point"] for entry in entries if "mount-point" in entry]
print(path)
PY
)
test -d "$volume/Game Layers.app"
test "$(readlink "$volume/Applications")" = /Applications
test -s "$volume/.DS_Store"
test -s "$volume/.background.tiff"
diff -u - <(cd "$volume" && ls -1A | LC_ALL=C sort) <<'FILES'
.DS_Store
.VolumeIcon.icns
.background.tiff
Applications
Game Layers.app
FILES
"$root/Tools/verify-public.sh" "$volume/Game Layers.app"
ditto "$volume/Game Layers.app" "$work/Game Layers.app"
diff -qr "$app" "$work/Game Layers.app"
"$root/Tools/verify-public.sh" "$work/Game Layers.app"

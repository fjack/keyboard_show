#!/bin/bash
# Build only. This script never pushes, publishes, installs or controls a keyboard.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -m)" == arm64 ]] || { echo "This release targets Apple Silicon." >&2;exit 1; }
ver=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
[[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
folder="$PWD/dist/v$ver"
stem="Keyboard-Show-v$ver-macOS-arm64"
guide="Keyboard-Show-v$ver-Guide.html"
mkdir -p "$folder" "$PWD/.build" "$PWD/work"
temp=$(mktemp -d "$PWD/.build/release.XXXXXXXX")
mounted=0
cleanup() {
    if [[ $mounted == 1 ]] && ! hdiutil detach -quiet "$temp/mount"; then
        echo "Could not detach $temp/mount. Leaving the staging area intact." >&2
        return 1
    fi
    rm -rf "$temp"
}
trap cleanup EXIT
# Do not carry a personal Apple Development identity into the downloadable build.
export KS_DEBUG=0 KS_SIGNING_IDENTITY="-" KS_DESTINATION="$temp/product"
unset KS_BUILD_DIR
scripts/bundle.sh
scripts/sanitize.sh
app="$KS_DESTINATION/Keyboard Show.app"
codesign --verify --strict --deep "$app"
codesign -dv --verbose=4 "$app" 2>"$temp/signature"
grep -q '^Signature=adhoc' "$temp/signature"
grep -q '^TeamIdentifier=not set' "$temp/signature"
[[ "$(lipo -archs "$app/Contents/MacOS/KeyboardShow")" == arm64 ]]
mkdir "$temp/unpack" "$temp/volume"
ditto -x -k "$KS_DESTINATION/Keyboard-Show-Mac.zip" "$temp/unpack"
codesign --verify --strict --deep "$temp/unpack/Keyboard Show.app"
diff -qr "$app" "$temp/unpack/Keyboard Show.app"
# Snapshot mode uses only synthetic states, without reading signals or starting HID.
"$temp/unpack/Keyboard Show.app/Contents/MacOS/KeyboardShow" --snapshot "$temp/screens"
KS_SCREENS_DIR="$temp/screens" python3 scripts/guide.py
cp outputs/Keyboard-Show.html "$temp/$guide"
ditto --norsrc --noextattr "$app" "$temp/volume/Keyboard Show.app"
ln -s /Applications "$temp/volume/Applications"
cp docs/安装说明.txt "$temp/volume/安装说明.txt"
codesign --verify --strict --deep "$temp/volume/Keyboard Show.app"
hdiutil create -quiet -volname "Keyboard Show $ver" -fs HFS+ -format UDZO -srcfolder "$temp/volume" "$temp/$stem.dmg"
hdiutil verify -quiet "$temp/$stem.dmg"
mkdir "$temp/mount"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$temp/mount" "$temp/$stem.dmg"
mounted=1
codesign --verify --deep --strict "$temp/mount/Keyboard Show.app"
diff -qr "$app" "$temp/mount/Keyboard Show.app"
cmp docs/安装说明.txt "$temp/mount/安装说明.txt"
[[ "$(readlink "$temp/mount/Applications")" == /Applications ]]
hdiutil detach -quiet "$temp/mount"
mounted=0
cp "$temp/$stem.dmg" "$folder/$stem.dmg"
cp "$KS_DESTINATION/Keyboard-Show-Mac.zip" "$folder/$stem.zip"
cp "$temp/$guide" "$folder/$guide"
(
 cd "$folder"
 shasum -a 256 "$stem.dmg" "$stem.zip" "$guide" >SHA256SUMS.txt
 shasum -a 256 -c SHA256SUMS.txt
)
printf 'Local release assets ready in %s\n' "$folder"

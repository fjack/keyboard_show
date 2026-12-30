#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
destination="${KS_DESTINATION:-outputs}"
mkdir -p "$destination" .build/local
if [[ "${1:-}" != --reuse ]]; then scripts/compile.sh all; fi
app="$destination/Keyboard Show.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/Info.plist"
cp .build/local/KeyboardShow "$app/Contents/MacOS/KeyboardShow"
swift scripts/Icon.swift .build/local/KeyboardShow.iconset
iconutil -c icns -o "$app/Contents/Resources/KeyboardShow.icns" .build/local/KeyboardShow.iconset
# Default to ad-hoc. Only select a development identity when explicitly supplied.
codesign --force --sign "${KS_SIGNING_IDENTITY:--}" --timestamp=none --identifier local.keyboardshow.mk870 "$app"
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --keepParent --norsrc "$app" "$destination/Keyboard-Show-Mac.zip"

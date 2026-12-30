#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/screens work/verify
if [[ -x "outputs/Keyboard Show.app/Contents/MacOS/KeyboardShow" ]] && cmp -s Resources/Info.plist "outputs/Keyboard Show.app/Contents/Info.plist" && [[ -z "$(find Sources -type f -newer "outputs/Keyboard Show.app/Contents/MacOS/KeyboardShow" -print -quit)" ]]; then
    "outputs/Keyboard Show.app/Contents/MacOS/KeyboardShow" --snapshot work/screens
else
    KS_DEBUG=1 scripts/compile.sh app
    .build/local/KeyboardShow --snapshot work/screens
fi
for file in work/screens/*.png; do
  sips -Z 944 "$file" --out "work/verify/$(basename "$file")" >/dev/null
done

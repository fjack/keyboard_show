#!/bin/bash
# Standalone CLT build. No dependency download, Xcode project or system changes.
set -euo pipefail
cd "$(dirname "$0")/.."
build="${KS_BUILD_DIR:-$PWD/.build/local}"
mkdir -p "$build" .build/modules
arch="$(uname -m)"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modules"
export SWIFT_MODULE_CACHE_PATH="$PWD/.build/modules"
args=(-swift-version 5 -target "$arch-apple-macosx14.0" -I "$build" -I Sources/KeyboardHID/include)
if [[ "${KS_DEBUG:-0}" != 1 ]]; then args+=(-O); fi
libraries=(-L "$build" -lMacSignals -lSignalCore -lsqlite3 -framework IOKit -framework Carbon -framework CoreFoundation)
link=("${libraries[@]}" "$build/HID.o")
case "${1:-all}" in
 core|all|checks|probe|app)
  clang -Wall -Wextra -Werror -O2 -I Sources/KeyboardHID/include -mmacosx-version-min=14.0 -c Sources/KeyboardHID/MK870.c -o "$build/HID.o"
  for module in SignalCore MacSignals; do
    swiftc "${args[@]}" -emit-library -static -emit-module -module-name "$module" Sources/"$module"/*.swift -emit-module-path "$build/$module.swiftmodule" -o "$build/lib$module.a"
  done;;
 ui) ;;
 *) echo 'Use all, core, checks, probe, app, or ui.' ; exit 2 ;;
esac
case "${1:-all}" in
 all|checks|probe)
    swiftc "${args[@]}" "${link[@]}" Sources/Probe/*.swift -o "$build/ks-probe";;
esac
case "${1:-all}" in
 all|checks)
    swiftc "${args[@]}" "${link[@]}" Tests/SignalCoreTests/*.swift -o "$build/ks-checks"
    "$build/ks-checks"
    # The controller test supplies its own HID routines. Never link the device driver here.
    swiftc "${args[@]}" "${libraries[@]}" Sources/KeyboardShow/ShortcutController.swift Tests/ShortcutRecovery/main.swift -o "$build/ks-shortcut-checks"
    "$build/ks-shortcut-checks";;
esac
case "${1:-all}" in
 all|app|ui)
    swiftc "${args[@]}" "${link[@]}" Sources/KeyboardShow/*.swift -o "$build/KeyboardShow";;
esac

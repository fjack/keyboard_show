#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$PWD/.build/local"
if [[ ! -e "$build/libMacSignals.a" ]]; then scripts/compile.sh core; fi
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -O -I "$build" -I Sources/KeyboardHID/include \
    -L "$build" -lMacSignals -lSignalCore -lsqlite3 -framework IOKit -framework Carbon -framework CoreFoundation \
    "$build/HID.o" Tests/Timing/main.swift -o "$build/timing"
"$build/timing"

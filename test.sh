#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
AUDIO=Sources/Audio
clang++ -mmacosx-version-min=14.2 -std=c++20 -Wall -Wextra -O2 -c "$AUDIO/Bridge.cpp" -o build/TestBridge.o
clang++ -mmacosx-version-min=14.2 -std=c++20 -Wall -Wextra -O2 Tests/BridgeTests.cpp build/TestBridge.o -framework CoreAudio -o build/BridgeTests
build/BridgeTests
for name in RackTests AudioTests; do
    swiftc -module-cache-path build/Modules -import-objc-header "$AUDIO/Bridge.h" \
        Sources/Rack.swift Sources/RowDrag.swift "$AUDIO"/*.swift build/TestBridge.o -lc++ \
        "Tests/$name.swift" -o "build/$name"
    "build/$name"
done

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
AUDIO=Sources/Audio
clang++ -mmacosx-version-min=14.2 -std=c++20 -Wall -Wextra -O2 -c "$AUDIO/Bridge.cpp" -o build/TestBridge.o
clang++ -mmacosx-version-min=14.2 -std=c++20 -Wall -Wextra -O2 Tests/BridgeTests.cpp build/TestBridge.o -framework CoreAudio -o build/BridgeTests
build/BridgeTests
for name in TransportTests MixTests; do
    clang++ -std=c++20 -Wall -Wextra -O2 "Tests/$name.cpp" -o "build/$name"
    "build/$name"
done
clang++ -std=c++20 -Wall -Wextra -O2 -fobjc-arc Tests/BypassTests.mm \
    Helper/{EditorWindow,ParameterEditor}.mm -framework Cocoa -o build/BypassTests
build/BypassTests
clang++ -std=c++20 -O2 -c "$AUDIO/Transport.cpp" -o build/TestTransport.o
for name in RackTests AudioTests; do
    swiftc -module-cache-path build/Modules -import-objc-header "$AUDIO/Bridge.h" \
        Sources/Rack.swift Sources/AnalyzerHeight.swift Sources/Workspace.swift Sources/RowDrag.swift Sources/ChainHost.swift Sources/PluginCatalog.swift build/TestTransport.o "$AUDIO"/*.swift build/TestBridge.o -lc++ \
        "Tests/$name.swift" -o "build/$name"
    "build/$name"
done
swift -module-cache-path build/Modules Tests/UpdatePolicy.swift

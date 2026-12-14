#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Tonebar.app
HOST="$APP/Contents/Helpers/TonebarChain"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers"
cp Info.plist "$APP/Contents/"
CXX_FLAGS=(-std=c++20 -mmacosx-version-min=14.2 -Wall -Wextra -O2)
clang++ "${CXX_FLAGS[@]}" Helper/main.cpp -o "$HOST"
codesign --force --sign - --identifier local.tonebar.chain "$HOST"
clang++ "${CXX_FLAGS[@]}" -c Sources/Audio/Bridge.cpp -o build/Bridge.o
swiftc -O -module-cache-path build/Modules -target "$(uname -m)-apple-macosx14.2" -parse-as-library \
    -import-objc-header Sources/Audio/Bridge.h Sources/*.swift Sources/Audio/*.swift build/Bridge.o \
    -lc++ -o "$APP/Contents/MacOS/Tonebar"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

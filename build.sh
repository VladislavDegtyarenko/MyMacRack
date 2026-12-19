#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP=build/MyMacRack.app
HOST="$APP/Contents/Helpers/MyMacRackChain"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers"
cp Info.plist "$APP/Contents/"
if [[ -e .git ]] && revision=$(git describe --always --dirty --exclude '*'); then
    plutil -insert SourceRevision -string "$revision" "$APP/Contents/Info.plist"
fi
sh sparkle.sh
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/Resources"
ditto build/sparkle/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
cp build/sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE"
if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
    plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$APP/Contents/Info.plist"
    if [[ -n "${SPARKLE_FEED_URL:-}" ]]; then
        plutil -insert SUFeedURL -string "$SPARKLE_FEED_URL" "$APP/Contents/Info.plist"
    fi
fi
CXX_FLAGS=(-std=c++20 -mmacosx-version-min=14.2 -Wall -Wextra -O2)
# Precompiled with Xcode 26 so local builds need only Command Line Tools.
cp Resources/{Assets.car,AppIcon.icns} "$APP/Contents/Resources/"
cp Assets/{Light,Dark}.svg "$APP/Contents/Resources/"
cp Vendor/clap/LICENSE "$APP/Contents/Resources/CLAP-LICENSE"
cp Vendor/pluginterfaces/LICENSE.txt "$APP/Contents/Resources/VST3-LICENSE"
clang++ "${CXX_FLAGS[@]}" -fobjc-arc -IVendor -Wno-deprecated-anon-enum-enum-conversion \
    Helper/*.mm -framework Cocoa -framework AudioToolbox -o "$HOST"
codesign --force --sign - --identifier local.mymacrack.chain "$HOST"
clang++ "${CXX_FLAGS[@]}" -c Sources/Audio/Bridge.cpp -o build/Bridge.o
clang++ "${CXX_FLAGS[@]}" -c Sources/Audio/Transport.cpp -o build/Transport.o
swiftc -O -F build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -module-cache-path build/Modules -target "$(uname -m)-apple-macosx14.2" -parse-as-library \
    -import-objc-header Sources/Audio/Bridge.h Sources/*.swift Sources/Audio/*.swift build/Bridge.o build/Transport.o \
    -lc++ -o "$APP/Contents/MacOS/MyMacRack"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

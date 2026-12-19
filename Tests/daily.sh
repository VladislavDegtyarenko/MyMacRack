#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/Daily.app
ditto build/MyMacRack.app "$app"
plutil -replace CFBundleIdentifier -string local.mymacrack.daily "$app/Contents/Info.plist"
# Compile the test extension alongside the delegate to keep private UI access test-only.
cat Sources/MyMacRack.swift Tests/Daily.swift > build/Daily.swift
sources=()
for file in Sources/*.swift; do
    if [[ "$file" != Sources/MyMacRack.swift ]]; then
        sources+=("$file")
    fi
done
swiftc -F build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -D DAILY_TEST -parse-as-library -module-cache-path build/Modules -target arm64-apple-macosx14.2 \
    -import-objc-header Sources/Audio/Bridge.h "${sources[@]}" Sources/Audio/*.swift build/Daily.swift \
    build/{Bridge,Transport}.o -lc++ -o "$app/Contents/MacOS/MyMacRack"
codesign --force --sign - "$app"
session=$(mktemp -d "$PWD/build/daily.XXXXXX")
"$app/Contents/MacOS/MyMacRack" "$session/session.plist" first
"$app/Contents/MacOS/MyMacRack" "$session/session.plist" restart
test -s "$session/session.plist"

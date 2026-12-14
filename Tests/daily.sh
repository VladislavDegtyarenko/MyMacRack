#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/Daily.app
ditto build/Tonebar.app "$app"
plutil -replace CFBundleIdentifier -string local.tonebar.daily "$app/Contents/Info.plist"
# Compile the test extension alongside the delegate to keep private UI access test-only.
cat Sources/Tonebar.swift Tests/Daily.swift > build/Daily.swift
sources=()
for file in Sources/*.swift; do
    if [[ "$file" != Sources/Tonebar.swift ]]; then
        sources+=("$file")
    fi
done
swiftc -D DAILY_TEST -parse-as-library -module-cache-path build/Modules -target arm64-apple-macosx14.2 \
    -import-objc-header Sources/Audio/Bridge.h "${sources[@]}" Sources/Audio/*.swift build/Daily.swift \
    build/{Bridge,Transport}.o -lc++ -o "$app/Contents/MacOS/Tonebar"
codesign --force --sign - "$app"
session=$(mktemp -d "$PWD/build/daily.XXXXXX")
"$app/Contents/MacOS/Tonebar" "$session/session.plist" first
"$app/Contents/MacOS/Tonebar" "$session/session.plist" restart
test -s "$session/session.plist"

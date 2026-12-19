#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/Performance.app
ditto build/MyMacRack.app "$app"
plutil -replace CFBundleIdentifier -string local.mymacrack.performance "$app/Contents/Info.plist"
sed 's/await checkDaily()/await checkPerformance()/' Sources/MyMacRack.swift > build/Performance.swift
cat Tests/Daily.swift Tests/Performance.swift >> build/Performance.swift
sources=()
for file in Sources/*.swift; do
    if [[ "$file" != Sources/MyMacRack.swift ]]; then
        sources+=("$file")
    fi
done
clang++ -std=c++20 -mmacosx-version-min=14.2 -Wall -Wextra -O2 -c Tests/Performance.cpp -o build/Performance.o
swiftc -O -F build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -D DAILY_TEST -parse-as-library -module-cache-path build/Modules -target arm64-apple-macosx14.2 \
    -import-objc-header Tests/Performance.h "${sources[@]}" Sources/Audio/*.swift build/Performance.swift \
    build/{Bridge,Transport,Performance}.o -lc++ -o "$app/Contents/MacOS/MyMacRack"
codesign --force --sign - "$app"
session=$(mktemp -d "$PWD/build/performance.XXXXXX")
"$app/Contents/MacOS/MyMacRack" "$session/session.plist" "${1:-600}"

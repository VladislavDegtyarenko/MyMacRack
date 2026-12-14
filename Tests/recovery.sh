#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/RecoveryTests.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string local.tonebar.recoverytest "$app/Contents/Info.plist"
cp build/Tonebar.app/Contents/Helpers/TonebarChain "$app/Contents/Helpers/"
swiftc -module-cache-path build/Modules -import-objc-header Sources/Audio/Bridge.h \
    Sources/{Rack,Workspace,RowDrag,ChainHost,PluginCatalog}.swift Sources/Audio/*.swift \
    build/{Bridge,Transport}.o -lc++ Tests/RecoveryTests.swift -o "$app/Contents/MacOS/Tonebar"
codesign --force --sign - "$app"
"$app/Contents/MacOS/Tonebar"

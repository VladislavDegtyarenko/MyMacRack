#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/RecoveryTests.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string local.mymacrack.recoverytest "$app/Contents/Info.plist"
cp build/MyMacRack.app/Contents/Helpers/MyMacRackChain "$app/Contents/Helpers/"
swiftc -module-cache-path build/Modules -import-objc-header Sources/Audio/Bridge.h \
    Sources/{Rack,AnalyzerHeight,Workspace,RowDrag,ChainHost,PluginCatalog}.swift Sources/Audio/*.swift \
    build/{Bridge,Transport}.o -lc++ Tests/RecoveryTests.swift -o "$app/Contents/MacOS/MyMacRack"
codesign --force --sign - "$app"
"$app/Contents/MacOS/MyMacRack"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Tonebar.app
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/"
swiftc -O -module-cache-path build/Modules -target "$(uname -m)-apple-macosx14.2" -parse-as-library Sources/*.swift -o "$APP/Contents/MacOS/Tonebar"
codesign --force --sign - "$APP"

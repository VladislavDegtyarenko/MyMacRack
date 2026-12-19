#!/bin/bash
set -euo pipefail

: "${SPARKLE_PRIVATE_KEY:?Set the SPARKLE_PRIVATE_KEY repository secret before releasing.}"
printf '%s' "$SPARKLE_PRIVATE_KEY" | build/sparkle/bin/generate_appcast \
    --ed-key-file - --embed-release-notes \
    --download-url-prefix "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/download/v$VERSION/" dist
swift -module-cache-path build/Modules Tools/VerifyUpdate.swift \
    build/MyMacRack.app/Contents/Info.plist dist/appcast.xml "dist/MyMacRack-$VERSION-arm64.zip"

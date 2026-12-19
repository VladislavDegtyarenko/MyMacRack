#!/bin/bash
set -euo pipefail

: "${SPARKLE_PRIVATE_KEY:?Set the SPARKLE_PRIVATE_KEY repository secret before releasing.}"
printf '%s' "$SPARKLE_PRIVATE_KEY" | build/sparkle/bin/generate_appcast \
    --ed-key-file - --embed-release-notes \
    --download-url-prefix "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/download/v$VERSION/" dist
grep -q 'sparkle:edSignature=' dist/appcast.xml
grep -q 'sparkle-signatures:' dist/appcast.xml

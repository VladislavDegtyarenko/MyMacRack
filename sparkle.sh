#!/bin/sh
set -eu

version=2.11.0
checksum=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
archive="build/Sparkle-$version.tar.xz"
mkdir -p build
if [ ! -f "$archive" ]; then
    curl -fsSL --retry 3 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive.part"
    mv "$archive.part" "$archive"
fi

echo "$checksum  $archive" | shasum -a 256 -c -
mkdir -p build/sparkle
tar -xf "$archive" -C build/sparkle Sparkle.framework LICENSE bin

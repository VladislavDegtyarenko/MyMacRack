#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
./build.sh
clang++ -std=c++20 -mmacosx-version-min=14.2 -fobjc-arc -IVendor -Wno-deprecated-anon-enum-enum-conversion \
    -O2 Helper/{AudioUnit,Clap,Vst,EditorWindow,ParameterEditor}.mm Tests/PluginCheck.mm -framework AudioToolbox -framework Cocoa -o build/PluginCheck
for format in AU CLAP VST3; do
    build/PluginCheck "$format"
done
clang++ -std=c++20 Tests/ChainCheck.cpp Sources/Audio/Transport.cpp -o build/ChainCheck
build/ChainCheck "$PWD/build/MyMacRack.app/Contents/Helpers/MyMacRackChain" windows
bash Tests/recovery.sh

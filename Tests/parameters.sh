#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
clang++ -std=c++20 -mmacosx-version-min=14.2 -fobjc-arc -IVendor -Wno-deprecated-anon-enum-enum-conversion \
    -O2 Helper/{AudioUnit,Clap,Vst,EditorWindow,ParameterEditor}.mm Tests/Parameters.mm -framework AudioToolbox -framework Cocoa -o build/Parameters
for format in AUReverb2 AU CLAP VST3; do
    build/Parameters "$format"
done

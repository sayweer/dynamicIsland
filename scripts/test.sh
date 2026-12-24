#!/bin/bash
# Birim testlerini çalıştırır. Xcode varsa `swift test` yeter; yalnız Command Line Tools
# kuruluysa Swift Testing'in makro eklentisi ve çatısı ayrı bir yerdedir, yolu elle verilir.
set -euo pipefail
cd "$(dirname "$0")/.."

TOOLS="$(xcode-select -p)"
FLAGS=()
if [[ "$TOOLS" == */CommandLineTools ]]; then
    FRAMEWORKS="$TOOLS/Library/Developer/Frameworks"
    FLAGS=(
        -Xswiftc -plugin-path -Xswiftc "$TOOLS/usr/lib/swift/host/plugins/testing"
        -Xswiftc -F -Xswiftc "$FRAMEWORKS"
        -Xlinker -F -Xlinker "$FRAMEWORKS"
        -Xlinker -rpath -Xlinker "$FRAMEWORKS"
        -Xlinker -rpath -Xlinker "$TOOLS/Library/Developer/usr/lib"
    )
fi
swift test ${FLAGS[@]+"${FLAGS[@]}"} "$@"

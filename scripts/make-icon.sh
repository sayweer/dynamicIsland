#!/bin/bash
# AppBundle/AppIcon.icns dosyasını logonun geometrisinden yeniden üretir. Xcode gerekmez.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swiftc -parse-as-library -o "$WORK/make-icon" scripts/make-icon.swift Sources/DynamicIsland/Brand/LogoGeometry.swift
"$WORK/make-icon" "$WORK/master.png"

SET="$WORK/AppIcon.iconset"
mkdir "$SET"
for size in 16 32 128 256 512; do
    sips -z $size $size "$WORK/master.png" --out "$SET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$WORK/master.png" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o AppBundle/AppIcon.icns
echo "✓ AppBundle/AppIcon.icns"

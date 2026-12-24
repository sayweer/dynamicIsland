#!/bin/bash
# Builds DynamicIsland.app from the SwiftPM package — no Xcode required.
# Usage: ./build-app.sh [--run]
set -euo pipefail

cd "$(dirname "$0")"

echo "▸ Release build…"
swift build -c release

APP="build/DynamicIsland.app"
BIN=".build/release/DynamicIsland"

echo "▸ Bundle oluşturuluyor: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/DynamicIsland"
# Uygulamaya bağlanmaz; müzik bilgisini okumak için /usr/bin/perl'e yüklenir.
cp "$(dirname "$BIN")/libNowPlayingBridge.dylib" "$APP/Contents/Frameworks/"
cp AppBundle/Info.plist "$APP/Contents/Info.plist"
cp AppBundle/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "▸ Ad-hoc imzalanıyor…"
codesign --force --sign - "$APP/Contents/Frameworks/libNowPlayingBridge.dylib"
codesign --force --sign - "$APP"

echo "✓ Hazır: $APP"
if [[ "${1:-}" == "--run" ]]; then
    echo "▸ Başlatılıyor…"
    # -n: kurulu eski sürüm açıksa macOS yalnız onu öne getirirdi. Yeni kopya eskisini kapatır.
    open -n "$APP"
fi

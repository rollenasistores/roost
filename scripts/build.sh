#!/bin/bash
# Builds Roost.app into ./build (ad-hoc signed). Usage: scripts/build.sh [--run]
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Roost
APP=build/Roost.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Roost "$APP/Contents/MacOS/Roost"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Roost.icns "$APP/Contents/Resources/Roost.icns"
codesign --force --sign - --identifier dev.roost.app "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--run" ]]; then
    pkill -x Roost 2>/dev/null || true
    sleep 0.5
    open "$APP"
fi

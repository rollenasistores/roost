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
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)"
    SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --options runtime --timestamp --entitlements Resources/Roost.entitlements --sign "$SIGN_IDENTITY" --identifier dev.roost.app "$APP"
else
    codesign --force --entitlements Resources/Roost.entitlements --sign - --identifier dev.roost.app "$APP"
fi
echo "Built $APP (signed with: $SIGN_IDENTITY)"
if [[ "${1:-}" == "--run" ]]; then
    pkill -x Roost 2>/dev/null || true
    sleep 0.5
    open "$APP"
fi

#!/bin/bash
# Builds a universal Roost.app (Apple Silicon and Intel), signs, notarizes, and zips it for a GitHub release.
# Usage: scripts/release.sh   ->  build/Roost-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
swift build -c release --product Roost --arch arm64
swift build -c release --product Roost --arch x86_64
APP=build/Roost.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/arm64-apple-macosx/release/Roost .build/x86_64-apple-macosx/release/Roost \
    -output "$APP/Contents/MacOS/Roost"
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
codesign --verify --deep --strict "$APP"

ZIP="build/Roost-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

NOTARY_PROFILE="${NOTARY_PROFILE:-rackside-notary}"
if [[ -z "${SKIP_NOTARIZE:-}" && "$SIGN_IDENTITY" != "-" ]]; then
    echo "Notarizing Roost.app..."
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
fi

echo "Built $ZIP"
shasum -a 256 "$ZIP"

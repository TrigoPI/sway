#!/bin/sh
# Builds a universal (arm64 + x86_64) Sway, wraps it in an ad-hoc signed
# build/Sway.app, and zips it to build/Sway-<version>.zip for distribution.
set -eu
cd "$(dirname "$0")/.."

ARCHS="--arch arm64 --arch x86_64"
# shellcheck disable=SC2086
swift build -c release $ARCHS
# shellcheck disable=SC2086
BIN="$(swift build -c release $ARCHS --show-bin-path)/Sway"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"

APP=build/Sway.app
ZIP="build/Sway-$VERSION.zip"
rm -rf "$APP" "$ZIP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Sway"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

# ditto keeps the bundle's signature and metadata intact, unlike zip.
ditto -c -k --keepParent "$APP" "$ZIP"

echo "Built $APP and $ZIP (version $VERSION)"

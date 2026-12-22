#!/bin/sh
# Builds a universal (arm64 + x86_64) Sway, wraps it in an ad-hoc signed
# build/Sway.app, and zips it to build/Sway-<version>.zip for distribution.
set -eu
cd "$(dirname "$0")/.."

# One build per architecture, merged with lipo. A single multi-arch
# `swift build --arch arm64 --arch x86_64` goes through xcbuild, which in
# Xcode 16 rejects the package's swiftLanguageMode setting.
BIN=build/Sway-universal
mkdir -p build
SLICES=""
for ARCH in arm64 x86_64; do
    TRIPLE="$ARCH-apple-macosx14.0"
    swift build -c release --triple "$TRIPLE" --scratch-path ".build/$ARCH"
    SLICES="$SLICES $(swift build -c release --triple "$TRIPLE" --scratch-path ".build/$ARCH" --show-bin-path)/Sway"
done
# shellcheck disable=SC2086
lipo -create $SLICES -output "$BIN"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"

APP=build/Sway.app
ZIP="build/Sway-$VERSION.zip"
rm -rf "$APP" "$ZIP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Sway"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The web themes installed into the themes folder at first launch, and the
# guide to making one, kept up to date there.
cp -R Resources/WebThemes "$APP/Contents/Resources/WebThemes"
cp THEMES.md "$APP/Contents/Resources/WebThemes/THEMES.md"
# The hardened runtime, which notarization requires, blocks Apple Events and
# location unless the entitlements allow them.
codesign --force --options runtime --entitlements Resources/Sway.entitlements --sign - "$APP"

# ditto keeps the bundle's signature and metadata intact, unlike zip.
ditto -c -k --keepParent "$APP" "$ZIP"

echo "Built $APP and $ZIP (version $VERSION)"

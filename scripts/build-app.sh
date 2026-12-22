#!/bin/sh
# Builds a universal (arm64 + x86_64) Sway, wraps it in a signed
# build/Sway.app, and zips it to build/Sway-<version>.zip for distribution.
#
# Ad-hoc signed by default. To distribute it, set:
#   SWAY_SIGN_IDENTITY   the certificate, "Developer ID Application: …"
# and, to have Apple notarize it, an App Store Connect API key:
#   SWAY_NOTARY_KEY      the path to its .p8 file
#   SWAY_NOTARY_KEY_ID   its key ID
#   SWAY_NOTARY_ISSUER   its issuer ID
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
IDENTITY="${SWAY_SIGN_IDENTITY:--}"
# Notarization also wants Apple's timestamp, which an ad-hoc signature can't have.
if [ "$IDENTITY" = "-" ]; then TIMESTAMP="--timestamp=none"; else TIMESTAMP="--timestamp"; fi
codesign --force --options runtime "$TIMESTAMP" \
    --entitlements Resources/Sway.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

# ditto keeps the bundle's signature and metadata intact, unlike zip.
ditto -c -k --keepParent "$APP" "$ZIP"

if [ -n "${SWAY_NOTARY_KEY:-}" ]; then
    if [ "$IDENTITY" = "-" ]; then
        echo "Notarizing needs SWAY_SIGN_IDENTITY, a Developer ID" >&2
        exit 1
    fi
    notary() {
        xcrun notarytool "$@" --key "$SWAY_NOTARY_KEY" \
            --key-id "$SWAY_NOTARY_KEY_ID" --issuer "$SWAY_NOTARY_ISSUER"
    }
    RESULT=build/notarization.plist
    notary submit "$ZIP" --wait --timeout 30m --output-format plist > "$RESULT"
    STATUS="$(/usr/libexec/PlistBuddy -c 'Print :status' "$RESULT")"
    if [ "$STATUS" != "Accepted" ]; then
        echo "Apple did not notarize $ZIP: $STATUS" >&2
        notary log "$(/usr/libexec/PlistBuddy -c 'Print :id' "$RESULT")" >&2
        exit 1
    fi
    # The ticket goes into the app, so it opens offline too, then into the zip.
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
    rm "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
fi

echo "Built $APP and $ZIP (version $VERSION)"

#!/bin/sh
# Builds the SwayCam prototype for this Mac's architecture and wraps it in
# an ad-hoc signed build/SwayCam.app. Not released: Sway is built and
# shipped by build-app.sh alone.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product SwayCam
BIN="$(swift build -c release --show-bin-path)/SwayCam"

APP=build/SwayCam.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SwayCam"
cp Resources/SwayCam/Info.plist "$APP/Contents/Info.plist"
cp Resources/Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "Built $APP"

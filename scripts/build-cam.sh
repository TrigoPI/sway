#!/bin/sh
# Builds SwayCam, the virtual camera, with its camera extension inside,
# signed with your Apple Development identity (SwayCam.xcodeproj, automatic
# signing), and installs it in /Applications: macOS only installs a camera
# extension from there. Not released: Sway is built and shipped by
# build-app.sh alone.
#
# Needs Xcode signed in to the team in the project (DEVELOPMENT_TEAM); the
# -allowProvisioning flags let it register this Mac and the identifiers and
# make the profiles. Each build gets a new CFBundleVersion, so SwayCam replaces the
# extension it installed before.
set -eu
cd "$(dirname "$0")/.."

DERIVED=build/SwayCam-derived
xcodebuild -project SwayCam.xcodeproj -scheme "SwayCam App" -configuration Release \
    -derivedDataPath "$DERIVED" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    CURRENT_PROJECT_VERSION="$(date +%s)" \
    build

APP=/Applications/SwayCam.app
osascript -e 'tell application id "io.github.trigopi.sway.cam" to quit' 2>/dev/null || true
rm -rf "$APP"
ditto "$DERIVED/Build/Products/Release/SwayCam.app" "$APP"

echo "Installed $APP"

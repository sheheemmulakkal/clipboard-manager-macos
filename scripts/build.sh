#!/bin/sh
# Builds Clip and signs it with the local "Clip Local Signing" certificate when it exists,
# so macOS keeps Clip's Accessibility permission across rebuilds. Without the certificate
# the build is ad-hoc signed and the permission must be granted again after each build.
set -e
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd build -quiet
APP=build/dd/Build/Products/Debug/Clip.app
if security find-identity -p codesigning | grep -q "Clip Local Signing"; then
  codesign --force --deep --sign "Clip Local Signing" "$APP"
  echo "Signed with Clip Local Signing: $APP"
else
  echo "Ad-hoc signed (no 'Clip Local Signing' certificate): $APP"
fi
codesign -d -r- "$APP" 2>&1 | tail -1

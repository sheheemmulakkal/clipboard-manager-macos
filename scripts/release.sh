#!/bin/bash
# Builds a signed, notarized Clip-<version>.dmg in dist/.
#
# Needs (once): a "Developer ID Application" certificate in your keychain, and a notary
# profile stored with:
#   xcrun notarytool store-credentials clip-notary --apple-id YOU@example.com --team-id TEAMID
#
# Then:
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=clip-notary scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

: "${DEVELOPER_ID:?Set DEVELOPER_ID to your 'Developer ID Application: Name (TEAMID)' identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile name}"
TEAM_ID=$(sed -E 's/.*\(([A-Z0-9]+)\)$/\1/' <<<"$DEVELOPER_ID")
VERSION=$(sed -nE 's/.*MARKETING_VERSION: "([^"]+)".*/\1/p' project.yml)
DD=build/release
APP="$DD/Build/Products/Release/Clip.app"
DMG="dist/Clip-$VERSION.dmg"

echo "==> Clip $VERSION, team $TEAM_ID"
if [ -n "$(git status --porcelain)" ]; then
  echo "Working tree has uncommitted changes; commit them first." >&2
  exit 1
fi

xcodegen generate >/dev/null
echo "==> Testing"
xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd -destination 'platform=macOS' test -quiet

echo "==> Building Release"
rm -rf "$DD"
xcodebuild -project Clip.xcodeproj -scheme Clip -configuration Release -derivedDataPath "$DD" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$DEVELOPER_ID" DEVELOPMENT_TEAM="$TEAM_ID" \
  ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS="--timestamp" build -quiet

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - "$APP" >/dev/null

echo "==> Notarizing the app"
mkdir -p dist
ZIP="$DD/Clip-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"

echo "==> Making the disk image"
STAGE="$DD/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Clip $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG" >/dev/null
codesign --sign "$DEVELOPER_ID" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"

spctl --assess --type open --context context:primary-signature --verbose "$DMG"
spctl --assess --type execute --verbose "$APP"
shasum -a 256 "$DMG" | tee "$DMG.sha256"
echo "==> Done: $DMG"

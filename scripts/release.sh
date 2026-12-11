#!/bin/bash
# Builds dist/Clip-<version>.dmg (and a .zip), each with a SHA-256 file.
#
# Two ways to sign:
#
# 1. Without an Apple Developer account (default): signs with your own certificate,
#    "Clip Local Signing" (Keychain Access → Certificate Assistant → Create a Certificate…,
#    Identity Type: Self-Signed Root, Certificate Type: Code Signing). Every release signed
#    with the same certificate keeps users' Accessibility permission across updates.
#    Not notarized: people approve Clip once in System Settings → Privacy & Security.
#    Back the certificate up (export it as .p12 with a password): if it is lost, everyone
#    has to grant Accessibility again after the next update.
#
#      scripts/release.sh
#
# 2. With an Apple Developer account: Developer ID + notarization, no warning on first open.
#
#      xcrun notarytool store-credentials clip-notary --apple-id YOU@example.com --team-id TEAMID
#      DEVELOPER_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=clip-notary scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SELF_IDENTITY="${SIGN_IDENTITY:-Clip Local Signing}"
VERSION=$(sed -nE 's/.*MARKETING_VERSION: "([^"]+)".*/\1/p' project.yml)
DD=build/release
APP="$DD/Build/Products/Release/Clip.app"
DMG="dist/Clip-$VERSION.dmg"
ZIP="dist/Clip-$VERSION.zip"

if [ -n "${DEVELOPER_ID:-}" ]; then
  : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile name}"
  MODE=developer-id
  TEAM_ID=$(sed -E 's/.*\(([A-Z0-9]+)\)$/\1/' <<<"$DEVELOPER_ID")
  IDENTITY="$DEVELOPER_ID"
else
  MODE=self-signed
  IDENTITY="$SELF_IDENTITY"
  if ! security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    echo "No '$IDENTITY' certificate in your keychain. Create it in Keychain Access:" >&2
    echo "  Certificate Assistant → Create a Certificate… → Name: $IDENTITY," >&2
    echo "  Identity Type: Self-Signed Root, Certificate Type: Code Signing." >&2
    exit 1
  fi
fi
echo "==> Clip $VERSION ($MODE, signed by $IDENTITY)"

if [ -n "$(git status --porcelain)" ]; then
  echo "Working tree has uncommitted changes; commit them first." >&2
  exit 1
fi

xcodegen generate >/dev/null
echo "==> Testing"
xcodebuild -project Clip.xcodeproj -scheme Clip -derivedDataPath build/dd -destination 'platform=macOS' test -quiet

echo "==> Building Release"
rm -rf "$DD"
if [ "$MODE" = developer-id ]; then
  xcodebuild -project Clip.xcodeproj -scheme Clip -configuration Release -derivedDataPath "$DD" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM_ID" \
    ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS="--timestamp" build -quiet
else
  # Built ad-hoc, then signed inside-out with the local certificate. The hardened runtime is
  # only needed for notarization; without a team ID it would refuse Clip's own framework.
  xcodebuild -project Clip.xcodeproj -scheme Clip -configuration Release -derivedDataPath "$DD" \
    CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO build -quiet
  find "$APP/Contents/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) 2>/dev/null |
    while read -r item; do codesign --force --sign "$IDENTITY" "$item"; done
  codesign --force --sign "$IDENTITY" --entitlements Sources/Clip/Clip.entitlements "$APP"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
echo "Designated requirement: $(codesign -d -r- "$APP" 2>&1 | tail -1)"
mkdir -p dist

if [ "$MODE" = developer-id ]; then
  echo "==> Notarizing the app"
  ditto -c -k --keepParent "$APP" "$DD/notarize.zip"
  xcrun notarytool submit "$DD/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
fi

echo "==> Packaging"
rm -f "$DMG" "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
STAGE="$DD/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Clip $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG" >/dev/null
if [ "$MODE" = developer-id ]; then codesign --sign "$IDENTITY" --timestamp "$DMG"; else codesign --sign "$IDENTITY" "$DMG"; fi

if [ "$MODE" = developer-id ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi

(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
cat dist/*"$VERSION"*.sha256
echo "==> Done: $DMG and $ZIP"

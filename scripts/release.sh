#!/bin/zsh
# Builds a signed, notarized QueBit.app and a zip/dmg ready to publish.
#
# One-time setup:
#   1. A "Developer ID Application" certificate in the login keychain.
#   2. Notary credentials stored in the keychain:
#        xcrun notarytool store-credentials QueBit-notary --apple-id <id> --team-id <TEAM> --password <app-specific>
#
# Usage:
#   TEAM_ID=ABCDE12345 scripts/release.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."
: "${TEAM_ID:?set TEAM_ID to your Apple Developer team id}"
PROFILE="${NOTARY_PROFILE:-QueBit-notary}"
VERSION="${1:-$(xcodebuild -project QueBit.xcodeproj -showBuildSettings -configuration Release 2>/dev/null | awk '/MARKETING_VERSION/ {print $3; exit}')}"
BUILD="$(git rev-list --count HEAD)"
OUT="build/release/$VERSION"
rm -rf "$OUT" && mkdir -p "$OUT"

echo "==> Tests"
(cd QueBitCore && swift test --skip Live)

echo "==> Archive $VERSION ($BUILD)"
xcodebuild -project QueBit.xcodeproj -scheme QueBit -configuration Release \
  -archivePath "$OUT/QueBit.xcarchive" \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  archive

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
</dict></plist>
PLIST

echo "==> Export"
xcodebuild -exportArchive -archivePath "$OUT/QueBit.xcarchive" -exportPath "$OUT" -exportOptionsPlist "$OUT/ExportOptions.plist"
APP="$OUT/QueBit.app"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Notarize"
ZIP="$OUT/QueBit-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm "$ZIP" && ditto -c -k --keepParent "$APP" "$ZIP"   # zip again with the stapled ticket

echo "==> DMG"
DMG="$OUT/QueBit-$VERSION.dmg"
hdiutil create -volname "QueBit" -srcfolder "$APP" -ov -format UDZO "$DMG"
codesign --sign "Developer ID Application" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"

echo "Done: $ZIP, $DMG"

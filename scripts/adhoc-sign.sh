#!/bin/zsh
# Ad-hoc signs QueBit.app for builds without a Developer ID certificate.
# Sparkle comes pre-signed by its own team; with hardened runtime the app (no team) may only load
# libraries without a team either, so Sparkle is re-signed inside-out, then the app itself.
#   scripts/adhoc-sign.sh path/to/QueBit.app
set -euo pipefail
APP="${1:?usage: scripts/adhoc-sign.sh QueBit.app}"
ENT="$(cd "$(dirname "$0")/.." && pwd)/Config/QueBit.entitlements"
F="$APP/Contents/Frameworks/Sparkle.framework"
# No hardened runtime: its library validation rejects ad-hoc libraries (it only matters for notarization).
sign() { codesign --force --sign - --timestamp=none "$@"; }

sign "$F/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$F/Versions/B/XPCServices/Downloader.xpc"
sign "$F/Versions/B/Autoupdate"
sign "$F/Versions/B/Updater.app"
sign "$F"

# Expand the build-setting placeholder Xcode would have filled in.
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")
TMP_ENT=$(mktemp)
sed "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/g" "$ENT" > "$TMP_ENT"
sign --entitlements "$TMP_ENT" "$APP"
rm "$TMP_ENT"
codesign --verify --deep --strict "$APP"
echo "ad-hoc signed: $APP"

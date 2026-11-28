#!/bin/zsh
# Signs a release zip for Sparkle and writes appcast.xml next to it.
#   SPARKLE_BIN=path/to/Sparkle/bin scripts/make-appcast.sh <zip> <version> <build> <download-url> [notes-url]
# The EdDSA private key is read from $SPARKLE_PRIVATE_KEY, or from the login keychain when unset.
set -euo pipefail
ZIP="$1"; VERSION="$2"; BUILD="$3"; URL="$4"; NOTES="${5:-}"
SIGN="${SPARKLE_BIN:?set SPARKLE_BIN to Sparkle's bin folder}/sign_update"

# Errors go out as GitHub annotations too ("::error::"), readable without opening the log.
fail() { echo "::error::$1"; echo "$1" >&2; exit 1; }
[ -x "$SIGN" ] || fail "sign_update not found at $SIGN"
[ -f "$ZIP" ] || fail "archive not found: $ZIP"

if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  KEY=$(printf '%s' "$SPARKLE_PRIVATE_KEY" | tr -d ' \r\n\t')
  BYTES=$(printf '%s' "$KEY" | base64 --decode 2>/dev/null | wc -c | tr -d ' ')
  [ "$BYTES" = "32" ] || [ "$BYTES" = "64" ] || fail "SPARKLE_PRIVATE_KEY is not an exported Sparkle key (base64 of $BYTES bytes, ${#KEY} characters)"
  ATTRS=$(printf '%s\n' "$KEY" | "$SIGN" --ed-key-file - "$ZIP" 2>&1) || fail "sign_update failed: $ATTRS"
else
  ATTRS=$("$SIGN" --account quebit "$ZIP" 2>&1) || fail "sign_update failed: $ATTRS"
fi
[[ "$ATTRS" == *edSignature* ]] || fail "sign_update gave no signature: $ATTRS"

OUT="$(dirname "$ZIP")/appcast.xml"
DATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
cat > "$OUT" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>QueBit</title>
    <item>
      <title>QueBit $VERSION</title>
      <pubDate>$DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>${NOTES:+
      <sparkle:fullReleaseNotesLink>$NOTES</sparkle:fullReleaseNotesLink>}
      <enclosure url="$URL" type="application/octet-stream" $ATTRS/>
    </item>
  </channel>
</rss>
XML
echo "$OUT"

#!/bin/zsh
# Signs a release zip for Sparkle and writes appcast.xml next to it.
#   SPARKLE_BIN=path/to/Sparkle/bin scripts/make-appcast.sh <zip> <version> <build> <download-url> [notes-url]
# The EdDSA private key is read from $SPARKLE_PRIVATE_KEY, or from the login keychain when unset.
set -euo pipefail
ZIP="$1"; VERSION="$2"; BUILD="$3"; URL="$4"; NOTES="${5:-}"
SIGN="${SPARKLE_BIN:?set SPARKLE_BIN to Sparkle's bin folder}/sign_update"

if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  ATTRS=$(echo "$SPARKLE_PRIVATE_KEY" | "$SIGN" --ed-key-file - "$ZIP")
else
  ATTRS=$("$SIGN" --account quebit "$ZIP")
fi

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

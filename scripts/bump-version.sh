#!/bin/zsh
# Sets the app version and tags it; pushing the tag starts the Release workflow.
#   scripts/bump-version.sh 0.2.0 && git push origin main v0.2.0
set -euo pipefail
cd "$(dirname "$0")/.."
V="${1:?usage: scripts/bump-version.sh X.Y.Z}"
[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must be X.Y.Z"; exit 1; }
sed -i '' -E "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = $V;/g" QueBit.xcodeproj/project.pbxproj
git add QueBit.xcodeproj/project.pbxproj
git commit -m "Version $V"
git tag -a "v$V" -m "QueBit $V"
echo "Tagged v$V. Push with: git push origin main v$V"

#!/usr/bin/env bash
# App Store build on the owner's Mac (ADR-040): developer mode + WS_APPSTORE, signed automatically
# with the Apple account signed in to Xcode, archived, then opened in Xcode's Organizer, where
# "Distribute App → App Store Connect → Upload" sends it.
#
#   cd ios && bash scripts/appstore.sh TEAM_ID
#
# TEAM_ID: 10 characters, developer.apple.com → Account → Membership details.
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM="${1:-${APPLE_TEAM_ID:-}}"
if [ -z "$TEAM" ]; then
  echo "Usage: bash scripts/appstore.sh TEAM_ID   (Membership details on developer.apple.com)" >&2
  exit 1
fi

command -v xcodebuild >/dev/null || { echo "Install Xcode from the Mac App Store first." >&2; exit 1; }
# Apple refuses uploads made with an SDK older than iOS 27 from April 2027 (ITMS-90725, ADR-067).
python3 scripts/check-sdk.py toolchain
if ! command -v xcodegen >/dev/null; then
  command -v brew >/dev/null || { echo "Install Homebrew (https://brew.sh), then run this again." >&2; exit 1; }
  brew install xcodegen
fi

# Xcode 27's SDK adds the extra large widget sizes (ADR-030).
XCODE_MAJOR=$(xcodebuild -version | awk '/^Xcode/ {split($2, v, "."); print v[1]}')
CONDITIONS="WS_DEVELOPER WS_APPSTORE"
[ "${XCODE_MAJOR:-0}" -ge 27 ] && CONDITIONS="WS_XL27 $CONDITIONS"

# Build numbers only have to grow: the date and time do.
BUILD=$(TZ=Africa/Cairo date +%Y%m%d%H%M)
ARCHIVE="build/WidgetStudio-$BUILD.xcarchive"

echo "Xcode $XCODE_MAJOR · conditions: $CONDITIONS · build $BUILD"
xcodegen generate
mkdir -p build
xcodebuild archive \
  -project WidgetStudio.xcodeproj -scheme WidgetStudio \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  "WS_EXTRA_CONDITIONS=$CONDITIONS" \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
  CURRENT_PROJECT_VERSION="$BUILD" \
  | tee build/appstore-archive.log | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" || true

if [ ! -d "$ARCHIVE" ]; then
  echo "Archive failed; see ios/build/appstore-archive.log (signing errors: is your Apple ID added in Xcode → Settings → Accounts?)." >&2
  exit 1
fi

python3 scripts/check-sdk.py bundle "$ARCHIVE"
echo "Done: $ARCHIVE. Opening the Organizer → Distribute App → App Store Connect → Upload."
open "$ARCHIVE"

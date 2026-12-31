#!/usr/bin/env bash
# Builds, signs and uploads the App Store build from the Mac, without GitHub (ADR-046). Same least-privilege signing as
# the CI job (ADR-041): manual signing, a Developer-role key, a throwaway keychain. Run it in Terminal:
#
#   bash ~/Documents/widget/ios/scripts/upload-from-mac.sh
#
# The Issuer ID comes from issuer-id.txt in the signing folder, else it asks (App Store Connect → Users and Access → Integrations). It signs with the Apple Distribution
# certificate of the login keychain (macOS asks once to allow codesign: Always Allow), or, on a Mac without it, with
# dist.p12 and its password. Passwords are never saved.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077

# Apple refuses uploads made with an SDK older than iOS 27 from April 2027 (ITMS-90725, ADR-067): stop before anything is signed.
python3 scripts/check-sdk.py toolchain

SIGNING="${WS_SIGNING_DIR:-$HOME/Documents/WidgetStudio-signing}"
XCODEGEN="$HOME/.local/xcodegen/bin/xcodegen"
[ -x "$XCODEGEN" ] || XCODEGEN="$(command -v xcodegen)"
KEY=$(ls "$SIGNING"/AuthKey_*.p8 | head -1)
KEY_ID=$(basename "$KEY" .p8); KEY_ID=${KEY_ID#AuthKey_}

HAS_IDENTITY=no
if security find-identity -p codesigning | grep -q "Apple Distribution"; then HAS_IDENTITY=yes; fi
if [ "$HAS_IDENTITY" = no ] && [ -z "${DIST_CERT_PASSWORD:-}" ]; then read -r -s -p "dist.p12 password: " DIST_CERT_PASSWORD; echo; fi
if [ -z "${ASC_ISSUER_ID:-}" ] && [ -s "$SIGNING/issuer-id.txt" ]; then ASC_ISSUER_ID=$(cat "$SIGNING/issuer-id.txt"); fi
if [ -z "${ASC_ISSUER_ID:-}" ]; then read -r -p "Issuer ID: " ASC_ISSUER_ID; fi

TMP=$(mktemp -d)
KC="$TMP/signing.keychain-db"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
OLD_KEYCHAINS=()
while IFS= read -r line; do OLD_KEYCHAINS+=("$line"); done < <(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')
INSTALLED=()
cleanup() {
  security list-keychains -d user -s "${OLD_KEYCHAINS[@]}" || true
  security delete-keychain "$KC" 2>/dev/null || true
  for f in ${INSTALLED[@]+"${INSTALLED[@]}"}; do rm -f "$f"; done
  rm -rf "$TMP"
}
trap cleanup EXIT

KCP=$(openssl rand -hex 24)
security create-keychain -p "$KCP" "$KC"
security set-keychain-settings -lut 7200 "$KC"
security unlock-keychain -p "$KCP" "$KC"
# Apple's public intermediate certificate (G3): without it macOS calls the distribution certificate invalid.
G3_SHA256="DC:F2:18:78:C7:7F:41:98:E4:B4:61:4F:03:D6:96:D8:9C:66:C6:60:08:D4:24:4E:1B:99:16:1A:AC:91:60:1F"
curl -fsS -m 30 -o "$TMP/g3.cer" https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer
openssl x509 -inform DER -in "$TMP/g3.cer" -noout -fingerprint -sha256 | grep -q "$G3_SHA256" \
  || { echo "Unexpected Apple intermediate certificate." >&2; exit 1; }
security import "$TMP/g3.cer" -k "$KC" >/dev/null
SIGN_FLAGS=""
if [ "$HAS_IDENTITY" = no ]; then
  security import "$SIGNING/dist.p12" -k "$KC" -P "$DIST_CERT_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null \
    || { echo "Could not open dist.p12: check the password." >&2; exit 1; }
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KCP" "$KC" >/dev/null 2>&1
  SIGN_FLAGS="--keychain $KC"
fi
unset DIST_CERT_PASSWORD
security list-keychains -d user -s "$KC" "${OLD_KEYCHAINS[@]}"
security find-identity -v -p codesigning | grep -q "Apple Distribution" \
  || { echo "No valid Apple Distribution certificate." >&2; exit 1; }

mkdir -p "$PROFILES"
field() { /usr/libexec/PlistBuddy -c "Print :$2" "$TMP/$1.plist"; }
for kind in app widget; do
  security cms -D -i "$SIGNING/$kind.mobileprovision" > "$TMP/$kind.plist" 2>/dev/null
  target="$PROFILES/$(field $kind UUID).mobileprovision"
  if [ ! -e "$target" ]; then cp "$SIGNING/$kind.mobileprovision" "$target"; INSTALLED+=("$target"); fi
done
TEAM=$(field app TeamIdentifier:0)
APP_PROFILE=$(field app Name); WIDGET_PROFILE=$(field widget Name)
APP_ID=$(field app Entitlements:application-identifier); APP_ID=${APP_ID#*.}
WIDGET_ID=$(field widget Entitlements:application-identifier); WIDGET_ID=${WIDGET_ID#*.}

CONDITIONS="WS_DEVELOPER WS_APPSTORE"
# Xcode 27's SDK adds the extra large widget sizes (ADR-030).
[ "$(xcodebuild -version | awk '/^Xcode/ {split($2, v, "."); print v[1]}')" -ge 27 ] && CONDITIONS="WS_XL27 $CONDITIONS"
# The same numbering as the CI job: Cairo time, whatever the Mac's time zone, so every upload is newer than the last.
BUILD=$(TZ=Africa/Cairo date +%Y%m%d%H%M)
ARCHIVE="build/WidgetStudio-$BUILD.xcarchive"
echo "Build $BUILD · $CONDITIONS"

"$XCODEGEN" generate -q
mkdir -p build
xcodebuild archive -project WidgetStudio.xcodeproj -scheme WidgetStudio -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath build/DerivedDataStore \
  "WS_EXTRA_CONDITIONS=$CONDITIONS" DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Apple Distribution" OTHER_CODE_SIGN_FLAGS="$SIGN_FLAGS" \
  WS_APP_PROFILE="$APP_PROFILE" WS_WIDGET_PROFILE="$WIDGET_PROFILE" CURRENT_PROJECT_VERSION="$BUILD" \
  > build/archive.log 2>&1 || { grep -E "error:" build/archive.log | sort -u; echo "Archive failed: ios/build/archive.log" >&2; exit 1; }
python3 scripts/check-sdk.py bundle "$ARCHIVE"
echo "Archive signed. Uploading…"

cat > "$TMP/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>teamID</key><string>$TEAM</string>
  <key>provisioningProfiles</key><dict>
    <key>$APP_ID</key><string>$APP_PROFILE</string>
    <key>$WIDGET_ID</key><string>$WIDGET_PROFILE</string>
  </dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$TMP/ExportOptions.plist" \
  -exportPath build/export -authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" > build/export.log 2>&1 \
  || { grep -E "error|Error" build/export.log | sort -u | head -20; echo "Upload failed: ios/build/export.log" >&2; exit 1; }
echo "Uploaded build $BUILD: https://appstoreconnect.apple.com/apps → TestFlight (10–30 minutes)."

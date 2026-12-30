#!/bin/bash
# Build Runout for macOS and package it as a DMG. The release workflow and a local build both use
# this, so packaging can be tested without pushing a tag.
#
#   scripts/package-mac.sh 0.1.0 [output-dir]
#
# Environment:
#   SIGN_IDENTITY  codesign identity (name or SHA-1). Default "-" signs ad hoc, which is only good
#                  for running on this Mac. A public build needs a Developer ID Application identity.
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                  App Store Connect API key. When set, the app and the DMG are notarized and stapled.
set -euo pipefail

VERSION="${1:?usage: scripts/package-mac.sh VERSION [output-dir]}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION must look like 1.2.3, got '$VERSION'" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "${2:-$ROOT/build}"
OUT="$(cd "${2:-$ROOT/build}" && pwd)"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ENTITLEMENTS="$ROOT/Sources/Platform/macOS/Runout.entitlements"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cd "$ROOT"
xcodegen generate --quiet

# Built unsigned and signed below: Xcode's automatic signing wants an Apple account, which a CI
# runner doesn't have, and these entitlements need no provisioning profile.
xcodebuild -project Runout.xcodeproj -scheme RunoutMac -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$OUT/DerivedData" -quiet \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" build

mkdir "$WORK/dmg"
APP="$WORK/dmg/Runout.app"
ditto "$OUT/DerivedData/Build/Products/Release/Runout.app" "$APP"

# Apple's timestamp server is needed for notarization, and can't be used with an ad hoc signature.
TIMESTAMP=--timestamp
[ "$SIGN_IDENTITY" = "-" ] && TIMESTAMP=--timestamp=none
codesign --force --options runtime "$TIMESTAMP" --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

notarize() { # FILE_TO_SUBMIT FILE_TO_STAPLE
  local result
  # notarytool exits 0 even when Apple rejects the upload, so check the status it reports.
  result="$(xcrun notarytool submit "$1" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" --wait --output-format json)"
  echo "$result"
  if [ "$(plutil -extract status raw -o - - <<<"$result")" != "Accepted" ]; then
    xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$result")" --key "$NOTARY_KEY_PATH" \
      --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" >&2 || true
    echo "Apple did not accept $1" >&2
    return 1
  fi
  xcrun stapler staple "$2"
}

# The app gets its own ticket as well as the DMG, so it still opens offline once copied out.
if [ -n "${NOTARY_KEY_PATH:-}" ]; then
  ditto -c -k --keepParent "$APP" "$WORK/Runout.zip"
  notarize "$WORK/Runout.zip" "$APP"
fi

ln -s /Applications "$WORK/dmg/Applications"
DMG="$OUT/Runout-$VERSION.dmg"
hdiutil create -quiet -volname "Runout $VERSION" -srcfolder "$WORK/dmg" -ov -format UDZO "$DMG"
if [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
if [ -n "${NOTARY_KEY_PATH:-}" ]; then
  notarize "$DMG" "$DMG"
  # What a downloader's Mac will check.
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  spctl --assess --type execute --verbose=2 "$APP"
fi
echo "$DMG"

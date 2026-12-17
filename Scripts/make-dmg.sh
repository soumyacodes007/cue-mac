#!/usr/bin/env bash
# Builds build/Cue-<version>.dmg with a drag-to-Applications layout.
# With SIGN_IDENTITY and NOTARY_PROFILE (a notarytool keychain profile) it is also notarized.
set -euo pipefail
cd "$(dirname "$0")/.."

./Scripts/build-app.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
DMG="build/Cue-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R build/Cue.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
# Until the app is notarized, say how to get past Gatekeeper the first time.
if [[ -z "${NOTARY_PROFILE:-}" ]]; then cp Resources/Open-the-first-time.txt "$STAGE/Open the first time.txt"; fi
rm -f "$DMG"
hdiutil create -volname Cue -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi
echo "Built $DMG"

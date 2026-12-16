#!/bin/sh
# Builds build/DS620-Scan.dmg: the app (driver inside) and an Applications shortcut, plus install notes.
# Signing is whatever bundle.sh used. With an Apple Development profile the app only launches on Macs whose
# UDID is registered in the team; see DISTRIBUTION.md for the Developer ID route that works anywhere.
# Skip the rebuild with NO_BUILD=1.
set -e
cd "$(dirname "$0")/.."
[ -n "$NO_BUILD" ] && [ -d "build/DS620 Scan.app" ] || sh scripts/bundle.sh
STAGE="build/dmg-stage"
rm -rf "$STAGE" build/DS620-Scan.dmg
mkdir -p "$STAGE"
cp -R "build/DS620 Scan.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp scripts/dmg-readme.txt "$STAGE/Read Me First.txt"
hdiutil create -quiet -volname "DS620 Scan" -srcfolder "$STAGE" -ov -format UDZO build/DS620-Scan.dmg
rm -rf "$STAGE"
if [ -n "$RELEASE" ]; then
  # NOTARY_PROFILE: notarytool keychain profile (xcrun notarytool store-credentials)
  codesign --force --timestamp --sign "${SIGN_ID:-Developer ID Application: ohad israeli (7ZGBG87BM3)}" build/DS620-Scan.dmg
  xcrun notarytool submit build/DS620-Scan.dmg --keychain-profile "${NOTARY_PROFILE:-notary}" --wait
  xcrun stapler staple build/DS620-Scan.dmg
fi
echo "Built build/DS620-Scan.dmg"

#!/bin/sh
# Developer ID build of the driver app: unsigned Release build, then embed the distribution profiles and sign.
# Output: driver/build/release/Build/Products/Release/DS620.app (ready for scripts/bundle.sh with RELEASE=1).
# Profiles: PROFILES (default ~/.app-store/provision) holds DSmobile-620-scan-app/-drv .provisionprofile.
set -e
cd "$(dirname "$0")/../driver"
PROFILES="${PROFILES:-$HOME/.app-store/provision}"
ID="${SIGN_ID:-Developer ID Application: ohad israeli (7ZGBG87BM3)}"
OUT=build/release/Build/Products/Release
rm -rf build/release
xcodebuild -project DS620.xcodeproj -scheme DS620 -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/release CODE_SIGNING_ALLOWED=NO GCC_OPTIMIZATION_LEVEL=2 build >/dev/null
APP="$OUT/DS620.app"
DEXT="$APP/Contents/Library/SystemExtensions/com.ohadisraeli.ds620.driver.dext"
# Icon: System Settings shows the containing app's icon next to the extension.
mkdir -p "$APP/Contents/Resources"
cp ../Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
cp "$PROFILES/DSmobile-620-scan-app.provisionprofile" "$APP/Contents/embedded.provisionprofile"
cp "$PROFILES/DSmobile-620-scan-drv.provisionprofile" "$DEXT/embedded.provisionprofile"   # dext bundles are flat
codesign --force --timestamp --options runtime --sign "$ID" --entitlements dext/DS620Driver.release.entitlements "$DEXT"
codesign --force --timestamp --options runtime --sign "$ID" --entitlements app/DS620App.release.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "Signed $APP"

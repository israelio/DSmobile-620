#!/bin/sh
# Builds DS620 Scan.app into ./build (release, arm64, ad-hoc signed).
set -e
cd "$(dirname "$0")/.."
swift build -c release --product DS620Scan
APP="build/DS620 Scan.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/DS620Scan" "$APP/Contents/MacOS/DS620Scan"
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Native driver app (with the dext inside). Built and signed by Xcode with its own entitlements and
# provisioning profile; do not re-sign it here.
# RELEASE=1: Developer ID build with the distribution profiles (scripts/sign-release.sh), notarizable.
if [ -n "$RELEASE" ]; then
  sh scripts/sign-release.sh
  cp -R driver/build/release/Build/Products/Release/DS620.app "$APP/Contents/Helpers/DS620.app"
else
  (cd driver && DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-7ZGBG87BM3}" just build app)
  cp -R driver/build/xcode/Build/Products/Debug/DS620.app "$APP/Contents/Helpers/DS620.app"
fi
# Optional legacy Rosetta TWAIN helper (needs the Brother driver installed): WITH_TWAIN=1
if [ -n "$WITH_TWAIN" ]; then
  ./scripts/build-helper.sh
  cp build/ds620-twain-helper "$APP/Contents/Helpers/ds620-twain-helper"
fi
# A stable identity keeps macOS privacy (TCC) grants across rebuilds; ad-hoc ("-") changes identity every build.
if [ -n "$RELEASE" ]; then SIGN_ID="${SIGN_ID:-Developer ID Application: ohad israeli (7ZGBG87BM3)}"; RT="--timestamp --options runtime"; fi
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)}"
SIGN_ID="${SIGN_ID:--}"
[ -f "$APP/Contents/Helpers/ds620-twain-helper" ] && codesign --force $RT --sign "$SIGN_ID" "$APP/Contents/Helpers/ds620-twain-helper"
# Build number = commit count, so each About panel tells which DMG is running.
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>CFBundleName</key><string>DS620 Scan</string>
 <key>CFBundleIdentifier</key><string>com.ohadisraeli.ds620scan</string>
 <key>CFBundleExecutable</key><string>DS620Scan</string>
 <key>CFBundleIconFile</key><string>AppIcon</string>
 <key>CFBundlePackageType</key><string>APPL</string>
 <key>CFBundleShortVersionString</key><string>1.00</string>
 <key>CFBundleVersion</key><string>$BUILD</string>
 <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Ohad Israeli</string>
 <key>LSMinimumSystemVersion</key><string>14.0</string>
 <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force $RT --sign "$SIGN_ID" "$APP"   # outer app only; no --deep, keeps the driver app signature
codesign --verify --strict "$APP"
codesign --verify --deep --strict "$APP/Contents/Helpers/DS620.app"
ditto -c -k --keepParent "$APP" build/DS620-Scan.zip
echo "Built $APP"

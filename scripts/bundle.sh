#!/bin/sh
# Builds DS620 Scan.app into ./build (release, arm64, ad-hoc signed).
set -e
cd "$(dirname "$0")/.."
swift build -c release --product DS620Scan
APP="build/DS620 Scan.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/DS620Scan" "$APP/Contents/MacOS/DS620Scan"
./scripts/build-helper.sh
mkdir -p "$APP/Contents/Helpers"
cp build/ds620-twain-helper "$APP/Contents/Helpers/ds620-twain-helper"
codesign --force --sign - "$APP/Contents/Helpers/ds620-twain-helper"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>CFBundleName</key><string>DS620 Scan</string>
 <key>CFBundleIdentifier</key><string>com.ohadisraeli.ds620scan</string>
 <key>CFBundleExecutable</key><string>DS620Scan</string>
 <key>CFBundlePackageType</key><string>APPL</string>
 <key>CFBundleShortVersionString</key><string>0.1</string>
 <key>LSMinimumSystemVersion</key><string>14.0</string>
 <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"

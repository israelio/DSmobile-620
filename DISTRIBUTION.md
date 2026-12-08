# Distributing DS620 Scan

## Now: development-signed DMG (a few registered Macs)

```sh
sh scripts/make-dmg.sh        # build/DS620-Scan.dmg
```

The driver extension needs restricted DriverKit entitlements, which macOS only honours with a provisioning
profile. The current profile is an Apple Development one, so it lists specific devices.

To add a Mac: register its UDID in the developer portal (Devices), then rebuild. Xcode refreshes the profile
(`-allowProvisioningUpdates`) and the new DMG runs there. UDID: Apple menu > About This Mac > More Info >
System Report > Hardware > Provisioning UDID.

The DMG is not notarized, so the recipient runs the `xattr` command in the Read Me.

## Later: Developer ID + notarization (any Mac)

`xcodebuild -exportArchive` with method `developer-id` currently fails:

> The DriverKit Allow Any UserClient, DriverKit USB Transport, and DriverKit Allow Third Party UserClients
> capabilities are not available for Developer ID provisioning profiles.

Apple has to approve these for distribution first:

1. Request the DriverKit entitlements for `com.ohadisraeli.ds620.driver` (USB transport, allow-third-party-userclients,
   allow-any-userclient-access) at <https://developer.apple.com/contact/request/system-extension/>, and say it is a
   scanner driver for a Brother DS-620 that Brother never ported to Apple silicon.
2. When approved, enable the capabilities on the App IDs in the portal and let Xcode create Developer ID profiles
   for `com.ohadisraeli.ds620.app` and `com.ohadisraeli.ds620.driver`.
3. Archive and export (the signing identity "Developer ID Application: ohad israeli (7ZGBG87BM3)" is already in the keychain):
   ```sh
   cd driver
   xcodebuild -project DS620.xcodeproj -scheme DS620 -configuration Release -destination 'platform=macOS,arch=arm64' \
     -archivePath /tmp/DS620.xcarchive DEVELOPMENT_TEAM=7ZGBG87BM3 -allowProvisioningUpdates archive
   xcodebuild -exportArchive -archivePath /tmp/DS620.xcarchive -exportPath /tmp/export \
     -exportOptionsPlist export.plist -allowProvisioningUpdates   # method developer-id, teamID 7ZGBG87BM3, signingStyle automatic
   ```
4. Put the exported `DS620.app` in `DS620 Scan.app/Contents/Helpers`, sign the outer app with the Developer ID identity,
   then notarize and staple the DMG:
   ```sh
   xcrun notarytool submit build/DS620-Scan.dmg --keychain-profile <profile> --wait
   xcrun stapler staple build/DS620-Scan.dmg
   ```

Untested: activating the extension from the nested `Helpers/DS620.app` (it works from `/Applications/DS620.app`).

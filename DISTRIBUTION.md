# Distributing DS620 Scan

## Release build (works on any Apple silicon Mac)

Needs the Developer ID Application certificate, the two Developer ID provisioning profiles in
`~/.app-store/provision` (`DSmobile-620-scan-app` and `DSmobile-620-scan-drv`, with the DriverKit USB Transport,
UserClient Access and System Extension capabilities) and a `notarytool` keychain profile named `notary`.

```sh
RELEASE=1 sh scripts/bundle.sh                    # Developer ID build, driver app signed by scripts/sign-release.sh
RELEASE=1 NO_BUILD=1 sh scripts/make-dmg.sh       # signs, notarizes and staples build/DS620-Scan.dmg
```

`scripts/sign-release.sh` embeds the profiles and signs with `driver/*/*.release.entitlements`. Apple did not
approve `allow-any-userclient-access` or `allow-third-party-userclients` for distribution, so the app is signed
with `userclient-access` naming the driver instead.

Create the notary profile once with `xcrun notarytool store-credentials notary --apple-id <id> --team-id 7ZGBG87BM3`
(app-specific password from account.apple.com).

## Development build (registered Macs only)

```sh
sh scripts/make-dmg.sh        # Apple Development signing; runs only on Macs whose UDID is in the profile
```

## Mac App Store

Not done. It needs App Sandbox, activation moved into the main app, Mac App Store profiles and certificates.

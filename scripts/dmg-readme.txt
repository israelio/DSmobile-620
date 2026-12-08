DS620 Scan: Brother DS-620 scanner driver and app for Apple silicon Macs (macOS 14 or later)

Install
1. Drag "DS620 Scan" onto Applications. It must run from /Applications.
2. If macOS says the app is damaged or from an unidentified developer, open Terminal and run:
     xattr -dr com.apple.quarantine "/Applications/DS620 Scan.app"
3. Open DS620 Scan, then choose Install Driver.
4. macOS asks you to allow the system extension: System Settings > Privacy & Security > Allow.
   Enter your password. Restart if it asks.
5. Plug in the scanner, feed a page, scan.

Uninstall
  System Settings > General > Login Items & Extensions > Driver Extensions: remove "DS620", then delete the app.

Notes
- This build is signed for Macs registered with the developer's Apple account. On any other Mac the
  app will not open; ask for a build with your Mac's ID.
- Needs no Brother software and no Rosetta.

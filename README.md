# DS620 Scan: Brother DS-620 / DSmobile 620 driver and scanning app for Mac

A native macOS (Apple silicon) driver and scanning app for the **Brother DS-620 / DSmobile 620** portable document scanner (USB `04f9:60e0`).
It works on every Apple silicon Mac (M1 and newer) on current macOS, replaces Brother's Intel-only capture software and needs no Rosetta: scan, tidy, reorder and export, all in one window.

**Is your Brother DS-620 not detected on a new Mac, or Brother's software stopped working?** This project is for you: it installs a native driver and scans without any Brother software.

## Download

<a href="https://github.com/israelio/DSmobile-620/releases/latest/download/DS620-Scan.dmg"><img src="images/download.svg" alt="Download DS620 Scan for macOS" width="400"></a>

All versions: [Releases](https://github.com/israelio/DSmobile-620/releases).

1. Open the DMG and drag **DS620 Scan** to Applications.
2. Open it. The setup guide installs the driver; approve it in System Settings > Login Items & Extensions > Driver Extensions.
3. Unplug and replug the scanner, then scan.

![DS620 Scan](images/main.png)

| Crop and straighten | Page editor |
| --- | --- |
| ![Crop](images/crop.png) | ![Editor](images/editor.png) |

| Finish and export | Scan settings |
| --- | --- |
| ![Finish](images/finish.png) | ![Adjust](images/adjust.png) |

Screenshots use demo mode (`DS620_DEMO=main|crop|editor|finish|adjust`, see `scripts/screenshots.sh`): a fake scanner and sample pages, nothing real.

## How it works

The app is built for **Apple silicon (arm64) Macs** and scans through a **native DriverKit driver** (`driver/`), with no
Intel software, Rosetta or Brother install needed on the default path.

- `driver/dext`: DriverKit extension `com.ohadisraeli.ds620.driver`. Claims the scanner's USB interface and exposes the bulk pipes.
- `driver/protocol`: C++ library that speaks the scanner's SCSI command set (Brother tunnels it through vendor CDB `0xC5`).
- `driver/app`: `DS620` tool, bundled in the app as `Contents/Helpers/DS620.app`. The Swift app drives it through `NativeEngine`.

On first launch the app installs the driver; approve it in System Settings > Privacy & Security.
DriverKit drivers need Apple's entitlement, so the downloadable build is signed for registered development machines
until Apple approves a distribution entitlement (see `driver/README.md`).

Fallback: without the native driver, the app can use Brother's Intel-only TWAIN driver (`DS-620.ds`) through a small x86_64
helper (`helper/ds620-twain-helper.m`) under Rosetta. The `ScanEngine` protocol keeps the engines swappable.

## Features

- Scan profiles: document, ID card, business card, receipt, photo, custom frame and long page
- Resolution 72–600 dpi, page sizes (A4, Letter, Legal, A5, A6, B5, card, custom)
- Live scan preview with zoom, pan and pinch
- Edits show on the preview and carry into the export: colour mode, brightness, contrast, colour dropout, rotate, mirror
- Auto-crop, deskew, skip blank pages, manual crop
- ID cards: front and back on one sheet, optional real size on A4 or Letter, front-only mode, skip the back
- Manual duplex (scan fronts, flip the stack, scan backs)
- Page grid with reorder and bulk apply
- Import PDFs and add or replace pages
- Export to PDF, searchable PDF (OCR), JPEG, PNG or TIFF, with splitting at barcode separator pages
- Autosaved batches restore after a crash

## Requirements

- Apple silicon Mac (arm64), macOS 14+
- Native driver (default): nothing else; approve the system extension on first run
- TWAIN fallback only: Rosetta 2 (`softwareupdate --install-rosetta`) and Brother's DSmobile 620 driver
- To build: Xcode and Swift 5.9+; building the driver also needs `just` and an Apple Developer team

## Build and run

```sh
./scripts/bundle.sh                 # builds build/DS620 Scan.app
open "build/DS620 Scan.app"
swift test                          # unit tests
```

`bundle.sh` signs with your Apple Development identity if one exists, otherwise ad-hoc.
A stable identity keeps macOS privacy grants between rebuilds.

## Layout

| Path | Purpose |
|------|---------|
| `Sources/ScanCore` | Models, image pipeline, export, helper client (no UI) |
| `Sources/DS620Scan` | SwiftUI app |
| `driver/` | Native DriverKit extension, protocol library and driver app |
| `helper/` | x86_64 TWAIN helper (fallback) |
| `scripts/` | Build scripts |
| `Tests/` | `ScanCoreTests` |

## Status

Native driver scans end to end on Apple silicon Macs. Untested on hardware: custom frame, long page, B5,
business card, multi-sheet feeds and auto-scan. Public distribution is waiting on Apple's DriverKit
distribution entitlement and notarization.

## Acknowledgements

The native driver is built on the original DS-620 DriverKit driver by **Patrick Sean Farry**
([@paddypawprints](https://github.com/paddypawprints), [DSmobile620](https://github.com/paddypawprints/DSmobile620)),
published under the MIT license. His work provided the DriverKit extension that claims the scanner's USB interface,
the user-space SCSI protocol library and the driver app. It lives in `driver/`, with his copyright and license in
[`driver/LICENSE`](driver/LICENSE). This project adds the scan sequence, the 0xC5 tunnelled commands, the helper mode,
signing and notarization, and the DS620 Scan app on top of it. Thank you, Patrick.

Not affiliated with Brother. "Brother" and "DSmobile" are trademarks of their owners.

## License

[MIT](LICENSE)

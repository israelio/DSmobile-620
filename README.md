# DS620 Scan

A native macOS (Apple silicon) scanning app for the **Brother DSmobile 620** (USB `04f9:60e0`).
It replaces Brother's Intel-only capture software with a SwiftUI app: scan, tidy, reorder and export, all in one window.

![DS620 Scan](images/main.png)

| Crop and straighten | Page editor |
| --- | --- |
| ![Crop](images/crop.png) | ![Editor](images/editor.png) |

| Finish and export | Scan settings |
| --- | --- |
| ![Finish](images/finish.png) | ![Adjust](images/adjust.png) |

Screenshots use demo mode (`DS620_DEMO=main|crop|editor|finish|adjust`, see `scripts/screenshots.sh`): a fake scanner and sample pages, nothing real.

## How it works

Brother only ships an Intel TWAIN driver (`DS-620.ds`). The app is arm64 and talks to the scanner through a small
x86_64 helper (`helper/ds620-twain-helper.m`) that loads that driver under Rosetta and passes images back.
The `ScanEngine` protocol keeps this swappable, so a native engine can replace the helper later.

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

- Apple silicon Mac, macOS 14+
- Rosetta 2 (`softwareupdate --install-rosetta`)
- Brother's DSmobile 620 driver installed (provides the TWAIN data source)
- Xcode command line tools (Swift 5.9+)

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
| `helper/` | x86_64 TWAIN helper |
| `scripts/` | Build scripts |
| `Tests/` | `ScanCoreTests` |

## Status

Works end to end with a real scanner through the TWAIN helper. Untested on hardware: custom frame, long page, B5,
business card, multi-sheet feeds and auto-scan. A native DriverKit engine is blocked on Apple's DriverKit
user-client entitlement.

Not affiliated with Brother. "Brother" and "DSmobile" are trademarks of their owners.

## License

[MIT](LICENSE)

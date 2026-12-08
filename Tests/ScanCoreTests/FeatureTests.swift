import CoreImage
import XCTest
@testable import ScanCore

private func pixel(_ img: CGImage) -> (r: Int, g: Int, b: Int) {
    var px = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return (Int(px[0]), Int(px[1]), Int(px[2]))
}

private func qr(_ text: String) -> CGImage {
    let f = CIFilter(name: "CIQRCodeGenerator")!
    f.setValue(Data(text.utf8), forKey: "inputMessage")
    let img = f.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    return CIContext().createCGImage(img, from: img.extent)!
}

@MainActor
final class FeatureTests: XCTestCase {
    func testDropoutRemovesInkOfThatColour() {
        let red = TestImages.solid(20, 20, rgb: (1, 0, 0))
        var s = ScanSettings(); s.mode = .gray
        XCTAssertLessThan(pixel(ImagePipeline.tone(red, s)).r, 200, "red ink stays darker than paper in gray")
        s.dropout = .red
        XCTAssertGreaterThan(pixel(ImagePipeline.tone(red, s)).r, 240, "red ink drops to white")
        s.dropout = .blue
        XCTAssertLessThan(pixel(ImagePipeline.tone(red, s)).r, 20, "blue dropout keeps red ink")
    }

    func testCropKeepsFractionOfImage() {
        let img = TestImages.solid(200, 100)
        let c = ImagePipeline.crop(img, to: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(c.width, 100); XCTAssertEqual(c.height, 50)
        XCTAssertEqual(ImagePipeline.crop(img, to: CGRect(x: 0, y: 0, width: 0.01, height: 0.01)).width, 200, "degenerate rect is ignored")
    }

    func testBatchCropBakesRotationFirst() {
        let b = Batch()
        let p = Page(raw: TestImages.solid(200, 100), kind: .document, rotation: 90)
        b.append(p)
        let new = b.crop(id: p.id, to: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertNotNil(new)
        // Rendered page is 100x200; top half is 100x100, and rotation is now baked in.
        XCTAssertEqual(b.pages[0].raw.width, 100); XCTAssertEqual(b.pages[0].raw.height, 100)
        XCTAssertEqual(b.pages[0].rotation, 0)
        b.undo()
        XCTAssertEqual(b.pages[0].raw.width, 200); XCTAssertEqual(b.pages[0].rotation, 90)
    }

    func testApplyToneToSelectionIsOneUndoStep() {
        let b = Batch()
        let pages = (0..<3).map { TestImages.page($0) }
        pages.forEach(b.append)
        var s = ScanSettings(); s.mode = .gray; s.contrast = 40; s.dropout = .green
        b.applyTone([pages[0].id, pages[2].id], from: s)
        XCTAssertEqual(b.pages.map(\.settings.mode), [.gray, .color, .gray])
        XCTAssertEqual(b.pages[2].settings.dropout, .green); XCTAssertEqual(b.pages[1].settings.contrast, 0)
        b.undo()
        XCTAssertTrue(b.pages.allSatisfy { $0.settings.mode == .color })
        b.applyTone(from: s)
        XCTAssertTrue(b.pages.allSatisfy { $0.settings.mode == .gray })
    }

    func testInterleaveBacksReversesFlippedStack() {
        let b = Batch()
        let ps = (0..<4).map { TestImages.page($0) }       // F1 F2 then backs scanned last-sheet-first: B2 B1
        ps.forEach(b.append)
        XCTAssertTrue(b.interleaveBacks(frontCount: 2))
        XCTAssertEqual(b.pages.map(\.id), [ps[0].id, ps[3].id, ps[1].id, ps[2].id])
        XCTAssertFalse(b.interleaveBacks(frontCount: 3), "count mismatch leaves the batch alone")
    }

    func testDuplexFlowKeepsBlankBacksAndPairs() async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let blank = TestImages.solid(100, 100)
        let e = FakeEngine(pages: [TestImages.text("1"), TestImages.text("2"), blank, TestImages.text("B1")])
        let m = AppModel(engine: e, profiles: ProfileStore(url: tmp.appendingPathComponent("p.json")), autosave: BatchStore(dir: tmp.appendingPathComponent("a")))
        m.settings.autoCrop = false; m.settings.bothSides = true; m.settings.skipBlank = true
        await m.scan(); await m.scan()
        m.startBacks()
        await m.scan(); await m.scan()
        XCTAssertEqual(m.batch.pages.count, 4, "blank back is kept")
        m.finishBacks()
        XCTAssertNil(m.backsStart); XCTAssertNil(m.error)
        XCTAssertEqual(m.batch.pages[1].raw.width, 900, "back of sheet 1 follows front 1")
        XCTAssertEqual(m.batch.pages[3].raw.width, 100)
    }

    func testFinishBacksReportsMismatch() async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let m = AppModel(engine: FakeEngine(pages: [TestImages.text("1"), TestImages.text("2")]),
                         profiles: ProfileStore(url: tmp.appendingPathComponent("p.json")), autosave: BatchStore(dir: tmp.appendingPathComponent("a")))
        m.settings.autoCrop = false; m.settings.bothSides = true
        await m.scan(); m.startBacks(); m.finishBacks()
        XCTAssertNotNil(m.error); XCTAssertEqual(m.backsStart, 1)
        m.cancelBacks()
        XCTAssertNil(m.backsStart); XCTAssertEqual(m.batch.pages.count, 1)
    }

    func testBarcodeDetectionAndSplit() {
        XCTAssertEqual(ImagePipeline.barcodes(in: qr("SEP-1")), ["SEP-1"])
        XCTAssertTrue(ImagePipeline.barcodes(in: TestImages.text("Hello")).isEmpty)
        let a = TestImages.text("A"), b = TestImages.text("B"), c = TestImages.text("C")
        let groups = ImagePipeline.splitAtSeparators([a, qr("x"), b, c, qr("y"), qr("z")])
        XCTAssertEqual(groups.map(\.count), [1, 2], "separators dropped, empty groups skipped")
    }

    func testFinishSplitsIntoNumberedFiles() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let m = AppModel(engine: FakeEngine(pages: []), profiles: ProfileStore(url: tmp.appendingPathComponent("p.json")), autosave: BatchStore(dir: tmp.appendingPathComponent("a")))
        for img in [TestImages.text("A"), qr("sep"), TestImages.text("B")] { m.batch.append(Page(raw: img, kind: .document)) }
        let urls = await m.finish(name: "Doc", folder: tmp, options: ExportOptions(format: .pdf, dpi: 150), splitOnBarcodes: true)
        XCTAssertEqual(urls.map(\.lastPathComponent).sorted(), ["Doc 1.pdf", "Doc 2.pdf"])
        XCTAssertTrue(m.batch.pages.isEmpty)
    }
}

@MainActor
final class SettingsPersistenceTests: XCTestCase {
    private func model(_ dir: URL) -> AppModel {
        AppModel(engine: FakeEngine(pages: []), profiles: ProfileStore(url: dir.appendingPathComponent("p.json")),
                 autosave: BatchStore(dir: dir.appendingPathComponent("a")), prefs: dir.appendingPathComponent("s.json"))
    }

    func testChangesAndLastProfilePersist() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = model(dir)
        XCTAssertTrue(m.settings.autoCrop); XCTAssertTrue(m.settings.deskew)
        m.settings.autoCrop = false
        let receipt = Profile.builtIns.first { $0.name == "Receipt" }!.id
        m.select(profile: receipt)
        XCTAssertTrue(m.settings.autoCrop)                     // other profile unaffected
        m.settings.deskew = false
        let m2 = model(dir)
        XCTAssertEqual(m2.profileID, receipt)
        XCTAssertFalse(m2.settings.deskew)
        m2.select(profile: Profile.builtIns[0].id)
        XCTAssertFalse(m2.settings.autoCrop)
        m2.resetSettings()
        XCTAssertTrue(model(dir).settings.autoCrop)            // reset clears the override
    }
}

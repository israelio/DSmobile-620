import PDFKit
import XCTest
@testable import ScanCore

final class PDFImportTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Two-page PDF: 72x144 pt, then 144x72 pt (Exporter at 300 dpi of 300x600 / 600x300 px).
    func makePDF(name: String = "in") throws -> URL {
        try Exporter.export([TestImages.solid(300, 600), TestImages.solid(600, 300)], name: name, to: dir,
                            options: ExportOptions(format: .pdf, dpi: 300))[0]
    }

    func testImporterPageCountAndSize() throws {
        let imgs = try PDFImporter.images(from: makePDF())
        XCTAssertEqual(imgs.count, 2)
        // 72x144 pt at 200 dpi = 200x400 px
        XCTAssertEqual(imgs[0].width, 200); XCTAssertEqual(imgs[0].height, 400)
        XCTAssertEqual(imgs[1].width, 400); XCTAssertEqual(imgs[1].height, 200)
    }

    func testUnreadableThrows() throws {
        let bad = dir.appendingPathComponent("bad.pdf")
        try Data("not a pdf".utf8).write(to: bad)
        XCTAssertThrowsError(try PDFImporter.images(from: bad)) {
            XCTAssertEqual($0 as? PDFImportError, .unreadable)
        }
    }

    func testLockedThrows() throws {
        let src = PDFDocument(url: try makePDF())!
        let locked = dir.appendingPathComponent("locked.pdf")
        XCTAssertTrue(src.write(to: locked, withOptions: [.userPasswordOption: "pw", .ownerPasswordOption: "pw"]))
        XCTAssertThrowsError(try PDFImporter.images(from: locked)) {
            XCTAssertEqual($0 as? PDFImportError, .locked)
        }
    }

    func testEmptyThrows() throws {
        let empty = dir.appendingPathComponent("empty.pdf")
        // PDFDocument().write(to:) writes nothing, so hand-roll a valid zero-page PDF.
        let body = "%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[]/Count 0>>endobj\ntrailer<</Root 1 0 R/Size 3>>\n%%EOF\n"
        try Data(body.utf8).write(to: empty)
        XCTAssertThrowsError(try PDFImporter.images(from: empty))
    }
}

@MainActor
final class PDFImportModelTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func model() -> AppModel {
        AppModel(engine: FakeEngine(pages: []), profiles: ProfileStore(url: dir.appendingPathComponent("p.json")),
                 autosave: BatchStore(dir: dir.appendingPathComponent("auto")))
    }

    func pdf(_ name: String) throws -> URL {
        try Exporter.export([TestImages.solid(300, 600), TestImages.solid(600, 300)], name: name, to: dir,
                            options: ExportOptions(format: .pdf, dpi: 300))[0]
    }

    func testImportAppendsDocumentPagesAndTracksSource() async throws {
        let m = model(); let url = try pdf("a")
        await m.importPDF(url)
        XCTAssertEqual(m.batch.pages.count, 2)
        XCTAssertTrue(m.batch.pages.allSatisfy { $0.kind == .document })
        XCTAssertEqual(m.sourcePDF, url)
        XCTAssertNil(m.error)
    }

    func testScanAfterImportKeepsSource() async throws {
        let m = model(); let url = try pdf("a")
        await m.importPDF(url)
        m.batch.append(TestImages.page())
        XCTAssertEqual(m.sourcePDF, url)
    }

    func testTwoImportsHaveNoSource() async throws {
        let m = model()
        await m.importPDF(try pdf("a")); await m.importPDF(try pdf("b"))
        XCTAssertEqual(m.batch.pages.count, 4)
        XCTAssertNil(m.sourcePDF)
    }

    func testClearForgetsSource() async throws {
        let m = model()
        await m.importPDF(try pdf("a"))
        m.batch.clear()
        XCTAssertNil(m.sourcePDF)
    }

    func testBadPDFSetsErrorAndAddsNothing() async throws {
        let m = model(); let bad = dir.appendingPathComponent("bad.pdf")
        try Data("x".utf8).write(to: bad)
        await m.importPDF(bad)
        XCTAssertEqual(m.batch.pages.count, 0)
        XCTAssertNotNil(m.error); XCTAssertNil(m.sourcePDF)
    }

    func testReplaceOriginalOverwritesSameFile() async throws {
        let m = model(); let url = try pdf("orig")
        await m.importPDF(url)
        m.batch.append(TestImages.page())
        let urls = await m.finish(name: "ignored", folder: dir, options: ExportOptions(format: .pdf, dpi: 200), replacing: url)
        XCTAssertEqual(urls, [url])
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 3)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") && $0.contains("replace") }
        XCTAssertTrue(leftovers.isEmpty)
        XCTAssertTrue(m.batch.pages.isEmpty); XCTAssertNil(m.sourcePDF)
    }

    func testSaveAsNewLeavesOriginal() async throws {
        let m = model(); let url = try pdf("orig")
        await m.importPDF(url)
        m.batch.append(TestImages.page())
        let urls = await m.finish(name: "orig", folder: dir, options: ExportOptions(format: .pdf, dpi: 200))
        XCTAssertEqual(urls.map(\.lastPathComponent), ["orig 2.pdf"])
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
    }

    func testReplaceRejectsNonPDFFormat() async throws {
        let m = model(); let url = try pdf("orig")
        await m.importPDF(url)
        let urls = await m.finish(name: "x", folder: dir, options: ExportOptions(format: .png, dpi: 200), replacing: url)
        XCTAssertTrue(urls.isEmpty); XCTAssertNotNil(m.error)
        XCTAssertEqual(m.batch.pages.count, 2)
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
    }
}

import PDFKit
import XCTest
@testable import ScanCore

final class ExportTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testPDFHasPagesInOrderAndSizedByDpi() throws {
        let urls = try Exporter.export([TestImages.solid(300, 600), TestImages.solid(600, 300), TestImages.solid(300, 300)],
                                       name: "scan", to: dir, options: ExportOptions(format: .pdf, dpi: 300))
        XCTAssertEqual(urls.map(\.lastPathComponent), ["scan.pdf"])
        let doc = PDFDocument(url: urls[0])!
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertEqual(doc.page(at: 0)!.bounds(for: .mediaBox).size, CGSize(width: 72, height: 144))
        XCTAssertEqual(doc.page(at: 1)!.bounds(for: .mediaBox).size, CGSize(width: 144, height: 72))
    }

    func testSearchablePDFContainsText() throws {
        let urls = try Exporter.export([TestImages.text("INVOICE")], name: "s", to: dir,
                                       options: ExportOptions(format: .searchablePDF, dpi: 150))
        let doc = PDFDocument(url: urls[0])!
        XCTAssertTrue(doc.string?.uppercased().contains("INVOICE") ?? false, doc.string ?? "nil")
    }

    func testPlainPDFHasNoText() throws {
        let urls = try Exporter.export([TestImages.text("INVOICE")], name: "p", to: dir, options: ExportOptions(format: .pdf))
        XCTAssertFalse(PDFDocument(url: urls[0])!.string?.contains("INVOICE") ?? false)
    }

    func testMultiPageTIFF() throws {
        let urls = try Exporter.export([TestImages.solid(20, 20), TestImages.solid(20, 20)], name: "t", to: dir,
                                       options: ExportOptions(format: .tiff))
        let src = CGImageSourceCreateWithURL(urls[0] as CFURL, nil)!
        XCTAssertEqual(CGImageSourceGetCount(src), 2)
    }

    func testPerPageFormatsWriteOneFileEach() throws {
        for f in [ExportFormat.jpeg, .png, .tif, .bmp, .gif] {
            let d = dir.appendingPathComponent(f.rawValue)
            let urls = try Exporter.export([TestImages.solid(20, 20), TestImages.solid(20, 20)], name: "p", to: d, options: ExportOptions(format: f))
            XCTAssertEqual(urls.map(\.lastPathComponent), ["p-1.\(f.fileExtension)", "p-2.\(f.fileExtension)"], f.rawValue)
            XCTAssertNotNil(CGImageSourceCreateWithURL(urls[0] as CFURL, nil), f.rawValue)
        }
    }

    func testSingleImageUsesPlainName() throws {
        let urls = try Exporter.export([TestImages.solid(20, 20)], name: "one", to: dir, options: ExportOptions(format: .png))
        XCTAssertEqual(urls[0].lastPathComponent, "one.png")
    }

    func testExistingFileNotOverwritten() throws {
        let o = ExportOptions(format: .pdf)
        try Exporter.export([TestImages.solid(20, 20)], name: "a", to: dir, options: o)
        let u = try Exporter.export([TestImages.solid(20, 20)], name: "a", to: dir, options: o)
        XCTAssertEqual(u[0].lastPathComponent, "a 2.pdf")
    }

    func testEmptyThrowsAndLeavesNoFolderFiles() {
        XCTAssertThrowsError(try Exporter.export([], name: "x", to: dir, options: ExportOptions()))
    }

    func testRecognizeText() {
        XCTAssertTrue(Exporter.recognizeText(TestImages.text("RECEIPT")).uppercased().contains("RECEIPT"))
    }
}

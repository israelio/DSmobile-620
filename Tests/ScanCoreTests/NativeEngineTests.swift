import XCTest
@testable import ScanCore

final class NativeEngineTests: XCTestCase {
    func testLoadPPM() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString).ppm")
        defer { try? FileManager.default.removeItem(at: url) }
        var d = Data("P6\n2 1\n255\n".utf8)
        d.append(contentsOf: [255, 0, 0, 0, 0, 255])
        try d.write(to: url)
        let img = try XCTUnwrap(NativeEngine.loadPPM(url))
        XCTAssertEqual(img.width, 2); XCTAssertEqual(img.height, 1)
    }

    func testLoadPPMRejectsTruncated() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString).ppm")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("P6\n2 2\n255\n".utf8 + [1, 2, 3]).write(to: url)
        XCTAssertNil(NativeEngine.loadPPM(url))
    }
}

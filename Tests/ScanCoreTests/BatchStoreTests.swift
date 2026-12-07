import XCTest
@testable import ScanCore

final class BatchStoreTests: XCTestCase {
    func testRoundTripKeepsOrderRotationAndSettings() throws {
        let store = BatchStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { store.clear() }
        var p1 = TestImages.page(1); p1.rotation = 90; p1.settings.dpi = 600
        let p2 = TestImages.page(2, kind: .receipt)
        try store.save([p1, p2])
        let back = store.restore()
        XCTAssertEqual(back.map(\.id), [p1.id, p2.id])
        XCTAssertEqual(back[0].rotation, 90); XCTAssertEqual(back[0].settings.dpi, 600)
        XCTAssertEqual(back[1].kind, .receipt); XCTAssertEqual(back[1].raw.width, 12)
    }

    func testSaveRemovesDeletedPages() throws {
        let store = BatchStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { store.clear() }
        let a = TestImages.page(1), b = TestImages.page(2)
        try store.save([a, b]); try store.save([b])
        XCTAssertEqual(store.restore().map(\.id), [b.id])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.dir.path).count, 2)
    }

    func testRestoreEmptyWhenNothingSaved() {
        XCTAssertTrue(BatchStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)).restore().isEmpty)
    }
}

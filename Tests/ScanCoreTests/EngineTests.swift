import XCTest
@testable import ScanCore

final class EngineTests: XCTestCase {
    func testFakeEngineReplaysAndFails() async throws {
        let e = FakeEngine(pages: [TestImages.solid(5, 5)])
        e.failNext(.paperJam)
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .paperJam) }
        let out = try await e.scan(ScanSettings()); XCTAssertEqual(out.count, 1)
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .noPaper) }
        XCTAssertTrue(ScanError.paperJam.isRetryable); XCTAssertFalse(ScanError.kextNotApproved.isRetryable)
    }
}

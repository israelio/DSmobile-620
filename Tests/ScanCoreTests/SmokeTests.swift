import XCTest
@testable import ScanCore

final class SmokeTests: XCTestCase {
    func testVersion() { XCTAssertEqual(ScanCoreVersion.value, "0.1") }
}

import CoreGraphics
import XCTest
@testable import ScanCore

final class PhotoFitTests: XCTestCase {
    /// A bright 400x260 "photo" tilted by `deg` on a dark 1600x500 scan.
    private func scan(tilt deg: Double) -> CGImage {
        let ctx = CGContext(data: nil, width: 1600, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 0.05, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 500))
        ctx.translateBy(x: 300, y: 250); ctx.rotate(by: CGFloat(deg * .pi / 180))
        ctx.setFillColor(gray: 0.85, alpha: 1); ctx.fill(CGRect(x: -200, y: -130, width: 400, height: 260))
        return ctx.makeImage()!
    }

    func testCropsAndStraightens() throws {
        let out = try XCTUnwrap(ImagePipeline.fitPhoto(scan(tilt: 2.5)))
        XCTAssertEqual(Double(out.width), 400, accuracy: 20)
        XCTAssertEqual(Double(out.height), 260, accuracy: 20)
    }

    func testNoDarkMarginReturnsNil() {
        XCTAssertNil(ImagePipeline.fitPhoto(TestImages.solid(500, 400, gray: 0.9)))
    }
}

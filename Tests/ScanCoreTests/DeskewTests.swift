import XCTest
import CoreGraphics
@testable import ScanCore

final class DeskewTests: XCTestCase {
    /// White page with horizontal black rules, rotated by `degrees` (CG sense, counter-clockwise positive).
    private func rules(rotatedBy degrees: Double) -> CGImage {
        let w = 800, h = 1100
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.rotate(by: CGFloat(degrees * .pi / 180))
        ctx.translateBy(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2)
        ctx.setFillColor(gray: 0, alpha: 1)
        for i in 0..<20 { ctx.fill(CGRect(x: 80, y: 100 + i * 45, width: 640, height: 3)) }
        return ctx.makeImage()!
    }

    func testStraightPageIsLeftAlone() {
        let img = rules(rotatedBy: 0)
        XCTAssertEqual(ImagePipeline.estimateSkew(img), 0, accuracy: 0.1)
        XCTAssertTrue(ImagePipeline.deskew(img) === img)
    }

    func testEstimatesTiltAndCorrectsIt() {
        for deg in [-1.2, 0.5, 0.9, 2.0] {
            let img = rules(rotatedBy: deg)
            let tilt = ImagePipeline.estimateSkew(img)
            // Rotating counter-clockwise by deg makes lines climb to the right, i.e. negative tilt.
            XCTAssertEqual(tilt, -deg, accuracy: 0.15, "deg \(deg)")
            XCTAssertEqual(ImagePipeline.estimateSkew(ImagePipeline.deskew(img)), 0, accuracy: 0.15, "deg \(deg)")
        }
    }

    func testBlankPageIsLeftAlone() {
        let img = TestImages.solid(300, 400)
        XCTAssertEqual(ImagePipeline.estimateSkew(img), 0)
    }
}

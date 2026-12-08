import XCTest
@testable import ScanCore

final class CropMathTests: XCTestCase {
    func testFreeRectFromAnyDirection() {
        let r = CropMath.rect(anchor: CGPoint(x: 0.6, y: 0.7), to: CGPoint(x: 0.2, y: 0.1), ratio: nil, imageAspect: 1.5)
        XCTAssertEqual(r.minX, 0.2, accuracy: 1e-9); XCTAssertEqual(r.minY, 0.1, accuracy: 1e-9)
        XCTAssertEqual(r.width, 0.4, accuracy: 1e-9); XCTAssertEqual(r.height, 0.6, accuracy: 1e-9)
    }

    func testRatioHoldsInPixels() {
        // 3000x2000 image (aspect 1.5), 16:9 crop
        let r = CropMath.rect(anchor: CGPoint(x: 0.1, y: 0.1), to: CGPoint(x: 0.7, y: 0.5), ratio: 16.0 / 9, imageAspect: 1.5)
        XCTAssertEqual(r.width * 3000 / (r.height * 2000), 16.0 / 9, accuracy: 1e-6)
        XCTAssertEqual(r.minX, 0.1, accuracy: 1e-9); XCTAssertEqual(r.minY, 0.1, accuracy: 1e-9)
    }

    func testRatioStaysInsideImage() {
        let r = CropMath.rect(anchor: CGPoint(x: 0.9, y: 0.9), to: CGPoint(x: -1, y: -1), ratio: 1, imageAspect: 0.5)
        XCTAssertGreaterThanOrEqual(r.minX, -1e-9); XCTAssertGreaterThanOrEqual(r.minY, -1e-9)
        XCTAssertLessThanOrEqual(r.maxX, 1 + 1e-9); XCTAssertLessThanOrEqual(r.maxY, 1 + 1e-9)
        XCTAssertEqual(r.width * 1000 / (r.height * 2000), 1, accuracy: 1e-6)
    }

    func testRefitKeepsCentreAndRatio() {
        let r = CropMath.refit(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), ratio: 16.0 / 9, imageAspect: 1)
        XCTAssertEqual(r.width / r.height, 16.0 / 9, accuracy: 1e-6)
        XCTAssertEqual(r.midX, 0.5, accuracy: 1e-9); XCTAssertEqual(r.midY, 0.5, accuracy: 1e-9)
    }

    func testMoveClamps() {
        let r = CropMath.move(CGRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4), by: CGSize(width: 1, height: -1))
        XCTAssertEqual(r.maxX, 1, accuracy: 1e-9); XCTAssertEqual(r.minY, 0, accuracy: 1e-9)
    }
}

final class FreeRotateTests: XCTestCase {
    private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> Int {
        var px = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        return Int(px[0])
    }

    func testZeroAngleIsIdentity() {
        let img = TestImages.solid(40, 20, gray: 0.5)
        XCTAssertTrue(ImagePipeline.rotate(img, angle: 0) === img)
    }

    func testKeepsSizeAndFillsCornersWhite() {
        let out = ImagePipeline.rotate(TestImages.solid(100, 60, gray: 1), angle: 30)
        XCTAssertEqual(out.width, 100); XCTAssertEqual(out.height, 60)
        XCTAssertGreaterThan(pixel(out, 0, 0), 240)
    }

    func testDarkImageGetsBlackCorners() {
        let out = ImagePipeline.rotate(TestImages.solid(100, 60, gray: 0), angle: 20)
        XCTAssertLessThan(pixel(out, 0, 0), 15)
    }

    func testBatchCropAppliesAngle() {
        let b = Batch()
        b.append(Page(raw: TestImages.solid(100, 60, gray: 0), kind: .document))
        let id = b.pages[0].id
        XCTAssertNotNil(b.crop(id: id, to: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), angle: 15))
        XCTAssertEqual(b.pages[0].raw.width, 50)
    }
}

final class TiltedCropTests: XCTestCase {
    func testTiltedBoundsCoverRotatedImage() {
        let b = CropMath.tiltedBounds(degrees: 90, imageAspect: 2)    // 2:1 turned a quarter: 1 wide x 2 tall (in widths)
        XCTAssertEqual(b.width, 0.5, accuracy: 1e-9); XCTAssertEqual(b.height, 2, accuracy: 1e-9)
        XCTAssertEqual(b.midX, 0.5, accuracy: 1e-9); XCTAssertEqual(b.midY, 0.5, accuracy: 1e-9)
    }

    func testRectMayReachBeyondUnitInsideBounds() {
        let b = CGRect(x: 0, y: -0.5, width: 1, height: 2)
        let r = CropMath.rect(anchor: CGPoint(x: 0.2, y: -0.4), to: CGPoint(x: 0.8, y: 1.4), ratio: nil, imageAspect: 1, bounds: b)
        XCTAssertEqual(r.minY, -0.4, accuracy: 1e-9); XCTAssertEqual(r.maxY, 1.4, accuracy: 1e-9)
        let m = CropMath.move(r, by: CGSize(width: 0, height: -5), bounds: b)
        XCTAssertEqual(m.minY, -0.5, accuracy: 1e-9)
    }

    func testRotateCropOutputsRequestedSizeBeyondImage() {
        let out = ImagePipeline.rotateCrop(TestImages.solid(100, 60, gray: 0), angle: 30, to: CGRect(x: -0.2, y: -0.5, width: 1.4, height: 2))
        XCTAssertEqual(out.width, 140); XCTAssertEqual(out.height, 120)
    }
}

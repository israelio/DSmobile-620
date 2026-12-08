import XCTest
@testable import ScanCore

final class PipelineTests: XCTestCase {
    func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: img.width * img.height * 4)
        let row = img.height - 1 - y   // CG memory rows are top-first for makeImage contexts
        _ = row
        let i = (y * ctx.bytesPerRow) + x * 4
        return (p[i], p[i + 1], p[i + 2])
    }

    func testRotateSwapsDimensions() {
        let img = TestImages.solid(40, 20)
        XCTAssertEqual(ImagePipeline.rotate(img, degrees: 90).width, 20)
        XCTAssertEqual(ImagePipeline.rotate(img, degrees: 90).height, 40)
        XCTAssertEqual(ImagePipeline.rotate(img, degrees: 180).width, 40)
        XCTAssertEqual(ImagePipeline.rotate(img, degrees: -90).width, 20)
    }

    func testRotateClockwiseMovesTopLeftToTopRight() {
        // 2x1 image: left pixel red, right pixel blue... use a 20x10 with left half red.
        let ctx = CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10)) // left half red
        let r = ImagePipeline.rotate(ctx.makeImage()!, degrees: 90)     // clockwise: left half becomes the top half
        XCTAssertEqual(r.width, 10); XCTAssertEqual(r.height, 20)
        XCTAssertEqual(pixel(r, 5, 2).1, 0)      // top (row 2 in memory): red, green channel 0
        XCTAssertEqual(pixel(r, 5, 17).1, 255)   // bottom: white
    }

    func testMergeTwoSidedStacks() {
        let m = ImagePipeline.mergeTwoSided(front: TestImages.solid(100, 60), back: TestImages.solid(90, 60), gap: 10)
        XCTAssertEqual(m.width, 120); XCTAssertEqual(m.height, 60 + 60 + 30)
    }

    func testBlankDetection() {
        XCTAssertTrue(ImagePipeline.isBlank(TestImages.solid(200, 200)))
        XCTAssertFalse(ImagePipeline.isBlank(TestImages.text("HELLO")))
    }

    func testToneBWProducesOnlyBlackOrWhite() {
        var s = ScanSettings(); s.mode = .bw
        let out = ImagePipeline.tone(TestImages.text("HI", w: 200, h: 100), s)
        var seen = Set<UInt8>()
        for x in stride(from: 0, to: out.width, by: 3) { for y in stride(from: 0, to: out.height, by: 3) { seen.insert(pixel(out, x, y).0) } }
        XCTAssertTrue(seen.isSubset(of: [0, 255]), "\(seen)")
    }

    func testInvertTurnsWhiteBlack() {
        var s = ScanSettings(); s.invert = .whiteOnBlack
        XCTAssertEqual(pixel(ImagePipeline.tone(TestImages.solid(10, 10), s), 5, 5).0, 0)
    }

    func testBrightnessLightensGray() {
        var s = ScanSettings(); s.brightness = 50
        let base = pixel(TestImages.solid(10, 10, gray: 0.4), 5, 5).0
        XCTAssertGreaterThan(pixel(ImagePipeline.tone(TestImages.solid(10, 10, gray: 0.4), s), 5, 5).0, base)
    }

    func testAutoCropReturnsSomething() {
        let img = TestImages.solid(300, 300, gray: 0.3)
        XCTAssertGreaterThan(ImagePipeline.autoCrop(img).width, 0)   // no document: input returned
    }

    func testCropRectAcceptsUprightQuad() {
        let q = [CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.9, y: 0.9), CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.1, y: 0.1)]
        let r = ImagePipeline.cropRect(corners: q)!
        XCTAssertEqual(r.minX, 0.1, accuracy: 1e-9); XCTAssertEqual(r.minY, 0.1, accuracy: 1e-9)
        XCTAssertEqual(r.width, 0.8, accuracy: 1e-9); XCTAssertEqual(r.height, 0.8, accuracy: 1e-9)
    }

    func testCropRectRejectsSkewedQuad() {
        // the bad detection seen on a real scan: top-right corner far below the top-left
        let q = [CGPoint(x: 0.007, y: 0.996), CGPoint(x: 0.944, y: 0.906), CGPoint(x: 1.0, y: 0.004), CGPoint(x: 0.014, y: 0.004)]
        XCTAssertNil(ImagePipeline.cropRect(corners: q))
    }
}

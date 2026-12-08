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

final class FlipTests: XCTestCase {
    private func page() -> Page {
        let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 10, width: 10, height: 10))   // top-left black
        return Page(raw: ctx.makeImage()!, kind: .document)
    }

    private func isBlack(_ img: CGImage, x: Int, y: Int) -> Bool {   // y from top
        let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.data!.load(fromByteOffset: y * ctx.bytesPerRow + x * 4, as: UInt8.self) < 128
    }

    func testFlipHorizontalAndVertical() {
        let b = Batch(); let p = page(); b.append(p)
        let n1 = b.flip([p.id], horizontal: true)[p.id]!
        XCTAssertTrue(isBlack(ImagePipeline.render(b.pages[0]), x: 35, y: 5))     // now top-right
        b.flip([n1], horizontal: false)
        XCTAssertTrue(isBlack(ImagePipeline.render(b.pages[0]), x: 35, y: 15))    // now bottom-right
    }

    func testFlipFollowsRotation() {
        let b = Batch(); let p = page(); b.append(p)
        b.rotate([p.id], by: 90)                // 20x40, black at top-right
        b.flip([p.id], horizontal: true)        // as seen: black moves top-left
        let r = ImagePipeline.render(b.pages[0])
        XCTAssertEqual(r.width, 20)
        XCTAssertTrue(isBlack(r, x: 5, y: 5))
    }
}

final class ContentRectTests: XCTestCase {
    private func image(bg: CGFloat, fg: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: bg, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 500))
        ctx.setFillColor(gray: fg, alpha: 1); ctx.fill(CGRect(x: 100, y: 150, width: 200, height: 250))   // y up: top-left origin 100..350
        return ctx.makeImage()!
    }

    func testTrimsDarkAndLightBorders() {
        for (bg, fg) in [(CGFloat(0.05), CGFloat(0.9)), (0.97, 0.3)] {
            let r = ImagePipeline.contentRect(image(bg: bg, fg: fg))
            XCTAssertNotNil(r)
            guard let r else { continue }
            XCTAssertEqual(r.minX, 0.25, accuracy: 0.02); XCTAssertEqual(r.maxX, 0.75, accuracy: 0.02)
            XCTAssertEqual(r.minY, 0.2, accuracy: 0.02); XCTAssertEqual(r.maxY, 0.7, accuracy: 0.02)
        }
    }

    func testNoBorderGivesNil() {
        XCTAssertNil(ImagePipeline.contentRect(image(bg: 0.5, fg: 0.5)))
    }
}

final class DarkBorderTests: XCTestCase {
    /// Card at the left on a black page with a bright hairline along the top and right edges (as in a narrow-card scan).
    func testIgnoresBrightHairlines() {
        let ctx = CGContext(data: nil, width: 800, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 300))
        ctx.setFillColor(gray: 0.85, alpha: 1)
        ctx.fill(CGRect(x: 40, y: 40, width: 270, height: 200))            // card
        ctx.fill(CGRect(x: 0, y: 298, width: 800, height: 2))              // top hairline
        ctx.fill(CGRect(x: 797, y: 0, width: 3, height: 300))              // right hairline
        let img = ctx.makeImage()!
        let r = ImagePipeline.contentRect(img, darkOnly: true)
        XCTAssertNotNil(r)
        XCTAssertLessThan(r?.maxX ?? 1, 0.5)
        let out = ImagePipeline.trimDarkBorder(img)
        XCTAssertLessThan(out.width, 400)
    }

    func testWhitePageNotTrimmedWhenDarkOnly() {
        let ctx = CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 500))
        ctx.setFillColor(gray: 0.1, alpha: 1); ctx.fill(CGRect(x: 100, y: 150, width: 200, height: 100))
        XCTAssertNil(ImagePipeline.contentRect(ctx.makeImage()!, darkOnly: true))
    }
}

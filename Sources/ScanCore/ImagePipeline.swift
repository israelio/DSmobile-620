import CoreGraphics
import CoreImage
import Vision

public enum ImagePipeline {
    static let ci = CIContext(options: [.useSoftwareRenderer: false])
    static let rgb = CGColorSpaceCreateDeviceRGB()

    /// Raw page -> displayable/exportable image: mirror, software tone/mode, then scan-setting plus user rotation.
    public static func render(_ page: Page) -> CGImage {
        let src = page.settings.mirror ? mirror(page.raw) : page.raw
        return rotate(tone(src, page.settings), degrees: page.settings.rotation + page.rotation)
    }

    /// Total clockwise rotation render() applies, for layout before rendering.
    public static func totalRotation(_ page: Page) -> Int { page.settings.rotation + page.rotation }

    /// Horizontal flip.
    public static func mirror(_ img: CGImage) -> CGImage {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.translateBy(x: CGFloat(img.width), y: 0); ctx.scaleBy(x: -1, y: 1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage() ?? img
    }

    /// Vertical flip.
    public static func flipVertical(_ img: CGImage) -> CGImage {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.translateBy(x: 0, y: CGFloat(img.height)); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage() ?? img
    }

    public static func tone(_ img: CGImage, _ s: ScanSettings) -> CGImage {
        var c = CIImage(cgImage: img)
        let gray = s.mode != .color
        if s.dropout != .none {
            // Read through the ink's own channel so ink of that colour turns white.
            let r: CIVector, g: CIVector, b: CIVector
            switch s.dropout {
            case .red: (r, g, b) = (CIVector(x: 1, y: 0, z: 0, w: 0), CIVector(x: 1, y: 0, z: 0, w: 0), CIVector(x: 1, y: 0, z: 0, w: 0))
            case .green: (r, g, b) = (CIVector(x: 0, y: 1, z: 0, w: 0), CIVector(x: 0, y: 1, z: 0, w: 0), CIVector(x: 0, y: 1, z: 0, w: 0))
            default: (r, g, b) = (CIVector(x: 0, y: 0, z: 1, w: 0), CIVector(x: 0, y: 0, z: 1, w: 0), CIVector(x: 0, y: 0, z: 1, w: 0))
            }
            c = c.applyingFilter("CIColorMatrix", parameters: ["inputRVector": r, "inputGVector": g, "inputBVector": b])
        }
        c = c.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: Double(s.brightness) / 200.0,
            kCIInputContrastKey: 1.0 + Double(s.contrast) / 100.0,
            kCIInputSaturationKey: gray ? 0.0 : 1.0,
        ])
        if s.sharpness != 50 {
            c = c.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: Double(s.sharpness - 50) / 50.0 * 1.2])
        }
        if s.mode == .bw {
            c = c.applyingFilter("CIColorThreshold", parameters: ["inputThreshold": 0.5])
        }
        if s.invert == .whiteOnBlack { c = c.applyingFilter("CIColorInvert") }
        return ci.createCGImage(c, from: c.extent) ?? img
    }

    /// Rotates clockwise by any angle about the centre, keeping the canvas size. The exposed corners get the
    /// image's background (white for light images, black for dark ones).
    public static func rotate(_ img: CGImage, angle degrees: Double) -> CGImage {
        rotateCrop(img, angle: degrees, to: CropMath.unit)
    }

    /// Rotates by `degrees` about the image centre, then cuts `r` (fractions of the unrotated image, origin top-left). `r` may
    /// reach past the image, so a tilted image can be cropped beyond its original frame; uncovered pixels get the background.
    public static func rotateCrop(_ img: CGImage, angle degrees: Double, to r: CGRect) -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let ow = Int((r.width * w).rounded()), oh = Int((r.height * h).rounded())
        let tilted = abs(degrees.truncatingRemainder(dividingBy: 360)) > 0.01
        if !tilted { return CropMath.unit.contains(r) ? crop(img, to: r) : img }
        guard ow >= 8, oh >= 8,
              let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        var avg = [UInt8](repeating: 255, count: 4)
        if let one = CGContext(data: &avg, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: rgb,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            one.interpolationQuality = .medium
            one.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        ctx.setFillColor(gray: (Int(avg[0]) + Int(avg[1]) + Int(avg[2])) / 3 > 128 ? 1 : 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: ow, height: oh))
        ctx.interpolationQuality = .high
        // Output origin is the crop's bottom-left (CG's y is up); the image centre sits at (w/2, h/2) in image space.
        ctx.translateBy(x: -r.minX * w, y: -(1 - r.maxY) * h)
        ctx.translateBy(x: w / 2, y: h / 2)
        ctx.rotate(by: -CGFloat(degrees) * .pi / 180)      // CG's positive angle is counter-clockwise
        ctx.translateBy(x: -w / 2, y: -h / 2)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    /// Crops to a rectangle given as fractions of the image, origin top-left.
    public static func crop(_ img: CGImage, to r: CGRect) -> CGImage {
        let w = Double(img.width), h = Double(img.height)
        let x = max(0, min(1, r.minX)), y = max(0, min(1, r.minY))
        let px = CGRect(x: (x * w).rounded(), y: (y * h).rounded(),
                        width: (min(1 - x, r.width) * w).rounded(), height: (min(1 - y, r.height) * h).rounded())
        guard px.width >= 8, px.height >= 8, let out = img.cropping(to: px) else { return img }
        return out
    }

    /// Decoded barcode/QR payloads on the page (empty when none).
    public static func barcodes(in img: CGImage) -> [String] {
        let req = VNDetectBarcodesRequest()
        guard (try? VNImageRequestHandler(cgImage: img).perform([req])) != nil else { return [] }
        return (req.results ?? []).compactMap(\.payloadStringValue)
    }

    /// Splits rendered pages into documents at separator pages (any page carrying a barcode/QR). Separators are dropped
    /// and empty groups skipped.
    public static func splitAtSeparators(_ images: [CGImage]) -> [[CGImage]] {
        var groups: [[CGImage]] = [[]]
        for img in images {
            if barcodes(in: img).isEmpty { groups[groups.count - 1].append(img) } else { groups.append([]) }
        }
        return groups.filter { !$0.isEmpty }
    }

    /// Rotate clockwise by a multiple of 90 degrees.
    public static func rotate(_ img: CGImage, degrees: Int) -> CGImage {
        let d = ((degrees % 360) + 360) % 360
        if d == 0 { return img }
        let swap = d == 90 || d == 270
        let w = swap ? img.height : img.width, h = swap ? img.width : img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.rotate(by: -CGFloat(d) * .pi / 180)      // CG's positive angle is counter-clockwise
        ctx.translateBy(x: -CGFloat(img.width) / 2, y: -CGFloat(img.height) / 2)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage() ?? img
    }

    /// ID card: front above back on one white page.
    public static func mergeTwoSided(front: CGImage, back: CGImage, gap: Int = 40) -> CGImage {
        let w = max(front.width, back.width) + 2 * gap
        let h = front.height + back.height + 3 * gap
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return front }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // CG origin is bottom-left: back at the bottom, front at the top.
        ctx.draw(back, in: CGRect(x: (w - back.width) / 2, y: gap, width: back.width, height: back.height))
        ctx.draw(front, in: CGRect(x: (w - front.width) / 2, y: 2 * gap + back.height, width: front.width, height: front.height))
        return ctx.makeImage() ?? front
    }

    /// ID card at true size: front above back, centered on an A4 or Letter page at `dpi`, with no scaling,
    /// so exporting at the same dpi prints each side at its physical size.
    public static func mergeOnPage(front: CGImage, back: CGImage?, dpi: Int, paper: IDPaper = .a4) -> CGImage {
        let w = Int((paper.mm.w / 25.4 * Double(dpi)).rounded()), h = Int((paper.mm.h / 25.4 * Double(dpi)).rounded())
        let gap = Int((10.0 / 25.4 * Double(dpi)).rounded())
        let backH = back?.height ?? 0
        let total = front.height + (back == nil ? 0 : backH + gap)
        // Larger than the page: fall back to the tight sheet rather than clipping.
        guard max(front.width, back?.width ?? 0) <= w, total <= h,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return back.map { mergeTwoSided(front: front, back: $0) } ?? front }
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let top = (h - total) / 2 + (back == nil ? 0 : backH + gap)     // bottom edge of the front, from the page bottom
        ctx.draw(front, in: CGRect(x: (w - front.width) / 2, y: top, width: front.width, height: front.height))
        if let back { ctx.draw(back, in: CGRect(x: (w - back.width) / 2, y: top - gap - back.height, width: back.width, height: back.height)) }
        return ctx.makeImage() ?? front
    }

    /// True when the page is (nearly) uniform: no ink worth keeping.
    public static func isBlank(_ img: CGImage, threshold: Double = 0.002) -> Bool {
        let n = 64
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = data.bindMemory(to: UInt8.self, capacity: n * n)
        let vals = (0..<n * n).map { Double(px[$0]) / 255 }
        let mean = vals.reduce(0, +) / Double(vals.count)
        let variance = vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(vals.count)
        return variance < threshold
    }

    /// Crop to the detected document. Straightening is `deskew`'s job: Vision's corners are sometimes off by
    /// a lot, and warping the page to them turned a good scan crooked. Returns the input when nothing is found
    /// or the detected quad is not an upright rectangle.
    public static func autoCrop(_ img: CGImage) -> CGImage {
        let req = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cgImage: img)
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first, obs.confidence > 0.5 else { return img }
        guard let rect = cropRect(corners: [obs.topLeft, obs.topRight, obs.bottomRight, obs.bottomLeft]) else { return img }
        return crop(img, to: rect)
    }

    /// Normalized rect (top-left origin, as `crop` takes) for Vision's corners (bottom-left origin), or nil
    /// when the corners are not close to an axis-aligned rectangle.
    static func cropRect(corners c: [CGPoint], tolerance: CGFloat = 0.02) -> CGRect? {
        guard c.count == 4 else { return nil }
        let (tl, tr, br, bl) = (c[0], c[1], c[2], c[3])
        guard abs(tl.y - tr.y) <= tolerance, abs(bl.y - br.y) <= tolerance,
              abs(tl.x - bl.x) <= tolerance, abs(tr.x - br.x) <= tolerance else { return nil }
        let minX = min(tl.x, bl.x), maxX = max(tr.x, br.x), minY = min(bl.y, br.y), maxY = max(tl.y, tr.y)
        guard maxX - minX > 0.1, maxY - minY > 0.1 else { return nil }
        return CGRect(x: minX, y: 1 - maxY, width: maxX - minX, height: maxY - minY)
    }
}

import CoreGraphics
import CoreImage
import Vision

public enum ImagePipeline {
    static let ci = CIContext(options: [.useSoftwareRenderer: false])
    static let rgb = CGColorSpaceCreateDeviceRGB()

    /// Raw page -> displayable/exportable image: user rotation plus software tone/mode.
    public static func render(_ page: Page) -> CGImage {
        let tone = tone(page.raw, page.settings)
        return rotate(tone, degrees: page.rotation)
    }

    public static func tone(_ img: CGImage, _ s: ScanSettings) -> CGImage {
        var c = CIImage(cgImage: img)
        let gray = s.mode != .color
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

    /// Crop to the detected document and straighten it. Returns the input when nothing is found.
    public static func autoCrop(_ img: CGImage) -> CGImage {
        let req = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cgImage: img)
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first, obs.confidence > 0.5 else { return img }
        let w = CGFloat(img.width), h = CGFloat(img.height)
        func p(_ pt: CGPoint) -> CGPoint { CGPoint(x: pt.x * w, y: pt.y * h) }
        let out = CIImage(cgImage: img).applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": CIVector(cgPoint: p(obs.topLeft)), "inputTopRight": CIVector(cgPoint: p(obs.topRight)),
            "inputBottomLeft": CIVector(cgPoint: p(obs.bottomLeft)), "inputBottomRight": CIVector(cgPoint: p(obs.bottomRight)),
        ])
        return ci.createCGImage(out, from: out.extent) ?? img
    }
}

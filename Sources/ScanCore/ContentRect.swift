import CoreGraphics

extension ImagePipeline {
    /// Bounds of the content inside a uniform border (white paper margin or dark scanner background), as fractions
    /// of the image with origin top-left. Nil when there is no clear border to trim. `darkOnly` accepts only a dark border (scanner background).
    public static func contentRect(_ img: CGImage, threshold: Int = 28, darkOnly: Bool = false) -> CGRect? {
        let scale = min(1, 400.0 / Double(max(img.width, img.height)))
        let w = max(8, Int(Double(img.width) * scale)), h = max(8, Int(Double(img.height) * scale))
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        // Background level: median of a ring a few pixels in, so bright hairlines at the very edge do not count.
        let m = 4
        var ring: [Int] = []
        for x in m..<(w - m) { ring.append(Int(px[m * w + x])); ring.append(Int(px[(h - 1 - m) * w + x])) }
        for y in m..<(h - m) { ring.append(Int(px[y * w + m])); ring.append(Int(px[y * w + w - 1 - m])) }
        ring.sort()
        let bg = ring[ring.count / 2]
        // Integral image of "differs from background" so thin lines and speckle at the edges can be ignored:
        // a pixel counts only when most of the window around it differs.
        let stride = w + 1
        var integral = [Int32](repeating: 0, count: stride * (h + 1))
        for y in 0..<h {
            var run: Int32 = 0
            for x in 0..<w {
                if abs(Int(px[y * w + x]) - bg) > threshold { run += 1 }
                integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + run
            }
        }
        let k = 3                                                      // window radius: 7x7
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in k..<(h - k) {
            for x in k..<(w - k) {
                let sum = integral[(y + k + 1) * stride + x + k + 1] - integral[(y - k) * stride + x + k + 1]
                    - integral[(y + k + 1) * stride + x - k] + integral[(y - k) * stride + x - k]
                if Int(sum) * 10 >= (2 * k + 1) * (2 * k + 1) * 6 {
                    x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                }
            }
        }
        guard x1 >= x0, y1 >= y0 else { return nil }
        if darkOnly && bg > 80 { return nil }
        let pad = Double(k + 1)
        let left = max(0, (Double(x0) - pad) / Double(w)), top = max(0, (Double(y0) - pad) / Double(h))
        let right = min(1, (Double(x1) + 1 + pad) / Double(w)), bottom = min(1, (Double(y1) + 1 + pad) / Double(h))
        let out = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        let area = out.width * out.height
        return area < 0.97 && area > 0.05 ? out : nil
    }
}

extension ImagePipeline {
    /// Removes the dark scanner background around a page or card that Vision could not outline.
    public static func trimDarkBorder(_ img: CGImage) -> CGImage {
        guard let r = contentRect(img, darkOnly: true) else { return img }
        return crop(img, to: r)
    }
}

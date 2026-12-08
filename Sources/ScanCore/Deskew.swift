import CoreGraphics

extension ImagePipeline {
    /// Tilt of the page content in degrees, positive when lines descend to the right (y grows with x).
    /// Projection-profile search: the right angle makes the dark pixels pile into sharp rows.
    public static func estimateSkew(_ img: CGImage, maxDegrees: Double = 3) -> Double {
        let scale = min(1.0, 900.0 / Double(max(img.width, img.height)))
        let w = max(1, Int(Double(img.width) * scale)), h = max(1, Int(Double(img.height) * scale))
        guard w >= 3, h >= 3 else { return 0 }
        var gray = [UInt8](repeating: 255, count: w * h)
        let drawn = gray.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return 0 }
        // Dark pixels that touch a brighter one are strokes; skip the interior of big dark blocks.
        var xs: [Float] = [], ys: [Float] = []
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) where gray[y * w + x] < 110 && gray[(y - 1) * w + x] >= 110 {
                xs.append(Float(x)); ys.append(Float(y))
            }
        }
        guard xs.count > 200 else { return 0 }
        let bins = h + w
        func sharpness(_ deg: Double) -> Double {
            let s = Float(sin(deg * .pi / 180)), c = Float(cos(deg * .pi / 180))
            var hist = [Int32](repeating: 0, count: bins)
            for i in 0..<xs.count {
                let v = Int(ys[i] * c - xs[i] * s) + w
                if v >= 0 && v < bins { hist[v] += 1 }
            }
            var sum = 0.0
            for n in hist { sum += Double(n) * Double(n) }
            return sum
        }
        var best = 0.0, bestScore = sharpness(0)
        var deg = -maxDegrees
        while deg <= maxDegrees { let s = sharpness(deg); if s > bestScore { bestScore = s; best = deg }; deg += 0.1 }
        let lo = best - 0.1
        deg = lo
        while deg <= best + 0.1 { let s = sharpness(deg); if s > bestScore { bestScore = s; best = deg }; deg += 0.02 }
        return best
    }

    /// Rotates the page upright by the estimated skew; the exposed corners become white.
    /// Returns the input when the tilt is negligible (< 0.15 degrees) or implausible.
    public static func deskew(_ img: CGImage) -> CGImage {
        let tilt = estimateSkew(img)
        guard abs(tilt) >= 0.15 else { return img }
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return img }
        let w = CGFloat(img.width), h = CGFloat(img.height)
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.translateBy(x: w / 2, y: h / 2)
        ctx.rotate(by: CGFloat(tilt * .pi / 180))      // content descends to the right: turn it counter-clockwise
        ctx.translateBy(x: -w / 2, y: -h / 2)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }
}

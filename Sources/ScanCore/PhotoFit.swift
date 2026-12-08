import CoreGraphics
import Foundation

extension ImagePipeline {
    /// Finds a photo lying on the dark scanner background, straightens it and crops to it in one pass.
    /// Vision's document detector and the projection-profile deskew both fail on a small photo, so this works
    /// from the bright region instead: the rotation that gives that region the smallest bounding box is the
    /// photo's tilt. Returns nil when the scan has no dark margin to speak of.
    public static func fitPhoto(_ img: CGImage, maxDegrees: Double = 6) -> CGImage? {
        let s = min(1.0, 800.0 / Double(max(img.width, img.height)))
        let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
        guard w >= 8, h >= 8 else { return nil }
        var gray = [UInt8](repeating: 0, count: w * h)
        let drawn = gray.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Bright pixels whose whole 3x3 neighbourhood is bright (drops speckle); keep only their outline.
        let threshold: UInt8 = 45
        func bright(_ x: Int, _ y: Int) -> Bool { gray[y * w + x] >= threshold }
        func solid(_ x: Int, _ y: Int) -> Bool {
            guard x >= 1, y >= 1, x < w - 1, y < h - 1 else { return false }
            for dy in -1...1 { for dx in -1...1 where !bright(x + dx, y + dy) { return false } }
            return true
        }
        var inside = 0
        var edge: [(Double, Double)] = []
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) where solid(x, y) {
                inside += 1
                if !(solid(x - 1, y) && solid(x + 1, y) && solid(x, y - 1) && solid(x, y + 1)) {
                    edge.append((Double(x), Double(y)))
                }
            }
        }
        let fill = Double(inside) / Double(w * h)
        guard fill > 0.02, fill < 0.9, edge.count >= 16 else { return nil }

        // Bounding box in a frame turned by `deg`, ignoring the outermost 0.3% of outline points.
        func box(_ deg: Double) -> (u0: Double, u1: Double, v0: Double, v1: Double) {
            let c = cos(deg * .pi / 180), sn = sin(deg * .pi / 180)
            var us = edge.map { $0.0 * c + $0.1 * sn }, vs = edge.map { -$0.0 * sn + $0.1 * c }
            us.sort(); vs.sort()
            let k = Int(Double(us.count) * 0.003)
            return (us[k], us[us.count - 1 - k], vs[k], vs[vs.count - 1 - k])
        }
        func area(_ deg: Double) -> Double { let b = box(deg); return (b.u1 - b.u0) * (b.v1 - b.v0) }
        var best = 0.0, bestArea = area(0)
        let zeroArea = bestArea
        var deg = -maxDegrees
        while deg <= maxDegrees {
            let a = area(deg)
            if a < bestArea { bestArea = a; best = deg }
            deg += 0.1
        }
        if bestArea > zeroArea * 0.995 { best = 0 }

        let b = box(best)
        let inset = 0.004 * max(b.u1 - b.u0, b.v1 - b.v0)
        let u0 = (b.u0 + inset) / s, u1 = (b.u1 - inset) / s, v0 = (b.v0 + inset) / s, v1 = (b.v1 - inset) / s
        let outW = Int((u1 - u0).rounded()), outH = Int((v1 - v0).rounded())
        guard outW >= 16, outH >= 16 else { return nil }
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let c = cos(best * .pi / 180), sn = sin(best * .pi / 180)
        // source y-up -> source y-down -> turned frame, shifted to the box -> output y-up
        let flipSrc = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(img.height))
        let turn = CGAffineTransform(a: c, b: -sn, c: sn, d: c, tx: -u0, ty: -v0)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(outH))
        ctx.concatenate(flipSrc.concatenating(turn).concatenating(flipOut))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }
}

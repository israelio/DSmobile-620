import CoreGraphics

extension ImagePipeline {
    /// Bounds of the content inside a uniform border (white paper margin or dark scanner background), as fractions
    /// of the image with origin top-left. Nil when there is no clear border to trim.
    public static func contentRect(_ img: CGImage, threshold: Int = 28) -> CGRect? {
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
        // Background level: median of the outermost ring.
        var ring: [Int] = []
        for x in 0..<w { ring.append(Int(px[x])); ring.append(Int(px[(h - 1) * w + x])) }
        for y in 0..<h { ring.append(Int(px[y * w])); ring.append(Int(px[y * w + w - 1])) }
        ring.sort()
        let bg = ring[ring.count / 2]
        func differs(_ x: Int, _ y: Int) -> Bool { abs(Int(px[y * w + x]) - bg) > threshold }
        let minCols = max(2, w / 60), minRows = max(2, h / 60)       // ignore speckle and edge shadows
        var rows = (0..<h).filter { y in (0..<w).reduce(0) { $0 + (differs($1, y) ? 1 : 0) } >= minCols }
        var cols = (0..<w).filter { x in (0..<h).reduce(0) { $0 + (differs(x, $1) ? 1 : 0) } >= minRows }
        guard let y0 = rows.first, let y1 = rows.last, let x0 = cols.first, let x1 = cols.last else { return nil }
        rows = []; cols = []
        let pad = 0.004
        let r = CGRect(x: max(0, Double(x0) / Double(w) - pad), y: max(0, Double(y0) / Double(h) - pad),
                       width: 0, height: 0)
        let right = min(1, Double(x1 + 1) / Double(w) + pad), bottom = min(1, Double(y1 + 1) / Double(h) + pad)
        let out = CGRect(x: r.minX, y: r.minY, width: right - r.minX, height: bottom - r.minY)
        let area = out.width * out.height
        return area < 0.97 && area > 0.05 ? out : nil
    }
}

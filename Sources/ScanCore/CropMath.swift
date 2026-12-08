import CoreGraphics

/// Crop rectangle geometry. Rects are fractions of the image, origin top-left. `ratio` is the wanted
/// width / height in pixels (nil = free); `imageAspect` is image width / height in pixels.
public enum CropMath {
    public static let minSize: CGFloat = 0.03
    public static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Area a crop may cover when the image is tilted by `degrees`: the bounding box of the rotated image, as fractions of the
    /// original (so it extends past 0...1).
    public static func tiltedBounds(degrees: Double, imageAspect: CGFloat) -> CGRect {
        let a = degrees * .pi / 180, c = CGFloat(abs(cos(a))), s = CGFloat(abs(sin(a)))
        let w = c + s / imageAspect, h = s * imageAspect + c
        return CGRect(x: 0.5 - w / 2, y: 0.5 - h / 2, width: w, height: h)
    }

    /// Rect spanned by a fixed corner `anchor` and a moving point `p`, both clamped to the image. With a ratio the
    /// rect grows from the anchor toward `p` as large as fits inside both the pointer box and the image.
    public static func rect(anchor: CGPoint, to p: CGPoint, ratio: CGFloat?, imageAspect: CGFloat,
                              bounds: CGRect = unit) -> CGRect {
        let a = clamp(anchor, bounds), q = clamp(p, bounds)
        guard let ratio, ratio > 0, imageAspect > 0 else {
            return CGRect(x: min(a.x, q.x), y: min(a.y, q.y), width: abs(q.x - a.x), height: abs(q.y - a.y))
        }
        let k = imageAspect / ratio                         // height fraction per unit of width fraction
        let right = q.x >= a.x, down = q.y >= a.y
        let availW = right ? bounds.maxX - a.x : a.x - bounds.minX, availH = down ? bounds.maxY - a.y : a.y - bounds.minY
        let w = max(0, min(max(abs(q.x - a.x), abs(q.y - a.y) / k), availW, availH / k))
        let h = w * k
        return CGRect(x: right ? a.x : a.x - w, y: down ? a.y : a.y - h, width: w, height: h)
    }

    /// Refits `r` to `ratio` around its centre, as large as stays inside the image and no larger than `r`'s area allows.
    public static func refit(_ r: CGRect, ratio: CGFloat?, imageAspect: CGFloat) -> CGRect {
        guard let ratio, ratio > 0, imageAspect > 0 else { return r }
        let k = imageAspect / ratio
        // Largest rect of this ratio that fits in r.
        var w = min(r.width, r.height / k), h = w * k
        if w < minSize { w = min(0.5, 1 / k * 0.5); h = w * k }
        let x = min(max(r.midX - w / 2, 0), 1 - w), y = min(max(r.midY - h / 2, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Moves `r` by `d`, keeping it inside `bounds`.
    public static func move(_ r: CGRect, by d: CGSize, bounds: CGRect = unit) -> CGRect {
        CGRect(x: min(max(r.minX + d.width, bounds.minX), bounds.maxX - r.width),
               y: min(max(r.minY + d.height, bounds.minY), bounds.maxY - r.height),
               width: r.width, height: r.height)
    }

    private static func clamp(_ p: CGPoint, _ b: CGRect) -> CGPoint {
        CGPoint(x: min(b.maxX, max(b.minX, p.x)), y: min(b.maxY, max(b.minY, p.y)))
    }
}

/// Standard crop shapes offered in the UI.
public struct CropPreset: Identifiable, Hashable, Sendable {
    public let name: String
    public let ratio: CGFloat?            // landscape width / height; nil = free
    public var id: String { name }

    public static let all: [CropPreset] = [
        .init(name: "Free", ratio: nil),
        .init(name: "1:1", ratio: 1), .init(name: "5:4", ratio: 5.0 / 4), .init(name: "4:3", ratio: 4.0 / 3),
        .init(name: "3:2", ratio: 3.0 / 2), .init(name: "16:10", ratio: 16.0 / 10), .init(name: "16:9", ratio: 16.0 / 9),
        .init(name: "2:1", ratio: 2), .init(name: "A4", ratio: 297.0 / 210), .init(name: "Letter", ratio: 11.0 / 8.5),
        .init(name: "ID card", ratio: 85.6 / 54),
    ]
}

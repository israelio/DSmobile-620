// Draws the app icon: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

func draw(_ s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let u = s / 1024
    // Squircle tile with deep blue-to-teal gradient.
    let tile = NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * u, yRadius: 185 * u)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14 * u), blur: 28 * u, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 1).setFill(); tilePath.fill()
    ctx.restoreGState()
    tilePath.addClip()
    NSGradient(colors: [NSColor(red: 0.16, green: 0.12, blue: 0.55, alpha: 1), NSColor(red: 0.0, green: 0.62, blue: 0.78, alpha: 1)])!
        .draw(in: tile, angle: 55)
    // Paper sheet, slightly tilted.
    ctx.saveGState()
    ctx.translateBy(x: 512 * u, y: 520 * u); ctx.rotate(by: -0.12)
    let page = NSRect(x: -190 * u, y: -250 * u, width: 380 * u, height: 500 * u)
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 24 * u, color: NSColor.black.withAlphaComponent(0.4).cgColor)
    NSColor.white.setFill(); NSBezierPath(roundedRect: page, xRadius: 22 * u, yRadius: 22 * u).fill()
    ctx.setShadow(offset: .zero, blur: 0)
    NSColor(white: 0.78, alpha: 1).setFill()
    for i in 0..<6 {
        let w: CGFloat = i == 0 ? 150 : (i % 2 == 0 ? 290 : 250)
        NSBezierPath(roundedRect: NSRect(x: -145 * u, y: (150 - CGFloat(i) * 58) * u, width: w * u, height: 20 * u), xRadius: 10 * u, yRadius: 10 * u).fill()
    }
    ctx.restoreGState()
    // Scan beam crossing the page, with glow.
    let beam = NSRect(x: 190 * u, y: 470 * u, width: 644 * u, height: 26 * u)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40 * u, color: NSColor(red: 0.3, green: 1, blue: 0.7, alpha: 1).cgColor)
    NSGradient(colors: [NSColor(red: 0.3, green: 1, blue: 0.75, alpha: 0), NSColor(red: 0.55, green: 1, blue: 0.85, alpha: 1),
                        NSColor(red: 0.3, green: 1, blue: 0.75, alpha: 0)])!.draw(in: beam, angle: 0)
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icns"
let set = NSTemporaryDirectory() + "AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let png = draw(CGFloat(base * scale)).representation(using: .png, properties: [:])!
        try! png.write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
    }
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", out]; try! p.run(); p.waitUntilExit()
try? FileManager.default.copyItem(atPath: set + "/icon_512x512@2x.png", toPath: "/tmp/ds620-icon-preview.png")

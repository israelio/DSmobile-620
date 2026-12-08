import AppKit
import ScanCore
import SwiftUI

/// What the user is cropping: the rect (fractions of the image) and the shape constraint.
struct CropState: Equatable {
    var rect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
    var preset = CropPreset.all[0]
    var portrait = false
    /// Free-hand tilt of the image in degrees, clockwise, applied about its centre before cropping.
    var angle = 0.0

    /// Wanted width / height in pixels, or nil when free.
    var ratio: CGFloat? { preset.ratio.map { portrait ? 1 / $0 : $0 } }

    /// Starts from the detected content bounds when `image` has a border to trim, else a centred default.
    mutating func reset(aspect: CGFloat, image: CGImage? = nil) {
        rect = image.flatMap { ImagePipeline.contentRect($0) } ?? CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        rect = CropMath.refit(rect, ratio: ratio, imageAspect: aspect)
    }

    /// The image turned a quarter: the box turns with it.
    mutating func rotate(clockwise: Bool) {
        let r = rect
        rect = clockwise ? CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
                         : CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
    }

    mutating func choose(_ p: CropPreset, aspect: CGFloat) {
        preset = p
        rect = CropMath.refit(rect, ratio: ratio, imageAspect: aspect)
    }

    mutating func togglePortrait(aspect: CGFloat) {
        portrait.toggle()
        rect = CropMath.refit(rect, ratio: ratio, imageAspect: aspect)
    }
}

/// Aspect picker, orientation swap and Apply/Cancel for a crop in progress.
struct CropControls: View {
    @Binding var state: CropState
    let aspect: CGFloat
    var rotate: ((Bool) -> Void)?
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("Shape", selection: Binding(get: { state.preset }, set: { state.choose($0, aspect: aspect) })) {
                ForEach(CropPreset.all) { Text($0.name).tag($0) }
            }.labelsHidden().fixedSize().help("Crop shape")
            Button { state.togglePortrait(aspect: aspect) } label: {
                Image(systemName: state.portrait ? "rectangle.portrait" : "rectangle")
            }.disabled(state.preset.ratio == nil).help("Swap portrait / landscape")
            if let rotate {
                Button { rotate(false) } label: { Image(systemName: "rotate.left") }.help("Rotate left")
                Button { rotate(true) } label: { Image(systemName: "rotate.right") }.help("Rotate right")
            }
            if abs(state.angle) >= 0.05 {
                Button { state.angle = 0 } label: { Text(String(format: "%.1f°", state.angle)).monospacedDigit() }
                    .help("Tilt (⌘-drag a corner). Click to reset")
            }
            Button(action: apply) { Text("Apply crop").lineLimit(1).fixedSize() }.buttonStyle(GlassButton(prominent: true))
            Button(action: cancel) { Text("Cancel").lineLimit(1).fixedSize() }
        }
    }
}

/// Crop rectangle over an aspect-fit image. Drag a corner to resize, drag inside to move, drag outside to draw a new one.
struct CropOverlay: View {
    @Binding var state: CropState
    let aspect: CGFloat
    /// Preview zoom and pan (the clamped offset); the overlay follows the zoomed image. ⌘-drag pans anywhere. Drags that start
    /// outside the box also pan while zoomed in, and draw a new box otherwise.
    var zoom: CGFloat = 1
    var pan: Binding<CGSize> = .constant(.zero)
    @State private var mode: Mode?
    @State private var panStart = CGSize.zero
    @State private var hover: CGPoint?
    @State private var rotBase = 0.0

    private enum Mode { case move(CGRect), resize(anchor: CGPoint), draw, pan, rotate(from: Double) }
    private static let rotateRadius: CGFloat = 48
    private static let margin: CGFloat = 56

    var body: some View {
        GeometryReader { full in
            // The view is inset by `m` inside its hit area so the tilt arrows, which stick out past the image, stay clickable.
            let m = Self.margin
            let g = (size: CGSize(width: max(1, full.size.width - 2 * m), height: max(1, full.size.height - 2 * m)), ())
            let base = g.size.width / g.size.height > aspect
                ? CGSize(width: g.size.height * aspect, height: g.size.height)
                : CGSize(width: g.size.width, height: g.size.width / aspect)
            let fit = CGSize(width: base.width * zoom, height: base.height * zoom)
            let origin = CGPoint(x: m + (g.size.width - fit.width) / 2 + pan.wrappedValue.width,
                                 y: m + (g.size.height - fit.height) / 2 + pan.wrappedValue.height)
            // A tilted image may be cropped past the page edge, as far as the rotated image and the view reach.
            let bounds: CGRect = {
                guard abs(state.angle) > 0.05 else { return CropMath.unit }
                let t = CropMath.tiltedBounds(degrees: state.angle, imageAspect: aspect)
                let vis = CGRect(x: (m - origin.x) / fit.width, y: (m - origin.y) / fit.height,
                                 width: g.size.width / fit.width, height: g.size.height / fit.height)
                let i = t.intersection(vis)
                return i.isNull || i.width < 0.05 || i.height < 0.05 ? CropMath.unit : i.union(CropMath.unit.intersection(vis))
            }()
            let r = state.rect
            let box = CGRect(x: origin.x + r.minX * fit.width, y: origin.y + r.minY * fit.height,
                             width: r.width * fit.width, height: r.height * fit.height)
            ZStack {
                // Tilted: the image spills past the page, so dim everything outside the box, not just the page.
                Path { p in
                    p.addRect(abs(state.angle) > 0.05 ? CGRect(origin: CGPoint(x: m, y: m), size: g.size) : CGRect(origin: origin, size: fit))
                    p.addRect(box)
                }
                    .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                Rectangle().stroke(Theme.cyan, lineWidth: 2).frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                ForEach(Array(corners(box).enumerated()), id: \.offset) { _, c in
                    Circle().fill(Theme.cyan).frame(width: 12, height: 12).position(c)
                }
                // Rotation arrow near a corner the pointer approaches (⌘-drag it to tilt the image).
                if let h = hover ?? activeCorner(box), let i = nearestCorner(box, to: h),
                   isRotating || hypot(corners(box)[i].x - h.x, corners(box)[i].y - h.y) < Self.rotateRadius {
                    RotateArrows(corner: corners(box)[i], outward: i, angle: state.angle)
                        .allowsHitTesting(false)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt): hover = pt
                case .ended: hover = nil
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                func frac(_ pt: CGPoint) -> CGPoint { CGPoint(x: (pt.x - origin.x) / fit.width, y: (pt.y - origin.y) / fit.height) }
                if mode == nil {
                    mode = start(at: v.startLocation, box: box, frac: frac)
                    if NSEvent.modifierFlags.contains(.command) {                    // ⌘-drag a corner tilts, elsewhere moves the image
                        let cs = corners(box)
                        if let i = nearestCorner(box, to: v.startLocation),
                           hypot(cs[i].x - v.startLocation.x, cs[i].y - v.startLocation.y) < Self.rotateRadius {
                            mode = .rotate(from: pointerAngle(v.startLocation, origin: origin, fit: fit)); rotBase = state.angle
                            rotCorner = i
                        } else { mode = .pan }
                    }
                    else if case .draw = mode, let i = nearestCorner(box, to: v.startLocation),
                            hypot(corners(box)[i].x - v.startLocation.x, corners(box)[i].y - v.startLocation.y) < Self.rotateRadius {
                        mode = .rotate(from: pointerAngle(v.startLocation, origin: origin, fit: fit)); rotBase = state.angle
                        rotCorner = i                                                // press on the arrows tilts
                    } else if case .draw = mode, zoom > 1 { mode = .pan }
                    panStart = pan.wrappedValue
                }
                switch mode {
                case .pan:
                    pan.wrappedValue = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height)
                case .move(let from):
                    state.rect = CropMath.move(from, by: CGSize(width: v.translation.width / fit.width, height: v.translation.height / fit.height), bounds: bounds)
                case .resize(let anchor):
                    state.rect = CropMath.rect(anchor: anchor, to: frac(v.location), ratio: state.ratio, imageAspect: aspect, bounds: bounds)
                case .rotate(let from):
                    var a = rotBase + pointerAngle(v.location, origin: origin, fit: fit) - from
                    a = (a + 540).truncatingRemainder(dividingBy: 360) - 180
                    state.angle = (a * 10).rounded() / 10
                case .draw:
                    state.rect = CropMath.rect(anchor: frac(v.startLocation), to: frac(v.location), ratio: state.ratio, imageAspect: aspect, bounds: bounds)
                case nil: break
                }
            }.onEnded { _ in mode = nil; rotCorner = nil })
        }
        .padding(-Self.margin)
    }

    @State private var rotCorner: Int?
    private var isRotating: Bool { if case .rotate = mode { return true } else { return false } }

    /// While a tilt drag runs the arrow stays on the corner it started at.
    private func activeCorner(_ box: CGRect) -> CGPoint? { rotCorner.map { corners(box)[$0] } }

    private func nearestCorner(_ box: CGRect, to p: CGPoint) -> Int? {
        let cs = corners(box)
        return cs.indices.min { hypot(cs[$0].x - p.x, cs[$0].y - p.y) < hypot(cs[$1].x - p.x, cs[$1].y - p.y) }
    }

    /// Pointer angle in degrees around the image centre (clockwise positive on screen).
    private func pointerAngle(_ p: CGPoint, origin: CGPoint, fit: CGSize) -> Double {
        atan2(Double(p.y - (origin.y + fit.height / 2)), Double(p.x - (origin.x + fit.width / 2))) * 180 / .pi
    }

    private func corners(_ b: CGRect) -> [CGPoint] {
        [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)]
    }

    private func start(at p: CGPoint, box: CGRect, frac: (CGPoint) -> CGPoint) -> Mode {
        let r = state.rect
        let cs = corners(box)
        let opposite = [CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.minY)]
        if let i = cs.indices.min(by: { hypot(cs[$0].x - p.x, cs[$0].y - p.y) < hypot(cs[$1].x - p.x, cs[$1].y - p.y) }),
           hypot(cs[i].x - p.x, cs[i].y - p.y) < 22 { return .resize(anchor: opposite[i]) }
        return box.contains(p) ? .move(r) : .draw
    }
}

/// Two curved arrows hugging a crop corner, pointing both ways round, like the tilt handle in image editors.
/// `outward` is the corner index (TL, TR, BL, BR); the arc orbits the corner at a fixed radius, centred on the
/// diagonal leaving the box and turning with the tilt, so it stays a circle around the corner.
struct RotateArrows: View {
    let corner: CGPoint
    let outward: Int
    /// Image tilt in degrees; the arrows turn with it.
    var angle = 0.0

    private var paths: (arc: Path, heads: Path, dot: Path) {
        let dir = [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)][outward]
        let mid = atan2(dir.1, dir.0) + angle * .pi / 180, span = 0.7, r: CGFloat = 32
        func pt(_ a: Double) -> CGPoint { CGPoint(x: corner.x + r * cos(a), y: corner.y + r * sin(a)) }
        let arc = Path { p in
            p.move(to: pt(mid - span))
            for k in 1...16 { p.addLine(to: pt(mid - span + 2 * span * Double(k) / 16)) }
        }
        func head(at a: Double, forward t: Double) -> Path {
            let tip = CGPoint(x: pt(a).x - sin(a) * t * 12, y: pt(a).y + cos(a) * t * 12)
            let base = pt(a)
            let n = CGPoint(x: cos(a) * 7.5, y: sin(a) * 7.5)
            return Path { p in
                p.move(to: tip)
                p.addLine(to: CGPoint(x: base.x + n.x, y: base.y + n.y))
                p.addLine(to: CGPoint(x: base.x - n.x, y: base.y - n.y))
                p.closeSubpath()
            }
        }
        let heads = Path { p in
            p.addPath(head(at: mid - span, forward: -1))
            p.addPath(head(at: mid + span, forward: 1))
        }
        return (arc, heads, Path(ellipseIn: CGRect(x: pt(mid).x - 6, y: pt(mid).y - 6, width: 12, height: 12)))
    }

    var body: some View {
        let (arc, heads, dot) = paths
        return ZStack {
            arc.stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
            heads.stroke(.white, style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            arc.stroke(Theme.cyan, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            heads.fill(Theme.cyan)
            heads.stroke(Theme.cyan, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            dot.fill(Theme.cyan); dot.stroke(.white, lineWidth: 2)
        }.shadow(color: .black.opacity(0.4), radius: 1.5)
    }
}

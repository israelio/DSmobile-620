import AppKit
import ScanCore
import SwiftUI

/// What the user is cropping: the rect (fractions of the image) and the shape constraint.
struct CropState: Equatable {
    var rect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
    var preset = CropPreset.all[0]
    var portrait = false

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
            Button("Apply crop", action: apply).buttonStyle(GlassButton(prominent: true))
            Button("Cancel", action: cancel)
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

    private enum Mode { case move(CGRect), resize(anchor: CGPoint), draw, pan }

    var body: some View {
        GeometryReader { g in
            let base = g.size.width / g.size.height > aspect
                ? CGSize(width: g.size.height * aspect, height: g.size.height)
                : CGSize(width: g.size.width, height: g.size.width / aspect)
            let fit = CGSize(width: base.width * zoom, height: base.height * zoom)
            let origin = CGPoint(x: (g.size.width - fit.width) / 2 + pan.wrappedValue.width,
                                 y: (g.size.height - fit.height) / 2 + pan.wrappedValue.height)
            let r = state.rect
            let box = CGRect(x: origin.x + r.minX * fit.width, y: origin.y + r.minY * fit.height,
                             width: r.width * fit.width, height: r.height * fit.height)
            ZStack {
                Path { p in p.addRect(CGRect(origin: origin, size: fit)); p.addRect(box) }
                    .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                Rectangle().stroke(Theme.cyan, lineWidth: 2).frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                ForEach(Array(corners(box).enumerated()), id: \.offset) { _, c in
                    Circle().fill(Theme.cyan).frame(width: 12, height: 12).position(c)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                func frac(_ pt: CGPoint) -> CGPoint { CGPoint(x: (pt.x - origin.x) / fit.width, y: (pt.y - origin.y) / fit.height) }
                if mode == nil {
                    mode = start(at: v.startLocation, box: box, frac: frac)
                    if NSEvent.modifierFlags.contains(.command) { mode = .pan }       // ⌘-drag moves the image
                    else if case .draw = mode, zoom > 1 { mode = .pan }
                    panStart = pan.wrappedValue
                }
                switch mode {
                case .pan:
                    pan.wrappedValue = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height)
                case .move(let from):
                    state.rect = CropMath.move(from, by: CGSize(width: v.translation.width / fit.width, height: v.translation.height / fit.height))
                case .resize(let anchor):
                    state.rect = CropMath.rect(anchor: anchor, to: frac(v.location), ratio: state.ratio, imageAspect: aspect)
                case .draw:
                    state.rect = CropMath.rect(anchor: frac(v.startLocation), to: frac(v.location), ratio: state.ratio, imageAspect: aspect)
                case nil: break
                }
            }.onEnded { _ in mode = nil })
            .clipped()
        }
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

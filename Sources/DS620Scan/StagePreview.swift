import AppKit
import ScanCore
import SwiftUI

/// Large preview of the newest page. Buttons, scroll wheel and pinch zoom; drag to pan when zoomed.
struct StagePreview: View {
    @Environment(AppModel.self) private var model
    let page: Page
    @State private var cropping = false
    @State private var crop = CropState()
    @State private var image: NSImage?
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @State private var dragStart = CGSize.zero
    @State private var pinchStart: Double?

    private static let range = 1.0...8.0

    var body: some View {
        GeometryReader { g in
            let fit = fitSize(in: g.size)
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high)
                        .rotationEffect(.degrees(cropping ? crop.angle : 0))
                        .frame(width: fit.width, height: fit.height)
                        .clipShape(cropping && abs(crop.angle) > 0.05 ? AnyShape(Rectangle().inset(by: -5000)) : AnyShape(RoundedRectangle(cornerRadius: 6)))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                        .scaleEffect(zoom).offset(clamped(pan, fit: fit, in: g.size))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture().onChanged { v in
                if cropping { return }
                pan = CGSize(width: dragStart.width + v.translation.width, height: dragStart.height + v.translation.height)
            }.onEnded { _ in pan = clamped(pan, fit: fit, in: g.size); dragStart = pan })
            .gesture(MagnifyGesture().onChanged { v in
                let base = pinchStart ?? zoom; pinchStart = base
                setZoom(base * v.magnification)
            }.onEnded { _ in pinchStart = nil })
            .onTapGesture(count: 2) { reset() }
            .background(ScrollZoom { dy in setZoom(zoom * exp(dy * 0.05)) })
            .overlay {
                if cropping {
                    CropOverlay(state: $crop, aspect: fit.width / fit.height, zoom: zoom,
                                pan: Binding(get: { clamped(pan, fit: fit, in: g.size) },
                                             set: { pan = clamped($0, fit: fit, in: g.size); dragStart = pan }))
                }
            }
            .overlay(alignment: .topTrailing) { controls }
            .overlay(alignment: .bottom) {
                if cropping {
                    CropControls(state: $crop, aspect: fit.width / fit.height, rotate: { cw in
                        model.batch.rotate([page.id], by: cw ? 90 : -90); crop.rotate(clockwise: cw)
                    }, apply: {
                        model.batch.crop(id: page.id, to: crop.rect, angle: crop.angle); cropping = false
                    }, cancel: { cropping = false })
                    .padding(8).background(.black.opacity(0.7), in: Capsule()).padding(10)
                }
            }
        }
        // Fit view needs ~2x the point size for retina; zoomed view uses the full scan.
        .task(id: Key(id: page.id, zoomed: zoom > 1, rotation: page.rotation, settings: page.settings)) {
            try? await Task.sleep(for: .milliseconds(120))      // debounce slider drags
            if Task.isCancelled { return }
            let p = page, side: Double = zoom > 1 ? 12000 : 2600
            image = await Task.detached { Thumb.thumbnail(p, maxSide: side) }.value
        }
        .onChange(of: page.id) { reset(); cropping = false }
        .task {
            guard Demo.screen == "crop", canCrop else { return }
            try? await Task.sleep(for: .seconds(1.5))
            crop.reset(aspect: fitAspect, image: ImagePipeline.render(page)); crop.angle = 3; cropping = true
        }
    }

    private struct Key: Equatable { let id: UUID; let zoomed: Bool; let rotation: Int; let settings: ScanSettings }

    private var controls: some View {
        HStack(spacing: 4) {
            if canCrop && !cropping {
                Button { reset(); crop.reset(aspect: fitAspect, image: ImagePipeline.render(page)); crop.angle = 0; cropping = true } label: { Image(systemName: "crop") }.help("Crop")
            }
            Button { setZoom(zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }.disabled(zoom <= Self.range.lowerBound)
            Button { reset() } label: { Text("\(Int(zoom * 100))%").frame(minWidth: 38) }.help("Reset zoom")
            Button { setZoom(zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }.disabled(zoom >= Self.range.upperBound)
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(0.55), in: Capsule()).padding(8)
    }

    /// Only pages already in the batch can be cropped (not the pending ID-card front).
    private var canCrop: Bool { model.batch.pages.contains { $0.id == page.id } }

    private var fitAspect: CGFloat {
        let r = CGFloat(page.raw.width) / CGFloat(page.raw.height)
        return ImagePipeline.totalRotation(page) % 180 != 0 ? 1 / r : r
    }

    private func setZoom(_ z: Double) {
        zoom = min(max(z, Self.range.lowerBound), Self.range.upperBound)
        if zoom == 1 { pan = .zero; dragStart = .zero }
    }

    private func reset() { withAnimation(.easeOut(duration: 0.15)) { zoom = 1; pan = .zero; dragStart = .zero } }

    private func fitSize(in box: CGSize) -> CGSize {
        let r = Double(page.raw.width) / Double(page.raw.height)
        let rotated = ImagePipeline.totalRotation(page) % 180 != 0
        let aspect = rotated ? 1 / r : r
        let w = min(box.width, box.height * aspect)
        return CGSize(width: w, height: w / aspect)
    }

    /// Keeps the zoomed page overlapping the viewport.
    private func clamped(_ p: CGSize, fit: CGSize, in box: CGSize) -> CGSize {
        let mx = max(0, (fit.width * zoom - box.width) / 2), my = max(0, (fit.height * zoom - box.height) / 2)
        return CGSize(width: min(max(p.width, -mx), mx), height: min(max(p.height, -my), my))
    }
}

/// Reports scroll-wheel movement over the view (SwiftUI has no scroll-wheel event).
private struct ScrollZoom: NSViewRepresentable {
    let onScroll: (Double) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.view = v
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak c = context.coordinator] e in
            guard let c, let v = c.view, let w = v.window, e.window === w,
                  v.bounds.contains(v.convert(e.locationInWindow, from: nil)) else { return e }
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 10 : e.scrollingDeltaY
            c.onScroll(Double(dy)); return nil
        }
        return v
    }

    func updateNSView(_ v: NSView, context: Context) { context.coordinator.onScroll = onScroll }
    func makeCoordinator() -> Coordinator { Coordinator(onScroll: onScroll) }
    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) {
        if let m = coordinator.monitor { NSEvent.removeMonitor(m) }
    }

    final class Coordinator {
        var onScroll: (Double) -> Void
        var monitor: Any?
        weak var view: NSView?
        init(onScroll: @escaping (Double) -> Void) { self.onScroll = onScroll }
    }
}

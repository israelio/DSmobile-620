import ScanCore
import SwiftUI

struct EditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var current: UUID
    @State private var cropping = false
    @State private var cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
    init(startID: UUID) { _current = State(initialValue: startID) }

    private var index: Int? { model.batch.pages.firstIndex { $0.id == current } }

    var body: some View {
        VStack {
            if let i = index {
                let page = model.batch.pages[i]
                let r = ImagePipeline.render(page)
                Image(nsImage: NSImage(cgImage: r, size: NSSize(width: r.width, height: r.height)))
                    .resizable().scaledToFit().frame(minWidth: 420, minHeight: 420)
                    .overlay { if cropping { CropOverlay(rect: $cropRect, aspect: CGFloat(r.width) / CGFloat(r.height)) } }
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                    Text("Page \(i + 1) of \(model.batch.pages.count)")
                    Button { step(1) } label: { Image(systemName: "chevron.right") }.disabled(i == model.batch.pages.count - 1)
                    Spacer()
                    Button { model.batch.rotate([current], by: -90) } label: { Image(systemName: "rotate.left") }
                    Button { model.batch.rotate([current], by: 90) } label: { Image(systemName: "rotate.right") }
                    Button { flip(horizontal: true) } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.help("Mirror horizontally")
                    Button { flip(horizontal: false) } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }.help("Mirror vertically")
                    if cropping {
                        Button("Apply crop") {
                            if let n = model.batch.crop(id: current, to: cropRect) { current = n }
                            cropping = false
                        }.buttonStyle(GlassButton(prominent: true))
                        Button("Cancel crop") { cropping = false }
                    } else {
                        Button("Crop") { cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9); cropping = true }
                    }
                    Button("Rescan") {
                        model.rescanTarget = current
                        Task { await model.scan() ; if let new = model.batch.pages.indices.contains(i) ? model.batch.pages[i].id : nil { current = new } }
                    }.disabled(model.status == .scanning)
                    Button("Delete", role: .destructive) { delete(at: i) }.foregroundStyle(Theme.danger)
                    Button("Done") { dismiss() }.buttonStyle(GlassButton(prominent: true)).keyboardShortcut(.defaultAction)
                }
            } else { Text("No page"); Button("Close") { dismiss() } }
        }.padding(20).frame(minWidth: 560).themedSurface()
    }

    private func flip(horizontal: Bool) {
        cropping = false
        if let n = model.batch.flip([current], horizontal: horizontal)[current] { current = n }
    }

    private func step(_ d: Int) {
        guard let i = index else { return }
        cropping = false
        current = model.batch.pages[i + d].id
    }

    private func delete(at i: Int) {
        let pages = model.batch.pages
        model.batch.delete([current])
        let rest = model.batch.pages
        if rest.isEmpty { dismiss() } else { current = rest[min(i, rest.count - 1)].id }
        _ = pages
    }
}

/// Draggable crop rectangle over an aspect-fit image; `rect` is in fractions of the image, origin top-left.
private struct CropOverlay: View {
    @Binding var rect: CGRect
    let aspect: CGFloat
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { g in
            // The image is aspect-fit inside g; find its frame.
            let fit = g.size.width / g.size.height > aspect
                ? CGSize(width: g.size.height * aspect, height: g.size.height)
                : CGSize(width: g.size.width, height: g.size.width / aspect)
            let origin = CGPoint(x: (g.size.width - fit.width) / 2, y: (g.size.height - fit.height) / 2)
            let box = CGRect(x: origin.x + rect.minX * fit.width, y: origin.y + rect.minY * fit.height,
                             width: rect.width * fit.width, height: rect.height * fit.height)
            ZStack {
                Path { p in p.addRect(CGRect(origin: origin, size: fit)); p.addRect(box) }
                    .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                Rectangle().stroke(Theme.cyan, lineWidth: 2).frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                let a = dragStart ?? v.startLocation
                dragStart = a
                func frac(_ pt: CGPoint) -> CGPoint {
                    CGPoint(x: min(1, max(0, (pt.x - origin.x) / fit.width)), y: min(1, max(0, (pt.y - origin.y) / fit.height)))
                }
                let p0 = frac(a), p1 = frac(v.location)
                rect = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
            }.onEnded { _ in dragStart = nil })
        }
    }
}

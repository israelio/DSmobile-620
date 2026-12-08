import ScanCore
import SwiftUI

struct EditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var current: UUID
    @State private var cropping = false
    @State private var crop = CropState()
    init(startID: UUID) { _current = State(initialValue: startID) }

    private var index: Int? { model.batch.pages.firstIndex { $0.id == current } }

    var body: some View {
        VStack {
            if let i = index {
                let page = model.batch.pages[i]
                let r = ImagePipeline.render(page)
                Image(nsImage: NSImage(cgImage: r, size: NSSize(width: r.width, height: r.height)))
                    .resizable().scaledToFit().frame(minWidth: 420, minHeight: 420)
                    .rotationEffect(.degrees(cropping ? crop.angle : 0))
                    .overlay { if cropping { CropOverlay(state: $crop, aspect: CGFloat(r.width) / CGFloat(r.height)) } }
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                    Text("Page \(i + 1) of \(model.batch.pages.count)")
                    Button { step(1) } label: { Image(systemName: "chevron.right") }.disabled(i == model.batch.pages.count - 1)
                    Spacer()
                    Button { model.batch.rotate([current], by: -90); if cropping { crop.rotate(clockwise: false) } } label: { Image(systemName: "rotate.left") }
                    Button { model.batch.rotate([current], by: 90); if cropping { crop.rotate(clockwise: true) } } label: { Image(systemName: "rotate.right") }
                    Button { flip(horizontal: true) } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.help("Mirror horizontally")
                    Button { flip(horizontal: false) } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }.help("Mirror vertically")
                    if cropping {
                        CropControls(state: $crop, aspect: CGFloat(r.width) / CGFloat(r.height), apply: {
                            if let n = model.batch.crop(id: current, to: crop.rect, angle: crop.angle) { current = n }
                            cropping = false
                        }, cancel: { cropping = false })
                    } else {
                        Button("Crop") { crop.reset(aspect: CGFloat(r.width) / CGFloat(r.height), image: r); crop.angle = 0; cropping = true }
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

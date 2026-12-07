import ScanCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchGrid: View {
    @Environment(AppModel.self) private var model
    let search: String
    let onOpen: (UUID) -> Void
    @State private var texts: [UUID: String] = [:]

    var body: some View {
        let b = model.batch
        VStack(spacing: 0) {
            toolbar
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 12) {
                    ForEach(Array(b.pages.enumerated()), id: \.element.id) { i, p in
                        Thumb(page: p, number: i + 1, selected: b.selection.contains(p.id),
                              dim: !search.isEmpty && !(texts[p.id]?.localizedCaseInsensitiveContains(search) ?? false))
                            .onTapGesture(count: 2) { onOpen(p.id) }
                            .onTapGesture {
                                let f = NSEvent.modifierFlags
                                b.select(p.id, mode: f.contains(.shift) ? .range : f.contains(.command) ? .toggle : .single)
                            }
                            .draggable(p.id.uuidString)
                            .dropDestination(for: String.self) { items, _ in
                                let ids = Set(items.compactMap(UUID.init))
                                b.drop(b.selection.isSuperset(of: ids) && !b.selection.isEmpty ? b.selection : ids, before: p.id)
                                return true
                            }
                    }
                }.padding(12)
            }
            .overlay { if b.pages.isEmpty { Text("Feed paper and press Scan").foregroundStyle(.secondary) } }
        }
        .task(id: search) {
            guard !search.isEmpty else { return }
            for p in model.batch.pages where texts[p.id] == nil {
                let img = p.raw
                texts[p.id] = await Task.detached { Exporter.recognizeText(img) }.value
            }
        }
    }

    var toolbar: some View {
        let b = model.batch
        return HStack {
            Button { b.rotate(by: -90) } label: { Image(systemName: "rotate.left") }.help("Rotate left")
            Button { b.rotate(by: 90) } label: { Image(systemName: "rotate.right") }.help("Rotate right")
            Button { b.move(by: -1) } label: { Image(systemName: "arrow.left") }.help("Move earlier")
            Button { b.move(by: 1) } label: { Image(systemName: "arrow.right") }.help("Move later")
            Button { b.duplicate() } label: { Image(systemName: "plus.square.on.square") }.help("Duplicate")
            Button { b.delete() } label: { Image(systemName: "trash") }.help("Delete").keyboardShortcut(.delete, modifiers: [])
            Divider().frame(height: 16)
            Button(b.selection.count == b.pages.count && !b.pages.isEmpty ? "Select none" : "Select all") { b.selectAll() }
                .keyboardShortcut("a", modifiers: .command)
            Button { b.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(!b.canUndo)
            Spacer()
            if !b.selection.isEmpty { Text("\(b.selection.count) selected").foregroundStyle(.secondary) }
        }
        .disabled(b.pages.isEmpty).padding(.horizontal, 10).padding(.vertical, 6)
    }
}

struct Thumb: View {
    let page: Page; let number: Int; let selected: Bool; let dim: Bool
    @State private var image: NSImage?
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.white)
                if let image { Image(nsImage: image).resizable().scaledToFit().padding(3) }
            }
            .frame(height: 130).shadow(radius: 1)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: selected ? 3 : 0))
            Text("\(number)").font(.caption).foregroundStyle(.secondary)
        }
        .opacity(dim ? 0.25 : 1)
        .task(id: "\(page.id)-\(page.rotation)-\(page.settings)") {
            let p = page
            image = await Task.detached { Self.thumbnail(p) }.value
        }
    }

    nonisolated static func thumbnail(_ p: Page) -> NSImage {
        var small = p
        let scale = 260.0 / Double(max(p.raw.width, p.raw.height))
        if scale < 1, let ctx = CGContext(data: nil, width: Int(Double(p.raw.width) * scale), height: Int(Double(p.raw.height) * scale),
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.interpolationQuality = .medium
            ctx.draw(p.raw, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            if let img = ctx.makeImage() { small.raw = img }
        }
        let r = ImagePipeline.render(small)
        return NSImage(cgImage: r, size: NSSize(width: r.width, height: r.height))
    }
}

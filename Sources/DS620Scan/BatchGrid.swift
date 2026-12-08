import ScanCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchGrid: View {
    @Environment(AppModel.self) private var model
    @Binding var search: String
    let onOpen: (UUID) -> Void
    @State private var texts: [UUID: String] = [:]

    var body: some View {
        let b = model.batch
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Batch").font(.system(size: 16, weight: .bold))
                Chip(text: "\(b.pages.count) page\(b.pages.count == 1 ? "" : "s")")
                Spacer()
                Text(sizeText).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            toolbar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Search text in pages", text: $search).textFieldStyle(.plain)
            }
            .font(.system(size: 12.5)).padding(.horizontal, 10).padding(.vertical, 7).glass(10)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Array(b.pages.enumerated()), id: \.element.id) { i, p in
                        Thumb(page: p, number: i + 1, selected: b.selection.contains(p.id),
                              dim: !search.isEmpty && !(texts[p.id]?.localizedCaseInsensitiveContains(search) ?? false),
                              onRotate: { b.rotate([p.id], by: $0) }, onDelete: { b.delete([p.id]) })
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
                            .dropDestination(for: URL.self) { urls, _ in importPDFs(urls) }
                    }
                }.padding(.bottom, 8)
            }
            .overlay {
                if b.pages.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.on.doc").font(.system(size: 26)).foregroundStyle(Theme.muted)
                        Text("No pages yet").font(.system(size: 13, weight: .semibold))
                        Text("Feed paper and press Scan").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                    .padding(.top, 4).frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .padding(16)
        .dropDestination(for: URL.self) { urls, _ in importPDFs(urls) }
        .task(id: search) {
            guard !search.isEmpty else { return }
            for p in model.batch.pages where texts[p.id] == nil {
                let img = p.raw
                texts[p.id] = await Task.detached { Exporter.recognizeText(img) }.value
            }
        }
    }

    /// PDFs dropped on the column are imported into the batch; other files are ignored.
    private func importPDFs(_ urls: [URL]) -> Bool {
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        Task { for u in pdfs { await model.importPDF(u) } }
        return !pdfs.isEmpty
    }

    /// Rough size from raw pixels at JPEG-ish compression.
    var sizeText: String {
        let px = model.batch.pages.reduce(0) { $0 + $1.raw.width * $1.raw.height }
        return "≈ " + ByteCountFormatter.string(fromByteCount: Int64(Double(px) * 0.25), countStyle: .file)
    }

    var toolbar: some View {
        let b = model.batch
        return HStack(spacing: 6) {
            Button { b.rotate(by: -90) } label: { Image(systemName: "rotate.left") }.help("Rotate left")
            Button { b.rotate(by: 90) } label: { Image(systemName: "rotate.right") }.help("Rotate right")
            Button { b.flip(horizontal: true) } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.help("Mirror horizontally")
            Button { b.flip(horizontal: false) } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }.help("Mirror vertically")
            Button { b.move(by: -1) } label: { Image(systemName: "arrow.left") }.help("Move earlier")
            Button { b.move(by: 1) } label: { Image(systemName: "arrow.right") }.help("Move later")
            Button { b.duplicate() } label: { Image(systemName: "plus.square.on.square") }.help("Duplicate")
            Button { b.delete() } label: { Image(systemName: "trash") }.help("Delete").keyboardShortcut(.delete, modifiers: [])
            Button { b.undo() } label: { Image(systemName: "arrow.uturn.backward") }.help("Undo").disabled(!b.canUndo)
            Spacer()
            Button(b.selection.count == b.pages.count && !b.pages.isEmpty ? "None" : "All") { b.selectAll() }
                .keyboardShortcut("a", modifiers: .command)
                .font(.system(size: 12, weight: .semibold))
        }
        .buttonStyle(IconButton())
        .disabled(b.pages.isEmpty)
    }
}

struct Thumb: View {
    let page: Page; let number: Int; let selected: Bool; let dim: Bool
    var onRotate: (Int) -> Void = { _ in }
    var onDelete: () -> Void = {}
    @State private var image: NSImage?
    @State private var hover = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06))
                if let image { Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4)).padding(8) }
            }
            .frame(height: 140)
            .overlay(alignment: .top) {
                if hover {
                    HStack(spacing: 4) {
                        mini("↺") { onRotate(-90) }; mini("↻") { onRotate(90) }; Spacer(); mini("✕", danger: true) { onDelete() }
                    }.padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.cyan).padding(6).opacity(hover ? 0 : 1) }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.cyan : Theme.line, lineWidth: selected ? 2 : 1))
            .shadow(color: selected ? Theme.cyan.opacity(0.35) : .clear, radius: 8)
            HStack {
                Text("Page \(number)").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(label).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
        }
        .padding(8).glass(12, fill: selected ? Theme.glass2 : Theme.glass)
        .opacity(dim ? 0.25 : 1)
        .onHover { hover = $0 }
        .task(id: "\(page.id)-\(page.rotation)-\(page.settings)") {
            let p = page
            image = await Task.detached { Self.thumbnail(p) }.value
        }
    }

    var label: String {
        switch page.kind { case .document: "Document"; case .receipt: "Receipt"; case .photo: "Photo"; case .idCard: "ID card" }
    }

    func mini(_ s: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).font(.system(size: 12, weight: .bold)).frame(width: 22, height: 22)
                .background(danger ? Theme.danger.opacity(0.9) : Color.black.opacity(0.6), in: Circle())
        }.buttonStyle(.plain)
    }

    nonisolated static func thumbnail(_ p: Page, maxSide: Double = 260) -> NSImage {
        var small = p
        let scale = maxSide / Double(max(p.raw.width, p.raw.height))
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

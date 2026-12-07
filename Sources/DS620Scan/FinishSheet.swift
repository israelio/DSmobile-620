import ScanCore
import SwiftUI

struct FinishSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Scan \(Date.now.formatted(.iso8601.year().month().day()))"
    @State private var format = ExportFormat.pdf
    @State private var quality = 0.8
    @State private var folder = Exporter.defaultFolder
    @State private var estimate = ""
    @State private var writing = false

    var body: some View {
        Form {
            TextField("Name", text: $name)
            Picker("Format", selection: $format) { ForEach(ExportFormat.allCases) { Text($0.title).tag($0) } }
            if format == .jpeg || format == .pdf {
                Slider(value: $quality, in: 0.1...1) { Text("Quality") }
            }
            LabeledContent("Folder") {
                Text(folder.abbreviatingWithTilde).lineLimit(1).truncationMode(.head)
                Button("Choose…") { choose() }
            }
            LabeledContent("Pages", value: "\(model.batch.pages.count)")
            LabeledContent("Estimated size", value: estimate)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(GlassButton())
                Button("Save") {
                    writing = true
                    Task {
                        let urls = await model.finish(name: name, folder: folder, options: ExportOptions(format: format, jpegQuality: quality, dpi: model.settings.dpi))
                        writing = false
                        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls); dismiss() }
                    }
                }.buttonStyle(GlassButton(prominent: true)).keyboardShortcut(.defaultAction).disabled(writing || name.isEmpty)
            }
        }
        .formStyle(.columns).padding(20).frame(width: 460).themedSurface()
        .task(id: format) { await updateEstimate() }
    }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { folder = u }
    }

    private func updateEstimate() async {
        let pages = model.batch.pages
        let dpi = model.settings.dpi
        let bytes: Int = await Task.detached {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("est-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            // Format size on the first page, scaled by page count.
            guard let first = pages.first,
                  let u = try? Exporter.export([ImagePipeline.render(first)], name: "e", to: tmp, options: ExportOptions(format: format == .searchablePDF ? .pdf : format, dpi: dpi)),
                  let size = try? u[0].resourceValues(forKeys: [.fileSizeKey]).fileSize else { return 0 }
            return size * pages.count
        }.value
        estimate = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

extension URL {
    var abbreviatingWithTilde: String { (path as NSString).abbreviatingWithTildeInPath }
}

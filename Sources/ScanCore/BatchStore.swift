import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Autosave of the unsaved batch: one PNG per page plus manifest.json.
public struct BatchStore {
    public let dir: URL
    public init(dir: URL = FileManager.default.temporaryDirectory.appendingPathComponent("ds620-scan-autosave")) { self.dir = dir }

    struct Entry: Codable { var id: UUID; var kind: PageKind; var rotation: Int; var settings: ScanSettings }

    public func save(_ pages: [Page]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let keep = Set(pages.map { "\($0.id.uuidString).png" } + ["manifest.json"])
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) {
            try? fm.removeItem(at: dir.appendingPathComponent(f))
        }
        for p in pages {
            let url = dir.appendingPathComponent("\(p.id.uuidString).png")
            if fm.fileExists(atPath: url.path) { continue }      // raw never changes except via replace (new write below)
            try Exporter.writeImages([p.raw], to: url, type: .png, quality: 1)
        }
        let entries = pages.map { Entry(id: $0.id, kind: $0.kind, rotation: $0.rotation, settings: $0.settings) }
        try JSONEncoder().encode(entries).write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
    }

    public func restore() -> [Page] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries.compactMap { e in
            let url = dir.appendingPathComponent("\(e.id.uuidString).png") as CFURL
            guard let src = CGImageSourceCreateWithURL(url, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            return Page(id: e.id, raw: img, kind: e.kind, rotation: e.rotation, settings: e.settings)
        }
    }

    public func clear() { try? FileManager.default.removeItem(at: dir) }
}

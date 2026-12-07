import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum ExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case pdf, searchablePDF, tiff, jpeg, png, tif, bmp, gif
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .pdf: "PDF"; case .searchablePDF: "Searchable PDF"; case .tiff: "Multi-page TIFF"
        case .jpeg: "JPEG"; case .png: "PNG"; case .tif: "TIF"; case .bmp: "BMP"; case .gif: "GIF"
        }
    }
    public var fileExtension: String {
        switch self {
        case .pdf, .searchablePDF: "pdf"; case .tiff, .tif: "tif"; case .jpeg: "jpg"
        case .png: "png"; case .bmp: "bmp"; case .gif: "gif"
        }
    }
    /// One file for the whole batch (true) or one file per page.
    public var isMultiPage: Bool { self == .pdf || self == .searchablePDF || self == .tiff }
    var utType: UTType? {
        switch self {
        case .tiff, .tif: .tiff; case .jpeg: .jpeg; case .png: .png; case .bmp: .bmp; case .gif: .gif
        default: nil
        }
    }
}

public struct ExportOptions: Sendable {
    public var format: ExportFormat = .pdf
    public var jpegQuality: Double = 0.8
    /// Pixel density used to size PDF pages.
    public var dpi: Int = 300
    public init(format: ExportFormat = .pdf, jpegQuality: Double = 0.8, dpi: Int = 300) {
        self.format = format; self.jpegQuality = jpegQuality; self.dpi = dpi
    }
}

public enum ExportError: Error, LocalizedError {
    case empty, cannotWrite(String)
    public var errorDescription: String? {
        switch self { case .empty: "Nothing to export."; case .cannotWrite(let m): "Could not write file: \(m)" }
    }
}

public enum Exporter {
    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Image")
    }

    /// Writes `images` (already rendered, in order) into `folder`. Returns the written URLs.
    /// Writes to temp names first so a failure never leaves partial output.
    @discardableResult
    public static func export(_ images: [CGImage], name: String, to folder: URL, options: ExportOptions) throws -> [URL] {
        guard !images.isEmpty else { throw ExportError.empty }
        let fm = FileManager.default
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { throw ExportError.cannotWrite(error.localizedDescription) }

        let ext = options.format.fileExtension
        var targets: [(tmp: URL, final: URL)] = []
        func target(_ base: String) -> (URL, URL) {
            let final = uniqueURL(folder, base, ext)
            return (folder.appendingPathComponent(".\(UUID().uuidString).part"), final)
        }

        if options.format.isMultiPage {
            let t = target(name); targets.append(t)
            switch options.format {
            case .pdf: try writePDF(images, to: t.0, dpi: options.dpi, searchable: false)
            case .searchablePDF: try writePDF(images, to: t.0, dpi: options.dpi, searchable: true)
            default: try writeImages(images, to: t.0, type: .tiff, quality: options.jpegQuality)
            }
        } else {
            for (i, img) in images.enumerated() {
                let t = target(images.count == 1 ? name : "\(name)-\(i + 1)"); targets.append(t)
                try writeImages([img], to: t.0, type: options.format.utType!, quality: options.jpegQuality)
            }
        }
        var out: [URL] = []
        for t in targets {
            do { try fm.moveItem(at: t.tmp, to: t.final); out.append(t.final) }
            catch { throw ExportError.cannotWrite(error.localizedDescription) }
        }
        return out
    }

    static func uniqueURL(_ folder: URL, _ base: String, _ ext: String) -> URL {
        var url = folder.appendingPathComponent("\(base).\(ext)"), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).\(ext)"); n += 1
        }
        return url
    }

    static func writeImages(_ images: [CGImage], to url: URL, type: UTType, quality: Double) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil)
        else { throw ExportError.cannotWrite("cannot create \(type.identifier)") }
        let props = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        for img in images { CGImageDestinationAddImage(dest, img, props) }
        guard CGImageDestinationFinalize(dest) else { throw ExportError.cannotWrite("finalize failed") }
    }

    static func writePDF(_ images: [CGImage], to url: URL, dpi: Int, searchable: Bool) throws {
        var box = CGRect.zero
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw ExportError.cannotWrite("cannot create PDF") }
        let scale = 72.0 / Double(max(dpi, 1))
        for img in images {
            var page = CGRect(x: 0, y: 0, width: Double(img.width) * scale, height: Double(img.height) * scale)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &page, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.draw(img, in: page)
            if searchable { drawInvisibleText(img, in: ctx, page: page) }
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    static func drawInvisibleText(_ img: CGImage, in ctx: CGContext, page: CGRect) {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        guard (try? VNImageRequestHandler(cgImage: img).perform([req])) != nil else { return }
        ctx.saveGState(); ctx.setTextDrawingMode(.invisible)
        for obs in req.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let b = obs.boundingBox     // normalized, origin bottom-left
            let box = CGRect(x: b.minX * page.width, y: b.minY * page.height, width: b.width * page.width, height: b.height * page.height)
            let font = CTFontCreateWithName("Helvetica" as CFString, max(box.height * 0.8, 1), nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: cand.string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.saveGState()
            // Stretch the text to the recognized box so selection lines up with the image.
            ctx.textMatrix = CGAffineTransform(scaleX: w > 0 ? box.width / w : 1, y: 1)
                .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY))
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// OCR text of one page (for batch search).
    public static func recognizeText(_ img: CGImage) -> String {
        let req = VNRecognizeTextRequest(); req.recognitionLevel = .accurate
        guard (try? VNImageRequestHandler(cgImage: img).perform([req])) != nil else { return "" }
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

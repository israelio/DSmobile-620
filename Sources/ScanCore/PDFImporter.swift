import CoreGraphics
import Foundation
import PDFKit

public enum PDFImportError: LocalizedError, Equatable {
    case unreadable, locked, empty
    public var errorDescription: String? {
        switch self {
        case .unreadable: "Could not read that PDF."
        case .locked: "That PDF is password protected."
        case .empty: "That PDF has no pages."
        }
    }
}

/// Renders each page of a PDF to a bitmap so it can live in the batch like a scanned page.
public enum PDFImporter {
    public static func images(from url: URL, dpi: CGFloat = 200) throws -> [CGImage] {
        guard let doc = PDFDocument(url: url) else { throw PDFImportError.unreadable }
        if doc.isLocked { throw PDFImportError.locked }
        guard doc.pageCount > 0 else { throw PDFImportError.empty }
        let scale = dpi / 72
        var out: [CGImage] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { throw PDFImportError.unreadable }
            let box = page.bounds(for: .mediaBox)
            let rotated = page.rotation % 180 != 0
            let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
            let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw PDFImportError.unreadable }
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            // transform(for:) maps the page (including its /Rotate) into a zero-origin rect of `size`.
            ctx.concatenate(page.transform(for: .mediaBox))
            page.draw(with: .mediaBox, to: ctx)
            guard let img = ctx.makeImage() else { throw PDFImportError.unreadable }
            out.append(img)
        }
        return out
    }
}

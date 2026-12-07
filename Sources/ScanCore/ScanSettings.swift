import Foundation

public enum ColorMode: String, Codable, CaseIterable, Sendable { case color, gray, bw }
public enum InvertMode: String, Codable, CaseIterable, Sendable { case blackOnWhite, whiteOnBlack }
public enum LengthUnit: String, Codable, CaseIterable, Sendable {
    case inch, mm, cm
    /// Units per inch.
    public var perInch: Double { switch self { case .inch: 1; case .mm: 25.4; case .cm: 2.54 } }
}

public struct PageSize: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Portrait size in inches.
    public var width: Double
    public var length: Double

    public static let automatic = PageSize(id: "auto", name: "Automatic", width: 8.5, length: 14)
    public static let custom = PageSize(id: "custom", name: "Custom", width: 8.5, length: 11)
    public static let all: [PageSize] = [
        .automatic,
        PageSize(id: "letter", name: "Letter", width: 8.5, length: 11),
        PageSize(id: "legal", name: "Legal", width: 8.5, length: 14),
        PageSize(id: "a4", name: "A4", width: 8.27, length: 11.69),
        PageSize(id: "a5", name: "A5", width: 5.83, length: 8.27),
        PageSize(id: "a6", name: "A6", width: 4.13, length: 5.83),
        PageSize(id: "card", name: "Business card", width: 2.17, length: 3.54),
        PageSize(id: "p46", name: "Photo 4×6", width: 4, length: 6),
        .custom,
    ]
}

public struct ScanSettings: Codable, Equatable, Sendable {
    // Image tab
    public var mode: ColorMode = .color
    public var brightness: Int = 0          // -100...100
    public var contrast: Int = 0            // -100...100
    public var sharpness: Int = 50          // 0...100 (app-side)
    public var dpi: Int = 300               // 75...1200
    public var invert: InvertMode = .blackOnWhite
    public var pageSize: PageSize = .automatic
    // Paper tab
    public var unit: LengthUnit = .inch
    public var landscape = false
    public var xOffset: Double = 0          // inches
    public var yOffset: Double = 0          // inches
    // Options tab
    public var rotation: Int = 0            // 0, 90, 180, 270 (scanner-side)
    public var mirror = false
    public var timeoutSeconds: Int = 30
    // App-side processing
    public var autoCrop = true
    public var deskew = true
    public var ocr = false
    public var skipBlank = true

    public init() {}

    public static let dpiChoices = [75, 100, 150, 200, 300, 400, 600, 1200]

    /// Effective scan area in inches, honoring orientation.
    public var effectiveSize: (width: Double, length: Double) {
        landscape ? (pageSize.length, pageSize.width) : (pageSize.width, pageSize.length)
    }

    /// Clamp every field to its legal range.
    public mutating func clamp() {
        brightness = min(100, max(-100, brightness))
        contrast = min(100, max(-100, contrast))
        sharpness = min(100, max(0, sharpness))
        dpi = min(1200, max(75, dpi))
        timeoutSeconds = min(120, max(5, timeoutSeconds))
        if ![0, 90, 180, 270].contains(rotation) { rotation = 0 }
        if pageSize.id == "auto" { landscape = false; xOffset = 0; yOffset = 0 }
    }
}

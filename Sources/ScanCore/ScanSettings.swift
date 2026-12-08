import Foundation

public enum ColorMode: String, Codable, CaseIterable, Sendable { case color, gray, bw }
/// Ink colour to remove (form dropout): the page is read through that colour channel so the ink turns white.
public enum Dropout: String, Codable, CaseIterable, Sendable { case none, red, green, blue }
/// Sheet the real-size ID card scan is laid out on.
public enum IDPaper: String, Codable, CaseIterable, Sendable {
    case a4, letter
    public var title: String { self == .a4 ? "A4" : "Letter" }
    /// Width and height in millimetres.
    public var mm: (w: Double, h: Double) { self == .a4 ? (210, 297) : (215.9, 279.4) }
}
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
        PageSize(id: "b5", name: "B5 (JIS)", width: 7.17, length: 10.12),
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
    public var dpi: Int = 300               // 72...600
    public var invert: InvertMode = .blackOnWhite
    public var dropout: Dropout = .none     // app-side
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
    /// Scan the fronts, then the backs (stack flipped), and interleave them.
    public var bothSides = false
    /// ID card scans: place front and back at true size on an A4 or Letter page instead of a tight sheet.
    public var idRealSize = false
    public var idPaper: IDPaper = .a4
    /// ID card scans: ask for the back after the front. Off = front only.
    public var idBothSides = true

    public init() {}

    /// Decodes with defaults for missing keys so saved profiles and autosaves survive new settings.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decodeIfPresent(T.self, forKey: k) { v = x } }
        get(.mode, &mode); get(.brightness, &brightness); get(.contrast, &contrast); get(.sharpness, &sharpness)
        get(.dpi, &dpi); get(.invert, &invert); get(.dropout, &dropout); get(.pageSize, &pageSize); get(.unit, &unit)
        get(.landscape, &landscape); get(.xOffset, &xOffset); get(.yOffset, &yOffset); get(.rotation, &rotation)
        get(.mirror, &mirror); get(.timeoutSeconds, &timeoutSeconds); get(.autoCrop, &autoCrop); get(.deskew, &deskew)
        get(.ocr, &ocr); get(.skipBlank, &skipBlank); get(.bothSides, &bothSides); get(.idRealSize, &idRealSize); get(.idPaper, &idPaper); get(.idBothSides, &idBothSides)
    }

    /// The scanner's optical range is 72...600 dpi.
    public static let dpiRange = 72...600
    public static let dpiChoices = [75, 150, 200, 300, 400, 500, 600]

    /// Effective scan area in inches, honoring orientation.
    public var effectiveSize: (width: Double, length: Double) {
        landscape ? (pageSize.length, pageSize.width) : (pageSize.width, pageSize.length)
    }

    /// Clamp every field to its legal range.
    public mutating func clamp() {
        brightness = min(100, max(-100, brightness))
        contrast = min(100, max(-100, contrast))
        sharpness = min(100, max(0, sharpness))
        dpi = min(Self.dpiRange.upperBound, max(Self.dpiRange.lowerBound, dpi))
        timeoutSeconds = min(120, max(5, timeoutSeconds))
        if ![0, 90, 180, 270].contains(rotation) { rotation = 0 }
        if pageSize.id == "auto" { landscape = false; xOffset = 0; yOffset = 0 }
    }
}

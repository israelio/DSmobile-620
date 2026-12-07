import CoreGraphics
import Foundation

/// One scanned page: the untouched raw image plus the edits applied on render/export.
public struct Page: Identifiable, Sendable {
    public var id: UUID
    public var raw: CGImage
    public var kind: PageKind
    /// Per-page rotation in degrees, multiple of 90 (user edit, not scanner rotation).
    public var rotation: Int
    public var settings: ScanSettings

    public init(id: UUID = UUID(), raw: CGImage, kind: PageKind, rotation: Int = 0, settings: ScanSettings = ScanSettings()) {
        self.id = id; self.raw = raw; self.kind = kind; self.rotation = rotation; self.settings = settings
    }
}

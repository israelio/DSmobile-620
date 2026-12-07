import Foundation

public enum PageKind: String, Codable, Sendable { case document, receipt, photo, idCard }

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: PageKind
    public var settings: ScanSettings
    public var isBuiltIn: Bool
    /// Smart profile: kind is detected per scan.
    public var isSmart: Bool

    public init(id: UUID = UUID(), name: String, kind: PageKind, settings: ScanSettings, isBuiltIn: Bool = false, isSmart: Bool = false) {
        self.id = id; self.name = name; self.kind = kind; self.settings = settings
        self.isBuiltIn = isBuiltIn; self.isSmart = isSmart
    }

    public static var builtIns: [Profile] {
        func s(_ m: ColorMode, _ dpi: Int, contrast: Int = 0, sharp: Int = 50) -> ScanSettings {
            var x = ScanSettings(); x.mode = m; x.dpi = dpi; x.contrast = contrast; x.sharpness = sharp; return x
        }
        return [
            Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Smart", kind: .document, settings: s(.color, 300), isBuiltIn: true, isSmart: true),
            Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Receipt", kind: .receipt, settings: s(.gray, 200, contrast: 20, sharp: 60), isBuiltIn: true),
            Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Document", kind: .document, settings: s(.color, 300), isBuiltIn: true),
            Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, name: "Photo", kind: .photo, settings: s(.color, 600, sharp: 40), isBuiltIn: true),
            Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!, name: "ID card", kind: .idCard, settings: s(.color, 600), isBuiltIn: true),
        ]
    }
}

/// Built-in plus user profiles, persisted as JSON.
public final class ProfileStore {
    public private(set) var profiles: [Profile]
    private let url: URL?

    public init(url: URL? = nil) {
        self.url = url
        var user: [Profile] = []
        if let url, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([Profile].self, from: data) {
            user = decoded
        }
        profiles = Profile.builtIns + user
    }

    public func add(name: String, kind: PageKind, settings: ScanSettings) -> Profile {
        let p = Profile(name: name, kind: kind, settings: settings)
        profiles.append(p); save(); return p
    }

    public func remove(id: UUID) {
        profiles.removeAll { $0.id == id && !$0.isBuiltIn }; save()
    }

    private func save() {
        guard let url else { return }
        let user = profiles.filter { !$0.isBuiltIn }
        if let data = try? JSONEncoder().encode(user) { try? data.write(to: url, options: .atomic) }
    }
}

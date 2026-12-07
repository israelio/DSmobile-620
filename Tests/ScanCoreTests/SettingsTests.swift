import XCTest
@testable import ScanCore

final class SettingsTests: XCTestCase {
    func testClampLimitsRanges() {
        var s = ScanSettings()
        s.brightness = 500; s.contrast = -500; s.sharpness = 900; s.dpi = 5000; s.timeoutSeconds = 1; s.rotation = 45
        s.clamp()
        XCTAssertEqual(s.brightness, 100); XCTAssertEqual(s.contrast, -100); XCTAssertEqual(s.sharpness, 100)
        XCTAssertEqual(s.dpi, 600); XCTAssertEqual(s.timeoutSeconds, 5); XCTAssertEqual(s.rotation, 0)
    }

    func testDecodesOldSettingsWithoutNewKeys() throws {
        let json = #"{"mode":"gray","dpi":200}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(ScanSettings.self, from: json)
        XCTAssertEqual(s.mode, .gray); XCTAssertEqual(s.dpi, 200); XCTAssertEqual(s.dropout, .none); XCTAssertFalse(s.bothSides)
    }

    func testAutomaticSizeForcesPortraitAndZeroOffsets() {
        var s = ScanSettings(); s.pageSize = .automatic; s.landscape = true; s.xOffset = 1; s.yOffset = 2
        s.clamp()
        XCTAssertFalse(s.landscape); XCTAssertEqual(s.xOffset, 0); XCTAssertEqual(s.yOffset, 0)
    }

    func testLandscapeSwapsEffectiveSize() {
        var s = ScanSettings(); s.pageSize = PageSize.all.first { $0.id == "a4" }!; s.landscape = true
        XCTAssertEqual(s.effectiveSize.width, 11.69); XCTAssertEqual(s.effectiveSize.length, 8.27)
    }

    func testBuiltInProfiles() {
        let names = Profile.builtIns.map(\.name)
        XCTAssertEqual(names, ["Document", "Receipt", "Photo", "ID card"])
        XCTAssertEqual(Profile.builtIns[1].settings.mode, .gray)
        XCTAssertEqual(Profile.builtIns[3].settings.dpi, 600)
    }

    func testProfileStorePersistsUserProfilesOnly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("profiles-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ProfileStore(url: url)
        var s = ScanSettings(); s.dpi = 150
        let p = store.add(name: "Mine", kind: .document, settings: s)
        let reloaded = ProfileStore(url: url)
        XCTAssertEqual(reloaded.profiles.count, 5)
        XCTAssertEqual(reloaded.profiles.last?.name, "Mine")
        XCTAssertEqual(reloaded.profiles.last?.settings.dpi, 150)
        reloaded.remove(id: p.id)
        XCTAssertEqual(ProfileStore(url: url).profiles.count, 4)
    }

    func testBuiltInProfileCannotBeRemoved() {
        let store = ProfileStore()
        store.remove(id: store.profiles[0].id)
        XCTAssertEqual(store.profiles.count, 4)
    }
}

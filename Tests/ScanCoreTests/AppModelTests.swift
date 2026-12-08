import XCTest
@testable import ScanCore

@MainActor
final class AppModelTests: XCTestCase {
    var tmp: URL!
    override func setUp() { tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    func model(_ engine: FakeEngine) -> AppModel {
        AppModel(engine: engine, profiles: ProfileStore(url: tmp.appendingPathComponent("p.json")),
                 autosave: BatchStore(dir: tmp.appendingPathComponent("auto")))
    }

    func testScanAppendsPage() async {
        let m = model(FakeEngine(pages: [TestImages.text("A")]))
        m.settings.autoCrop = false
        await m.scan()
        XCTAssertEqual(m.batch.pages.count, 1); XCTAssertEqual(m.status, .idle)
    }

    func testErrorKeepsBatchAndIsRetryable() async {
        let e = FakeEngine(pages: [TestImages.text("A"), TestImages.text("B")])
        let m = model(e); m.settings.autoCrop = false
        await m.scan()
        e.failNext(.paperJam)
        await m.scan()
        XCTAssertEqual(m.batch.pages.count, 1); XCTAssertEqual(m.lastError, .paperJam)
        await m.scan()
        XCTAssertEqual(m.batch.pages.count, 2); XCTAssertNil(m.error)
    }

    func testSkipBlank() async {
        let m = model(FakeEngine(pages: [TestImages.solid(100, 100), TestImages.text("A")]))
        m.settings.autoCrop = false; m.settings.skipBlank = true
        await m.scan(); await m.scan()
        XCTAssertEqual(m.batch.pages.count, 1)
    }

    func testIDCardIsNeverSkippedAsBlank() async {
        let m = model(FakeEngine(pages: [TestImages.solid(300, 200)]))
        m.select(profile: Profile.builtIns.first { $0.kind == .idCard }!.id)
        m.settings.autoCrop = false; m.settings.skipBlank = true
        await m.scan()
        XCTAssertEqual(m.status, .needsBack)
    }

    func testIDCardMergesFrontAndBack() async {
        let m = model(FakeEngine(pages: [TestImages.solid(300, 200), TestImages.solid(300, 200)]))
        m.select(profile: Profile.builtIns.first { $0.kind == .idCard }!.id)
        m.settings.autoCrop = false; m.settings.skipBlank = false
        await m.scan()
        XCTAssertEqual(m.status, .needsBack); XCTAssertEqual(m.batch.pages.count, 0)
        await m.scan()
        XCTAssertEqual(m.status, .idle); XCTAssertEqual(m.batch.pages.count, 1)
        XCTAssertEqual(m.batch.pages[0].raw.height, 200 + 200 + 120)
    }

    func testIDCardRealSizeLandsOnA4AtTrueSize() async {
        let m = model(FakeEngine(pages: [TestImages.solid(300, 200), TestImages.solid(300, 200)]))
        m.select(profile: Profile.builtIns.first { $0.kind == .idCard }!.id)
        m.settings.autoCrop = false; m.settings.skipBlank = false; m.settings.idRealSize = true; m.settings.dpi = 100
        await m.scan(); await m.scan()
        let raw = m.batch.pages[0].raw
        XCTAssertEqual(raw.width, 827); XCTAssertEqual(raw.height, 1169)   // A4 at 100 dpi
    }

    func testIDCardRealSizeLetter() async {
        let m = model(FakeEngine(pages: [TestImages.solid(300, 200), TestImages.solid(300, 200)]))
        m.select(profile: Profile.builtIns.first { $0.kind == .idCard }!.id)
        m.settings.autoCrop = false; m.settings.skipBlank = false; m.settings.idRealSize = true
        m.settings.idPaper = .letter; m.settings.dpi = 100
        await m.scan(); await m.scan()
        XCTAssertEqual(m.batch.pages[0].raw.width, 850); XCTAssertEqual(m.batch.pages[0].raw.height, 1100)
    }

    func testIDCardFrontOnlySetting() async {
        let m = model(FakeEngine(pages: [TestImages.solid(300, 200)]))
        m.select(profile: Profile.builtIns.first { $0.kind == .idCard }!.id)
        m.settings.autoCrop = false; m.settings.skipBlank = false; m.settings.idBothSides = false
        await m.scan()
        XCTAssertEqual(m.status, .idle); XCTAssertEqual(m.batch.pages.count, 1); XCTAssertEqual(m.batch.pages[0].raw.height, 200)
    }

    func testIDCardSkipBackKeepsFront() async {
        let m = model(FakeEngine(pages: [TestImages.solid(300, 200)]))
        m.select(profile: Profile.builtIns.first { $0.kind == .idCard }!.id)
        m.settings.autoCrop = false; m.settings.skipBlank = false
        await m.scan()
        XCTAssertEqual(m.status, .needsBack)
        m.finishIDFrontOnly()
        XCTAssertEqual(m.status, .idle); XCTAssertEqual(m.batch.pages.count, 1)
    }

    func testRescanReplacesPage() async {
        let m = model(FakeEngine(pages: [TestImages.solid(10, 10), TestImages.solid(77, 10)]))
        m.settings.autoCrop = false; m.settings.skipBlank = false
        await m.scan()
        m.rescanTarget = m.batch.pages[0].id
        await m.scan()
        XCTAssertEqual(m.batch.pages.count, 1); XCTAssertEqual(m.batch.pages[0].raw.width, 77)
    }

    func testFinishWritesAndClears() async throws {
        let m = model(FakeEngine(pages: [TestImages.text("A"), TestImages.text("B")]))
        m.settings.autoCrop = false
        await m.scan(); await m.scan()
        let urls = await m.finish(name: "doc", folder: tmp.appendingPathComponent("out"), options: ExportOptions())
        XCTAssertEqual(urls.count, 1); XCTAssertTrue(m.batch.pages.isEmpty)
    }

    func testFinishFailureKeepsBatch() async throws {
        let m = model(FakeEngine(pages: [TestImages.text("A")]))
        m.settings.autoCrop = false
        await m.scan()
        try Data().write(to: tmp.appendingPathComponent("blocker"))     // a file where the folder should go
        let urls = await m.finish(name: "doc", folder: tmp.appendingPathComponent("blocker/sub"), options: ExportOptions())
        XCTAssertTrue(urls.isEmpty); XCTAssertEqual(m.batch.pages.count, 1); XCTAssertNotNil(m.error)
    }

    func testAutosaveAndRestore() async {
        let m = model(FakeEngine(pages: [TestImages.text("A")]))
        m.settings.autoCrop = false
        await m.scan()
        let m2 = model(FakeEngine())
        XCTAssertEqual(m2.restorable, 1)
        m2.restore()
        XCTAssertEqual(m2.batch.pages.count, 1); XCTAssertEqual(m2.restorable, 0)
    }

    func testProfileSelectAppliesSettings() {
        let m = model(FakeEngine())
        m.select(profile: Profile.builtIns.first { $0.kind == .receipt }!.id)
        XCTAssertEqual(m.settings.dpi, 200); XCTAssertEqual(m.settings.mode, .gray)
        m.saveProfile(named: "Mine")
        XCTAssertEqual(m.profile.name, "Mine")
        m.deleteCurrentProfile()
        XCTAssertEqual(m.profile.kind, Profile.builtIns[0].kind)
    }

    func testToneEditsApplyToPreviewPageOnly() async {
        let m = model(FakeEngine(pages: [TestImages.solid(10, 10), TestImages.solid(10, 10)]))
        m.settings.skipBlank = false                      // the pages are plain white on purpose
        await m.scan(); await m.scan()
        m.settings.mode = .gray; m.settings.brightness = 20; m.settings.dpi = 600
        m.applyToneToPreview()
        XCTAssertEqual(m.batch.pages[1].settings.mode, .gray)
        XCTAssertEqual(m.batch.pages[1].settings.brightness, 20)
        XCTAssertEqual(m.batch.pages[1].settings.dpi, 300)       // scan-time settings untouched
        XCTAssertEqual(m.batch.pages[0].settings.mode, .color)
    }

    func testScanSettingRotationAppliesAtRender() {
        var s = ScanSettings(); s.rotation = 90
        let p = Page(raw: TestImages.solid(40, 20), kind: .document, rotation: 90, settings: s)
        let r = ImagePipeline.render(p)                 // 90 (scan setting) + 90 (user) = 180: size unchanged
        XCTAssertEqual(r.width, 40)
        s.rotation = 270
        XCTAssertEqual(ImagePipeline.render(Page(raw: TestImages.solid(40, 20), kind: .document, settings: s)).width, 20)
    }

    func testUpdateTemplateKeepsEditsAndBuiltInsAreReadOnly() {
        let m = model(FakeEngine())
        m.settings.dpi = 150
        XCTAssertTrue(m.settingsModified)
        m.updateCurrentProfile()                       // built-in: ignored
        XCTAssertEqual(m.profile.settings.dpi, 300)
        m.saveProfile(named: "Mine", kind: .photo)
        XCTAssertEqual(m.profile.kind, .photo)
        XCTAssertFalse(m.settingsModified)
        m.settings.dpi = 450
        XCTAssertTrue(m.settingsModified)
        m.updateCurrentProfile()
        XCTAssertFalse(m.settingsModified)
        m.select(profile: Profile.builtIns[0].id)
        m.select(profile: m.allProfiles.last!.id)
        XCTAssertEqual(m.settings.dpi, 450)
    }

    // MARK: status polling

    final class StatusEngine: ScanEngine, @unchecked Sendable {
        let fake = FakeEngine(pages: [TestImages.text("A")])
        var next: DeviceStatus? = DeviceStatus(online: true, paperLoaded: false)
        func scan(_ s: ScanSettings) async throws -> [CGImage] { try await fake.scan(s) }
        func deviceInfo() async throws -> DeviceInfo { try await fake.deviceInfo() }
        func calibrate() async throws {}
        func status() async -> DeviceStatus? { next }
    }

    func testStatusUpdatesLEDState() async {
        let e = StatusEngine()
        let m = AppModel(engine: e, profiles: ProfileStore(url: tmp.appendingPathComponent("p.json")), autosave: BatchStore(dir: tmp.appendingPathComponent("auto")))
        await m.refreshStatus()
        XCTAssertTrue(m.deviceOnline); XCTAssertFalse(m.paperLoaded)
        e.next = DeviceStatus(online: false, paperLoaded: false); await m.refreshStatus()
        XCTAssertFalse(m.deviceOnline)
        e.next = DeviceStatus(online: true, paperLoaded: true); await m.refreshStatus()
        XCTAssertTrue(m.paperLoaded); XCTAssertEqual(m.batch.pages.count, 0)   // autoScan off: no scan
    }

    func testAutoScanTriggersOnceWhenPaperAppears() async {
        let e = StatusEngine()
        let m = AppModel(engine: e, profiles: ProfileStore(url: tmp.appendingPathComponent("p.json")), autosave: BatchStore(dir: tmp.appendingPathComponent("auto")))
        m.settings.autoCrop = false; m.autoScan = true
        await m.refreshStatus()
        e.next = DeviceStatus(online: true, paperLoaded: true)
        await m.refreshStatus()
        XCTAssertEqual(m.batch.pages.count, 1); XCTAssertEqual(e.fake.scanCount, 1)
        await m.refreshStatus()                         // paper still flagged: must not rescan
        XCTAssertEqual(e.fake.scanCount, 1)
    }

    func testEnginesWithoutStatusLeaveDefaults() async {
        let m = model(FakeEngine())
        await m.refreshStatus()
        XCTAssertTrue(m.deviceOnline); XCTAssertFalse(m.paperLoaded)
    }
}

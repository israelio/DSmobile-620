import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ScanCore

/// Drives TwainEngine against a python script that speaks the helper protocol.
/// Behaviour per command comes from scenario.json next to the script.
final class TwainEngineTests: XCTestCase {
    var dir: URL!
    var script: URL!
    var fixture: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("twain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        script = dir.appendingPathComponent("fake-helper")
        try Self.fakeHelper.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        fixture = dir.appendingPathComponent("fixture.tiff")
        let img = TestImages.solid(40, 20, rgb: (1, 0, 0))
        let dest = CGImageDestinationCreateWithURL(fixture as CFURL, UTType.tiff.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func scenario(_ d: [String: Any]) throws {
        var d = d; d["fixture"] = fixture.path; d["log"] = dir.appendingPathComponent("log").path
        try JSONSerialization.data(withJSONObject: d).write(to: dir.appendingPathComponent("scenario.json"))
    }
    func engine(grace: TimeInterval = 5) -> TwainEngine {
        TwainEngine(helper: script, useRosetta: false, requestTimeout: 3, scanGrace: grace)
    }
    func tempLeftovers(_ e: TwainEngine) -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: e.tempRoot.path).count) ?? 0
    }

    func testScanSuccessLoadsAllPagesAndCleansUp() async throws {
        try scenario(["scan": "ok", "pages": 2])
        let e = engine(); defer { e.shutdown() }
        var s = ScanSettings(); s.mode = .gray; s.dpi = 300; s.brightness = 50; s.contrast = -100
        s.pageSize = PageSize.all.first { $0.id == "a4" }!
        let imgs = try await e.scan(s)
        XCTAssertEqual(imgs.count, 2)
        XCTAssertEqual(imgs[0].width, 40)
        XCTAssertEqual(tempLeftovers(e), 0)
        let req = try lastScanRequest()
        XCTAssertEqual(req["pixelType"] as? Int, 2, "scan colour and neutral; tone is applied by the app")
        XCTAssertEqual(req["dpi"] as? Int, 300)
        XCTAssertEqual(req["brightness"] as? Int, 0)
        XCTAssertEqual(req["contrast"] as? Int, 0)
        XCTAssertEqual(req["pageSize"] as? String, "a4")
        XCTAssertEqual(req["timeoutSec"] as? Int, 30)
    }

    func testScanParamsMapSizesAndFrames() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        func params(_ id: String, landscape: Bool = false) -> [String: Any] {
            var s = ScanSettings(); s.pageSize = PageSize.all.first { $0.id == id }!; s.landscape = landscape
            return TwainEngine.scanParams(s, outDir: dir)
        }
        XCTAssertEqual(params("b5")["pageSize"] as? String, "b5")
        XCTAssertEqual(params("card")["pageSize"] as? String, "card")
        XCTAssertNil(params("auto")["pageSize"]); XCTAssertNil(params("auto")["frame"])
        XCTAssertEqual(params("custom")["frame"] as? [Double], [0, 0, 8.5, 11])
        XCTAssertEqual(params("p46", landscape: true)["frame"] as? [Double], [0, 0, 6, 4])
        var s = ScanSettings(); s.dpi = 1200
        XCTAssertEqual(TwainEngine.scanParams(s, outDir: dir)["dpi"] as? Int, 600)
    }

    func testRotationAndMirrorAreLeftForRenderTime() async throws {
        try scenario(["scan": "ok", "pages": 1])
        let e = engine(); defer { e.shutdown() }
        var s = ScanSettings(); s.rotation = 90
        let imgs = try await e.scan(s)
        XCTAssertEqual(imgs[0].width, 40); XCTAssertEqual(imgs[0].height, 20)     // raw stays unrotated
        let r = ImagePipeline.render(Page(raw: imgs[0], kind: .document, settings: s))
        XCTAssertEqual(r.width, 20); XCTAssertEqual(r.height, 40)
    }

    func testNoPaperMapsAndIsRetryable() async throws {
        try scenario(["scan": "nopaper"])
        let e = engine(); defer { e.shutdown() }
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch {
            XCTAssertEqual(error as? ScanError, .noPaper); XCTAssertTrue((error as! ScanError).isRetryable)
        }
    }

    func testJamAndUnknownErrorsMap() async throws {
        let e = engine(); defer { e.shutdown() }
        try scenario(["scan": "jam"])
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .paperJam) }
        try scenario(["scan": "weird"])
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .scannerFailure("boom")) }
    }

    func testHangingHelperTimesOutAndRecovers() async throws {
        try scenario(["scan": "hang"])
        let e = engine(grace: 0.5); defer { e.shutdown() }
        var s = ScanSettings(); s.timeoutSeconds = 5
        // Deadline is timeoutSeconds + grace, so shrink it through the test hook.
        e.testOverrideScanTimeout = 0.6
        let start = Date()
        do { _ = try await e.scan(s); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .timeout) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        try scenario(["scan": "ok", "pages": 1])
        e.testOverrideScanTimeout = nil
        let imgs = try await e.scan(s)
        XCTAssertEqual(imgs.count, 1)
    }

    func testCrashThenRestart() async throws {
        try scenario(["scan": "crashOnce", "pages": 1])
        let e = engine(); defer { e.shutdown() }
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .helperCrashed) }
        let imgs = try await e.scan(ScanSettings())
        XCTAssertEqual(imgs.count, 1)
    }

    func testInfoStatusAndCalibrate() async throws {
        try scenario(["paper": true])
        let e = engine(); defer { e.shutdown() }
        let info = try await e.deviceInfo()
        XCTAssertEqual(info.model, "Fake DS-620"); XCTAssertEqual(info.version, "1.5")
        let st = await e.status()
        XCTAssertEqual(st, DeviceStatus(online: true, paperLoaded: true))
        do { try await e.calibrate(); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .scannerFailure("no calibrate")) }
    }

    func testStatusSurvivesHelperCrashByRestarting() async throws {
        try scenario(["paper": false, "statusCrashOnce": true])
        let e = engine(); defer { e.shutdown() }
        let st = await e.status()
        XCTAssertEqual(st, DeviceStatus(online: true, paperLoaded: false))
    }

    func testMissingHelperReportsOffline() async throws {
        let e = TwainEngine(helper: dir.appendingPathComponent("nope"), useRosetta: false, requestTimeout: 1)
        let st = await e.status()
        XCTAssertEqual(st, DeviceStatus(online: false, paperLoaded: false))
        do { _ = try await e.scan(ScanSettings()); XCTFail() } catch { XCTAssertEqual(error as? ScanError, .helperCrashed) }
    }

    func lastScanRequest() throws -> [String: Any] {
        let text = try String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8)
        let line = text.split(separator: "\n").last { $0.contains("\"scan\"") }!
        return try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
    }

    static let fakeHelper = #"""
    #!/usr/bin/python3
    import sys, json, os, shutil, time
    here = os.path.dirname(os.path.abspath(__file__))
    def scen():
        return json.load(open(os.path.join(here, "scenario.json")))
    def reply(d):
        sys.stdout.write(json.dumps(d) + "\n"); sys.stdout.flush()
    def err(i, code, msg):
        reply({"id": i, "ok": False, "error": {"code": code, "message": msg}})
    for line in sys.stdin:
        q = json.loads(line); s = scen(); i = q["id"]; c = q["cmd"]
        if "log" in s:
            open(s["log"], "a").write(json.dumps(q) + "\n")
        if c == "info":
            reply({"id": i, "ok": True, "model": "Fake DS-620", "version": "1.5", "serial": "S1", "protocol": "1.9"})
        elif c == "status":
            if s.get("statusCrashOnce"):
                marker = os.path.join(here, "crashed")
                if not os.path.exists(marker):
                    open(marker, "w").write("x"); os._exit(1)
            reply({"id": i, "ok": True, "online": True, "feederLoaded": s.get("paper", False)})
        elif c == "calibrate":
            err(i, "unsupported", "no calibrate")
        elif c == "scan":
            m = s.get("scan")
            if m == "nopaper": err(i, "noPaper", "none")
            elif m == "jam": err(i, "paperJam", "jam")
            elif m == "hang": time.sleep(60)
            elif m == "crashOnce":
                marker = os.path.join(here, "crashed")
                if not os.path.exists(marker):
                    open(marker, "w").write("x"); os._exit(1)
                reply({"id": i, "ok": True, "files": [shutil.copy(s["fixture"], os.path.join(q["outDir"], "a.tiff"))]})
            elif m == "ok":
                os.makedirs(q["outDir"], exist_ok=True)
                files = [shutil.copy(s["fixture"], os.path.join(q["outDir"], "p%d.tiff" % n)) for n in range(s.get("pages", 1))]
                reply({"id": i, "ok": True, "files": files})
            else: err(i, "failed", "boom")
        else:
            err(i, "badRequest", "?")
    """#
}

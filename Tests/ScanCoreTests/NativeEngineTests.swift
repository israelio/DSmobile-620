import XCTest
@testable import ScanCore

final class NativeEngineTests: XCTestCase {
    func testLoadPPM() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString).ppm")
        defer { try? FileManager.default.removeItem(at: url) }
        var d = Data("P6\n2 1\n255\n".utf8)
        d.append(contentsOf: [255, 0, 0, 0, 0, 255])
        try d.write(to: url)
        let img = try XCTUnwrap(NativeEngine.loadPPM(url))
        XCTAssertEqual(img.width, 2); XCTAssertEqual(img.height, 1)
    }

    func testLoadPPMRejectsTruncated() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString).ppm")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("P6\n2 2\n255\n".utf8 + [1, 2, 3]).write(to: url)
        XCTAssertNil(NativeEngine.loadPPM(url))
    }

    func testPreviewHandlerLoadsImageAndIgnoresOtherEvents() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString).ppm")
        defer { try? FileManager.default.removeItem(at: url) }
        try (Data("P6\n1 1\n255\n".utf8) + Data([1, 2, 3])).write(to: url)
        let got = Locked<[CGImage]>([])
        let handler = NativeEngine.previewHandler { img in got.mutate { $0.append(img) } }
        handler(["event": "other", "path": url.path])
        handler(["event": "preview", "path": "/nonexistent.ppm"])
        XCTAssertTrue(got.value.isEmpty)
        handler(["event": "preview", "path": url.path])
        XCTAssertEqual(got.value.count, 1)
    }

    func testHelperClientDeliversEventsBeforeReply() async throws {
        let script = #"read l; echo '{"id":1,"event":"preview","path":"/a"}'; echo '{"id":1,"event":"preview","path":"/b"}'; echo '{"id":1,"ok":true}'"#
        let client = HelperClient(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script])
        let paths = Locked<[String]>([])
        let reply = try await client.request("scan", timeout: 5, retryOnCrash: false) { e in
            paths.mutate { $0.append(e["path"] as? String ?? "") }
        }
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(paths.value, ["/a", "/b"])
        await client.shutdown()
    }
}

private final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    func mutate(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

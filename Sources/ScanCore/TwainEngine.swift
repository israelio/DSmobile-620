import CoreGraphics
import Foundation
import ImageIO

/// ScanEngine backed by the x86_64 `ds620-twain-helper` process (JSON lines over stdin/stdout).
public final class TwainEngine: ScanEngine, @unchecked Sendable {
    private let client: HelperClient
    private let requestTimeout: TimeInterval
    private let scanGrace: TimeInterval
    let tempRoot: URL
    /// Test hook: replaces the computed scan deadline.
    var testOverrideScanTimeout: TimeInterval?

    /// - Parameters:
    ///   - useRosetta: run the helper through `/usr/bin/arch -x86_64` (the real helper is Intel-only).
    ///   - requestTimeout: deadline for info/status/calibrate.
    ///   - scanGrace: added to the scan's own timeout to bound the whole request.
    public init(helper: URL, useRosetta: Bool = true, requestTimeout: TimeInterval = 30, scanGrace: TimeInterval = 300) {
        signal(SIGPIPE, SIG_IGN)       // a dead helper must surface as a write error, not kill the app
        if useRosetta { client = HelperClient(executable: URL(fileURLWithPath: "/usr/bin/arch"), arguments: ["-x86_64", helper.path]) }
        else { client = HelperClient(executable: helper, arguments: []) }
        self.requestTimeout = requestTimeout; self.scanGrace = scanGrace
        // Short on purpose: the driver cuts off long output paths (it failed silently at ~67 chars).
        tempRoot = URL(fileURLWithPath: "/tmp/ds620-scan-\(getpid())")
    }

    public func shutdown() { Task { await client.shutdown() } }

    /// True when this machine can run x86_64 binaries (Apple Silicon needs Rosetta installed).
    public static func rosettaAvailable() -> Bool {
        #if arch(x86_64)
        return true
        #else
        return FileManager.default.fileExists(atPath: "/Library/Apple/usr/share/rosetta/rosetta")
        #endif
    }

    // MARK: ScanEngine

    public func scan(_ s: ScanSettings) async throws -> [CGImage] {
        let dir = tempRoot.appendingPathComponent(String(UUID().uuidString.prefix(8)))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let params = Self.scanParams(s, outDir: dir)
        let timeout = testOverrideScanTimeout ?? (Double(s.timeoutSeconds) + scanGrace)
        let reply = try await send("scan", params, timeout: timeout, retry: false)
        let files = (reply["files"] as? [String]) ?? []
        if files.isEmpty { throw ScanError.noPaper }
        return try files.map { path in
            guard let img = Self.load(URL(fileURLWithPath: path)) else { throw ScanError.scannerFailure("Could not read the scanned image.") }
            return Self.orient(img, rotation: s.rotation, mirror: s.mirror)
        }
    }

    public func deviceInfo() async throws -> DeviceInfo {
        let r = try await send("info", [:], timeout: requestTimeout, retry: true)
        func s(_ k: String, _ d: String = "n/a") -> String { (r[k] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? d }
        return DeviceInfo(model: s("model", "Brother DS-620"), serial: s("serial"), version: s("version"),
                          ioDriverVersion: "TWAIN " + s("protocol", "?"), firmwareVersion: s("versionInfo"), language: "English")
    }

    public func calibrate() async throws { _ = try await send("calibrate", [:], timeout: requestTimeout, retry: false) }

    public func status() async -> DeviceStatus? {
        guard let r = try? await send("status", [:], timeout: requestTimeout, retry: true) else {
            return DeviceStatus(online: false, paperLoaded: false)
        }
        return DeviceStatus(online: r["online"] as? Bool ?? false, paperLoaded: r["feederLoaded"] as? Bool ?? false)
    }

    // MARK: protocol mapping

    static func scanParams(_ s: ScanSettings, outDir: URL) -> [String: Any] {
        func device(_ v: Int) -> Int { max(-999, min(1000, v * 10)) }       // -100...100 -> device -999...1000
        var p: [String: Any] = [
            "dpi": max(72, min(600, s.dpi)),
            "pixelType": s.mode == .bw ? 0 : s.mode == .gray ? 1 : 2,
            "brightness": device(s.brightness), "contrast": device(s.contrast),
            "outDir": outDir.path, "timeoutSec": s.timeoutSeconds,
        ]
        if ["letter", "legal", "a4", "a5", "a6"].contains(s.pageSize.id) { p["pageSize"] = s.pageSize.id }
        return p
    }

    private func send(_ cmd: String, _ params: [String: Any], timeout: TimeInterval, retry: Bool) async throws -> [String: Any] {
        let reply: [String: Any]
        do { reply = try await client.request(cmd, params: params, timeout: timeout, retryOnCrash: retry) }
        catch HelperFailure.timedOut { throw ScanError.timeout }
        catch { throw ScanError.helperCrashed }
        if reply["ok"] as? Bool == true { return reply }
        let e = reply["error"] as? [String: Any]
        throw Self.map(code: e?["code"] as? String ?? "failed", message: e?["message"] as? String ?? "Scanner error.")
    }

    static func map(code: String, message: String) -> ScanError {
        switch code {
        case "noPaper": .noPaper
        case "paperJam": .paperJam
        case "timeout": .timeout
        case "deviceNotFound", "offline": .deviceNotFound
        default: .scannerFailure(message)
        }
    }

    // MARK: images

    /// Decodes eagerly so the temp file can be deleted afterwards.
    static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func orient(_ img: CGImage, rotation: Int, mirror: Bool) -> CGImage {
        var out = img
        if mirror, let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.translateBy(x: CGFloat(img.width), y: 0); ctx.scaleBy(x: -1, y: 1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            out = ctx.makeImage() ?? img
        }
        return ImagePipeline.rotate(out, degrees: rotation)
    }
}

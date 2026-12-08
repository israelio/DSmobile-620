import CoreGraphics
import Foundation

/// ScanEngine backed by the native `DS620 helper` process, which talks to the DriverKit extension.
/// Same JSON-lines protocol as TwainEngine's helper, but arm64 and with no Rosetta.
public final class NativeEngine: ScanEngine, @unchecked Sendable {
    private let client: HelperClient
    private let requestTimeout: TimeInterval
    private let scanTimeout: TimeInterval
    static let maxNativeDPI = 600
    let tempRoot: URL
    private let helperURL: URL
    private let messageLock = NSLock()
    private var helperMessage: String?

    public init(helper: URL, requestTimeout: TimeInterval = 30, scanTimeout: TimeInterval = 300) {
        signal(SIGPIPE, SIG_IGN)
        helperURL = helper
        client = HelperClient(executable: helper, arguments: ["helper"])
        self.requestTimeout = requestTimeout; self.scanTimeout = scanTimeout
        tempRoot = URL(fileURLWithPath: "/tmp/ds620-scan-\(getpid())")
    }

    public var canInstallDriver: Bool { true }

    /// Runs `DS620 activate`, which submits the system-extension request. macOS may then ask the user to
    /// approve it in System Settings, Privacy & Security.
    public func installDriver() async throws -> String {
        let exe = helperURL
        return try await Task.detached {
            let p = Process(); p.executableURL = exe; p.arguments = ["activate"]
            let out = Pipe(); p.standardOutput = out; p.standardError = out
            try p.run(); p.waitUntilExit()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if p.terminationStatus != 0 { throw ScanError.scannerFailure(text.isEmpty ? "Driver install failed." : text) }
            return text
        }.value
    }

    public func shutdown() { Task { await client.shutdown() } }

    // MARK: ScanEngine

    public func scan(_ s: ScanSettings) async throws -> [CGImage] {
        try await scan(s, onPreview: { _ in })
    }

    public func scan(_ s: ScanSettings, onPreview: @escaping @Sendable (CGImage) -> Void) async throws -> [CGImage] {
        let dir = tempRoot.appendingPathComponent(String(UUID().uuidString.prefix(8)))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Hardware scans 300x300 (up to 300 dpi) or 300 across x 600 down (above); the helper resamples to dpi.
        let dpi = max(ScanSettings.dpiRange.lowerBound, min(Self.maxNativeDPI, s.dpi))
        let reply = try await send("scan", ["dpi": dpi, "outDir": dir.path], timeout: scanTimeout + Double(s.timeoutSeconds), retry: false,
                                onEvent: Self.previewHandler(onPreview))
        let files = (reply["files"] as? [String]) ?? []
        if files.isEmpty { throw ScanError.noPaper }
        return try files.map { path in
            guard let img = Self.loadPPM(URL(fileURLWithPath: path)) else {
                throw ScanError.scannerFailure("Could not read the scanned image.")
            }
            return img
        }
    }

    public func deviceInfo() async throws -> DeviceInfo {
        let r = try await send("info", [:], timeout: requestTimeout, retry: true)
        func s(_ k: String, _ d: String = "n/a") -> String { (r[k] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? d }
        return DeviceInfo(model: s("model", "Brother DS-620"), serial: "n/a", version: s("version"),
                          ioDriverVersion: "DriverKit", firmwareVersion: s("version"), language: "English")
    }

    public func calibrate() async throws { _ = try await send("calibrate", [:], timeout: requestTimeout + 60, retry: false) }

    public func status() async -> DeviceStatus? {
        let r: [String: Any]
        do { r = try await send("status", [:], timeout: requestTimeout, retry: true) }
        catch {
            return DeviceStatus(online: false, paperLoaded: false, detail: lastHelperMessage() ?? error.localizedDescription)
        }
        let online = r["online"] as? Bool ?? false
        return DeviceStatus(online: online, paperLoaded: r["feederLoaded"] as? Bool ?? false,
                            detail: online ? nil : (r["detail"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    // MARK: protocol

    private func setHelperMessage(_ m: String?) { messageLock.lock(); helperMessage = m; messageLock.unlock() }
    private func lastHelperMessage() -> String? { messageLock.lock(); defer { messageLock.unlock() }; return helperMessage }

    private func send(_ cmd: String, _ params: [String: Any], timeout: TimeInterval, retry: Bool,
                      onEvent: (@Sendable ([String: Any]) -> Void)? = nil) async throws -> [String: Any] {
        let reply: [String: Any]
        do { reply = try await client.request(cmd, params: params, timeout: timeout, retryOnCrash: retry, onEvent: onEvent) }
        catch HelperFailure.timedOut { throw ScanError.timeout }
        catch { throw ScanError.helperCrashed }
        if reply["ok"] as? Bool == true { return reply }
        let e = reply["error"] as? [String: Any]
        setHelperMessage(e?["message"] as? String)
        throw TwainEngine.map(code: e?["code"] as? String ?? "failed", message: e?["message"] as? String ?? "Scanner error.")
    }

    // MARK: images

    /// Turns the helper's `{"event":"preview","path":...}` lines into images for `onPreview`.
    static func previewHandler(_ onPreview: @escaping @Sendable (CGImage) -> Void) -> @Sendable ([String: Any]) -> Void {
        { event in
            guard event["event"] as? String == "preview", let path = event["path"] as? String,
                  let img = loadPPM(URL(fileURLWithPath: path)) else { return }
            onPreview(img)
        }
    }

    /// Reads the binary PPM (P6, maxval 255) the helper writes.
    static func loadPPM(_ url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var pos = 0
        func token() -> Int? {
            while pos < data.count, data[pos] == 0x20 || data[pos] == 0x0A { pos += 1 }
            var n = 0, digits = 0
            while pos < data.count, (0x30...0x39).contains(data[pos]) { n = n * 10 + Int(data[pos] - 0x30); pos += 1; digits += 1 }
            return digits > 0 ? n : nil
        }
        guard data.count > 2, data[0] == 0x50, data[1] == 0x36 else { return nil }   // "P6"
        pos = 2
        guard let w = token(), let h = token(), token() == 255, pos < data.count else { return nil }
        pos += 1                                                                   // single whitespace before pixels
        guard w > 0, h > 0, data.count - pos >= w * h * 3 else { return nil }
        let pixels = data.subdata(in: pos..<(pos + w * h * 3))
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

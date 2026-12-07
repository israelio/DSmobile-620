import CoreGraphics
import Foundation

public enum ScanError: Error, Equatable, LocalizedError {
    case deviceNotFound, kextNotApproved, rosettaMissing, noPaper, paperJam, timeout, helperCrashed
    public var errorDescription: String? {
        switch self {
        case .deviceNotFound: "Scanner not found. Connect the DSmobile 620."
        case .kextNotApproved: "Brother driver not approved. Open System Settings, Privacy & Security."
        case .rosettaMissing: "Rosetta is not installed."
        case .noPaper: "No paper in the feeder."
        case .paperJam: "Paper jam. Clear the path and retry."
        case .timeout: "The scanner timed out."
        case .helperCrashed: "The scanner helper stopped. Retry."
        }
    }
    /// Errors the user can retry after fixing the cause.
    public var isRetryable: Bool {
        switch self { case .noPaper, .paperJam, .timeout, .helperCrashed: true; default: false }
    }
}

public struct DeviceInfo: Equatable, Sendable {
    public var model, serial, version, ioDriverVersion, firmwareVersion, language: String
    public init(model: String, serial: String, version: String, ioDriverVersion: String, firmwareVersion: String, language: String) {
        self.model = model; self.serial = serial; self.version = version
        self.ioDriverVersion = ioDriverVersion; self.firmwareVersion = firmwareVersion; self.language = language
    }
}

public protocol ScanEngine: Sendable {
    /// Scan whatever is in the feeder; one image per sheet.
    func scan(_ settings: ScanSettings) async throws -> [CGImage]
    func deviceInfo() async throws -> DeviceInfo
    func calibrate() async throws
}

/// Hardware-free engine: replays fixture images, can be told to fail.
public final class FakeEngine: ScanEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [CGImage]
    private var errors: [ScanError]
    public private(set) var scanCount = 0
    public private(set) var lastSettings: ScanSettings?

    public init(pages: [CGImage] = [], errors: [ScanError] = []) { queue = pages; self.errors = errors }

    public func enqueue(_ page: CGImage) { lock.lock(); queue.append(page); lock.unlock() }
    public func failNext(_ e: ScanError) { lock.lock(); errors.append(e); lock.unlock() }

    private func next(_ settings: ScanSettings) throws -> CGImage {
        lock.lock(); defer { lock.unlock() }
        scanCount += 1; lastSettings = settings
        if !errors.isEmpty { throw errors.removeFirst() }
        guard !queue.isEmpty else { throw ScanError.noPaper }
        return queue.removeFirst()
    }

    public func scan(_ settings: ScanSettings) async throws -> [CGImage] { [try next(settings)] }

    public func deviceInfo() async throws -> DeviceInfo {
        DeviceInfo(model: "DSmobile 620 (fake)", serial: "FAKE0001", version: "1.0", ioDriverVersion: "1.0", firmwareVersion: "1.0", language: "English")
    }
    public func calibrate() async throws {}
}

import Foundation

/// Line-oriented reader fed from a pipe callback and consumed with timeouts.
final class LineChannel: @unchecked Sendable {
    enum Event { case line(String), eof, timeout }
    private let lock = NSLock()
    private var lines: [String] = []
    private var buffer = Data()
    private var closed = false
    private var waiter: (id: Int, cont: CheckedContinuation<Event, Never>)?
    private var token = 0

    func feed(_ data: Data) {
        lock.lock()
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            lines.append(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        deliverLocked()
    }

    func close() { lock.lock(); closed = true; deliverLocked() }

    /// Called with the lock held; releases it.
    private func deliverLocked() {
        var resume: (CheckedContinuation<Event, Never>, Event)?
        if let w = waiter {
            if !lines.isEmpty { resume = (w.cont, .line(lines.removeFirst())); waiter = nil }
            else if closed { resume = (w.cont, .eof); waiter = nil }
        }
        lock.unlock()
        resume?.0.resume(returning: resume!.1)
    }

    func next(timeout: TimeInterval) async -> Event {
        await withCheckedContinuation { (cont: CheckedContinuation<Event, Never>) in
            lock.lock()
            if !lines.isEmpty { let l = lines.removeFirst(); lock.unlock(); cont.resume(returning: .line(l)); return }
            if closed { lock.unlock(); cont.resume(returning: .eof); return }
            token += 1; let t = token; waiter = (t, cont); lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + max(0, timeout)) { [self] in
                lock.lock()
                if let w = waiter, w.id == t { waiter = nil; lock.unlock(); w.cont.resume(returning: .timeout) } else { lock.unlock() }
            }
        }
    }
}

enum HelperFailure: Error { case crashed, timedOut, launch }

/// Owns the helper process and serializes JSON-lines requests to it. Restarts it on demand.
actor HelperClient {
    private let executable: URL
    private let arguments: [String]
    private var process: Process?
    private var input: FileHandle?
    private var channel: LineChannel?
    private var nextID = 0
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(executable: URL, arguments: [String]) { self.executable = executable; self.arguments = arguments }

    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    /// Sends one command and returns the parsed reply. Throws HelperFailure on transport problems.
    /// `retryOnCrash` re-sends once after restarting (only safe for idempotent commands).
    func request(_ cmd: String, params: [String: Any] = [:], timeout: TimeInterval, retryOnCrash: Bool,
                 onEvent: (@Sendable ([String: Any]) -> Void)? = nil) async throws -> [String: Any] {
        await acquire(); defer { release() }
        var attempt = 0
        while true {
            attempt += 1
            do { return try await roundTrip(cmd, params, timeout, onEvent) }
            catch HelperFailure.crashed where retryOnCrash && attempt < 2 { continue }
        }
    }

    private func roundTrip(_ cmd: String, _ params: [String: Any], _ timeout: TimeInterval,
                           _ onEvent: (@Sendable ([String: Any]) -> Void)?) async throws -> [String: Any] {
        try ensureRunning()
        nextID += 1
        let id = nextID
        var msg = params; msg["id"] = id; msg["cmd"] = cmd
        guard let data = try? JSONSerialization.data(withJSONObject: msg) else { throw HelperFailure.launch }
        do { try input?.write(contentsOf: data + Data([0x0A])) } catch { teardown(); throw HelperFailure.crashed }
        let deadline = Date().addingTimeInterval(timeout)
        guard let channel else { throw HelperFailure.crashed }
        while true {
            switch await channel.next(timeout: deadline.timeIntervalSinceNow) {
            case .timeout: teardown(); throw HelperFailure.timedOut
            case .eof: teardown(); throw HelperFailure.crashed
            case .line(let l):
                guard let obj = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { continue }
                if let rid = obj["id"] as? Int, rid != id { continue }     // stale reply from an abandoned request
                if obj["event"] != nil { onEvent?(obj); continue }          // progress, not the reply
                return obj
            }
        }
    }

    private func ensureRunning() throws {
        if let p = process, p.isRunning { return }
        teardown()
        let p = Process()
        p.executableURL = executable; p.arguments = arguments
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
        let ch = LineChannel()
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; ch.close() } else { ch.feed(d) }
        }
        do { try p.run() } catch { outPipe.fileHandleForReading.readabilityHandler = nil; throw HelperFailure.crashed }
        process = p; input = inPipe.fileHandleForWriting; channel = ch
    }

    private func teardown() {
        if let p = process, p.isRunning {
            p.terminate()
            let pid = p.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if p.isRunning { kill(pid, SIGKILL) } }
        }
        try? input?.close()
        process = nil; input = nil; channel = nil
    }

    func shutdown() { teardown() }
}

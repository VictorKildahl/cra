import Darwin
import Foundation

/// Single completion, including asynchronous Chromium replies.
final class MCPReply: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var cancelled = false
    private var onCancelHandler: (() -> Void)?
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func setOnCancel(_ handler: (() -> Void)?) {
        let callNow: (() -> Void)?
        lock.lock()
        if finished {
            onCancelHandler = nil
            callNow = cancelled ? handler : nil
        } else if cancelled {
            onCancelHandler = nil
            callNow = handler
        } else {
            onCancelHandler = handler
            callNow = nil
        }
        lock.unlock()
        callNow?()
    }
    func cancel() {
        lock.lock()
        cancelled = true
        let handler = onCancelHandler
        onCancelHandler = nil
        lock.unlock()
        handler?()
    }
    var isPending: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !finished
    }
    @discardableResult
    func finish(_ value: Data?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        finished = true
        onCancelHandler = nil
        return true
    }
    /// Claims the single reply slot for a request timeout before running any `onCancel` cleanup,
    /// so a handler that tries to complete the reply synchronously cannot beat the timeout error.
    /// `wasCancelled`: the client cancelled it before, and MCP gives a cancelled request no response.
    func finishForTimeout() -> (claimed: Bool, wasCancelled: Bool, onCancel: (() -> Void)?) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return (false, cancelled, nil) }
        finished = true
        let wasCancelled = cancelled
        cancelled = true
        let handler = onCancelHandler
        onCancelHandler = nil
        return (true, wasCancelled, handler)
    }
}

/// Non-blocking event-driven Unix socket channel running on `.main` so CLI calls avoid spawning
/// per-connection OS threads and `.utility` GCD hops. Closes `fd` only after all DispatchSources cancel.
@MainActor
final class MCPClientChannel {
    private let fd: Int32
    private let now: () -> Date
    private var lastActivity: Date
    private let inFlightLimit: Int
    private let onLine: (MCPClientChannel, Data, Any?) -> Void
    private let onCancel: (String) -> Void
    private let onEOF: () -> Void
    private let onDisconnected: () -> Void
    private var readSource: DispatchSourceRead?
    /// At EOF for good, or while the client is behind on reading its replies (MCPWriteBacklog).
    private var readSuspended = false
    private var writeSource: DispatchSourceWrite?
    private var activeSources = 0
    private var lines = MCPLines()
    /// Messages read but not handled yet, in order; they wait here while reading is paused.
    private var pieces: ArraySlice<MCPLines.Piece> = []
    private var readBuffer = [UInt8](repeating: 0, count: 16384)
    private var writeQueue: [Data] = []
    private var writeOffset = 0
    private var backlog = MCPWriteBacklog()
    private(set) var inFlight = 0
    var queuedBytes: Int { backlog.bytes }
    private var eofReached = false
    private var finished = false

    init(fd: Int32,
         inFlightLimit: Int = MCPProtocol.inFlightLimit,
         now: @escaping () -> Date = Date.init,
         onLine: @escaping (MCPClientChannel, Data, Any?) -> Void,
         onCancel: @escaping (String) -> Void = { _ in },
         onEOF: @escaping () -> Void = {},
         onDisconnected: @escaping () -> Void) {
        self.fd = fd
        self.now = now
        lastActivity = now()
        self.inFlightLimit = inFlightLimit
        self.onLine = onLine
        self.onCancel = onCancel
        self.onEOF = onEOF
        self.onDisconnected = onDisconnected
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        activeSources += 1
        source.setEventHandler { [weak self] in self?.handleReadable() }
        source.setCancelHandler {
            MainActor.assumeIsolated { self.sourceDidCancel() }
        }
        readSource = source
        source.resume()
    }

    func completeRequest(_ data: Data?, isPing: Bool = false) {
        if !isPing { lastActivity = now() }
        inFlight = max(0, inFlight - 1)
        if let data { enqueueWrite(data) }
        checkDrain()
    }

    /// When the agent last had an answer, or connected; nil while a request or an answer is on its way.
    var quietSince: Date? {
        !eofReached && inFlight == 0 && writeQueue.isEmpty && pieces.isEmpty ? lastActivity : nil
    }

    /// Asks the bridge to let go rather than cutting off a call still on its way (#459). One that stays connected, an
    /// older bridge or a client without one, counts as quiet from now, so the next time others are asked first.
    func askToRelease() {
        lastActivity = now()
        enqueueWrite(MCPOnDemand.idleNotice)
    }

    private func enqueueWrite(_ line: Data) {
        guard !finished else { return }
        var framed = Data(capacity: line.count + 1)
        framed.append(line)
        framed.append(10)
        writeQueue.append(framed)
        backlog.queued(framed.count)
        flushWrites()
    }

    private func flushWrites() {
        while !writeQueue.isEmpty {
            let chunk = writeQueue[0]
            let written = chunk.withUnsafeBytes { bytes -> Int in
                guard let base = bytes.baseAddress else { return 0 }
                while true {
                    let n = Darwin.write(fd, base.advanced(by: writeOffset), chunk.count - writeOffset)
                    if n < 0 && errno == EINTR { continue }
                    return n
                }
            }
            if written > 0 {
                writeOffset += written
                if writeOffset >= chunk.count {
                    writeQueue.removeFirst()
                    writeOffset = 0
                }
                backlog.wrote(written)
                resumeReadingIfDrained()
                continue
            }
            if written < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                armWriteSource()
                return
            }
            // Write failed (broken pipe / peer closed): stop writing and mark EOF.
            writeQueue.removeAll()
            writeOffset = 0
            backlog.clear()
            disarmWriteSource()
            shutdown(fd, SHUT_RDWR)
            markEOF()
            return
        }
        disarmWriteSource()
        checkDrain()
    }

    private func armWriteSource() {
        guard writeSource == nil else { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: .main)
        activeSources += 1
        source.setEventHandler { [weak self] in self?.flushWrites() }
        source.setCancelHandler {
            MainActor.assumeIsolated { self.sourceDidCancel() }
        }
        writeSource = source
        source.resume()
    }

    private func disarmWriteSource() {
        guard let source = writeSource else { return }
        writeSource = nil
        source.cancel()
    }

    private func handleReadable() {
        while !eofReached {
            // Checked before each message, not only each read: one read can hold hundreds.
            if backlog.shouldPause {
                suspendReading()
                return
            }
            if let piece = pieces.popFirst() {
                // An emptied slice still holds the messages taken from it.
                if pieces.isEmpty { pieces = [] }
                handle(piece)
                continue
            }
            let n = readBuffer.withUnsafeMutableBytes { buf -> Int in
                while true {
                    let r = Darwin.read(fd, buf.baseAddress!, buf.count)
                    if r < 0 && errno == EINTR { continue }
                    return r
                }
            }
            if n > 0 {
                pieces = lines.feed(Data(readBuffer.prefix(n)))[...]
                continue
            }
            if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { break }
            markEOF()
            break
        }
    }

    private func handle(_ piece: MCPLines.Piece) {
        switch piece {
        case .oversize(let head, let tail):
            enqueueWrite(MCPProtocol.oversizeReply(head: head, tail: tail))
        case .line(let line):
            switch MCPProtocol.admitInFlight(line: line, inFlight: inFlight, limit: inFlightLimit) {
            case .cancel(let key):
                onCancel(key)
            case .dropNotification:
                break
            case .rejectOverload(let data):
                enqueueWrite(data)
            case .dispatch(let parsed):
                inFlight += 1
                onLine(self, line, parsed)
            }
        }
    }

    /// Only while bytes are queued, so the write source is armed: it brings reading back, or finds the client gone.
    private func suspendReading() {
        guard let source = readSource, !readSuspended else { return }
        readSuspended = true
        source.suspend()
    }

    private func resumeReadingIfDrained() {
        guard readSuspended, !eofReached, backlog.mayResume, let source = readSource else { return }
        readSuspended = false
        source.resume()
        // The source fires only for bytes still in the socket. On a later turn, because this can run inside the
        // completion of another request.
        if !pieces.isEmpty { DispatchQueue.main.async { [weak self] in self?.handleReadable() } }
    }

    private func markEOF() {
        guard !eofReached else { return }
        eofReached = true
        pieces = []
        suspendReading()
        onEOF()
        checkDrain()
    }

    private func checkDrain() {
        guard !finished, eofReached, inFlight == 0, writeQueue.isEmpty else { return }
        finished = true
        shutdown(fd, SHUT_RDWR)
        disarmWriteSource()
        if let source = readSource {
            readSource = nil
            if readSuspended {
                readSuspended = false
                source.resume()
            }
            source.cancel()
        }
        onDisconnected()
    }

    private func sourceDidCancel() {
        activeSources -= 1
        if activeSources == 0 { close(fd) }
    }
}

@MainActor
final class MCPClientState {
    var requests: [String: MCPReply] = [:]
    static func key(_ id: Any) -> String? {
        MCPProtocol.requestKey(id)
    }
}

/// Coordinates per-request reply tracking, duplicate-ID checks, cancellation, and per-request timeouts
/// for one `MCPClientChannel` without closing the socket on single-request timeout or overload.
@MainActor
final class MCPChannelDispatcher {
    let state = MCPClientState()
    private let isActive: () -> Bool
    private let scheduleTimeout: (TimeInterval, @escaping @MainActor () -> Void) -> (() -> Void)
    private let handle: (Data, Any?, MCPReply, @escaping (Data?) -> Void) -> Void

    init(isActive: @escaping () -> Bool,
         scheduleTimeout: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> (() -> Void) = MCPChannelDispatcher.defaultScheduleTimeout,
         handle: @escaping (Data, Any?, MCPReply, @escaping (Data?) -> Void) -> Void) {
        self.isActive = isActive
        self.scheduleTimeout = scheduleTimeout
        self.handle = handle
    }

    nonisolated static func defaultScheduleTimeout(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> (() -> Void) {
        let work = DispatchWorkItem {
            MainActor.assumeIsolated { action() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        return { work.cancel() }
    }

    func cancel(key: String) {
        state.requests[key]?.cancel()
    }

    func dispatch(channel: MCPClientChannel, line: Data, parsed: Any?) {
        guard isActive() else {
            channel.completeRequest(nil)
            return
        }
        let request = parsed as? [String: Any]
        let isPing = request?["method"] as? String == "ping"
        let rawID = request?["id"]
        let key = rawID.flatMap(MCPProtocol.requestKey)
        if let key, state.requests[key] != nil {
            let reply = try? JSONSerialization.data(
                withJSONObject: MCPProtocol.error(id: rawID!, code: -32600, message: "Request ID is already in flight."),
                options: [.sortedKeys]
            )
            channel.completeRequest(reply)
            return
        }
        let reply = MCPReply()
        if let key { state.requests[key] = reply }
        var completedSync = false
        var cancelTimeout: (() -> Void)?
        let finishReply: (Data?) -> Void = { [weak self, weak channel] data in
            guard reply.finish(data) else { return }
            cancelTimeout?(); cancelTimeout = nil
            if let self, let key, self.state.requests[key] === reply { self.state.requests.removeValue(forKey: key) }
            completedSync = true
            channel?.completeRequest(data, isPing: isPing)
        }
        handle(line, parsed, reply, finishReply)
        if !completedSync && reply.isPending {
            let timeoutSeconds = MCPProtocol.responseTimeout(parsed: parsed)
            cancelTimeout = scheduleTimeout(timeoutSeconds) { [weak self, weak channel] in
                let outcome = reply.finishForTimeout()
                guard outcome.claimed else { return }
                cancelTimeout = nil
                if let self, let key, self.state.requests[key] === reply {
                    self.state.requests.removeValue(forKey: key)
                }
                completedSync = true
                if !outcome.wasCancelled, self?.isActive() == true, let rawID {
                    channel?.completeRequest(MCPProtocol.timeoutReply(parsed: parsed, id: rawID, seconds: timeoutSeconds))
                } else {
                    channel?.completeRequest(nil)
                }
                outcome.onCancel?()
            }
        }
    }
}

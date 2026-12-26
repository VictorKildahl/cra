#if os(macOS)
import Foundation
import Darwin

public struct MCPReplLogEntry: Equatable, Sendable {
    public let level: String
    public let text: String

    public init(level: String, text: String) {
        self.level = level
        self.text = text
    }

    public func toDictionary() -> [String: Any] {
        ["level": level, "text": text]
    }
}

public struct MCPReplSubcallRequest: @unchecked Sendable {
    public let id: Int
    public let tool: String
    public let arguments: [String: Any]

    public init(id: Int, tool: String, arguments: [String: Any]) {
        self.id = id
        self.tool = tool
        self.arguments = arguments
    }
}

public struct MCPReplSubcallResponse: @unchecked Sendable {
    public let ok: Bool
    public let result: Any?
    public let errorCode: String?
    public let errorMessage: String?
    public let errorSetting: String?

    public init(ok: Bool, result: Any? = nil, errorCode: String? = nil, errorMessage: String? = nil, errorSetting: String? = nil) {
        self.ok = ok
        self.result = result
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.errorSetting = errorSetting
    }

    public static func success(_ result: Any? = nil) -> MCPReplSubcallResponse {
        MCPReplSubcallResponse(ok: true, result: result)
    }

    public static func failure(code: String, message: String, setting: String? = nil, result: Any? = nil) -> MCPReplSubcallResponse {
        MCPReplSubcallResponse(ok: false, result: result, errorCode: code, errorMessage: message, errorSetting: setting)
    }
}

public enum MCPReplTerminationReason: Equatable, Sendable {
    case completed
    case scriptError(code: String, message: String)
    case timedOut
    case memoryLimitExceeded(bytes: UInt64)
    case peerDisconnected
    case cancelled(String)
    case protocolError(String)
    case helperExited(status: Int32)
}

public struct MCPReplRunOutcome: @unchecked Sendable {
    public let reason: MCPReplTerminationReason
    public let value: Any?
    public let hasValue: Bool
    public let stateData: Data?
    public let logs: [MCPReplLogEntry]
    public let logsTruncated: Bool
    public let peakFootprintBytes: UInt64

    public init(
        reason: MCPReplTerminationReason,
        value: Any? = nil,
        hasValue: Bool = false,
        stateData: Data? = nil,
        logs: [MCPReplLogEntry] = [],
        logsTruncated: Bool = false,
        peakFootprintBytes: UInt64 = 0
    ) {
        self.reason = reason
        self.value = value
        self.hasValue = hasValue
        self.stateData = stateData
        self.logs = logs
        self.logsTruncated = logsTruncated
        self.peakFootprintBytes = peakFootprintBytes
    }
}

public struct MCPReplStartConfiguration: @unchecked Sendable {
    public let executable: URL
    public let code: String
    public let args: [String: Any]
    public let state: [String: Any]
    public let helpCatalog: [[String: Any]]
    public let timeoutMs: Int
    public let maxFootprintBytes: UInt64
    public let watchdogIntervalMs: Int
    public let maxCalls: Int
    public let maxConcurrentSleeps: Int
    public let maxSleepMs: Int

    public init(
        executable: URL,
        code: String,
        args: [String: Any] = [:],
        state: [String: Any] = [:],
        helpCatalog: [[String: Any]] = [],
        timeoutMs: Int = MCPReplLimits.defaultTimeoutMs,
        maxFootprintBytes: UInt64 = MCPReplLimits.sampledFootprintThresholdBytes,
        watchdogIntervalMs: Int = MCPReplLimits.watchdogIntervalMs,
        maxCalls: Int = MCPReplLimits.maxCallsPerRun,
        maxConcurrentSleeps: Int = MCPReplLimits.maxConcurrentSleepsPerRun,
        maxSleepMs: Int = MCPReplLimits.maxSleepMs
    ) {
        self.executable = executable
        self.code = code
        self.args = args
        self.state = state
        self.helpCatalog = helpCatalog
        self.timeoutMs = timeoutMs
        self.maxFootprintBytes = maxFootprintBytes
        self.watchdogIntervalMs = max(10, watchdogIntervalMs)
        self.maxCalls = maxCalls
        self.maxConcurrentSleeps = maxConcurrentSleeps
        self.maxSleepMs = maxSleepMs
    }
}

public enum MCPReplProcessError: Error, LocalizedError, Sendable {
    case pipeCreationFailed(Int32)
    case pipeConfigFailed(Int32)
    case spawnFailed(Int32)
    case invalidStartPayload

    public var errorDescription: String? {
        switch self {
        case .pipeCreationFailed(let err): return "Failed to create REPL pipes (errno \(err))."
        case .pipeConfigFailed(let err): return "Failed to configure REPL pipes (errno \(err))."
        case .spawnFailed(let err): return "Failed to spawn CraPluginHost REPL helper (errno \(err))."
        case .invalidStartPayload: return "Failed to serialize browser_repl start payload."
        }
    }
}

/// Manages one sandboxed `CraPluginHost --mcp-repl` child process using `posix_spawn`, non-blocking DispatchSource
/// bidirectional pipes, an independent background watchdog (timeout + footprint + peer-liveness), and single-winner
/// `tryBeginCommit()` vs `cancel(reason:)` arbitration.
public final class MCPReplProcess: @unchecked Sendable {
    private enum LifecycleState {
        case running
        case committing
        case finished(MCPReplTerminationReason)
    }

    private let config: MCPReplStartConfiguration
    private let ioQueue = DispatchQueue(label: "cra.mcp.repl.io")
    private let watchdogQueue = DispatchQueue(label: "cra.mcp.repl.watchdog", qos: .utility)

    /// Single owner for `(pid, reaped, pidInvalidated, exitStatus)`.
    private let processLock = NSLock()
    private var pid: pid_t = 0
    private var reaped: Bool = false
    private var pidInvalidated: Bool = false
    private var exitStatus: Int32 = 0
    private var reapedCallbackFired: Bool = false

    /// Shared lock arbitrating `tryBeginCommit()` vs `cancel(reason:)`.
    private let stateLock = NSLock()
    private var lifecycleState: LifecycleState = .running
    private var resultDelivered: Bool = false
    private var peakFootprintBytes: UInt64 = 0

    /// Synchronous, thread-safe check whether the helper run is still active (neither committing nor finished).
    public var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if case .running = lifecycleState, !resultDelivered {
            return true
        }
        return false
    }

    // Owned exclusively on `ioQueue` after start().
    private var liveRetention: MCPReplProcess?
    private var pipesTornDown: Bool = false
    private var stdinWriteFD: Int32 = -1
    private var stdoutReadFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var processSource: DispatchSourceProcess?
    private var writeSourceArmed: Bool = false
    private var readSourceCancelled: Bool = false
    private var writeSourceCancelled: Bool = false
    private var processSourceCancelled: Bool = false
    private var readLineBuffer = Data()
    private var cumulativeReadBytes: Int = 0
    private var writeQueue: [Data] = []
    private var writeOffset: Int = 0
    private var queuedWriteBytes: Int = 0
    private var activeSleeps: [Int: DispatchSourceTimer] = [:]
    private var totalAdmittedCalls: Int = 0
    private var reapPollTimer: DispatchSourceTimer?
    private var reapPollsAfterTeardown: Int = 0

    // Owned on `watchdogQueue`.
    private var watchdogTimer: DispatchSourceTimer?
    private var deadlineUptimeNs: UInt64 = 0

    // Callbacks.
    private let isPeerAlive: () -> Bool
    private let onSubcall: (MCPReplSubcallRequest, @escaping (MCPReplSubcallResponse) -> Void) -> Void
    private let onSleepAdmit: ((Int) -> String?)?
    private let onTerminal: (MCPReplRunOutcome) -> Void
    private let onReaped: (() -> Void)?

    public init(
        configuration: MCPReplStartConfiguration,
        isPeerAlive: @escaping () -> Bool = { true },
        onSubcall: @escaping (MCPReplSubcallRequest, @escaping (MCPReplSubcallResponse) -> Void) -> Void,
        onSleepAdmit: ((Int) -> String?)? = nil,
        onTerminal: @escaping (MCPReplRunOutcome) -> Void,
        onReaped: (() -> Void)? = nil
    ) {
        self.config = configuration
        self.isPeerAlive = isPeerAlive
        self.onSubcall = onSubcall
        self.onSleepAdmit = onSleepAdmit
        self.onTerminal = onTerminal
        self.onReaped = onReaped
    }

    deinit {
        watchdogTimer?.cancel()
        watchdogTimer = nil
        reapPollTimer?.cancel()
        reapPollTimer = nil
        for (_, timer) in activeSleeps {
            timer.cancel()
        }
        activeSleeps.removeAll()
        if !readSourceCancelled, let rSource = readSource {
            readSourceCancelled = true
            rSource.cancel()
        }
        readSource = nil
        if !writeSourceCancelled, let wSource = writeSource {
            writeSourceCancelled = true
            wSource.cancel()
            if !writeSourceArmed {
                wSource.resume()
            }
            writeSourceArmed = false
        }
        writeSource = nil
        if !processSourceCancelled, let pSource = processSource {
            processSourceCancelled = true
            pSource.cancel()
        }
        processSource = nil
    }

    public var processIdentifier: pid_t {
        processLock.lock()
        defer { processLock.unlock() }
        return (reaped || pidInvalidated) ? 0 : pid
    }

    public var isReaped: Bool {
        processLock.lock()
        defer { processLock.unlock() }
        return reaped || pidInvalidated
    }

    public var isFinished: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if case .finished = lifecycleState { return true }
        return false
    }

    /// Spawns `CraPluginHost --mcp-repl --ppid <getpid()>`, starts non-blocking IO and watchdog, and sends start payload.
    public func start() throws {
        let startPayload: [String: Any] = [
            "type": "start",
            "code": config.code,
            "args": config.args,
            "state": config.state,
            "tools": config.helpCatalog,
            "maxCalls": config.maxCalls,
            "maxConcurrentSleeps": config.maxConcurrentSleeps,
            "maxSleepMs": config.maxSleepMs,
            "maxLogEntries": MCPReplLimits.maxLogEntries,
            "maxLogBytes": MCPReplLimits.maxLogBytes,
            "maxStateBytes": MCPReplLimits.maxStateBytes,
            "maxPayloadDepth": MCPReplLimits.maxPayloadDepth,
        ]
        guard JSONSerialization.isValidJSONObject(startPayload),
              let startJSON = try? JSONSerialization.data(withJSONObject: startPayload, options: [.sortedKeys]),
              startJSON.count + 1 <= MCPReplLimits.maxOutboundQueueBytes else {
            throw MCPReplProcessError.invalidStartPayload
        }

        var stdinPipe: [Int32] = [-1, -1]
        var stdoutPipe: [Int32] = [-1, -1]
        guard Darwin.pipe(&stdinPipe) == 0 else {
            throw MCPReplProcessError.pipeCreationFailed(errno)
        }
        guard Darwin.pipe(&stdoutPipe) == 0 else {
            let err = errno
            Darwin.close(stdinPipe[0])
            Darwin.close(stdinPipe[1])
            throw MCPReplProcessError.pipeCreationFailed(err)
        }

        func closeAllPipes() {
            for fd in [stdinPipe[0], stdinPipe[1], stdoutPipe[0], stdoutPipe[1]] where fd >= 0 {
                Darwin.close(fd)
            }
        }

        for fd in [stdinPipe[0], stdinPipe[1], stdoutPipe[0], stdoutPipe[1]] {
            if Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC) == -1 {
                let err = errno
                closeAllPipes()
                throw MCPReplProcessError.pipeConfigFailed(err)
            }
        }

        let parentWriteFD = stdinPipe[1]
        let parentReadFD = stdoutPipe[0]
        for fd in [parentWriteFD, parentReadFD] {
            let currentFlags = Darwin.fcntl(fd, F_GETFL, 0)
            if currentFlags == -1 || Darwin.fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK) == -1 {
                let err = errno
                closeAllPipes()
                throw MCPReplProcessError.pipeConfigFailed(err)
            }
            if Darwin.fcntl(fd, F_SETNOSIGPIPE, 1) == -1 {
                let err = errno
                closeAllPipes()
                throw MCPReplProcessError.pipeConfigFailed(err)
            }
        }

        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            let err = errno
            closeAllPipes()
            throw MCPReplProcessError.spawnFailed(err)
        }
        defer { posix_spawnattr_destroy(&attr) }

        let spawnFlags = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)
        guard posix_spawnattr_setflags(&attr, spawnFlags) == 0 else {
            let err = errno
            closeAllPipes()
            throw MCPReplProcessError.spawnFailed(err)
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            let err = errno
            closeAllPipes()
            throw MCPReplProcessError.spawnFailed(err)
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        if posix_spawn_file_actions_adddup2(&actions, stdinPipe[0], STDIN_FILENO) != 0
            || posix_spawn_file_actions_adddup2(&actions, stdoutPipe[1], STDOUT_FILENO) != 0
            || posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) != 0 {
            let err = errno
            closeAllPipes()
            throw MCPReplProcessError.spawnFailed(err)
        }

        let args = [config.executable.path, "--mcp-repl", "--ppid", "\(getpid())"]
        var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs where ptr != nil { free(ptr) }
        }
        var cEnv: [UnsafeMutablePointer<CChar>?] = [nil]

        var childPID: pid_t = 0
        let spawnResult = posix_spawn(&childPID, config.executable.path, &actions, &attr, &cArgs, &cEnv)
        Darwin.close(stdinPipe[0])
        Darwin.close(stdoutPipe[1])

        guard spawnResult == 0, childPID > 0 else {
            Darwin.close(parentWriteFD)
            Darwin.close(parentReadFD)
            throw MCPReplProcessError.spawnFailed(spawnResult)
        }

        processLock.lock()
        self.pid = childPID
        processLock.unlock()

        let startFrame = startJSON + Data([0x0A])
        let timeoutNs = UInt64(max(1, config.timeoutMs)) * 1_000_000
        self.deadlineUptimeNs = DispatchTime.now().uptimeNanoseconds &+ timeoutNs

        ioQueue.async {
            self.liveRetention = self
            self.setupSourcesOnIOQueue(
                childPID: childPID,
                readFD: parentReadFD,
                writeFD: parentWriteFD,
                initialFrame: startFrame
            )
        }
        startWatchdog()
    }

    /// Sends SIGKILL strictly under `processLock` and only while `!reaped && !pidInvalidated`.
    public func sendKill() {
        processLock.lock()
        let shouldKill = pid > 0 && !reaped && !pidInvalidated
        let target = pid
        if shouldKill {
            _ = Darwin.kill(target, SIGKILL)
        }
        processLock.unlock()
        if shouldKill {
            ioQueue.async { [weak self] in
                self?.scheduleReapPollOnIOQueue()
            }
        }
    }

    /// Samples `ri_phys_footprint` via `proc_pid_rusage(RUSAGE_INFO_V4)` strictly guarded by `!reaped && !pidInvalidated`.
    public func sampleFootprintBytes() -> UInt64? {
        processLock.lock()
        guard pid > 0, !reaped, !pidInvalidated else {
            processLock.unlock()
            return nil
        }
        var info = rusage_info_v4()
        let rc: Int32 = withUnsafeMutableBytes(of: &info) { raw in
            guard let base = raw.baseAddress else { return -1 }
            return proc_pid_rusage(pid, RUSAGE_INFO_V4, base.assumingMemoryBound(to: rusage_info_t?.self))
        }
        processLock.unlock()
        guard rc == 0 else { return nil }
        let bytes = info.ri_phys_footprint
        stateLock.lock()
        if bytes > peakFootprintBytes { peakFootprintBytes = bytes }
        stateLock.unlock()
        return bytes
    }

    /// Single-winner commit arbitration shared with `cancel(reason:)`. Returns `true` at most once and blocks subsequent cancels.
    public func tryBeginCommit() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if case .running = lifecycleState {
            lifecycleState = .committing
            return true
        }
        return false
    }

    /// Completes a commit that won `tryBeginCommit()`, stopping watchdog and cleaning up pipe sources.
    public func finishCommit() {
        stateLock.lock()
        if case .committing = lifecycleState {
            lifecycleState = .finished(.completed)
        }
        stateLock.unlock()
        stopWatchdog()
        ioQueue.async {
            self.teardownPipesOnIOQueue()
            self.checkReapOnIOQueue()
        }
    }

    /// Cancels an active run (if commit has not already won), kills the helper, cleans up pipes, and fires `onTerminal` once.
    public func cancel(reason: MCPReplTerminationReason) {
        cancel(reason: reason, logs: [], logsTruncated: false)
    }

    private func cancel(reason: MCPReplTerminationReason, logs: [MCPReplLogEntry], logsTruncated: Bool) {
        let shouldDeliver: Bool
        let peak: UInt64
        stateLock.lock()
        switch lifecycleState {
        case .running:
            lifecycleState = .finished(reason)
            resultDelivered = true
            shouldDeliver = true
            peak = peakFootprintBytes
        case .committing, .finished:
            shouldDeliver = false
            peak = peakFootprintBytes
        }
        stateLock.unlock()

        guard shouldDeliver else { return }
        stopWatchdog()
        sendKill()
        ioQueue.async {
            self.teardownPipesOnIOQueue()
            self.checkReapOnIOQueue()
        }
        onTerminal(MCPReplRunOutcome(reason: reason, logs: logs, logsTruncated: logsTruncated, peakFootprintBytes: peak))
    }

    public func cancel(message: String) {
        cancel(reason: .cancelled(message))
    }

    // MARK: - Reaping

    private func reapOnceLocked() -> (done: Bool, status: Int32) {
        if reaped || pidInvalidated || pid <= 0 {
            return (true, exitStatus)
        }
        while true {
            var status: Int32 = 0
            let waited = Darwin.waitpid(pid, &status, WNOHANG)
            if waited == pid {
                reaped = true
                exitStatus = status
                return (true, status)
            } else if waited == 0 {
                return (false, 0)
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == ECHILD {
                    pidInvalidated = true
                    return (true, 0)
                }
                return (false, 0)
            }
        }
    }

    @discardableResult
    private func checkReapAndNotify() -> (done: Bool, status: Int32) {
        var fireCallback = false
        processLock.lock()
        let result = reapOnceLocked()
        if result.done && !reapedCallbackFired {
            reapedCallbackFired = true
            fireCallback = true
        }
        processLock.unlock()
        if fireCallback {
            onReaped?()
        }
        return result
    }

    // MARK: - Watchdog

    private func startWatchdog() {
        watchdogQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let running: Bool
            if case .running = self.lifecycleState { running = true } else { running = false }
            self.stateLock.unlock()
            guard running else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.watchdogQueue)
            timer.schedule(
                deadline: .now() + .milliseconds(self.config.watchdogIntervalMs),
                repeating: .milliseconds(self.config.watchdogIntervalMs),
                leeway: .milliseconds(10)
            )
            timer.setEventHandler { [weak self] in
                self?.watchdogTick()
            }
            self.watchdogTimer = timer
            timer.resume()
        }
    }

    private func stopWatchdog() {
        watchdogQueue.async {
            self.watchdogTimer?.cancel()
            self.watchdogTimer = nil
        }
    }

    private func watchdogTick() {
        stateLock.lock()
        let running: Bool
        if case .running = lifecycleState {
            running = true
        } else {
            running = false
        }
        stateLock.unlock()

        guard running else {
            watchdogTimer?.cancel()
            watchdogTimer = nil
            return
        }
        if DispatchTime.now().uptimeNanoseconds >= deadlineUptimeNs {
            cancel(reason: .timedOut)
            return
        }
        if !isPeerAlive() {
            cancel(reason: .peerDisconnected)
            return
        }
        if let bytes = sampleFootprintBytes(), bytes > config.maxFootprintBytes {
            cancel(reason: .memoryLimitExceeded(bytes: bytes))
            return
        }
    }

    // MARK: - IO Queue (Pipes & Process Exit)

    private func setupSourcesOnIOQueue(childPID: pid_t, readFD: Int32, writeFD: Int32, initialFrame: Data) {
        self.stdoutReadFD = readFD
        self.stdinWriteFD = writeFD

        let rSource = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: ioQueue)
        rSource.setEventHandler { [weak self] in
            self?.drainStdoutOnIOQueue()
        }
        rSource.setCancelHandler {
            Darwin.close(readFD)
        }
        self.readSource = rSource

        let wSource = DispatchSource.makeWriteSource(fileDescriptor: writeFD, queue: ioQueue)
        wSource.setEventHandler { [weak self] in
            self?.flushWritesOnIOQueue()
        }
        wSource.setCancelHandler {
            Darwin.close(writeFD)
        }
        self.writeSource = wSource
        self.writeSourceArmed = false

        let pSource = DispatchSource.makeProcessSource(identifier: childPID, eventMask: .exit, queue: ioQueue)
        pSource.setEventHandler { [weak self] in
            self?.handleProcessExitOnIOQueue()
        }
        self.processSource = pSource

        rSource.resume()
        pSource.resume()

        // If cancelled before setup ran, tear down immediately while keeping processSource until reaped.
        stateLock.lock()
        let active: Bool
        if case .running = lifecycleState { active = true } else { active = false }
        stateLock.unlock()
        guard active else {
            teardownPipesOnIOQueue()
            checkReapOnIOQueue()
            return
        }

        enqueueRawFrameOnIOQueue(initialFrame)
        // Check in case child already exited before processSource was resumed.
        ioQueue.async { [weak self] in
            self?.checkEarlyExitOnIOQueue()
        }
    }

    private func checkEarlyExitOnIOQueue() {
        let reap = checkReapAndNotify()
        if reap.done {
            drainStdoutOnIOQueue()
            cancelProcessSourceOnIOQueue()
            finalizeAfterExitIfNeeded(status: reap.status)
            releaseRetentionIfDoneOnIOQueue()
        }
    }

    private func handleProcessExitOnIOQueue() {
        // Drain remaining stdout BEFORE declaring EOF or helper exit so terminal frames are never lost.
        drainStdoutOnIOQueue()
        let reap = checkReapAndNotify()
        if reap.done {
            cancelProcessSourceOnIOQueue()
            finalizeAfterExitIfNeeded(status: reap.status)
            releaseRetentionIfDoneOnIOQueue()
        } else {
            scheduleReapPollOnIOQueue()
        }
    }

    private func checkReapOnIOQueue() {
        let reap = checkReapAndNotify()
        if reap.done {
            cancelProcessSourceOnIOQueue()
            reapPollTimer?.cancel()
            reapPollTimer = nil
            releaseRetentionIfDoneOnIOQueue()
        } else {
            scheduleReapPollOnIOQueue()
        }
    }

    private func scheduleReapPollOnIOQueue() {
        if isReaped || reapPollTimer != nil { return }
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let reap = self.checkReapAndNotify()
            if reap.done {
                self.reapPollsAfterTeardown = 0
                self.cancelProcessSourceOnIOQueue()
                self.reapPollTimer?.cancel()
                self.reapPollTimer = nil
                self.finalizeAfterExitIfNeeded(status: reap.status)
                self.releaseRetentionIfDoneOnIOQueue()
            } else if self.pipesTornDown {
                self.reapPollsAfterTeardown += 1
                // Escalate to SIGKILL if an exiting helper stalls past ~300 ms after pipe teardown.
                if self.reapPollsAfterTeardown == 15 {
                    self.sendKill()
                }
            }
        }
        reapPollTimer = timer
        timer.resume()
    }

    private func cancelProcessSourceOnIOQueue() {
        if !processSourceCancelled, let pSource = processSource {
            processSourceCancelled = true
            pSource.cancel()
            processSource = nil
        }
    }

    private func teardownPipesOnIOQueue() {
        pipesTornDown = true
        for (_, timer) in activeSleeps {
            timer.cancel()
        }
        activeSleeps.removeAll()
        writeQueue.removeAll()
        writeOffset = 0
        queuedWriteBytes = 0
        readLineBuffer.removeAll()

        if !readSourceCancelled, let rSource = readSource {
            readSourceCancelled = true
            rSource.cancel()
            readSource = nil
        }
        if !writeSourceCancelled, let wSource = writeSource {
            writeSourceCancelled = true
            wSource.cancel()
            if !writeSourceArmed {
                // Suspended DispatchSources must be resumed before deallocation.
                wSource.resume()
            }
            writeSourceArmed = false
            writeSource = nil
        }
        releaseRetentionIfDoneOnIOQueue()
    }

    private func releaseRetentionIfDoneOnIOQueue() {
        if pipesTornDown && isReaped {
            liveRetention = nil
        }
    }

    private func finalizeAfterExitIfNeeded(status: Int32) {
        stateLock.lock()
        let alreadyHandled: Bool
        if resultDelivered {
            alreadyHandled = true
        } else if case .running = lifecycleState {
            alreadyHandled = false
        } else {
            alreadyHandled = true
        }
        stateLock.unlock()
        if !alreadyHandled {
            cancel(reason: .helperExited(status: status))
        }
    }

    private func enqueueJSONOnIOQueue(_ object: [String: Any]) {
        guard !writeSourceCancelled,
              JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            cancel(reason: .protocolError("Failed to encode outbound REPL IPC message."))
            return
        }
        enqueueRawFrameOnIOQueue(data + Data([0x0A]))
    }

    private func enqueueRawFrameOnIOQueue(_ frame: Data) {
        guard !writeSourceCancelled else { return }
        if queuedWriteBytes + frame.count > MCPReplLimits.maxOutboundQueueBytes {
            cancel(reason: .protocolError("Outbound REPL IPC queue exceeded \(MCPReplLimits.maxOutboundQueueBytes) bytes."))
            return
        }
        writeQueue.append(frame)
        queuedWriteBytes += frame.count
        flushWritesOnIOQueue()
    }

    private func flushWritesOnIOQueue() {
        guard !writeSourceCancelled, stdinWriteFD >= 0 else { return }
        while !writeQueue.isEmpty {
            let chunk = writeQueue[0]
            let remaining = chunk.count - writeOffset
            if remaining <= 0 {
                writeQueue.removeFirst()
                writeOffset = 0
                continue
            }
            let written: Int = chunk.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return 0 }
                return Darwin.write(stdinWriteFD, base.advanced(by: writeOffset), remaining)
            }
            if written > 0 {
                writeOffset += written
                queuedWriteBytes -= written
                if writeOffset >= chunk.count {
                    writeQueue.removeFirst()
                    writeOffset = 0
                }
            } else if written < 0 {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK {
                    if !writeSourceArmed, let wSource = writeSource {
                        writeSourceArmed = true
                        wSource.resume()
                    }
                    return
                }
                // EPIPE or other fatal pipe write error: stop writing; EOF / exit will report failure if needed.
                if !writeSourceCancelled, let wSource = writeSource {
                    writeSourceCancelled = true
                    wSource.cancel()
                    if !writeSourceArmed { wSource.resume() }
                    writeSourceArmed = false
                    writeSource = nil
                }
                writeQueue.removeAll()
                writeOffset = 0
                queuedWriteBytes = 0
                return
            } else {
                break
            }
        }
        if writeQueue.isEmpty && writeSourceArmed, let wSource = writeSource {
            writeSourceArmed = false
            wSource.suspend()
        }
    }

    private func drainStdoutOnIOQueue() {
        guard !readSourceCancelled, stdoutReadFD >= 0 else { return }
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while !readSourceCancelled {
            let count = Darwin.read(stdoutReadFD, &chunk, chunk.count)
            if count > 0 {
                if cumulativeReadBytes + count > MCPReplLimits.maxCumulativeIPCBytes {
                    cancel(reason: .protocolError("Helper exceeded \(MCPReplLimits.maxCumulativeIPCBytes)-byte cumulative IPC limit."))
                    return
                }
                cumulativeReadBytes += count
                if !consumeChunkOnIOQueue(chunk, count: count) {
                    return
                }
            } else if count == 0 {
                if !readLineBuffer.isEmpty {
                    let trailing = readLineBuffer
                    readLineBuffer.removeAll(keepingCapacity: false)
                    handleIncomingLineOnIOQueue(trailing)
                }
                if !readSourceCancelled, let rSource = readSource {
                    readSourceCancelled = true
                    rSource.cancel()
                    readSource = nil
                }
                let reap = checkReapAndNotify()
                if reap.done {
                    cancelProcessSourceOnIOQueue()
                    finalizeAfterExitIfNeeded(status: reap.status)
                    releaseRetentionIfDoneOnIOQueue()
                } else {
                    finalizeAfterExitIfNeeded(status: 0)
                }
                return
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return }
                cancel(reason: .protocolError("Failed reading from REPL helper stdout (errno \(err))."))
                return
            }
        }
    }

    /// Incrementally scans incoming bytes for `\n` and enforces `maxIPCLineBytes` BEFORE appending to `readLineBuffer`.
    private func consumeChunkOnIOQueue(_ chunk: [UInt8], count: Int) -> Bool {
        var sliceStart = 0
        for index in 0..<count {
            if chunk[index] == 0x0A {
                let partLen = index - sliceStart
                if readLineBuffer.count + partLen > MCPReplLimits.maxIPCLineBytes {
                    cancel(reason: .protocolError("Helper IPC line exceeded \(MCPReplLimits.maxIPCLineBytes) bytes."))
                    return false
                }
                if partLen > 0 {
                    readLineBuffer.append(contentsOf: chunk[sliceStart..<index])
                }
                let line = readLineBuffer
                readLineBuffer.removeAll(keepingCapacity: true)
                handleIncomingLineOnIOQueue(line)
                if readSourceCancelled { return false }
                sliceStart = index + 1
            }
        }
        let remainder = count - sliceStart
        if remainder > 0 {
            if readLineBuffer.count + remainder > MCPReplLimits.maxIPCLineBytes {
                cancel(reason: .protocolError("Helper IPC line exceeded \(MCPReplLimits.maxIPCLineBytes) bytes."))
                return false
            }
            readLineBuffer.append(contentsOf: chunk[sliceStart..<count])
        }
        return true
    }

    private func handleIncomingLineOnIOQueue(_ line: Data) {
        guard !line.isEmpty else { return }
        stateLock.lock()
        let shouldProcess: Bool
        if resultDelivered {
            shouldProcess = false
        } else if case .running = lifecycleState {
            shouldProcess = true
        } else {
            shouldProcess = false
        }
        stateLock.unlock()
        guard shouldProcess else { return }

        guard let message = MCPReplJSON.parseIPCFrame(line, maxDepth: MCPReplLimits.maxIPCFrameDepth),
              let type = message["type"] as? String else {
            cancel(reason: .protocolError("Helper emitted an invalid or overly nested IPC frame."))
            return
        }

        switch type {
        case "call":
            handleCallMessageOnIOQueue(message)
        case "sleep":
            handleSleepMessageOnIOQueue(message)
        case "result":
            handleResultMessageOnIOQueue(message)
        case "error":
            handleErrorMessageOnIOQueue(message)
        default:
            cancel(reason: .protocolError("Helper emitted unknown IPC message type '\(type)'."))
        }
    }

    private func handleCallMessageOnIOQueue(_ message: [String: Any]) {
        guard isRunning else { return }
        guard let id = intField(message["id"]),
              let tool = message["tool"] as? String,
              let arguments = message["arguments"] as? [String: Any] else {
            cancel(reason: .protocolError("Malformed subcall request from helper."))
            return
        }
        totalAdmittedCalls += 1
        if totalAdmittedCalls > config.maxCalls {
            sendCallResponse(id: id, response: .failure(
                code: "failed",
                message: "browser_repl exceeded the limit of \(config.maxCalls) calls per run."
            ))
            return
        }
        let request = MCPReplSubcallRequest(id: id, tool: tool, arguments: arguments)
        onSubcall(request) { [weak self] response in
            self?.sendCallResponse(id: id, response: response)
        }
    }

    private func sendCallResponse(id: Int, response: MCPReplSubcallResponse) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let active: Bool
            if case .running = self.lifecycleState, !self.resultDelivered {
                active = true
            } else {
                active = false
            }
            self.stateLock.unlock()
            guard active else { return }

            var payload: [String: Any] = [
                "type": "call_result",
                "id": id,
                "ok": response.ok,
            ]
            if let result = response.result {
                if MCPReplJSON.validateIPCFrameDepth(result, maxDepth: MCPReplLimits.maxIPCFrameDepth - 2) {
                    payload["result"] = result
                } else {
                    payload["ok"] = false
                    payload["error"] = [
                        "code": "failed",
                        "message": "Tool result exceeded REPL IPC nesting depth.",
                    ]
                    self.enqueueJSONOnIOQueue(payload)
                    return
                }
            }
            if !response.ok {
                var errObj: [String: Any] = [
                    "code": response.errorCode ?? "failed",
                    "message": response.errorMessage ?? "Tool call failed.",
                ]
                if let setting = response.errorSetting {
                    errObj["setting"] = setting
                }
                payload["error"] = errObj
            }
            self.enqueueCallResultOnIOQueue(payload, id: id)
        }
    }

    /// A result the pipe can't carry (a large screenshot, or several at once) fails that call, which the script can catch.
    /// The steps before it have already happened, so it doesn't end the run.
    private func enqueueCallResultOnIOQueue(_ payload: [String: Any], id: Int) {
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            cancel(reason: .protocolError("Failed to encode outbound REPL IPC message."))
            return
        }
        if MCPReplLimits.carriesCallResult(bytes: data.count + 1, queued: queuedWriteBytes) {
            enqueueRawFrameOnIOQueue(data + Data([0x0A]))
            return
        }
        enqueueJSONOnIOQueue([
            "type": "call_result", "id": id, "ok": false,
            "error": ["code": "result_too_large",
                      "message": "The result is too large for browser_repl. The call itself ran. Ask for less, or fewer at once."],
        ])
    }

    private func handleSleepMessageOnIOQueue(_ message: [String: Any]) {
        guard let id = intField(message["id"]),
              let ms = intField(message["ms"]) else {
            cancel(reason: .protocolError("Malformed sleep request from helper."))
            return
        }
        if ms < 0 || ms > config.maxSleepMs {
            enqueueJSONOnIOQueue([
                "type": "sleep_result",
                "id": id,
                "ok": false,
                "error": ["code": "invalid_argument", "message": "cra.sleep(ms) must be between 0 and \(config.maxSleepMs) ms."],
            ])
            return
        }
        if activeSleeps.count >= config.maxConcurrentSleeps {
            enqueueJSONOnIOQueue([
                "type": "sleep_result",
                "id": id,
                "ok": false,
                "error": ["code": "failed", "message": "browser_repl allows at most \(config.maxConcurrentSleeps) concurrent cra.sleep() calls."],
            ])
            return
        }
        totalAdmittedCalls += 1
        if totalAdmittedCalls > config.maxCalls {
            enqueueJSONOnIOQueue([
                "type": "sleep_result",
                "id": id,
                "ok": false,
                "error": ["code": "failed", "message": "browser_repl exceeded the limit of \(config.maxCalls) calls per run."],
            ])
            return
        }
        if let problem = onSleepAdmit?(ms) {
            enqueueJSONOnIOQueue([
                "type": "sleep_result",
                "id": id,
                "ok": false,
                "error": ["code": "failed", "message": problem],
            ])
            return
        }
        if ms == 0 {
            enqueueJSONOnIOQueue(["type": "sleep_result", "id": id, "ok": true])
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + .milliseconds(ms))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.activeSleeps.removeValue(forKey: id)?.cancel()
            self.enqueueJSONOnIOQueue(["type": "sleep_result", "id": id, "ok": true])
        }
        activeSleeps[id] = timer
        timer.resume()
    }

    private func handleResultMessageOnIOQueue(_ message: [String: Any]) {
        guard let stateObj = message["state"] as? [String: Any] else {
            cancel(reason: .protocolError("Helper result missed plain-object state."))
            return
        }
        let (logs, logsTruncated) = parseLogs(message)
        if let stateProblem = MCPReplJSON.validateBusinessJSON(
            stateObj,
            maxDepth: MCPReplLimits.maxPayloadDepth,
            maxBytes: MCPReplLimits.maxStateBytes,
            requireObject: true
        ) {
            cancel(reason: .scriptError(code: "invalid_state", message: stateProblem), logs: logs, logsTruncated: logsTruncated)
            return
        }
        guard let stateData = MCPReplJSON.encodeJSON(stateObj) else {
            cancel(reason: .scriptError(code: "invalid_state", message: "Failed to encode REPL state."), logs: logs, logsTruncated: logsTruncated)
            return
        }
        let hasValue = boolField(message["hasValue"])
        let value: Any? = hasValue ? (message["value"] ?? NSNull()) : nil
        if hasValue, let val = value,
           let valProblem = MCPReplJSON.validateBusinessJSON(
            val,
            maxDepth: MCPReplLimits.maxPayloadDepth,
            maxBytes: MCPReplLimits.maxIPCLineBytes,
            requireObject: false
           ) {
            cancel(reason: .scriptError(code: "invalid_result", message: valProblem), logs: logs, logsTruncated: logsTruncated)
            return
        }

        // Mark result delivered so normal EOF / exit does not overwrite with .helperExited,
        // while keeping `lifecycleState == .running` until caller wins `tryBeginCommit()`.
        stateLock.lock()
        guard case .running = lifecycleState, !resultDelivered else {
            stateLock.unlock()
            return
        }
        resultDelivered = true
        let peak = peakFootprintBytes
        stateLock.unlock()

        let outcome = MCPReplRunOutcome(
            reason: .completed,
            value: value,
            hasValue: hasValue,
            stateData: stateData,
            logs: logs,
            logsTruncated: logsTruncated,
            peakFootprintBytes: peak
        )
        onTerminal(outcome)
    }

    private func handleErrorMessageOnIOQueue(_ message: [String: Any]) {
        let code = message["code"] as? String ?? "runtime_error"
        let msg = message["message"] as? String ?? "browser_repl script failed."
        let (logs, logsTruncated) = parseLogs(message)

        let shouldDeliver: Bool
        let peak: UInt64
        stateLock.lock()
        if case .running = lifecycleState, !resultDelivered {
            lifecycleState = .finished(.scriptError(code: code, message: msg))
            resultDelivered = true
            shouldDeliver = true
            peak = peakFootprintBytes
        } else {
            shouldDeliver = false
            peak = peakFootprintBytes
        }
        stateLock.unlock()

        guard shouldDeliver else { return }
        stopWatchdog()
        teardownPipesOnIOQueue()
        checkReapOnIOQueue()
        onTerminal(MCPReplRunOutcome(
            reason: .scriptError(code: code, message: msg),
            logs: logs,
            logsTruncated: logsTruncated,
            peakFootprintBytes: peak
        ))
    }

    private func parseLogs(_ message: [String: Any]) -> ([MCPReplLogEntry], Bool) {
        let rawLogs = message["logs"] as? [[String: Any]] ?? []
        var truncated = boolField(message["logsTruncated"])
        var entries: [MCPReplLogEntry] = []
        var totalBytes = 0
        for raw in rawLogs {
            if entries.count >= MCPReplLimits.maxLogEntries {
                truncated = true
                break
            }
            let level = raw["level"] as? String ?? "log"
            let text = raw["text"] as? String ?? ""
            let bytes = text.utf8.count
            if totalBytes + bytes > MCPReplLimits.maxLogBytes {
                truncated = true
                break
            }
            totalBytes += bytes
            entries.append(MCPReplLogEntry(level: level, text: text))
        }
        return (entries, truncated)
    }

    private func intField(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              number.doubleValue.rounded() == number.doubleValue else {
            return nil
        }
        return number.intValue
    }

    private func boolField(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
    }
}
#endif

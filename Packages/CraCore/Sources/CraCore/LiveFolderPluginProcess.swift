import Foundation
import Darwin

public struct LiveFolderPluginRequest: Codable, Sendable {
    public let url: String
    public let headers: [String: String]?
    /// Posted as application/json, to an address the manifest's `sessionPosts` names. Nil is a GET.
    public let json: String?
}

public struct LiveFolderPluginResponse: Codable, Sendable {
    public var status: Int
    public var url: String
    public var body: String

    public init(status: Int, url: String, body: String) {
        self.status = status
        self.url = url
        self.body = body
    }
}

// Runs the plugin host as a child process, which only the Mac allows.
#if os(macOS)
public enum LiveFolderPluginProcess {
    private static let pool = LiveFolderPluginWorkerPool()

    /// Ends the idle Quick Action host.
    public static func shutdownWorkers() {
        pool.shutdownAll()
    }

    public static func invoke(executable: URL, script: String, method: String, input: Data,
                              origins: [LiveFolderSessionOrigin], posts: [String] = [], timeout: TimeInterval = 30,
                              fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse) throws -> Data {
        try run(executable: executable, script: script, method: method, input: input, origins: origins,
                posts: posts, timeout: timeout, persistent: false, fetch: fetch)
    }

    static func invokeQuickAction(executable: URL, script: String, input: Data, timeout: TimeInterval) throws -> Data {
        try run(executable: executable, script: script, method: "run", input: input, origins: [],
                posts: [], timeout: timeout, persistent: true) { _ in throw failure("Quick Actions cannot fetch") }
    }

    private static func run(executable: URL, script: String, method: String, input: Data,
                            origins: [LiveFolderSessionOrigin], posts: [String], timeout: TimeInterval,
                            persistent: Bool, fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse) throws -> Data {
        let inputObject = try JSONSerialization.jsonObject(with: input, options: [.fragmentsAllowed])
        let invocation = try JSONSerialization.data(withJSONObject: ["script": script, "method": method, "input": inputObject])
        let payload = invocation + Data([10])

        var retriedIdleCrash = false
        while true {
            let acquired = persistent ? try pool.acquire(executable: executable)
                : (worker: try LiveFolderPluginWorker(executable: executable, persistent: false), reused: false)
            let worker = acquired.worker
            let timedOut = RunDeadline()
            var keepAlive = false
            defer {
                if timedOut.finish() && persistent && keepAlive && worker.bufferIsEmpty {
                    pool.release(worker, executable: executable)
                } else {
                    worker.terminate()
                }
            }

            let watchdog = DispatchWorkItem {
                if timedOut.expire() { worker.killIfAlive() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
            defer { watchdog.cancel() }

            var sawAnyResponse = false
            do {
                try worker.writeAll(payload)
                var requests = 0
                while true {
                    let line = try worker.readLine()
                    sawAnyResponse = true
                    guard let message = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                          let type = message["type"] as? String else {
                        throw failure("Invalid plugin message")
                    }
                    switch type {
                    case "result":
                        guard let json = message["json"] as? String else { throw failure("Missing plugin result") }
                        let data = Data(json.utf8)
                        _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                        keepAlive = true
                        return data
                    case "error":
                        // A script/validation error leaves the worker healthy for the next isolated JSContext.
                        let messageText = message["message"] as? String ?? "Plugin failed"
                        let state = message["state"] as? [String: String] ?? [:]
                        keepAlive = worker.isAlive && !timedOut.isSet && !messageText.hasPrefix("Sandbox failed:")
                        throw LiveFolderPluginError.pluginFailed(messageText, state)
                    case "fetch":
                        requests += 1
                        guard requests <= 200, let json = message["request"] as? String else { throw failure("Invalid plugin request") }
                        let request = try JSONDecoder().decode(LiveFolderPluginRequest.self, from: Data(json.utf8))
                        guard let url = URL(string: request.url), origins.contains(where: { $0.permits(url) }) else {
                            throw failure("Plugin requested an origin without permission")
                        }
                        if let json = request.json {
                            guard posts.contains(request.url) else { throw failure("Plugin posted to an address without permission") }
                            guard json.utf8.count <= 64 * 1024, (try? JSONSerialization.jsonObject(with: Data(json.utf8))) != nil else {
                                throw failure("Plugin posted something that isn't JSON, or too much of it")
                            }
                        }
                        var blockedHeaders = Set(["cookie", "authorization", "proxy-authorization", "host", "origin", "referer"])
                        if request.json != nil { blockedHeaders.insert("content-type") }
                        guard (request.headers ?? [:]).allSatisfy({ key, value in
                            !blockedHeaders.contains(key.lowercased()) && !key.contains("\r") && !key.contains("\n")
                                && !value.contains("\r") && !value.contains("\n")
                        }) else { throw failure("Plugin supplied a restricted request header") }
                        let response = try fetch(request)
                        guard response.body.utf8.count <= 4 * 1024 * 1024 else { throw failure("Session response exceeds the size limit") }
                        guard let final = URL(string: response.url), origins.contains(where: { $0.permits(final) }) else {
                            throw failure("Session response is outside the permitted origins")
                        }
                        try worker.writeAll(JSONEncoder().encode(response) + Data([10]))
                    default:
                        throw failure("Unknown plugin message")
                    }
                }
            } catch let error as WorkerIOError {
                if acquired.reused && !sawAnyResponse && !timedOut.isSet && !retriedIdleCrash {
                    retriedIdleCrash = true
                    continue
                }
                switch error {
                case .eof:
                    throw failure("Plugin stopped before returning a result (crash or timeout)")
                case .writeFailed:
                    throw failure("Plugin stopped before returning a result (crash or timeout)")
                case .messageTooLarge:
                    throw failure("Plugin message exceeds the size limit")
                }
            }
        }
    }

    private static func failure(_ message: String) -> LiveFolderPluginError {
        .executionFailed(message)
    }
}

private final class RunDeadline: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    private var finished = false

    // Exactly one side can claim the run, even if cancellation races watchdog startup.
    func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        finished = true
        return !flag
    }

    func expire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        flag = true
        return true
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

private enum WorkerIOError: Error {
    case eof
    case writeFailed
    case messageTooLarge
}

private final class LiveFolderPluginWorker: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private let incoming: Pipe
    private let outgoing: Pipe
    private let ended: ProcessExit
    private let pid: pid_t
    private var buffer = Data()
    private var closed = false

    var bufferIsEmpty: Bool { buffer.isEmpty }

    init(executable: URL, persistent: Bool) throws {
        let process = Process()
        let incoming = Pipe()
        let outgoing = Pipe()
        process.executableURL = executable
        if persistent { process.arguments = ["--worker", "--ppid", String(Darwin.getpid())] }
        process.standardInput = incoming
        process.standardOutput = outgoing
        process.standardError = FileHandle.nullDevice
        guard fcntl(incoming.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw LiveFolderPluginError.executionFailed("Unable to configure plugin transport")
        }
        let ended = ProcessExit(process)
        try process.run()
        self.process = process
        self.incoming = incoming
        self.outgoing = outgoing
        self.ended = ended
        self.pid = process.processIdentifier
    }

    var isAlive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !closed && process.isRunning
    }

    func killIfAlive() {
        lock.lock()
        let shouldKill = !closed && process.isRunning
        let targetPID = pid
        lock.unlock()
        if shouldKill {
            Darwin.kill(targetPID, SIGKILL)
        }
    }

    func terminate() {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        closed = true
        let shouldKill = process.isRunning
        let targetPID = pid
        lock.unlock()
        if shouldKill {
            Darwin.kill(targetPID, SIGKILL)
        }
        ended.wait()
        try? incoming.fileHandleForWriting.close()
        try? outgoing.fileHandleForReading.close()
    }

    func writeAll(_ data: Data) throws {
        let fd = incoming.fileHandleForWriting.fileDescriptor
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw WorkerIOError.writeFailed
                }
                guard written > 0 else { throw WorkerIOError.writeFailed }
                offset += written
            }
        }
    }

    func readLine() throws -> Data {
        let fd = outgoing.fileHandleForReading.fileDescriptor
        while !buffer.contains(10) {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw WorkerIOError.eof }
            buffer.append(contentsOf: bytes.prefix(count))
            guard buffer.count <= 8 * 1024 * 1024 else { throw WorkerIOError.messageTooLarge }
        }
        let end = buffer.firstIndex(of: 10)!
        let line = buffer.subdata(in: buffer.startIndex..<end)
        buffer.removeSubrange(buffer.startIndex...end)
        return line
    }
}

private final class LiveFolderPluginWorkerPool: @unchecked Sendable {
    private let lock = NSLock()
    private var idle: (worker: LiveFolderPluginWorker, executable: URL, token: UUID)?

    func acquire(executable: URL) throws -> (worker: LiveFolderPluginWorker, reused: Bool) {
        lock.lock()
        let previous = idle
        idle = nil
        lock.unlock()
        if let previous {
            if previous.executable == executable && previous.worker.isAlive { return (previous.worker, true) }
            previous.worker.terminate()
        }
        return (try LiveFolderPluginWorker(executable: executable, persistent: true), false)
    }

    func release(_ worker: LiveFolderPluginWorker, executable: URL) {
        let token = UUID()
        lock.lock()
        let previous = idle
        idle = (worker, executable, token)
        lock.unlock()
        previous?.worker.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.shutdownAll(matching: token)
        }
    }

    func shutdownAll(matching token: UUID? = nil) {
        lock.lock()
        guard token == nil || idle?.token == token else {
            lock.unlock()
            return
        }
        let previous = idle
        idle = nil
        lock.unlock()
        previous?.worker.terminate()
    }
}
#endif

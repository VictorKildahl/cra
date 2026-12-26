import AppKit
import Darwin

/// Local-only transport. File permissions on the Unix socket restrict access to this user.
enum MCPConnection {
    static let limit = MCPProtocol.messageLimit

    static func serverVersion(in bundle: Bundle = .main) -> String {
        MCPSession.normalizedServerVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }

    static func address(_ path: String) throws -> sockaddr_un {
        var value = sockaddr_un()
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: value.sun_path) else {
            throw NSError(domain: "CraMCP", code: 1, userInfo: [NSLocalizedDescriptionKey: "MCP socket path is too long."])
        }
        value.sun_family = sa_family_t(AF_UNIX)
        value.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &value.sun_path) { $0.copyBytes(from: bytes) }
        return value
    }

    static func socket() -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        if fd >= 0 { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
        return fd
    }

    /// Input gestures and `page_wait` stop when their owner closes its write side. Other non-input replies still drain at EOF.
    static func peerIsOpen(_ fd: Int32) -> Bool {
        var byte: UInt8 = 0
        let count = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        return count > 0 || count < 0 && [EAGAIN, EWOULDBLOCK, EINTR].contains(errno)
    }

    /// Whether the peer can still receive our reply even after closing its write side (`SHUT_WR`).
    /// Used by `browser_repl` so piped `Cra --mcp` sessions drain cleanly while dead peers cancel promptly.
    static func peerCanReceive(_ fd: Int32) -> Bool {
        guard fd >= 0 else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        while true {
            let rc = Darwin.poll(&pfd, 1, 0)
            if rc < 0 {
                if errno == EINTR { continue }
                return false
            }
            if rc == 0 { return true }
            return (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) == 0
        }
    }

    static func write(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
    }

    /// A bounded newline reader retains any following messages from the same read (MCPLines).
    final class Reader {
        private var lines = MCPLines()
        private var ready: ArraySlice<MCPLines.Piece> = []
        /// POSIX errno from the last failed `read`, or 0 on data / clean EOF.
        private(set) var lastError: Int32 = 0

        /// The next message, or a skipped one over the limit; nil at the end of the input.
        func piece(_ fd: Int32) -> MCPLines.Piece? {
            lastError = 0
            while ready.isEmpty {
                var buffer = [UInt8](repeating: 0, count: 4096)
                let n = Darwin.read(fd, &buffer, buffer.count)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else {
                    lastError = n < 0 ? errno : 0
                    return nil
                }
                ready = lines.feed(Data(buffer.prefix(n)))[...]
            }
            let next = ready.removeFirst()
            if ready.isEmpty { ready = [] }
            return next
        }

        /// The next message; nil at the end of the input or at a line over the limit.
        func next(_ fd: Int32) -> Data? {
            switch piece(fd) {
            case .line(let line)?: return line
            case .oversize?, nil: return nil
            }
        }
    }

    static func formattedTimeout(_ seconds: TimeInterval) -> String {
        let rounded = seconds.rounded()
        if abs(seconds - rounded) < 0.000_001 { return "\(Int(rounded))" }
        var text = String(format: "%.3f", seconds)
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        return text
    }

    /// Whether a new connection fits beside `open` others. One that doesn't is answered with why
    /// (its agent shows the error, the bridge prints it) and closed on a thread of its own, so a
    /// silent client can't hold the server (#459).
    static func admit(_ client: Int32, open: Int) -> Bool {
        guard open >= MCPProtocol.clientLimit else { return true }
        Thread.detachNewThread {
            // It comes non-blocking (MCPServer.acceptClient), and the wait below is only for a socket that blocks: without
            // this, a first message that hadn't arrived yet was answered without its id.
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
            var wait = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            let first = Reader().next(client) ?? Data()
            _ = write(MCPProtocol.fullReply(to: first) + Data([10]), to: client)
            shutdown(client, SHUT_RDWR)
            close(client)
        }
        return false
    }

    /// Reads at most `limit + 1` bytes from `fd` so oversized stdin fails fast without draining unbounded input.
    static func readStdin(fd: Int32 = STDIN_FILENO, limit: Int = limit) -> MCPCommandLine.StdinInput {
        let safeLimit = max(0, limit)
        let cap = safeLimit == Int.max ? Int.max : safeLimit + 1
        var data = Data()
        let chunkCap = min(cap, 65_536)
        data.reserveCapacity(chunkCap)
        var buffer = [UInt8](repeating: 0, count: chunkCap)
        while data.count < cap {
            let remaining = cap - data.count
            let n = buffer.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress!, min(raw.count, remaining))
            }
            if n < 0 {
                let code = errno
                if code == EINTR { continue }
                return .readError(code)
            }
            if n == 0 { break }
            data.append(contentsOf: buffer.prefix(n))
        }
        return MCPCommandLine.StdinInput.decode(data, limit: safeLimit)
    }

    /// `Cra --cli`: one MCP session for one command, its answer on stdout (images as files), exit status 1 when it
    /// failed. Runs before AppKit/Chromium initialization, like the bridge. `path` is lazy so local-only commands
    /// (help, doctor, open) never create the data folder on disk.
    static func command(_ words: [String], path: @autoclosure () -> String,
                        readOnlyPath: (() -> String)? = nil,
                        openURLs: (([URL]) -> (error: String?, exit: MCPCommandLine.Exit))? = nil) -> Never {
        let environment = ProcessInfo.processInfo.environment
        func finish(_ printed: [MCPCommandLine.Printed], _ status: MCPCommandLine.Exit, json: Bool, structuredContent: String? = nil, command: MCPCommandLine.Command? = nil) -> Never {
            let text: String
            if json {
                text = MCPCommandLine.json(printed: printed, exit: status, structuredContent: structuredContent, command: command)
            } else {
                // Page titles, text and dialog messages reach the terminal without their control characters.
                text = MCPCommandLine.printable(printed.map { piece -> String in
                    switch piece {
                    case .text(let text): return text
                    case .file(let file): return "Image saved to \(file)"
                    }
                }.joined(separator: "\n"))
            }
            if json || !printed.isEmpty {
                _ = write(Data((text + "\n").utf8), to: status == .ok || json ? STDOUT_FILENO : STDERR_FILENO)
            }
            exit(status.rawValue)
        }
        let invocation: MCPCommandLine.Invocation
        switch MCPCommandLine.invocation(words, environment: environment, stdinInput: { readStdin() }) {
        case .failure(let failure): finish([.text(failure.message)], .usage, json: failure.json)
        case .success(let parsed): invocation = parsed
        }
        let json = invocation.json
        switch invocation.command {
        case .help: finish([.text(MCPCommandLine.help)], .ok, json: json)
        case .usage(let name): finish([.text(MCPCommandLine.usage(name))], .ok, json: json)
        case .skill: finish([.text(MCPCommandLineSetup.skill)], .ok, json: json)
        case .schema(let name):
            finish([.text(MCPCommandLine.schemaText(for: name, pretty: !json))], .ok, json: json)
        case .version:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            finish([.text("\(MCPCommandLineSetup.command) \(version)")], .ok, json: json)
        case .install:
            let agentsOn: Bool? = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
                ? UserDefaults.standard.bool(forKey: "mcpEnabled")
                : nil
            let report = MCPCommandLineSetup.install(agentsEnabled: agentsOn)
            finish([.text(report.message)], report.ok ? .ok : .failed, json: json)
        case .doctorMCP:
            let report = doctor(path: readOnlyPath?() ?? path(), environment: environment)
            let output = MCPCommandLine.doctorOutput(for: report, json: json)
            finish(output.printed, report.exit, json: json, structuredContent: output.structuredContent)
        case .open(let urls):
            let result = openURLs?(urls) ?? openInCra(urls, socketPath: readOnlyPath?() ?? path(), environment: environment)
            if let error = result.error {
                finish([.text(error)], result.exit, json: json, command: invocation.command)
            }
            let printed: [MCPCommandLine.Printed] = json ? [.text(MCPCommandLine.openResultJSON(for: urls))] : []
            finish(printed, .ok, json: json, command: invocation.command)
        case .tools, .call, .sessions, .close, .keepalive: break
        }
        let socketPath = path()
        // While Cra asks the user to allow this agent, nothing ran: ask again until they answer (or the wait ends).
        let waitUntil = Date().addingTimeInterval(min(MCPCommandLine.approvalWait, invocation.timeout))
        var told = false
        while true {
            let answer = call(invocation, path: socketPath, json: json)
            guard answer.asking, invocation.waitsForApproval, Date().addingTimeInterval(1).isAtOrBefore(waitUntil) else {
                finish(answer.printed, answer.status, json: json, structuredContent: answer.structuredContent, command: invocation.command)
            }
            if !told {
                told = true
                _ = write(Data("Waiting for the user to allow \(MCPCommandLine.clientName) in Cra…\n".utf8), to: STDERR_FILENO)
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// Hands local files or URLs to the Cra this command belongs to, bypassing MCP so local `file://` targets open without
    /// relaxing agent restrictions or requiring MCP to be enabled. Through /usr/bin/open, for openCraHidden's reasons:
    /// NSWorkspace makes this command an app of the same bundle in Launch Services, beside the Cra it hands the page to.
    static func openInCra(_ urls: [URL], socketPath: String,
                          environment: [String: String] = ProcessInfo.processInfo.environment)
        -> (error: String?, exit: MCPCommandLine.Exit) {
        guard let context = appContext(socketPath: socketPath, environment: environment) else {
            return ("Cra couldn't locate its app bundle to open the requested target.", .unreachable)
        }
        guard runOpen(MCPAgentLaunch.openArguments(bundle: context.bundle.path, dataFolder: context.folder,
                                                   copies: context.copies, othersRun: context.othersRun, urls: urls)) else {
            return ("Cra couldn't open the requested target.", .failed)
        }
        return (nil, .ok)
    }

    /// Runs /usr/bin/open with `arguments` and waits for it; whether it did what it was asked.
    private static func runOpen(_ arguments: [String]) -> Bool {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = arguments
        open.standardOutput = FileHandle.nullDevice
        open.standardError = FileHandle.nullDevice
        let ended = ProcessExit(open)
        do { try open.run() } catch { return false }
        ended.wait()
        return open.terminationStatus == 0
    }

    /// One command's connection: initialize, the call, its answer (images saved to private files).
    private static func call(_ invocation: MCPCommandLine.Invocation, path: String, json: Bool)
        -> (printed: [MCPCommandLine.Printed], status: MCPCommandLine.Exit, asking: Bool, structuredContent: String?) {
        let command = invocation.command
        var sent = false
        do {
            // As the bridge: a Cra that isn't running is opened hidden, and quits again once agents are done with it.
            let fd = try connectOrOpenCra(path)
            defer { close(fd) }
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw POSIXError(.EACCES) }
            // A Cra that stops answering (hung, or a call longer than --timeout) doesn't hold the command forever.
            let totalMicros = max(1, Int64((invocation.timeout * 1_000_000).rounded()))
            var wait = timeval(tv_sec: Int(totalMicros / 1_000_000), tv_usec: Int32(totalMicros % 1_000_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            for line in MCPCommandLine.requests(for: command, session: invocation.session, keep: invocation.keep) {
                guard write(line + Data([10]), to: fd) else { throw POSIXError(.EPIPE) }
            }
            sent = true
            let reader = Reader()
            while let line = reader.next(fd) {
                guard MCPCommandLine.isAnswer(line) else { continue }
                let answer = MCPCommandLine.output(for: line, command: command, json: json, compact: invocation.compact)
                var printed: [MCPCommandLine.Printed] = []
                for output in answer.outputs {
                    switch output {
                    case .text(let text): printed.append(.text(text))
                    case .image(let data, let fileExtension):
                        // A private file of its own, never one that exists (O_EXCL), as page_pdf's exports.
                        let file = FileManager.default.temporaryDirectory
                            .appendingPathComponent("cra-\(UUID().uuidString.prefix(8)).\(fileExtension)").path
                        let out = open(file, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                        guard out >= 0, write(data, to: out) else { if out >= 0 { close(out) }; printed.append(.text("The image couldn't be saved.")); continue }
                        close(out)
                        printed.append(.file(file))
                    }
                }
                shutdown(fd, SHUT_RDWR)
                return (printed, answer.failed ? .failed : .ok, answer.failed && MCPProtocol.isAsking(reply: line), answer.structuredContent)
            }
            if reader.lastError == EAGAIN || reader.lastError == EWOULDBLOCK {
                return ([.text("Cra didn't answer within \(formattedTimeout(invocation.timeout)) s, so the tool may or may not have run.")], .failed, false, nil)
            }
            throw POSIXError(.ECONNRESET)
        } catch is AgentsOff {
            return ([.text(MCPAgentLaunch.agentsOffMessage)], .unreachable, false, nil)
        } catch {
            // Cra ended the connection after the call went out (it quit, or the user stopped the agent): the tool may
            // have run, so this isn't "unreachable".
            if sent { return ([.text("Cra closed the connection before answering, so the tool may or may not have run.")], .failed, false, nil) }
            return ([.text(MCPCommandLine.unreachable)], .unreachable, false, nil)
        }
    }

    /// A connected socket to the Cra listening at `path`. The error says why there is none (the connect's errno).
    static func connectSocket(_ path: String) throws -> Int32 {
        var addr = try address(path)
        let fd = socket()
        guard fd >= 0 else { throw POSIXError(.ENFILE) }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .ECONNREFUSED)
        }
        return fd
    }

    /// Allow local agents to control Cra is off (MCPAgentLaunch.NoSocket.agentsOff).
    struct AgentsOff: Error {}

    /// Read-only context about this Cra app bundle, running copies, and saved MCP preference.
    /// Shared by `noSocketPlan` and `doctor` so passive preflight reflects the exact launch policy.
    struct AppContext {
        let bundle: URL
        let folder: String?
        let copies: MCPAgentLaunch.Copies
        /// Whether a copy runs on another data folder too.
        let othersRun: Bool
        let agentsOn: Bool
    }

    static func appContext(socketPath path: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> AppContext? {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", let identifier = Bundle.main.bundleIdentifier else { return nil }
        // The data folder whose socket the agent gave (nil for the default one, as AppPaths.supportDir names it).
        let defaultFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(identifier == "dk.kildahl.cra.dev" ? "CraDev" : "Cra", isDirectory: true).path
        let folder = MCPAgentLaunch.dataFolder(socketPath: path, defaultFolder: defaultFolder, environment: environment)
        // Each running copy's data folder, from its environment: a copy on another folder never answers this socket.
        let me = getpid()
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { $0.processIdentifier != me && !$0.isTerminated }
            .map { MCPAgentLaunch.runningDataFolder(environment: self.environment(of: $0.processIdentifier)) }
        let copies = MCPAgentLaunch.copies(running: running, wanted: folder, defaultFolder: defaultFolder)
        // The saved setting, which the Cra the bridge opens reads too (this executable shares its preferences).
        let agentsOn = UserDefaults.standard.bool(forKey: "mcpEnabled")
        return AppContext(bundle: bundle, folder: folder, copies: copies,
                          othersRun: MCPAgentLaunch.othersRun(running: running, wanted: folder, defaultFolder: defaultFolder), agentsOn: agentsOn)
    }

    /// What the bridge does when the socket at `path` doesn't answer with `error` (MCPAgentLaunch.afterConnectFailed),
    /// with the app it opens and that app's data folder; nil when this executable isn't in an app (a test build).
    static func noSocketPlan(_ path: String, _ error: POSIXError, closedAgo: TimeInterval? = nil) -> (plan: MCPAgentLaunch.NoSocket, bundle: URL, folder: String?)? {
        let environment = ProcessInfo.processInfo.environment
        guard let context = appContext(socketPath: path, environment: environment) else { return nil }
        let plan = MCPAgentLaunch.afterConnectFailed(code: error.code.rawValue, agentsOn: context.agentsOn, copies: context.copies,
                                                     environment: environment, closedAgo: closedAgo)
        return (plan, context.bundle, context.folder)
    }

    /// Passive local MCP preflight for `cra doctor --mcp`: uses `address`, `lstat`, saved settings, and
    /// running-copy clues only. Never connects to the socket, takes locks, launches Cra, or modifies disk.
    static func doctor(path: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> MCPCommandLine.Doctor.Report {
        let context = appContext(socketPath: path, environment: environment)
        let probe = passiveProbe(path: path)
        return MCPCommandLine.Doctor.diagnose(
            probe: probe,
            agentsOn: context?.agentsOn,
            copies: context?.copies,
            noOpen: environment[MCPAgentLaunch.noOpenKey] == "1"
        )
    }

    /// Passive filesystem check matching `MCPListener.init` / `bind`: rejects overlong paths, parent symlinks,
    /// unsafe parent permissions (`st_mode & 0o022 != 0`), non-socket entries, unsafe socket permissions, and
    /// unsafe `mcp.sock.lock` entries (strictly via `lstat`, never `open` or `flock`).
    private static func passiveProbe(path: String) -> MCPCommandLine.Doctor.Probe {
        let maxPathBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1
        let pathBytes = path.utf8.count
        do {
            _ = try address(path)
        } catch {
            return .pathTooLong(bytes: pathBytes, maxBytes: maxPathBytes)
        }
        let parentPath = URL(fileURLWithPath: path).deletingLastPathComponent().path
        var parentInfo = stat()
        if lstat(parentPath, &parentInfo) == 0 {
            let parentType = parentInfo.st_mode & S_IFMT
            if parentType == S_IFLNK {
                return .permissionDenied("Data folder path is a symbolic link; MCP listener requires a real directory.")
            }
            if parentType != S_IFDIR {
                return .invalidPath(ENOTDIR)
            }
            if parentInfo.st_uid != getuid() || (parentInfo.st_mode & 0o022) != 0 {
                return .permissionDenied("Data folder permissions prevent Cra from starting its MCP listener (must be owned by you and not group/world writable).")
            }
        } else {
            let code = errno
            if code == EACCES || code == EPERM {
                return .permissionDenied("Permission denied accessing the MCP socket path.")
            }
            if code == ENOTDIR || code == ELOOP {
                return .invalidPath(code)
            }
            if code == ENAMETOOLONG {
                return .pathTooLong(bytes: pathBytes, maxBytes: maxPathBytes)
            }
        }

        let lockPath = path + ".lock"
        var entry = stat()
        if lstat(path, &entry) == 0 {
            switch entry.st_mode & S_IFMT {
            case S_IFSOCK:
                if entry.st_uid != getuid() {
                    return .permissionDenied("MCP socket is not owned by the current macOS user.")
                }
                if (entry.st_mode & 0o077) != 0 {
                    return .permissionDenied("MCP socket permissions are too broad; group/other access must be removed (mode 0600).")
                }
                if (entry.st_mode & 0o600) != 0o600 {
                    return .permissionDenied("MCP socket permissions prevent the current macOS user from accessing it.")
                }
                if let lockProblem = passiveLockProbe(lockPath: lockPath, maxPathBytes: maxPathBytes) {
                    return lockProblem
                }
                return .socketPresent
            case S_IFLNK: return .invalidEndpoint("symbolic link")
            case S_IFREG: return .invalidEndpoint("regular file")
            case S_IFDIR: return .invalidEndpoint("directory")
            default: return .invalidEndpoint("non-socket file")
            }
        }
        let code = errno
        switch code {
        case ENOENT:
            if let lockProblem = passiveLockProbe(lockPath: lockPath, maxPathBytes: maxPathBytes) {
                return lockProblem
            }
            return .missing
        case EACCES, EPERM: return .permissionDenied("Permission denied accessing the MCP socket path.")
        case ENOTDIR, ELOOP: return .invalidPath(code)
        case ENAMETOOLONG: return .pathTooLong(bytes: pathBytes, maxBytes: maxPathBytes)
        default: return .invalidPath(code)
        }
    }

    /// Read-only `lstat` check for `mcp.sock.lock`, matching `MCPListener.init` without ever calling `open` or `flock`.
    private static func passiveLockProbe(lockPath: String, maxPathBytes: Int) -> MCPCommandLine.Doctor.Probe? {
        var lock = stat()
        if lstat(lockPath, &lock) == 0 {
            let lockType = lock.st_mode & S_IFMT
            if lockType != S_IFREG {
                let kind: String
                switch lockType {
                case S_IFLNK: kind = "symbolic link"
                case S_IFDIR: kind = "directory"
                case S_IFSOCK: kind = "socket"
                case S_IFIFO: kind = "FIFO"
                default: kind = "non-regular file"
                }
                return .permissionDenied("MCP socket lock file is a \(kind); MCP listener requires a private regular file.")
            }
            if lock.st_uid != getuid() {
                return .permissionDenied("MCP socket lock file is not owned by the current macOS user.")
            }
            if lock.st_nlink != 1 {
                return .permissionDenied("MCP socket lock file has multiple hard links; MCP listener requires a single-link private file.")
            }
            if (lock.st_mode & 0o077) != 0 {
                return .permissionDenied("MCP socket lock file permissions are too broad; group/other access must be removed (mode 0600).")
            }
            if (lock.st_mode & 0o600) != 0o600 {
                return .permissionDenied("MCP socket lock file permissions prevent the current macOS user from accessing it.")
            }
            return nil
        }
        let code = errno
        switch code {
        case ENOENT: return nil
        case EACCES, EPERM: return .permissionDenied("Permission denied accessing the MCP socket lock file.")
        case ENOTDIR, ELOOP: return .invalidPath(code)
        case ENAMETOOLONG: return .pathTooLong(bytes: lockPath.utf8.count, maxBytes: maxPathBytes)
        default: return .invalidPath(code)
        }
    }

    /// The socket of the Cra at `path`; when no Cra listens there, this bridge's Cra is opened hidden, or the one already
    /// starting on that data folder is waited for (MCPAgentLaunch.afterConnectFailed), so an agent can use Cra without the
    /// user opening it first. Not when this executable isn't in an app (a test build). `closedAt`: when the Cra this
    /// bridge was connected to closed; that one gets time to come back before another is opened (#2567).
    static func connectOrOpenCra(_ path: String, closedAt: Date? = nil) throws -> Int32 {
        do {
            return try connectSocket(path)
        } catch let error as POSIXError {
            let deadline = Date().addingTimeInterval(MCPAgentLaunch.connectWait)
            func waitForSocket(until end: Date) -> Int32? {
                while Date() < end {
                    usleep(useconds_t(MCPAgentLaunch.retryInterval * 1_000_000))
                    if let fd = try? connectSocket(path) { return fd }
                }
                return nil
            }
            planning: while true {
                guard let (plan, bundle, folder) = noSocketPlan(path, error, closedAgo: closedAt.map { -$0.timeIntervalSinceNow }) else { throw error }
                switch plan {
                case .fail: throw error
                case .agentsOff: throw AgentsOff()
                case .waitForReturn(let left):
                    if let fd = waitForSocket(until: min(deadline, Date().addingTimeInterval(left))) { return fd }
                    if Date().isAtOrAfter(deadline) { throw error }
                case .waitForCra: break planning
                case .openCra(let newCopy):
                    guard openCraHidden(bundle: bundle, dataFolder: folder, newCopy: newCopy) else { throw error }
                    break planning
                }
            }
            if let fd = waitForSocket(until: deadline) { return fd }
            throw error
        }
    }

    /// The environment of process `pid` (one of this user's), empty when it can't be read (MCPAgentLaunch.environment).
    static func environment(of pid: pid_t) -> [String: String] {
        var argmax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var argmaxName: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&argmaxName, 2, &argmax, &size, nil, 0) == 0, argmax > 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: Int(argmax))
        size = buffer.count
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return [:] }
        return MCPAgentLaunch.environment(procargs: Array(buffer.prefix(size)))
    }

    /// Opens the Cra this bridge belongs to (`bundle`, the app around this executable) in the background, its windows
    /// hidden, on `dataFolder` (nil for its default one), with MCPAgentLaunch.environmentKey set so it quits again when
    /// agents are done (MCPAutoQuit). `newCopy` beside copies on other data folders.
    static func openCraHidden(bundle: URL, dataFolder: String?, newCopy: Bool) -> Bool {
        var environment = [MCPAgentLaunch.environmentKey: "1"]
        if let dataFolder { environment["CRA_DATA_DIR"] = dataFolder }
        // Through /usr/bin/open rather than NSWorkspace: NSWorkspace makes this bridge an app of the same bundle in Launch
        // Services, and when the bridge exits macOS brings the Cra it opened to the front, which then takes it for the
        // user's (MCPAutoQuit) and never quits. -g keeps it in the background, -j hidden. -n with a copy on another data
        // folder running: without it Launch Services hands the request to that copy, and nothing opens.
        var arguments = newCopy ? ["-n", "-g", "-j"] : ["-g", "-j"]
        for (key, value) in environment.sorted(by: { $0.key < $1.key }) {
            arguments += ["--env", key + "=" + value]
        }
        return runOpen(arguments + ["-a", bundle.path])
    }

    /// The socket of the Cra listening at `path`, or nil when none does and the bridge would open one: then the bridge
    /// answers the agent's handshake itself and opens Cra on its first tool call (MCPOnDemand, #1570). A Cra that is
    /// starting is waited for, and agents turned off fail at once, as connectOrOpenCra does.
    static func connectUnlessOnDemand(_ path: String) throws -> Int32? {
        do {
            return try connectSocket(path)
        } catch let error as POSIXError {
            if case .openCra? = noSocketPlan(path, error)?.plan { return nil }
            return try connectOrOpenCra(path)
        }
    }

    /// The tools turned off in the mcp.json beside the socket at `path`, the data folder of the Cra it belongs to.
    static func disabledTools(socketPath path: String) -> Set<String> {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        return MCPOnDemand.disabledTools(settings: try? Data(contentsOf: folder.appendingPathComponent("mcp.json")))
    }

    /// The socket's peer is this user's, or the socket is closed and the error thrown.
    static func checkPeer(_ fd: Int32) throws {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            close(fd)
            throw POSIXError(.EACCES)
        }
    }

    /// The bridge's connection to one Cra: what that Cra hasn't answered yet, and whether it closed. The agent's lines go
    /// out on the main thread and Cra's come in on another.
    final class Link: @unchecked Sendable {
        let fd: Int32
        /// Signalled once Cra closed and everything it left unanswered has its answer.
        let finished = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var unanswered = MCPUnanswered()
        private var closed: Date?
        private var refusal: String?
        private var initializeID: String?
        private var initializeReply: Data?
        private var agentLeft = false
        private let path: String
        /// The socket's file and the process behind it as they were when the bridge connected.
        private let socketFile: (dev_t, ino_t)?
        private let cra: pid_t?

        init(_ fd: Int32, path: String) {
            self.fd = fd
            self.path = path
            socketFile = Self.file(path)
            var pid: pid_t = 0
            var size = socklen_t(MemoryLayout<pid_t>.size)
            cra = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 && pid > 0 ? pid : nil
        }

        private static func file(_ path: String) -> (dev_t, ino_t)? {
            var info = stat()
            return lstat(path, &info) == 0 ? (info.st_dev, info.st_ino) : nil
        }

        /// The agent is gone: Cra answers what it has and closes, which says nothing about Cra.
        func agentEnded() {
            lock.withLock { agentLeft = true }
            shutdown(fd, SHUT_WR)
        }

        /// Cra closed this connection: whether the user ended it there (MCPAgentLaunch.closedOnPurpose).
        func closedOnPurpose() -> Bool {
            let deadline = Date().addingTimeInterval(MCPAgentLaunch.closeCheck)
            while true {
                if lock.withLock({ agentLeft }) { return false }
                let now = Self.file(path)
                let sameSocket = now != nil && now?.0 == socketFile?.0 && now?.1 == socketFile?.1
                // A process that can't be named counts as running: a stopped agent must not come back.
                var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                let running = cra.map { proc_pidpath($0, &name, UInt32(name.count)) > 0 } ?? true
                guard MCPAgentLaunch.closedOnPurpose(sameSocket: sameSocket, running: running) else { return false }
                if Date().isAtOrAfter(deadline) { return true }
                usleep(50_000)
            }
        }

        /// When Cra closed, nil while it is connected.
        var closedAt: Date? { lock.withLock { closed } }
        /// Why Cra turned this connection away, if it sent a `fullReply` (#459).
        var refusalMessage: String? { lock.withLock { refusal } }
        /// Cra's own answer to the agent's `initialize`, when it came through this connection.
        var initializeAnswer: Data? { lock.withLock { initializeReply } }

        enum SendResult {
            case sent
            case closedHandled
            case closedUnhandled
        }

        /// Sends the agent's `line`. `.sent` when written; `.closedHandled` when the write failed after `forward`
        /// already took or answered the request; `.closedUnhandled` when Cra closed and nobody has answered it.
        func send(_ line: Data) -> SendResult {
            let open = lock.withLock {
                guard closed == nil else { return false }
                unanswered.sent(line)
                if initializeID == nil, MCPOnDemand.isInitialize(line) { initializeID = MCPOnDemand.requestID(line) }
                return true
            }
            guard open else { return .closedUnhandled }
            if write(line + Data([10]), to: fd) { return .sent }
            // Its receiving side ends too, which answers whatever else was sent.
            shutdown(fd, SHUT_RDWR)
            return lock.withLock { MCPOnDemand.requestID(line) != nil && !unanswered.takeBack(line) ? .closedHandled : .closedUnhandled }
        }

        func received(_ line: Data) {
            guard let id = MCPOnDemand.answerID(line) else { return }
            lock.withLock {
                unanswered.answered(id)
                if id == initializeID, initializeReply == nil { initializeReply = line }
            }
        }

        /// A send which won the lock keeps this connection. The next one uses the on-demand handshake.
        func releaseIfIdle() -> Bool {
            lock.withLock {
                guard unanswered.isEmpty, !agentLeft else { return false }
                closed = Date()
                shutdown(fd, SHUT_RDWR)
                return true
            }
        }

        /// Cra closed: what it left unanswered.
        func close(refusal: String? = nil) -> [Data] {
            lock.withLock {
                closed = Date()
                self.refusal = refusal
                return unanswered.takeAll()
            }
        }
    }

    /// Runs before AppKit/Chromium initialization. The client launches this mode as its MCP server. `start` gives Cra's
    /// socket, or nil to answer the agent's handshake here and reach Cra with `connect` on its first tool call
    /// (MCPOnDemand, #1570): connectUnlessOnDemand and connectOrOpenCra, unless a test gives its own. `connect` also gets
    /// when the Cra before it closed.
    ///
    /// The bridge lasts as long as its agent, not as long as Cra (#2567): Claude's desktop app doesn't start a local server
    /// again when it exits, so each restart into an update took Cra's tools away until Claude restarted. When Cra closes,
    /// the calls it left are answered and the bridge is back where a bridge without a Cra starts. Only when the user ended
    /// this agent in a Cra that goes on (Take Over, Forget) does the bridge end with the connection.
    static func bridge(path: String, replOnly: Bool = false, start: ((String) throws -> Int32?)? = nil,
                       connect: ((String, Date?) throws -> Int32)? = nil) -> Never {
        let start = start ?? connectUnlessOnDemand
        let connect = connect ?? { try connectOrOpenCra($0, closedAt: $1) }
        // Both directions write to stdout: Cra's answers, and the bridge's own (a message too long to send, the handshake
        // before Cra is reached).
        let output = NSLock()
        @discardableResult func toAgent(_ line: Data) -> Bool {
            output.withLock { write(line + Data([10]), to: STDOUT_FILENO) }
        }
        func toLog(_ message: String) { _ = write(Data((message + "\n").utf8), to: STDERR_FILENO) }
        /// Cra's answers to the agent, until Cra closes; `replayAnswers` are left out (MCPOnDemand), and `call` is the
        /// tool call that reached Cra on demand, answered with Cra's refusal when it turns the bridge away. `again`: the
        /// session had a Cra before this one, so a refusal doesn't end it.
        func forward(_ link: Link, replayAnswers: [String], call: Data?, again: Bool) {
            DispatchQueue.global().async {
                let reader = Reader()
                var refusal: String?
                var first = true
                var dropping = replayAnswers
                while let line = reader.next(link.fd) {
                    if line == MCPOnDemand.idleNotice {
                        if link.releaseIfIdle() {
                            link.finished.signal()
                            return
                        }
                        continue
                    }
                    if first { refusal = MCPProtocol.fullMessage(in: line); first = false }
                    if refusal == nil, !dropping.isEmpty, let id = MCPOnDemand.answerID(line), let at = dropping.firstIndex(of: id) {
                        dropping.remove(at: at)
                        continue
                    }
                    if refusal != nil, call != nil { break }
                    link.received(line)
                    // The agent is gone.
                    guard toAgent(line) else { exit(0) }
                }
                // The user stopped this agent: ended here, so its next call can't bring it back.
                if refusal == nil, link.closedOnPurpose() {
                    toLog("Cra ended this agent's connection (Take Over, or the agent is no longer allowed).")
                    exit(0)
                }
                let left = link.close(refusal: refusal)
                for line in left {
                    let answer = refusal.map { MCPOnDemand.failedCall(line, message: $0) } ?? MCPOnDemand.closedReply(to: line)
                    if let answer { toAgent(answer) }
                }
                // Turned away (Cra is full): the agent got the error, and its log gets the reason.
                if let refusal {
                    // `refusal` broke on the first line before forwarding anything, so an empty `left` means `call` was never sent or was taken back.
                    if left.isEmpty, let call, let answer = MCPOnDemand.failedCall(call, message: refusal) { toAgent(answer) }
                    toLog(refusal)
                    if !again { exit(1) }
                } else {
                    toLog("Cra closed the connection (it quit or restarted). The next tool call connects again.")
                }
                link.finished.signal()
            }
        }
        do {
            let handshake = MainActor.assumeIsolated {
                MCPOnDemand(disabledTools: { disabledTools(socketPath: path) }, serverVersion: Self.serverVersion())
            }
            var link: Link?
            var closedAt: Date?
            func closeLink(_ dead: Link) {
                dead.finished.wait()
                close(dead.fd)
                closedAt = dead.closedAt
                link = nil
                if let answer = dead.initializeAnswer { MainActor.assumeIsolated { handshake.craAnswered(initialize: answer) } }
            }
            if let fd = try start(path) {
                try checkPeer(fd)
                let opened = Link(fd, path: path)
                forward(opened, replayAnswers: [], call: nil, again: false)
                link = opened
            }
            var pendingInitInjection = replOnly
            let reader = Reader()
            while let piece = reader.piece(STDIN_FILENO) {
                switch piece {
                case .line(let rawLine):
                    let line: Data
                    if pendingInitInjection {
                        let rewritten = MCPOnDemand.injectReplOnlyCapability(into: rawLine)
                        line = rewritten.line
                        if rewritten.handledInitialize { pendingInitInjection = false }
                    } else {
                        line = rawLine
                    }
                    if let open = link {
                        switch open.send(line) {
                        case .sent:
                            MainActor.assumeIsolated { handshake.passed(line) }
                            continue
                        case .closedHandled:
                            closeLink(open)
                            continue
                        case .closedUnhandled:
                            // Cra closed: from here on this is a bridge without one.
                            closeLink(open)
                        }
                    }
                    switch MainActor.assumeIsolated({ handshake.receive(line) }) {
                    case .answered(let answer):
                        if let answer { toAgent(answer) }
                    case .needsCra(let replay, let replayAnswers):
                        let fd: Int32
                        do {
                            fd = try connect(path, closedAt)
                            try checkPeer(fd)
                        } catch is AgentsOff {
                            if let answer = MCPOnDemand.failedCall(line, message: MCPAgentLaunch.agentsOffMessage) { toAgent(answer) }
                            continue
                        } catch {
                            let message = "Cra didn't open, so the tool didn't run: \(error.localizedDescription)"
                            if let answer = MCPOnDemand.failedCall(line, message: message) { toAgent(answer) }
                            continue
                        }
                        let opened = Link(fd, path: path)
                        forward(opened, replayAnswers: replayAnswers, call: line, again: closedAt != nil)
                        link = opened
                        // A Cra that closes again before it has them all: the call is answered when it does, or here.
                        let replayed = replay.allSatisfy { write($0 + Data([10]), to: fd) }
                        let outcome: Link.SendResult = replayed ? opened.send(line) : .closedUnhandled
                        if outcome != .sent {
                            if !replayed { shutdown(fd, SHUT_RDWR) }
                            closeLink(opened)
                            if outcome == .closedUnhandled, opened.refusalMessage == nil, let answer = MCPOnDemand.closedReply(to: line) {
                                toAgent(answer)
                            }
                        }
                    }
                case .oversize(let head, let tail):
                    // Answered here and not sent: the agent's other calls go on (MCPLines).
                    toAgent(MCPProtocol.oversizeReply(head: head, tail: tail))
                }
            }
            // The agent is gone. A connected Cra still answers what it has; the bridge ends when it has drained and closed.
            if let link {
                link.agentEnded()
                link.finished.wait()
            }
            exit(0)
        } catch is AgentsOff {
            toLog(MCPAgentLaunch.agentsOffMessage)
            exit(1)
        } catch {
            // Not FileHandle: its write raises when the agent gave the bridge no stderr, and that aborted the bridge.
            toLog(MCPAgentLaunch.unavailableMessage("\(error)"))
            exit(1)
        }
    }
}

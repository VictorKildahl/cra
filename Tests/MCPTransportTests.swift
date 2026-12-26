import Foundation
import Darwin

@main
enum MCPTransportTests {
    static func main() throws {
        switch MCPCommandLine.bridgeLaunch(arguments: CommandLine.arguments) {
        case .connect(let path, let replOnly):
            MCPConnection.bridge(path: path, replOnly: replOnly)
        case .usage(let message):
            _ = MCPConnection.write(Data((message + "\n").utf8), to: STDERR_FILENO)
            exit(MCPCommandLine.Exit.usage.rawValue)
        case .notBridge:
            break
        }
        // A bridge that answers the handshake itself and reaches the socket on the first tool call (MCPOnDemand, #1570),
        // as one that would open Cra does (mcp_bridge_test.py); this test binary is in no app, so it can't open one.
        if CommandLine.arguments.count >= 2, CommandLine.arguments[1] == "--mcp-on-demand" {
            let synthetic = [CommandLine.arguments[0], "--mcp"] + CommandLine.arguments.dropFirst(2)
            switch MCPCommandLine.bridgeLaunch(arguments: synthetic) {
            case .connect(let path, let replOnly):
                MCPConnection.bridge(path: path, replOnly: replOnly, start: { _ in nil }, connect: { path, _ in try MCPConnection.connectSocket(path) })
            case .usage(let message):
                _ = MCPConnection.write(Data((message + "\n").utf8), to: STDERR_FILENO)
                exit(MCPCommandLine.Exit.usage.rawValue)
            case .notBridge:
                break
            }
        }
        // `Cra --cli`, on a socket of the test's own (mcp_cli_test.py). The installed `cra` script puts --cli first.
        let words = CommandLine.arguments.dropFirst().drop { $0 == "--cli" }
        if words.count >= 2, words.first == "--cli-at" {
            let openLog = ProcessInfo.processInfo.environment["CRA_TEST_OPEN_LOG"]
            let opener: (([URL]) -> (error: String?, exit: MCPCommandLine.Exit))? = openLog.map { logPath in
                { urls in
                    let payload = urls.map(\.absoluteString).joined(separator: "\n") + "\n"
                    do {
                        try Data(payload.utf8).write(to: URL(fileURLWithPath: logPath))
                        return (nil, .ok)
                    } catch {
                        return ("failed to write open log: \(error.localizedDescription)", .failed)
                    }
                }
            }
            MCPConnection.command(Array(words.dropFirst(2)), path: words.dropFirst().first!, openURLs: opener)
        }
        _ = try MCPConnection.address("/tmp/mcp-test.sock")
        do {
            _ = try MCPConnection.address(String(repeating: "x", count: 110))
            fatalError("Overlong socket path accepted")
        } catch {}
        let folder = URL(fileURLWithPath: "/tmp").appendingPathComponent("cra-listener-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("mcp.sock").path
        let owner = try MCPListener(path: path)
        let listener = try owner.bind()
        defer { close(listener) }
        do { _ = try MCPListener(path: path); fatalError("Second owner stole socket") } catch {}
        var before = stat(); precondition(lstat(path, &before) == 0)
        precondition(before.st_mode & 0o777 == 0o600)
        precondition(unlink(path) == 0)
        try Data("replacement".utf8).write(to: URL(fileURLWithPath: path))
        owner.stop()
        let replacement = try String(contentsOfFile: path, encoding: .utf8)
        precondition(replacement == "replacement")
        let next = try MCPListener(path: path)
        do { _ = try next.bind(); fatalError("Regular file removed") } catch {}
        next.stop()
        try FileManager.default.removeItem(atPath: path)
        let recovered = try MCPListener(path: path)
        let recoveredFD = try recovered.bind(); close(recoveredFD); recovered.stop()
        precondition(!FileManager.default.fileExists(atPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: folder.path)
        do { _ = try MCPListener(path: path); fatalError("Unsafe directory accepted") } catch {}
        var fds: [Int32] = [-1, -1]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        let input = fds[0], output = fds[1]
        precondition(MCPConnection.peerIsOpen(input))
        precondition(!MCPConnection.peerIsOpen(-1))
        let reader = MCPConnection.Reader()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(MCPConnection.write(Data("first".utf8), to: output))
            precondition(MCPConnection.write(Data("\n🦊\n".utf8), to: output))
            precondition(MCPConnection.write(Data(repeating: 120, count: MCPConnection.limit) + Data([10]), to: output))
            precondition(MCPConnection.write(Data(repeating: 120, count: MCPConnection.limit + 1) + Data([10]), to: output))
            done.signal()
        }
        precondition(reader.next(input) == Data("first".utf8))
        precondition(reader.next(input) == Data("🦊".utf8))
        precondition(reader.next(input)?.count == MCPConnection.limit)
        precondition(reader.next(input) == nil)
        done.wait()
        shutdown(output, SHUT_WR)
        let eofReader = MCPConnection.Reader()
        errno = EAGAIN
        precondition(eofReader.next(input) == nil)
        precondition(eofReader.lastError == 0, "clean EOF must clear lastError even when stale errno was EAGAIN")
        precondition(!MCPConnection.peerIsOpen(input))
        precondition(!MCPConnection.write(Data([1]), to: -1))
        // Reader records EAGAIN/EWOULDBLOCK on actual SO_RCVTIMEO expiry.
        var timeoutFDs: [Int32] = [-1, -1]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &timeoutFDs) == 0)
        defer { close(timeoutFDs[0]); close(timeoutFDs[1]) }
        var shortWait = timeval(tv_sec: 0, tv_usec: 50_000)
        setsockopt(timeoutFDs[0], SOL_SOCKET, SO_RCVTIMEO, &shortWait, socklen_t(MemoryLayout<timeval>.size))
        let timeoutReader = MCPConnection.Reader()
        precondition(timeoutReader.next(timeoutFDs[0]) == nil)
        precondition(timeoutReader.lastError == EAGAIN || timeoutReader.lastError == EWOULDBLOCK)
        precondition(MCPConnection.formattedTimeout(1) == "1")
        precondition(MCPConnection.formattedTimeout(0.5) == "0.5")
        precondition(MCPConnection.formattedTimeout(0.25) == "0.25")
        print("MCP transport: fragmentation, batching, Unicode, limits and EOF passed")
        try fullServerSaysWhy()
        try fullServerWaitsForTheFirstMessage()
        bridgeWithoutStderr()
        try doctorPreflightChecks()
        readStdinChecks()
        try serverVersionChecks()
        try MainActor.assumeIsolated {
            channelIdleConnectionTests()
            try channelTimeoutResilienceTests()
            try channelTimeoutCancelRaceTests()
            try channelOverloadAndCancelExemptionTests()
            try channelDuplicateIDAndInactiveTimeoutTests()
            channelCancelledThenTimedOutTests()
            channelFloodWithoutReadingTests()
            channelParsedRequestsWaitWhilePausedTests(halfClose: true)
            channelParsedRequestsWaitWhilePausedTests(halfClose: false)
            channelLargeRepliesToSlowReaderTests()
            channelFullCloseWhilePausedTests()
            try bridgeKeepsMovingWhilePausedTests()
        }
    }

    /// Bounded fd stdin reader: empty, fragmented short reads, exact limit, limit+1 cap, invalid UTF-8, and read errors.
    static func readStdinChecks() {
        func withPipe(_ writeBody: @escaping (Int32) -> Void, readLimit: Int) -> MCPCommandLine.StdinInput {
            var fds: [Int32] = [-1, -1]
            precondition(pipe(&fds) == 0)
            let readFD = fds[0], writeFD = fds[1]
            let writer = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                writeBody(writeFD)
                close(writeFD)
                writer.signal()
            }
            let result = MCPConnection.readStdin(fd: readFD, limit: readLimit)
            close(readFD)
            writer.wait()
            return result
        }

        precondition(withPipe({ _ in }, readLimit: 16) == .empty)
        precondition(withPipe({ fd in _ = MCPConnection.write(Data([0xFF, 0xFE]), to: fd) }, readLimit: 16) == .invalidUTF8)
        let multiChunk = String(repeating: "x", count: 100_000)
        precondition(withPipe({ fd in
            _ = MCPConnection.write(Data(multiChunk.utf8), to: fd)
        }, readLimit: 100_000) == .text(multiChunk))
        precondition(withPipe({ fd in
            _ = MCPConnection.write(Data(repeating: 0x61, count: 16), to: fd)
        }, readLimit: 16) == .text(String(repeating: "a", count: 16)))
        precondition(withPipe({ fd in
            _ = MCPConnection.write(Data(repeating: 0x61, count: 17), to: fd)
        }, readLimit: 16) == .tooLarge)
        precondition(withPipe({ fd in
            _ = MCPConnection.write(Data(repeating: 0xFF, count: 17), to: fd)
        }, readLimit: 16) == .tooLarge)
        precondition(withPipe({ fd in
            _ = MCPConnection.write(Data([0x61]), to: fd)
        }, readLimit: 0) == .tooLarge)
        precondition(MCPConnection.readStdin(fd: -1, limit: 16) == .readError(EBADF))
        print("MCP stdin reader: empty, short reads, exact limit, limit+1 cap, invalid UTF-8 and EBADF passed")
    }

    static func serverVersionChecks() throws {
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("cra-server-version-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }

        func makeBundle(_ name: String, shortVersion: Any?) throws -> Bundle {
            let app = root.appendingPathComponent("\(name).app")
            let contents = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            var info: [String: Any] = [
                "CFBundleIdentifier": "dk.kildahl.cra.test.\(name)",
                "CFBundleName": "Cra",
                "CFBundlePackageType": "APPL",
                "CFBundleInfoDictionaryVersion": "6.0",
            ]
            if let shortVersion {
                info["CFBundleShortVersionString"] = shortVersion
            }
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            guard let bundle = Bundle(url: app) else {
                fatalError("Could not open fixture bundle \(app.path)")
            }
            return bundle
        }

        let cases: [(String, Any?, String)] = [
            ("valid", "2.3.4", "2.3.4"),
            ("trimmed", "  2.3.4 \n", "2.3.4"),
            ("missing", nil, "unknown"),
            ("empty", "", "unknown"),
            ("whitespace", "   \t\n", "unknown"),
            ("template", "__VERSION__", "unknown"),
            ("number", 123, "unknown"),
        ]
        for (name, raw, expected) in cases {
            let bundle = try makeBundle(name, shortVersion: raw)
            let got = MCPConnection.serverVersion(in: bundle)
            precondition(got == expected, "bundle \(name): expected \(expected), got \(got)")
        }
        print("MCP serverVersion: valid, trimmed, missing, empty, whitespace, template and non-string plist checks passed")
    }

    // promise: crash-mcp-bridge-closed-stderr
    /// An agent launched `Cra --mcp` with its stderr closed while Cra's MCP was off (0.1.50 crash
    /// reports): the "unavailable" line went through FileHandle.standardError, whose write raises
    /// on a closed descriptor, and the bridge aborted with a crash report instead of failing.
    static func bridgeWithoutStderr() {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addclose(&actions, STDERR_FILENO)
        let args = [CommandLine.arguments[0], "--mcp", "/tmp/cra-no-mcp-\(UUID().uuidString).sock"]
        var argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        precondition(posix_spawn(&pid, args[0], &actions, nil, &argv, environ) == 0)
        var status: Int32 = 0
        precondition(waitpid(pid, &status, 0) == pid)
        let signal = status & 0x7f, code = (status >> 8) & 0xff
        precondition(signal == 0 && code == 1, "a bridge without stderr exits 1, not on signal \(signal) (code \(code))")
        print("MCP bridge without stderr: Cra unavailable exits 1, no crash")
    }

    /// Cra makes each connection non-blocking before it looks for room (MCPServer.acceptClient). Past the limit it then
    /// read nothing unless the agent's first message was already there: the error came without the request's id, and the
    /// bridge answered the request a second time (Tests/mcp_integration.py's 33rd client, 25 Dec 2026).
    static func fullServerWaitsForTheFirstMessage() throws {
        var pair: [Int32] = [-1, -1]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let agent = pair[1]
        defer { close(agent) }
        var one: Int32 = 1
        setsockopt(agent, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var patience = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(agent, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        _ = fcntl(pair[0], F_SETFL, fcntl(pair[0], F_GETFL) | O_NONBLOCK)
        precondition(!MCPConnection.admit(pair[0], open: MCPProtocol.clientLimit))
        usleep(300_000)
        _ = MCPConnection.write(Data((#"{"jsonrpc":"2.0","id":7,"method":"initialize","params":{}}"# + "\n").utf8), to: agent)
        let line = MCPConnection.Reader().next(agent) ?? Data()
        let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        precondition(reply?["id"] as? Int == 7, "a full Cra reads the first message before it answers: \(String(decoding: line, as: UTF8.self))")
        print("MCP full server: waits for a first message that comes a moment later, and answers it by its id")
    }

    // promise: #459
    /// Every agent session keeps its connection for as long as it runs, mostly idle, so eight
    /// sessions filled Cra and the ninth was closed with no word: its agent showed only
    /// "Connection closed". Room for many idle sessions, and past the limit the agent and the
    /// bridge's stderr say why.
    static func fullServerSaysWhy() throws {
        precondition(MCPProtocol.clientLimit >= 32)
        let folder = URL(fileURLWithPath: "/tmp").appendingPathComponent("cra-full-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("mcp.sock").path
        let endpoint = try MCPListener(path: path)
        let listener = try endpoint.bind()
        defer { close(listener); endpoint.stop() }
        _ = fcntl(listener, F_SETFL, fcntl(listener, F_GETFL) & ~O_NONBLOCK)

        let bridge = Process()
        bridge.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        bridge.arguments = ["--mcp", path]
        let input = Pipe(), output = Pipe(), errors = Pipe()
        bridge.standardInput = input; bridge.standardOutput = output; bridge.standardError = errors
        try bridge.run()
        let client = accept(listener, nil, nil)
        precondition(client >= 0)
        // One below the limit is let in and left alone; at the limit the connection is answered and closed.
        precondition(MCPConnection.admit(client, open: MCPProtocol.clientLimit - 1))
        precondition(!MCPConnection.admit(client, open: MCPProtocol.clientLimit))
        let initialize = #"{"jsonrpc":"2.0","id":7,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}"#
        input.fileHandleForWriting.write(Data((initialize + "\n").utf8))
        let stdout = output.fileHandleForReading.readDataToEndOfFile()
        let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        try? input.fileHandleForWriting.close()
        bridge.waitUntilExit()

        let reply = (try? JSONSerialization.jsonObject(with: stdout.split(separator: 10).first.map { Data($0) } ?? Data())) as? [String: Any]
        let error = reply?["error"] as? [String: Any]
        precondition(reply?["id"] as? Int == 7, "the agent's initialize gets an answer: \(String(decoding: stdout, as: UTF8.self))")
        precondition(error?["code"] as? Int == MCPProtocol.fullCode)
        precondition((error?["message"] as? String)?.contains("\(MCPProtocol.clientLimit) agent connections") == true)
        precondition(stderr.contains("\(MCPProtocol.clientLimit) agent connections"), "the bridge says why on stderr: \(stderr)")
        precondition(bridge.terminationStatus != 0, "a turned-away bridge fails")
        print("MCP full server: room for \(MCPProtocol.clientLimit) agents; past that the agent and stderr say why")
    }

    /// Passive preflight for `cra doctor --mcp`: checks address, parent directory (including symlinks and permissions),
    /// non-socket endpoints, socket permissions, and proves zero socket connections hit a listening socket.
    static func doctorPreflightChecks() throws {
        let tooLong = MCPConnection.doctor(path: "/tmp/" + String(repeating: "a", count: 110) + "/mcp.sock")
        precondition(tooLong.status == "path_too_long" && tooLong.exit == .unreachable)

        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("cra-doctor-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }

        let missingPath = root.appendingPathComponent("mcp.sock").path
        let missing = MCPConnection.doctor(path: missingPath)
        precondition(missing.status == "no_socket" && missing.exit == .unreachable)

        // Non-socket regular file, directory, and symlink at socket path.
        try Data("fake".utf8).write(to: URL(fileURLWithPath: missingPath))
        precondition(MCPConnection.doctor(path: missingPath).status == "invalid_endpoint")
        try FileManager.default.removeItem(atPath: missingPath)

        try FileManager.default.createDirectory(atPath: missingPath, withIntermediateDirectories: false)
        precondition(MCPConnection.doctor(path: missingPath).status == "invalid_endpoint")
        try FileManager.default.removeItem(atPath: missingPath)

        try FileManager.default.createSymbolicLink(atPath: missingPath, withDestinationPath: "/tmp/other.sock")
        precondition(MCPConnection.doctor(path: missingPath).status == "invalid_endpoint")
        try FileManager.default.removeItem(atPath: missingPath)

        // Parent component is a regular file (ENOTDIR).
        let fileAsDir = root.appendingPathComponent("not-a-dir")
        try Data("x".utf8).write(to: fileAsDir)
        precondition(MCPConnection.doctor(path: fileAsDir.appendingPathComponent("mcp.sock").path).status == "invalid_path")

        // Parent component is a symbolic link: MCPListener rejects it with lstat, so doctor must too.
        let realSub = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: realSub, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let linkSub = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: linkSub, withDestinationURL: realSub)
        precondition(MCPConnection.doctor(path: linkSub.appendingPathComponent("mcp.sock").path).status == "permission_denied")

        // Listening socket: doctor reports preflight_passed without ever connecting (non-blocking accept sees EAGAIN).
        let livePath = realSub.appendingPathComponent("mcp.sock").path
        let endpoint = try MCPListener(path: livePath)
        let listener = try endpoint.bind()
        defer { close(listener); endpoint.stop() }
        let passed = MCPConnection.doctor(path: livePath)
        precondition(passed.status == "preflight_passed" && passed.exit == .ok)
        let accepted = accept(listener, nil, nil)
        precondition(accepted < 0 && (errno == EAGAIN || errno == EWOULDBLOCK), "doctor must never connect to the socket")

        // Unreadable or overly broad socket permissions -> permission_denied.
        for badMode in [0o000, 0o400, 0o644, 0o660, 0o604] {
            try FileManager.default.setAttributes([.posixPermissions: badMode], ofItemAtPath: livePath)
            let report = MCPConnection.doctor(path: livePath)
            precondition(report.status == "permission_denied" && report.exit == .unreachable, "expected permission_denied for socket mode \(String(badMode, radix: 8))")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: livePath)
        precondition(MCPConnection.doctor(path: livePath).status == "preflight_passed")

        // Lock file checks while MCPListener holds a live flock(LOCK_EX): doctor stays strictly read-only via lstat.
        let liveLockPath = livePath + ".lock"
        for badLockMode in [0o644, 0o660, 0o604, 0o000, 0o400] {
            try FileManager.default.setAttributes([.posixPermissions: badLockMode], ofItemAtPath: liveLockPath)
            let report = MCPConnection.doctor(path: livePath)
            precondition(report.status == "permission_denied" && report.summary.contains("lock file") && !report.summary.contains(root.path),
                         "expected lock file permission_denied for mode \(String(badLockMode, radix: 8)): \(report)")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: liveLockPath)
        precondition(MCPConnection.doctor(path: livePath).status == "preflight_passed")

        let hardLinkPath = realSub.appendingPathComponent("mcp.sock.lock.hardlink").path
        precondition(link(liveLockPath, hardLinkPath) == 0)
        let hardLinkReport = MCPConnection.doctor(path: livePath)
        precondition(hardLinkReport.status == "permission_denied" && hardLinkReport.summary.contains("hard links"))
        precondition(unlink(hardLinkPath) == 0)
        precondition(MCPConnection.doctor(path: livePath).status == "preflight_passed")

        // Unsafe mcp.sock.lock entries when mcp.sock is missing (symlink, directory, FIFO, bad modes, hard link).
        let missingLockPath = missingPath + ".lock"
        try FileManager.default.createSymbolicLink(atPath: missingLockPath, withDestinationPath: "/tmp/other.lock")
        let symLockReport = MCPConnection.doctor(path: missingPath)
        precondition(symLockReport.status == "permission_denied" && symLockReport.summary.contains("lock file") && symLockReport.summary.contains("symbolic link"))
        try FileManager.default.removeItem(atPath: missingLockPath)

        try FileManager.default.createDirectory(atPath: missingLockPath, withIntermediateDirectories: false)
        let dirLockReport = MCPConnection.doctor(path: missingPath)
        precondition(dirLockReport.status == "permission_denied" && dirLockReport.summary.contains("lock file") && dirLockReport.summary.contains("directory"))
        try FileManager.default.removeItem(atPath: missingLockPath)

        precondition(mkfifo(missingLockPath, 0o600) == 0)
        let fifoLockReport = MCPConnection.doctor(path: missingPath)
        precondition(fifoLockReport.status == "permission_denied" && fifoLockReport.summary.contains("lock file") && fifoLockReport.summary.contains("FIFO"))
        precondition(unlink(missingLockPath) == 0)

        try Data().write(to: URL(fileURLWithPath: missingLockPath))
        for badLockMode in [0o644, 0o000] {
            try FileManager.default.setAttributes([.posixPermissions: badLockMode], ofItemAtPath: missingLockPath)
            precondition(MCPConnection.doctor(path: missingPath).status == "permission_denied")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: missingLockPath)
        // A valid 0600 lock file held with flock still passes the lock check passively (returning no_socket when socket is absent).
        let heldFD = open(missingLockPath, O_RDWR | O_CLOEXEC)
        precondition(heldFD >= 0 && flock(heldFD, LOCK_EX | LOCK_NB) == 0)
        precondition(MCPConnection.doctor(path: missingPath).status == "no_socket")
        flock(heldFD, LOCK_UN); close(heldFD)
        try FileManager.default.removeItem(atPath: missingLockPath)

        // Unsafe non-regular lock file alongside a valid 0600 socket -> permission_denied.
        let rawSub = root.appendingPathComponent("raw")
        try FileManager.default.createDirectory(at: rawSub, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let rawSockPath = rawSub.appendingPathComponent("mcp.sock").path
        var rawAddr = try MCPConnection.address(rawSockPath)
        let rawFD = MCPConnection.socket()
        precondition(rawFD >= 0)
        defer { close(rawFD) }
        let rawBound = withUnsafePointer(to: &rawAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(rawFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        precondition(rawBound == 0 && chmod(rawSockPath, 0o600) == 0)
        let rawLockPath = rawSockPath + ".lock"
        try FileManager.default.createSymbolicLink(atPath: rawLockPath, withDestinationPath: "/tmp/other.lock")
        precondition(MCPConnection.doctor(path: rawSockPath).status == "permission_denied")
        try FileManager.default.removeItem(atPath: rawLockPath)
        precondition(mkfifo(rawLockPath, 0o600) == 0)
        precondition(MCPConnection.doctor(path: rawSockPath).status == "permission_denied")
        precondition(unlink(rawLockPath) == 0)
        precondition(MCPConnection.doctor(path: rawSockPath).status == "preflight_passed")

        // Unsafe world-writable parent dir -> permission_denied.
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: realSub.path)
        precondition(MCPConnection.doctor(path: livePath).status == "permission_denied")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: realSub.path)

        print("MCP doctor preflight: path length, parent symlink/permissions, non-socket, socket/lock permissions, and zero-connect check passed")
    }

    // MARK: - MCPClientChannel & MCPChannelDispatcher resilience tests (zero sleeps)

    private final class SocketHarness {
        let clientFD: Int32
        let serverFD: Int32
        private var readLines = MCPLines()
        private var buffered: [[String: Any]] = []

        init() {
            var fds: [Int32] = [-1, -1]
            precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
            clientFD = fds[0]
            serverFD = fds[1]
            for fd in [clientFD, serverFD] {
                _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
                _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
                var one: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
            }
        }

        deinit {
            close(clientFD)
        }

        func send(_ object: [String: Any]) {
            let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            precondition(MCPConnection.write(data + Data([10]), to: clientFD))
        }

        func sendRaw(_ text: String) {
            precondition(MCPConnection.write(Data((text + "\n").utf8), to: clientFD))
        }

        func closeWrite() {
            shutdown(clientFD, SHUT_WR)
        }

        func pump(until condition: () -> Bool, maxTurns: Int = 5000) {
            for _ in 0..<maxTurns {
                drainClient()
                if condition() { return }
                CFRunLoopRunInMode(.defaultMode, 0.001, true)
            }
            drainClient()
            precondition(condition(), "Timed out pumping main RunLoop for MCPClientChannel")
        }

        func drainClient() {
            var buffer = [UInt8](repeating: 0, count: 16384)
            while true {
                let n = Darwin.read(clientFD, &buffer, buffer.count)
                if n > 0 {
                    for piece in readLines.feed(Data(buffer.prefix(n))) {
                        if case .line(let line) = piece,
                           let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                            buffered.append(obj)
                        }
                    }
                    continue
                }
                if n < 0 && errno == EINTR { continue }
                break
            }
        }

        var received: [[String: Any]] {
            drainClient()
            return buffered
        }

        func takeReceived() -> [[String: Any]] {
            drainClient()
            let out = buffered
            buffered.removeAll()
            return out
        }
    }

    private static func jsonOK(id: Any, value: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: MCPProtocol.result(id: id, value: value), options: [.sortedKeys])
    }

    @MainActor
    static func channelIdleConnectionTests() {
        let harness = SocketHarness()
        var now = Date(timeIntervalSince1970: 0)
        var disconnected = false
        var finish: ((Data?) -> Void)?
        let dispatcher = MCPChannelDispatcher(isActive: { true }) { _, parsed, _, done in
            if (parsed as? [String: Any])?["method"] as? String == "ping" {
                done(jsonOK(id: 2, value: true))
            } else {
                finish = done
            }
        }
        let channel = MCPClientChannel(fd: harness.serverFD, now: { now }) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onDisconnected: { disconnected = true }
        channel.start()
        now.addTimeInterval(900)
        precondition(channel.quietSince == Date(timeIntervalSince1970: 0), "quiet since it connected")
        channel.askToRelease()
        harness.pump { harness.received.count == 1 }
        precondition(harness.takeReceived().first?["method"] as? String == "notifications/cra/idle")
        precondition(channel.quietSince == now, "one that stays is asked again only after others")

        // A request raced the notice: the agent is busy until its answer, and quiet from there, even if pings keep coming.
        now.addTimeInterval(10)
        harness.send(["jsonrpc": "2.0", "id": 1, "method": "tools/call"])
        harness.pump { finish != nil }
        precondition(channel.quietSince == nil, "at work")
        now.addTimeInterval(900)
        finish?(nil)
        let answered = now
        precondition(channel.quietSince == answered)
        now.addTimeInterval(899)
        harness.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        harness.pump { harness.received.count == 1 }
        precondition(harness.takeReceived().first?["id"] as? Int == 2)
        precondition(channel.quietSince == answered, "a ping is no work")
        harness.closeWrite()
        harness.pump { disconnected }
    }

    @MainActor
    static func channelTimeoutResilienceTests() throws {
        let harness = SocketHarness()
        var pending: [String: (reply: MCPReply, finish: (Data?) -> Void)] = [:]
        var timeouts: [() -> Void] = []
        var disconnected = false

        let dispatcher = MCPChannelDispatcher(isActive: { true }, scheduleTimeout: { _, action in
            var cancelled = false
            timeouts.append {
                if !cancelled { action() }
            }
            return { cancelled = true }
        }) { _, parsed, reply, finish in
            let req = parsed as! [String: Any]
            let key = MCPProtocol.requestKey(req["id"]!)!
            pending[key] = (reply, finish)
        }

        let channel = MCPClientChannel(fd: harness.serverFD) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onCancel: { key in
            dispatcher.cancel(key: key)
        } onDisconnected: {
            disconnected = true
        }
        channel.start()

        harness.send(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "tabs_list"]])
        harness.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        harness.pump { pending.count == 2 && timeouts.count == 2 }
        precondition(channel.inFlight == 2)

        // Fire request 1's timeout: client gets a timed_out tool error with id 1 and socket remains open.
        timeouts[0]()
        harness.pump { harness.received.count == 1 }
        let timeoutMsg = harness.takeReceived()[0]
        precondition(timeoutMsg["id"] as? Int == 1)
        let timeoutResult = timeoutMsg["result"] as? [String: Any]
        precondition(timeoutResult?["isError"] as? Bool == true, "\(timeoutMsg)")
        let timeoutError = (timeoutResult?["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
        precondition(timeoutError?["code"] as? String == "timed_out", "\(timeoutMsg)")
        precondition(MCPConnection.peerIsOpen(harness.clientFD))
        precondition(channel.inFlight == 1)

        // Late completion for request 1 writes NO second frame and does NOT underflow inFlight.
        pending["n:1"]!.finish(jsonOK(id: 1, value: ["late": true]))
        harness.pump { true }
        precondition(harness.received.isEmpty)
        precondition(channel.inFlight == 1)

        // Request 2 completes normally.
        pending["n:2"]!.finish(jsonOK(id: 2, value: ["ok": true]))
        harness.pump { harness.received.count == 1 }
        let ok2 = harness.takeReceived()[0]
        precondition(ok2["id"] as? Int == 2)
        precondition((ok2["result"] as? [String: Any])?["ok"] as? Bool == true)
        precondition(channel.inFlight == 0)

        // Reusing id 1 succeeds (no stale duplicate-ID lock).
        pending.removeAll()
        harness.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        harness.pump { pending["n:1"] != nil }
        pending["n:1"]!.finish(jsonOK(id: 1, value: ["reused": true]))
        harness.pump { harness.received.count == 1 }
        let reused = harness.takeReceived()[0]
        precondition(reused["id"] as? Int == 1)
        precondition((reused["result"] as? [String: Any])?["reused"] as? Bool == true)

        // EOF drains cleanly.
        harness.closeWrite()
        harness.pump { disconnected }
        precondition(channel.inFlight == 0)
        print("MCP channel timeout resilience: a timed-out call keeps socket open, ignores late reply, frees ID, drains on EOF")
    }

    @MainActor
    static func channelTimeoutCancelRaceTests() throws {
        // Unit check: setOnCancel after normal finish is ignored; after timeout runs immediately.
        let normalReply = MCPReply()
        precondition(normalReply.finish(Data("ok".utf8)))
        var normalCancelRan = false
        normalReply.setOnCancel { normalCancelRan = true }
        precondition(!normalCancelRan)

        let timedOutReply = MCPReply()
        let firstOutcome = timedOutReply.finishForTimeout()
        precondition(firstOutcome.claimed && firstOutcome.onCancel == nil)
        precondition(!timedOutReply.finishForTimeout().claimed)
        var lateCancelRan = false
        timedOutReply.setOnCancel { lateCancelRan = true }
        precondition(lateCancelRan)

        // Live socket race: onCancel synchronously tries to finish with competing cancel payload.
        let harness = SocketHarness()
        var cancelCalls = 0
        var timeoutAction: (() -> Void)?
        var disconnected = false

        let dispatcher = MCPChannelDispatcher(isActive: { true }, scheduleTimeout: { _, action in
            timeoutAction = action
            return {}
        }) { _, parsed, reply, finish in
            let req = parsed as! [String: Any]
            let id = req["id"]!
            reply.setOnCancel {
                cancelCalls += 1
                finish(jsonOK(id: id, value: ["state": "cancelled_by_handler"]))
            }
        }

        let channel = MCPClientChannel(fd: harness.serverFD) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onCancel: { key in
            dispatcher.cancel(key: key)
        } onDisconnected: {
            disconnected = true
        }
        channel.start()

        harness.send(["jsonrpc": "2.0", "id": 42, "method": "ping"])
        harness.pump { timeoutAction != nil }
        timeoutAction!()
        harness.pump { harness.received.count == 1 }
        let replies = harness.takeReceived()
        precondition(replies.count == 1)
        precondition(cancelCalls == 1)
        precondition(replies[0]["id"] as? Int == 42)
        precondition((replies[0]["error"] as? [String: Any])?["code"] as? Int == MCPProtocol.requestTimeoutCode)
        precondition(MCPConnection.peerIsOpen(harness.clientFD))
        precondition(channel.inFlight == 0)

        harness.closeWrite()
        harness.pump { disconnected }
        print("MCP channel timeout+cancel race: the timeout wins reply slot before onCancel cleanup runs")
    }

    @MainActor
    static func channelOverloadAndCancelExemptionTests() throws {
        let harness = SocketHarness()
        var pending: [Int: (reply: MCPReply, finish: (Data?) -> Void)] = [:]
        var cancelledIDs: [Int] = []
        var disconnected = false

        let dispatcher = MCPChannelDispatcher(isActive: { true }, scheduleTimeout: { _, _ in {} }) { _, parsed, reply, finish in
            let req = parsed as! [String: Any]
            let id = req["id"] as! Int
            pending[id] = (reply, finish)
            reply.setOnCancel {
                cancelledIDs.append(id)
                finish(jsonOK(id: id, value: ["cancelled": true]))
            }
        }

        let channel = MCPClientChannel(fd: harness.serverFD) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onCancel: { key in
            dispatcher.cancel(key: key)
        } onDisconnected: {
            disconnected = true
        }
        channel.start()

        for id in 1...MCPProtocol.inFlightLimit {
            harness.send(["jsonrpc": "2.0", "id": id, "method": "ping"])
        }
        harness.pump { pending.count == MCPProtocol.inFlightLimit }
        precondition(channel.inFlight == MCPProtocol.inFlightLimit)

        // Overload: id 33 -> -32003, non-cancel notification -> dropped, response -> dropped, malformed JSON -> -32700 with id null.
        harness.send(["jsonrpc": "2.0", "id": 33, "method": "ping"])
        harness.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        harness.send(["jsonrpc": "2.0", "id": 90, "result": [:] as [String: Any]])
        harness.sendRaw("{not-valid-json")
        harness.pump { harness.received.count == 2 }
        let overloaded = harness.takeReceived()
        precondition(overloaded[0]["id"] as? Int == 33)
        precondition((overloaded[0]["error"] as? [String: Any])?["code"] as? Int == MCPProtocol.overloadCode)
        precondition(overloaded[1]["id"] is NSNull)
        precondition((overloaded[1]["error"] as? [String: Any])?["code"] as? Int == -32700, "\(overloaded)")
        precondition(MCPConnection.peerIsOpen(harness.clientFD))
        precondition(channel.inFlight == MCPProtocol.inFlightLimit)

        // Cancel request 1 bypasses the 32 limit and frees a slot for id 34.
        harness.send(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 1]])
        harness.pump { cancelledIDs == [1] && harness.received.count == 1 }
        let cancelReply = harness.takeReceived()[0]
        precondition(cancelReply["id"] as? Int == 1)
        precondition((cancelReply["result"] as? [String: Any])?["cancelled"] as? Bool == true)
        precondition(channel.inFlight == MCPProtocol.inFlightLimit - 1)

        harness.send(["jsonrpc": "2.0", "id": 34, "method": "ping"])
        harness.pump { pending[34] != nil }
        precondition(channel.inFlight == MCPProtocol.inFlightLimit)

        // Finish remaining 31 + request 34 cleanly.
        for id in (2...MCPProtocol.inFlightLimit) + [34] {
            pending[id]!.finish(jsonOK(id: id, value: ["id": id]))
        }
        harness.pump { harness.received.count == 32 }
        let finalIDs = Set(harness.takeReceived().compactMap { $0["id"] as? Int })
        precondition(finalIDs == Set((2...MCPProtocol.inFlightLimit) + [34]))
        precondition(channel.inFlight == 0)

        harness.closeWrite()
        harness.pump { disconnected }
        print("MCP channel overload & cancel exemption: 32 limit returns -32003, drops notifications and responses, exempts cancel")
    }

    @MainActor
    static func channelDuplicateIDAndInactiveTimeoutTests() throws {
        let harness = SocketHarness()
        var active = true
        var pending: [String: (reply: MCPReply, finish: (Data?) -> Void)] = [:]
        var timeouts: [() -> Void] = []
        var disconnected = false

        let dispatcher = MCPChannelDispatcher(isActive: { active }, scheduleTimeout: { _, action in
            timeouts.append(action)
            return {}
        }) { _, parsed, reply, finish in
            let req = parsed as! [String: Any]
            let key = MCPProtocol.requestKey(req["id"]!)!
            pending[key] = (reply, finish)
        }

        let channel = MCPClientChannel(fd: harness.serverFD) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onCancel: { key in
            dispatcher.cancel(key: key)
        } onDisconnected: {
            disconnected = true
        }
        channel.start()

        // Duplicate in-flight ID gets -32600 without killing the socket.
        harness.send(["jsonrpc": "2.0", "id": "dup-1", "method": "ping"])
        harness.pump { pending["s:dup-1"] != nil }
        harness.send(["jsonrpc": "2.0", "id": "dup-1", "method": "ping"])
        harness.pump { harness.received.count == 1 }
        let dupError = harness.takeReceived()[0]
        precondition(dupError["id"] as? String == "dup-1")
        precondition((dupError["error"] as? [String: Any])?["code"] as? Int == -32600)
        precondition(MCPConnection.peerIsOpen(harness.clientFD))
        precondition(channel.inFlight == 1)

        // Timeout after server becomes inactive releases slot cleanly without writing a timeout.
        active = false
        timeouts[0]()
        harness.pump { channel.inFlight == 0 }
        precondition(harness.received.isEmpty)
        precondition(dispatcher.state.requests.isEmpty)

        harness.closeWrite()
        harness.pump { disconnected }
        print("MCP channel duplicate ID & inactive timeout: -32600 keeps socket open; inactive timeout writes nothing")
    }

    // MARK: - Cancelled requests that time out, and clients that don't read

    /// Turns the main run loop without reading from the client's end, unlike SocketHarness.pump.
    @MainActor
    private static func turn(until condition: () -> Bool, maxTurns: Int = 5000, _ what: String) {
        for _ in 0..<maxTurns {
            if condition() { return }
            CFRunLoopRunInMode(.defaultMode, 0.001, true)
        }
        precondition(condition(), "Timed out: \(what)")
    }

    /// Writes what the socket takes without waiting, and says how much that was.
    private static func writeSome(_ data: Data, from offset: Int, to fd: Int32) -> Int {
        var at = offset
        data.withUnsafeBytes { bytes in
            while at < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: at), bytes.count - at)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return }
                at += n
            }
        }
        return at - offset
    }

    /// Writes `data` and never reads, until Cra has taken all of it or nothing more for 50 turns. Returns the bytes written.
    @MainActor
    private static func flood(_ data: Data, to fd: Int32) -> Int {
        var written = 0, idle = 0
        while written < data.count, idle < 50 {
            let n = writeSome(data, from: written, to: fd)
            written += n
            idle = n > 0 ? 0 : idle + 1
            CFRunLoopRunInMode(.defaultMode, 0.001, true)
        }
        return written
    }

    private static func pings(_ ids: Range<Int>, padding: Int = 0) -> Data {
        let pad = String(repeating: "p", count: padding)
        return Data(ids.map { #"{"id":\#($0),"jsonrpc":"2.0","method":"ping","params":{"pad":"\#(pad)"}}"# + "\n" }.joined().utf8)
    }

    private static func filled(id: Int, bytes: Int) -> Data {
        jsonOK(id: id, value: ["fill": String(repeating: "f", count: bytes)])
    }

    /// A cancelled request gets no response, also when its work never ends and it times out.
    // promise: #2715
    @MainActor
    static func channelCancelledThenTimedOutTests() {
        let harness = SocketHarness()
        var pending: [Int: (reply: MCPReply, finish: (Data?) -> Void)] = [:]
        var timeouts: [() -> Void] = []
        var cancelCalls = 0
        var disconnected = false
        let dispatcher = MCPChannelDispatcher(isActive: { true }, scheduleTimeout: { _, action in
            timeouts.append(action)
            return {}
        }) { _, parsed, reply, finish in
            pending[(parsed as! [String: Any])["id"] as! Int] = (reply, finish)
            reply.setOnCancel { cancelCalls += 1 }
        }
        let channel = MCPClientChannel(fd: harness.serverFD) { channel, line, parsed in
            dispatcher.dispatch(channel: channel, line: line, parsed: parsed)
        } onCancel: { dispatcher.cancel(key: $0) } onDisconnected: { disconnected = true }
        channel.start()

        harness.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        harness.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        harness.send(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 1]])
        harness.pump { timeouts.count == 2 && cancelCalls == 1 }
        // Until it ends or times out, cancelled work holds its slot.
        precondition(channel.inFlight == 2)

        let late = pending[1]!
        timeouts[0]()
        precondition(channel.inFlight == 1, "the timeout releases exactly one slot")
        precondition(dispatcher.state.requests["n:1"] == nil && dispatcher.state.requests["n:2"] != nil)
        // The next reply on the wire is request 2's, so nothing was written for 1.
        late.finish(jsonOK(id: 1, value: ["late": true]))
        timeouts[0]()
        pending[2]!.finish(jsonOK(id: 2, value: [:]))
        harness.pump { !harness.received.isEmpty }
        let replies = harness.takeReceived()
        precondition(replies.count == 1 && replies[0]["id"] as? Int == 2, "a cancelled request gets no timeout reply: \(replies)")
        precondition(channel.inFlight == 0 && cancelCalls == 1)

        harness.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        harness.pump { timeouts.count == 3 }
        pending[1]!.finish(jsonOK(id: 1, value: ["reused": true]))
        harness.pump { !harness.received.isEmpty }
        precondition((harness.takeReceived()[0]["result"] as? [String: Any])?["reused"] as? Bool == true)

        harness.closeWrite()
        harness.pump { disconnected }
        print("MCP channel cancel then timeout: no reply, one slot released, id reusable")
    }

    /// 32 requests that never finish, then thousands more: each is refused, and the client reads none of it.
    // promise: #2715
    @MainActor
    static func channelFloodWithoutReadingTests() {
        let harness = SocketHarness()
        var disconnected = false
        var handled = 0
        let channel = MCPClientChannel(fd: harness.serverFD) { _, _, _ in handled += 1 } onDisconnected: { disconnected = true }
        channel.start()

        let limit = MCPProtocol.inFlightLimit, total = 16_000
        let requests = pings(0..<total)
        var written = flood(requests, to: harness.clientFD)
        // Past the mark only the refusal that crossed it is added.
        precondition(channel.queuedBytes <= MCPWriteBacklog.pauseAbove + 1024, "queued \(channel.queuedBytes) bytes for a client that never reads")
        precondition(channel.queuedBytes > MCPWriteBacklog.pauseAbove, "the flood is long enough to pause reading")
        precondition(written < requests.count, "Cra stops reading from it")
        precondition(!disconnected && handled == limit)

        // It starts to read, and goes on writing the rest: every request is refused once, in order.
        harness.pump(until: {
            written += writeSome(requests, from: written, to: harness.clientFD)
            return harness.received.count >= total - limit
        }, maxTurns: 20_000)
        precondition(harness.takeReceived().map { $0["id"] as? Int } == (limit..<total).map { $0 })
        precondition(channel.queuedBytes == 0 && handled == limit && !disconnected)

        for _ in 0..<limit { channel.completeRequest(nil) }
        harness.closeWrite()
        harness.pump { disconnected }
        print("MCP channel flood: a client that never reads is paused, not buffered; reading again gets every reply in order")
    }

    /// All the requests arrive in one read, so those after the pause are already parsed. With `halfClose` the client closes
    /// its write side too; without it nothing is left in the socket to bring Cra back to them.
    // promise: #2715
    @MainActor
    static func channelParsedRequestsWaitWhilePausedTests(halfClose: Bool) {
        let harness = SocketHarness()
        var disconnected = false
        var handled = 0
        let total = 60
        let channel = MCPClientChannel(fd: harness.serverFD) { channel, _, parsed in
            handled += 1
            channel.completeRequest(filled(id: (parsed as! [String: Any])["id"] as! Int, bytes: 65_536))
        } onDisconnected: { disconnected = true }
        // Written before the channel starts: under the socket's buffer and one read.
        let requests = pings(0..<total)
        precondition(requests.count < 8192 && writeSome(requests, from: 0, to: harness.clientFD) == requests.count)
        if halfClose { harness.closeWrite() }
        channel.start()
        turn(until: { handled > 0 }, "the first request")
        for _ in 0..<50 { CFRunLoopRunInMode(.defaultMode, 0.001, true) }
        precondition(handled < total, "requests parsed after the pause wait: \(handled) of \(total) were handled")
        precondition(channel.queuedBytes <= MCPWriteBacklog.pauseAbove + 66_000)
        precondition(!disconnected)

        harness.pump { harness.received.count == total }
        precondition(harness.takeReceived().map { $0["id"] as? Int } == (0..<total).map { $0 })
        if !halfClose { harness.closeWrite() }
        harness.pump { disconnected }
        precondition(handled == total)
        print("MCP channel paused\(halfClose ? " and half-closed" : ""): requests already parsed wait, then are answered in order")
    }

    /// Several replies close to the limit, due at once, for a client that reads slowly: none is lost and it stays connected.
    // promise: #2715
    @MainActor
    static func channelLargeRepliesToSlowReaderTests() {
        let harness = SocketHarness()
        var disconnected = false
        var waiting: [Int] = []
        let channel = MCPClientChannel(fd: harness.serverFD) { _, _, parsed in
            waiting.append((parsed as! [String: Any])["id"] as! Int)
        } onDisconnected: { disconnected = true }
        channel.start()
        let count = 6, size = MCPProtocol.messageLimit - 1024
        harness.sendRaw(String(decoding: pings(0..<count).dropLast(), as: UTF8.self))
        turn(until: { waiting.count == count }, "the requests")
        for id in waiting { channel.completeRequest(filled(id: id, bytes: size)) }
        precondition(channel.queuedBytes > (count - 1) * size, "a healthy client can be several MB behind")
        // Sent while it is behind: handled once it has caught up.
        harness.sendRaw(String(decoding: pings(count..<count + 1).dropLast(), as: UTF8.self))
        for _ in 0..<50 { CFRunLoopRunInMode(.defaultMode, 0.001, true) }
        precondition(waiting.count == count, "no new request is taken while the client is behind")

        var lines = MCPLines(), ids: [Int] = []
        var buffer = [UInt8](repeating: 0, count: 32_768)
        turn(until: {
            let n = Darwin.read(harness.clientFD, &buffer, buffer.count)
            for case .line(let line) in n > 0 ? lines.feed(Data(buffer.prefix(n))) : [] {
                let reply = try! JSONSerialization.jsonObject(with: line) as! [String: Any]
                precondition(((reply["result"] as! [String: Any])["fill"] as! String).utf8.count == size)
                ids.append(reply["id"] as! Int)
            }
            return ids.count == count
        }, maxTurns: 50_000, "all the large replies")
        precondition(ids == Array(0..<count) && !disconnected)

        turn(until: { waiting.count == count + 1 }, "the request sent while it was behind")
        channel.completeRequest(filled(id: count, bytes: 1))
        harness.pump { harness.received.count == 1 }
        precondition(harness.takeReceived()[0]["id"] as? Int == count)
        harness.closeWrite()
        harness.pump { disconnected }
        print("MCP channel slow reader: \(count) replies near 1 MB all arrive on one open connection")
    }

    /// The client goes away for good while Cra isn't reading from it, with a request still running.
    // promise: #2715
    @MainActor
    static func channelFullCloseWhilePausedTests() {
        var fds: [Int32] = [-1, -1]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        for fd in fds {
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
        }
        let client = fds[0], server = fds[1]
        var handled = 0, ends = 0, disconnects = 0
        let channel = MCPClientChannel(fd: server) { channel, _, parsed in
            handled += 1
            let id = (parsed as! [String: Any])["id"] as! Int
            if id > 0 { channel.completeRequest(filled(id: id, bytes: 65_536)) }
        } onEOF: { ends += 1 } onDisconnected: { disconnects += 1 }
        channel.start()
        let requests = pings(0..<4000)
        precondition(flood(requests, to: client) < requests.count, "Cra stops reading from it")
        let before = handled

        close(client)
        turn(until: { ends == 1 }, "the closed peer is noticed while reading is paused")
        precondition(channel.queuedBytes == 0 && disconnects == 0 && channel.inFlight == 1)
        channel.completeRequest(filled(id: 0, bytes: 1))
        turn(until: { fcntl(server, F_GETFD) < 0 }, "the socket is closed")
        precondition(ends == 1 && disconnects == 1 && handled == before, "nothing more runs for a client that is gone")
        print("MCP channel full close while paused: noticed, queue dropped, socket closed once")
    }

    /// The stdio bridge carries the two directions on threads of their own, so Cra not reading can't stop the agent from
    /// getting the replies that let Cra read again.
    // promise: #2715
    @MainActor
    static func bridgeKeepsMovingWhilePausedTests() throws {
        let folder = URL(fileURLWithPath: "/tmp").appendingPathComponent("cra-paused-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("mcp.sock").path
        let endpoint = try MCPListener(path: path)
        let listener = try endpoint.bind()
        defer { close(listener); endpoint.stop() }
        _ = fcntl(listener, F_SETFL, fcntl(listener, F_GETFL) & ~O_NONBLOCK)

        let bridge = Process()
        bridge.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        bridge.arguments = ["--mcp", path]
        let input = Pipe(), output = Pipe()
        bridge.standardInput = input; bridge.standardOutput = output; bridge.standardError = FileHandle.nullDevice
        try bridge.run()
        let peer = accept(listener, nil, nil)
        precondition(peer >= 0)
        _ = fcntl(peer, F_SETFL, fcntl(peer, F_GETFL) | O_NONBLOCK)
        var one: Int32 = 1
        setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
        var handled = 0, disconnected = false
        let channel = MCPClientChannel(fd: peer) { channel, _, parsed in
            handled += 1
            channel.completeRequest(filled(id: (parsed as! [String: Any])["id"] as! Int, bytes: 16_384))
        } onDisconnected: { disconnected = true }
        channel.start()

        // More than every buffer between the agent and Cra holds, so the bridge itself ends up blocked writing.
        let total = 400
        let requests = pings(0..<total, padding: 4096)
        let agent = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(agent, F_SETFL, fcntl(agent, F_GETFL) | O_NONBLOCK)
        var written = flood(requests, to: agent)
        precondition(written < requests.count && channel.queuedBytes > MCPWriteBacklog.pauseAbove, "the bridge is blocked on a paused Cra")

        let replies = output.fileHandleForReading.fileDescriptor
        _ = fcntl(replies, F_SETFL, fcntl(replies, F_GETFL) | O_NONBLOCK)
        var lines = MCPLines(), ids: [Int?] = []
        var buffer = [UInt8](repeating: 0, count: 65_536)
        turn(until: {
            written += writeSome(requests, from: written, to: agent)
            while true {
                let n = Darwin.read(replies, &buffer, buffer.count)
                guard n > 0 else { break }
                for case .line(let line) in lines.feed(Data(buffer.prefix(n))) {
                    ids.append((try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["id"] as? Int)
                }
            }
            return ids.count >= total
        }, maxTurns: 20_000, "every reply through the bridge")
        precondition(ids == (0..<total).map { $0 } && handled == total)
        try input.fileHandleForWriting.close()
        turn(until: { disconnected }, "the bridge leaves")
        bridge.waitUntilExit()
        precondition(bridge.terminationStatus == 0)
        print("MCP bridge with Cra paused: both directions keep moving, \(total) replies in order")
    }
}

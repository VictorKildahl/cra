import Foundation
import Darwin

@main
enum MCPTransportTests {
    static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--mcp" {
            MCPConnection.bridge(path: CommandLine.arguments[2])
        }
        // A bridge that answers the handshake itself and reaches the socket on the first tool call (MCPOnDemand, #1570),
        // as one that would open Cra does (mcp_bridge_test.py); this test binary is in no app, so it can't open one.
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--mcp-on-demand" {
            MCPConnection.bridge(path: CommandLine.arguments[2], start: { _ in nil }, connect: MCPConnection.connectSocket)
        }
        // `Cra --cli`, on a socket of the test's own (mcp_cli_test.py). The installed `cra` script puts --cli first.
        let words = CommandLine.arguments.dropFirst().drop { $0 == "--cli" }
        if words.count >= 2, words.first == "--cli-at" {
            MCPConnection.command(Array(words.dropFirst(2)), path: words.dropFirst().first!)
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
        bridgeWithoutStderr()
        try doctorPreflightChecks()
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
}

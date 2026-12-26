import Darwin
import Foundation

// Narrow stand-ins for the two app globals MCPAgentInstaller reads.
enum AppPaths {
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_AGENT_CONFIG_HOME"]
        ?? NSTemporaryDirectory(), isDirectory: true)
    static func file(_ name: String) -> URL { root.appendingPathComponent(name) }
}

@MainActor
final class MCPServer {
    static let shared = MCPServer()
    var enabled = false
    var approvesAgents = true
    var listening: LocalAgentsListener = .off
    var nextEnableOutcome = true
    private(set) var setEnabledCalls: [Bool] = []

    func setEnabled(_ value: Bool) {
        setEnabledCalls.append(value)
        if value && nextEnableOutcome {
            enabled = true
            listening = .listening
        } else if value {
            enabled = false
            listening = .failed(reason: "permission denied")
        } else {
            enabled = false
            listening = .off
        }
    }
}

@main
struct MCPAgentInstallerTests {
    static var failures = 0
    static var checks = 0
    static let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_AGENT_CONFIG_HOME"]!, isDirectory: true)
    static let logPath = ProcessInfo.processInfo.environment["CRA_TEST_FS_LOG"]!
    static let faultPath = ProcessInfo.processInfo.environment["CRA_TEST_FS_FAULT"]!

    static func expect(_ ok: Bool, _ what: String, line: Int = #line) {
        checks += 1
        if !ok {
            failures += 1
            fputs("FAIL (line \(line)): \(what)\n", stderr)
        }
    }

    static func resetLog() {
        try? Data().write(to: URL(fileURLWithPath: logPath))
        try? FileManager.default.removeItem(atPath: faultPath)
    }

    static func readLog() -> [String] {
        guard let text = try? String(contentsOfFile: logPath, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    static func armFault(_ spec: String) {
        try! Data(spec.utf8).write(to: URL(fileURLWithPath: faultPath))
    }

    static func agent(_ id: String) -> MCPAgentApp {
        MCPAgentSetup.agents.first { $0.id == id }!
    }

    static func mode(of url: URL) -> mode_t? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return st.st_mode & 0o777
    }

    static func regularEntries(in dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    static func clear(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func withUmask(_ mask: mode_t, _ body: () throws -> Void) rethrows {
        let old = umask(mask)
        defer { _ = umask(old) }
        try body()
    }

    static func createFile(_ url: URL, contents: String, mode: mode_t) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_TRUNC, mode)
        precondition(fd >= 0)
        _ = fchmod(fd, mode)
        let data = Data(contents.utf8)
        _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    @MainActor
    static func main() {
        let installer = MCPAgentInstaller.shared
        let claude = agent("claude-code")
        let claudeURL = home.appendingPathComponent(".claude.json")
        let codex = agent("codex")
        let codexURL = home.appendingPathComponent(".codex/config.toml")
        let cursor = agent("cursor")
        let cursorURL = home.appendingPathComponent(".cursor/mcp.json")

        // 1. Regression test for the pre-rename 0o644 exposure window on a NEW file under permissive umask 0o022.
        clear(claudeURL)
        resetLog()
        withUmask(0o022) {
            expect(installer.add(claude), "add creates new .claude.json")
        }
        let newEvents = readLog()
        let renameEvents = newEvents.filter { ($0.hasPrefix("rename ") || $0.hasPrefix("renameat ")) && $0.contains(".claude.json") }
        expect(!renameEvents.isEmpty, "new .claude.json must be moved into place atomically via rename (events: \(newEvents))")
        expect(renameEvents.allSatisfy { $0.contains("mode=0600") },
               "new .claude.json must ALREADY be mode 0600 at rename time (no 0o644 exposure window): \(renameEvents)")
        expect(!newEvents.contains { $0.hasPrefix("chmod ") && $0.contains(".claude.json") },
               "new .claude.json must not rely on post-rename chmod: \(newEvents)")
        expect(mode(of: claudeURL) == 0o600, "new .claude.json final mode is 0600, got \(String(format: "%04o", mode(of: claudeURL) ?? 0))")
        let openEvents = newEvents.filter { $0.hasPrefix("open ") && $0.contains(".claude.json") }
        expect(!openEvents.isEmpty && openEvents.allSatisfy { $0.contains("mode=0600") && $0.contains("actual=0600") },
               "temp file for new .claude.json must be created with mode 0600: \(openEvents)")
        let expectedFlags = O_NOFOLLOW | O_EXCL | O_CLOEXEC
        expect(openEvents.allSatisfy {
            guard let range = $0.range(of: "flags=0x") else { return false }
            let hex = $0[range.upperBound...].prefix { $0.isHexDigit }
            guard let flags = Int32(hex, radix: 16) else { return false }
            return (flags & expectedFlags) == expectedFlags
        }, "temp file open must pass O_NOFOLLOW | O_EXCL | O_CLOEXEC: \(openEvents)")
        expect(installer.state(claude) == .current, "state is current after add")

        // 2. Existing 0o600 file under permissive umask 0o000 stays 0o600 at every point (temp creation and rename).
        createFile(claudeURL, contents: "{\"keep\":true}\n", mode: 0o600)
        resetLog()
        withUmask(0o000) {
            expect(installer.add(claude), "add updates existing 0600 .claude.json under umask 0000")
        }
        let umask0Events = readLog()
        let umask0Renames = umask0Events.filter { ($0.hasPrefix("rename ") || $0.hasPrefix("renameat ")) && $0.contains(".claude.json") }
        expect(!umask0Renames.isEmpty && umask0Renames.allSatisfy { $0.contains("mode=0600") },
               "existing 0600 file must remain 0600 at rename under umask 0000: \(umask0Renames)")
        expect(mode(of: claudeURL) == 0o600, "existing 0600 file final mode is 0600")
        let updatedClaude = (try? String(contentsOf: claudeURL, encoding: .utf8)) ?? ""
        expect(updatedClaude.contains("\"keep\" : true"), "existing keys preserved")

        // 3. Existing 0o640 file under restrictive umask 0o077 preserves 0o640 (fchmod before rename).
        createFile(cursorURL, contents: "{}\n", mode: 0o640)
        resetLog()
        withUmask(0o077) {
            expect(installer.add(cursor), "add updates existing 0640 file under umask 0077")
        }
        let cursorEvents = readLog()
        let cursorRenames = cursorEvents.filter { ($0.hasPrefix("rename ") || $0.hasPrefix("renameat ")) && $0.contains("mcp.json") }
        expect(!cursorRenames.isEmpty && cursorRenames.allSatisfy { $0.contains("mode=0640") },
               "existing 0640 file must already be 0640 at rename under umask 0077: \(cursorRenames)")
        expect(mode(of: cursorURL) == 0o640, "existing 0640 file final mode is 0640")

        // 4. Existing 0o644 file under restrictive umask 0o077 preserves 0o644.
        createFile(codexURL, contents: "model = \"test\"\n", mode: 0o644)
        resetLog()
        withUmask(0o077) {
            expect(installer.add(codex), "add creates/updates codex config preserving 0644")
        }
        let codexRenames = readLog().filter { ($0.hasPrefix("rename ") || $0.hasPrefix("renameat ")) && $0.contains("config.toml") }
        expect(!codexRenames.isEmpty && codexRenames.allSatisfy { $0.contains("mode=0644") },
               "existing 0644 file must already be 0644 at rename under umask 0077: \(codexRenames)")
        expect(mode(of: codexURL) == 0o644, "existing 0644 file final mode is 0644")

        // 5. Unchanged content does not rewrite the file.
        resetLog()
        expect(installer.add(codex), "re-adding identical codex config succeeds")
        expect(readLog().filter { $0.hasPrefix("rename") }.isEmpty, "unchanged content skips rename")

        // 6. Existing read-only 0o400 file is atomically replaced and keeps 0o400.
        createFile(codexURL, contents: "model = \"readonly\"\n", mode: 0o400)
        resetLog()
        expect(installer.add(codex), "add replaces read-only 0400 file atomically")
        expect(mode(of: codexURL) == 0o400, "read-only 0400 file keeps mode 0400")

        // 7. Remove goes through edit and preserves existing mode without pre-rename exposure.
        createFile(claudeURL, contents: String(decoding: try! MCPAgentSetup.adding(installer.entry, to: nil, format: claude.files[0].format), as: UTF8.self), mode: 0o600)
        resetLog()
        withUmask(0o022) {
            installer.remove(claude)
        }
        expect(!installer.messageIsError, "remove succeeds: \(installer.message)")
        let removeRenames = readLog().filter { ($0.hasPrefix("rename ") || $0.hasPrefix("renameat ")) && $0.contains(".claude.json") }
        expect(!removeRenames.isEmpty && removeRenames.allSatisfy { $0.contains("mode=0600") },
               "remove preserves 0600 at rename: \(removeRenames)")
        expect(installer.state(claude) == .absent, "state is absent after remove")

        // 8. Symlink preservation: dotfile symlink stays a symlink and target keeps its permissions.
        let repoDir = home.appendingPathComponent("linked-configs", isDirectory: true)
        let repoTarget = repoDir.appendingPathComponent("claude.json")
        let linkPath = home.appendingPathComponent(".claude.json")
        clear(linkPath)
        createFile(repoTarget, contents: "{\"linked\":true}\n", mode: 0o600)
        try! FileManager.default.createSymbolicLink(atPath: linkPath.path, withDestinationPath: repoTarget.path)
        resetLog()
        withUmask(0o022) {
            expect(installer.add(claude), "add through dotfile symlink succeeds")
        }
        var linkStat = stat()
        expect(lstat(linkPath.path, &linkStat) == 0 && (linkStat.st_mode & S_IFMT) == S_IFLNK,
               "dotfile symlink stays a symlink")
        expect(mode(of: repoTarget) == 0o600, "symlink target keeps mode 0600")
        let linkRenames = readLog().filter { ($0.hasPrefix("rename ") || $0.hasPrefix("renameat ")) && $0.contains("linked-configs/claude.json") }
        expect(!linkRenames.isEmpty && linkRenames.allSatisfy { $0.contains("mode=0600") },
               "symlink target replaced atomically beside resolved target: \(linkRenames)")
        expect(regularEntries(in: repoDir) == ["claude.json"], "no stray temp files left in symlink target dir")
        clear(linkPath)

        // 9. Missing parent directories are created cleanly and file starts at 0o600.
        let windsurf = agent("windsurf")
        let windsurfURL = home.appendingPathComponent(".codeium/windsurf/mcp_config.json")
        clear(home.appendingPathComponent(".codeium"))
        resetLog()
        withUmask(0o022) {
            expect(installer.add(windsurf), "add creates missing parent directories")
        }
        expect(mode(of: windsurfURL) == 0o600, "file in newly created directory has mode 0600")

        // 10. Short write, EINTR, and empty payload safety via real MCPAgentInstaller.add + edit paths.
        // 10a. Partial write + EINTR inside add().
        createFile(claudeURL, contents: "{\"partial\":true}\n", mode: 0o600)
        resetLog()
        armFault("short:5")
        expect(installer.add(claude), "add handles short write cleanly")
        let shortEvents = readLog()
        expect(shortEvents.contains { $0.hasPrefix("short ") }, "short write fault actually fired")
        let afterShort = try? Data(contentsOf: claudeURL)
        let expectedClaude = try? MCPAgentSetup.adding(installer.entry, to: Data("{\"partial\":true}\n".utf8), format: claude.files[0].format)
        expect(afterShort == expectedClaude, "short write produced exact full payload")

        createFile(claudeURL, contents: "{\"eintr\":true}\n", mode: 0o600)
        resetLog()
        armFault("eintr:1")
        expect(installer.add(claude), "add retries on EINTR")
        expect(readLog().contains { $0.hasPrefix("fault op=eintr") }, "EINTR fault actually fired")

        // 11. Failure cleanup + errno preservation on write, fchmod, fsync, close, rename, and zero-byte write.
        let faultDir = home.appendingPathComponent("faults", isDirectory: true)
        try! FileManager.default.createDirectory(at: faultDir, withIntermediateDirectories: true)
        let faultTarget = faultDir.appendingPathComponent("target.json")
        let original = Data("{\"untouched\":true}\n".utf8)
        let replacement = Data("{\"updated\":true}\n".utf8)
        let cases: [(spec: String, expected: POSIXErrorCode, label: String)] = [
            ("write:\(ENOSPC)", .ENOSPC, "write ENOSPC"),
            ("zero:1", .EIO, "write returning 0 -> EIO"),
            ("fchmod:\(EPERM)", .EPERM, "fchmod EPERM"),
            ("fsync:\(EIO)", .EIO, "fsync EIO"),
            ("close:\(ENOSPC)", .ENOSPC, "close ENOSPC"),
            ("rename:\(EACCES)", .EACCES, "rename EACCES"),
        ]
        for test in cases {
            try! original.write(to: faultTarget)
            _ = chmod(faultTarget.path, 0o600)
            resetLog()
            armFault(test.spec)
            var caught: POSIXError?
            do {
                try MCPAgentInstaller.writeAtomically(replacement, to: faultTarget, mode: 0o600)
            } catch let error as POSIXError {
                caught = error
            } catch {
                expect(false, "\(test.label) threw non-POSIX error: \(error)")
            }
            expect(caught?.code == test.expected, "\(test.label) preserves errno \(test.expected.rawValue), got \(String(describing: caught?.code))")
            expect((try? Data(contentsOf: faultTarget)) == original, "\(test.label) leaves target untouched")
            expect(regularEntries(in: faultDir) == ["target.json"], "\(test.label) leaves no stray temp files: \(regularEntries(in: faultDir))")
        }

        // 12. add() surfaces POSIXError.localizedDescription on write failure (not the JSON Failure message).
        createFile(claudeURL, contents: "{\"untouched\":true}\n", mode: 0o600)
        resetLog()
        armFault("rename:\(EACCES)")
        expect(!installer.add(claude), "add returns false on rename failure")
        expect(installer.messageIsError, "messageIsError is true on rename failure")
        expect(installer.message.contains("Claude Code") && installer.message.contains(POSIXError(.EACCES).localizedDescription),
               "add reports POSIXError localizedDescription: \(installer.message)")
        expect(try! String(contentsOf: claudeURL, encoding: .utf8) == "{\"untouched\":true}\n",
               "failed add leaves original file untouched")

        // 13. Empty payload and large (> 1 MB) payload, plus mode masking (& 0o777).
        let emptyTarget = faultDir.appendingPathComponent("empty.json")
        resetLog()
        try! MCPAgentInstaller.writeAtomically(Data(), to: emptyTarget, mode: 0o600)
        expect((try? Data(contentsOf: emptyTarget)) == Data(), "empty payload written safely")
        expect(mode(of: emptyTarget) == 0o600, "empty payload has mode 0600")

        let largePayload = Data(repeating: 0x41, count: 1_500_000)
        let largeTarget = faultDir.appendingPathComponent("large.json")
        resetLog()
        try! MCPAgentInstaller.writeAtomically(largePayload, to: largeTarget, mode: 0o4755)
        expect((try? Data(contentsOf: largeTarget)) == largePayload, "large 1.5 MB payload written completely")
        expect(mode(of: largeTarget) == 0o755, "mode masked to 0o777 (setuid stripped), got \(String(format: "%04o", mode(of: largeTarget) ?? 0))")

        // 14. Dangling symlink at target is replaced safely without writing to its destination.
        let danglingDest = faultDir.appendingPathComponent("should-not-exist.json")
        let danglingLink = faultDir.appendingPathComponent("dangling.json")
        clear(danglingDest)
        clear(danglingLink)
        try! FileManager.default.createSymbolicLink(atPath: danglingLink.path, withDestinationPath: danglingDest.path)
        resetLog()
        try! MCPAgentInstaller.writeAtomically(replacement, to: danglingLink, mode: 0o600)
        expect(!FileManager.default.fileExists(atPath: danglingDest.path), "dangling symlink destination is never created")
        var danglingStat = stat()
        expect(lstat(danglingLink.path, &danglingStat) == 0 && (danglingStat.st_mode & S_IFMT) == S_IFREG,
               "dangling symlink replaced with regular file")
        expect((danglingStat.st_mode & 0o777) == 0o600, "replaced dangling symlink has mode 0600")

        // 15. connect() enables server only after add() succeeds.
        MCPServer.shared.enabled = false
        MCPServer.shared.listening = .off
        MCPServer.shared.nextEnableOutcome = true
        createFile(claudeURL, contents: "{}\n", mode: 0o600)
        installer.connect(claude)
        expect(MCPServer.shared.enabled, "connect turns server on after successful add")
        expect(!installer.messageIsError, "connect reports success: \(installer.message)")

        // Failed add leaves server switch unchanged.
        MCPServer.shared.enabled = false
        MCPServer.shared.listening = .off
        createFile(claudeURL, contents: "not valid json", mode: 0o600)
        installer.connect(claude)
        expect(!MCPServer.shared.enabled, "failed add leaves server off")
        expect(installer.messageIsError, "failed add sets messageIsError")

        print("MCPAgentInstallerTests: \(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }
}

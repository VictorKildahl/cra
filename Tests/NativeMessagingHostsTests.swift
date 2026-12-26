import Dispatch
import Foundation
import os

// Harness-local stand-ins for app types referenced by Sources/Cra/Services/NativeMessagingHosts.swift.
enum AppPaths {
    private struct State {
        var supportDir: URL = {
            guard let path = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] else {
                fatalError("NativeMessagingHosts tests require CRA_DATA_DIR")
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }()
        var fileAccessHook: (@Sendable (String, String) -> Void)?
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static var supportDir: URL {
        get { state.withLock { $0.supportDir } }
        set { state.withLock { $0.supportDir = newValue } }
    }

    static func setFileAccessHook(_ hook: (@Sendable (String, String) -> Void)?) {
        state.withLock { $0.fileAccessHook = hook }
    }

    static func file(_ name: String) -> URL {
        let queueLabel = String(cString: __dispatch_queue_get_label(nil))
        let (dir, hook) = state.withLock { ($0.supportDir, $0.fileAccessHook) }
        hook?(name, queueLabel)
        return dir.appendingPathComponent(name)
    }
}

struct ImportSource: Sendable {
    enum Kind: Sendable {
        case chromium, arc, dia, firefox
    }

    let id: String
    let kind: Kind
    let dataDir: URL

    var otherBrowser: OtherBrowserData.Browser {
        let manifests = [.chromium, .arc, .dia].contains(kind)
            ? dataDir.appendingPathComponent("NativeMessagingHosts", isDirectory: true).path
            : nil
        return OtherBrowserData.Browser(id: id, folder: dataDir.path, nativeMessagingHosts: manifests)
    }

    private static let stored = OSAllocatedUnfairLock(initialState: [ImportSource]())

    static var allCases: [ImportSource] {
        get { stored.withLock { $0 } }
        set { stored.withLock { $0 = newValue } }
    }
}

enum CraLog {
    static func note(_ message: String) {}
}

@main
enum NativeMessagingHostsTests {
    private static let relinkQueueLabel = "dk.kildahl.cra.native-messaging-hosts"
    private static var checks = 0
    private static var failures: [String] = []
    private static let fm = FileManager.default

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            failures.append(message)
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        }
    }

    private static func baseDir() -> URL {
        guard let path = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] else {
            fatalError("NativeMessagingHosts tests require CRA_DATA_DIR")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private struct Sandbox {
        let root: URL
        let support: URL
        let profile: URL
        let dest: URL
        let browsers: URL

        init(_ name: String) throws {
            root = NativeMessagingHostsTests.baseDir().appendingPathComponent(name, isDirectory: true)
            support = root.appendingPathComponent("support", isDirectory: true)
            profile = root.appendingPathComponent("profile", isDirectory: true)
            dest = profile.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            browsers = root.appendingPathComponent("browsers", isDirectory: true)
            try? fm.removeItem(at: root)
            try fm.createDirectory(at: support, withIntermediateDirectories: true)
            try fm.createDirectory(at: profile, withIntermediateDirectories: true)
            try fm.createDirectory(at: browsers, withIntermediateDirectories: true)
            AppPaths.setFileAccessHook(nil)
            AppPaths.supportDir = support
            ImportSource.allCases = []
        }

        func makeBrowser(id: String, kind: ImportSource.Kind = .chromium) throws -> (source: ImportSource, hostsDir: URL) {
            let dir = browsers.appendingPathComponent(id, isDirectory: true)
            let hosts = dir.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            try fm.createDirectory(at: hosts, withIntermediateDirectories: true)
            return (ImportSource(id: id, kind: kind, dataDir: dir), hosts)
        }

        func writeImported(_ ids: [String]) throws {
            let data = try JSONEncoder().encode(ImportedBrowsers(ids: ids))
            try data.write(to: support.appendingPathComponent("imported-browsers.json"), options: .atomic)
        }

        func writeFile(_ url: URL, _ content: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
        }

        func entryExists(at url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) == 0
        }

        func isSymlink(at url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
        }

        func isRegularTarget(at url: URL) -> Bool {
            var info = stat()
            return stat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
        }
    }

    private static func setLocalAgentsEnabled(_ enabled: Bool) {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["mcpEnabled"] = enabled
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    private struct DrainTimeoutError: Error, CustomStringConvertible {
        let sentinelID: String
        var description: String { "timed out draining relinkQueue via sentinel \(sentinelID)" }
    }

    /// Runs `work` after all currently queued work on `relinkQueue` completes by enqueuing a fresh
    /// `recordImport` sentinel whose `link(into:)` creates `dest/<sentinelFile>` before calling
    /// `AppPaths.file("KnownNativeHosts")`.
    private static func drainRelinkQueue(in sandbox: Sandbox, sentinelID: String,
                                         offQueueLabels: OSAllocatedUnfairLock<[String]>) throws {
        let sentinel = try sandbox.makeBrowser(id: sentinelID)
        let manifestName = "com.cra-test.\(sentinelID).json"
        let manifestURL = sentinel.hostsDir.appendingPathComponent(manifestName)
        try sandbox.writeFile(manifestURL, "{\"name\":\"\(sentinelID)\"}")
        ImportSource.allCases = ImportSource.allCases + [sentinel.source]

        let destSentinel = sandbox.dest.appendingPathComponent(manifestName)
        let done = DispatchSemaphore(value: 0)
        let signaled = OSAllocatedUnfairLock(initialState: false)
        AppPaths.setFileAccessHook { name, label in
            if name == "imported-browsers.json", label != relinkQueueLabel {
                offQueueLabels.withLock { $0.append(label) }
            }
            guard name == "KnownNativeHosts" else { return }
            var info = stat()
            guard lstat(destSentinel.path, &info) == 0 else { return }
            let first = signaled.withLock { flag -> Bool in
                if flag { return false }
                flag = true
                return true
            }
            if first { done.signal() }
        }
        defer { AppPaths.setFileAccessHook(nil) }

        NativeMessagingHosts.recordImport(from: sentinel.source, into: sandbox.profile)
        let result = done.wait(timeout: .now() + .seconds(60))
        expect(result == .success, "timed out draining relinkQueue via sentinel \(sentinelID)")
        if result != .success {
            // Stop immediately rather than swapping AppPaths.supportDir under still-queued relinkQueue work.
            throw DrainTimeoutError(sentinelID: sentinelID)
        }
    }

    private static func testDanglingSymlinkDoesNotShadowLaterBrowser() throws {
        let sb = try Sandbox("dangling-shadows-browser")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        let arc = try sb.makeBrowser(id: "arc", kind: .arc)
        ImportSource.allCases = [chrome.source, arc.source]
        try sb.writeImported(["chrome", "arc"])

        let name = "com.cra-test.shadow.json"
        let missing = sb.root.appendingPathComponent("does-not-exist.json")
        try fm.createSymbolicLink(at: chrome.hostsDir.appendingPathComponent(name), withDestinationURL: missing)
        let arcManifest = arc.hostsDir.appendingPathComponent(name)
        try sb.writeFile(arcManifest, "{\"source\":\"arc\"}")

        NativeMessagingHosts.link(into: sb.profile)

        let linked = sb.dest.appendingPathComponent(name)
        expect(sb.isSymlink(at: linked), "dangling source should not block linking later browser manifest")
        expect(sb.isRegularTarget(at: linked), "linked manifest should resolve to a reachable regular file")
        let dest = try? fm.destinationOfSymbolicLink(atPath: linked.path)
        expect(dest == arcManifest.path, "expected link to Arc manifest (\(arcManifest.path)), got \(dest ?? "nil")")
        let content = try? String(contentsOf: linked, encoding: .utf8)
        expect(content == "{\"source\":\"arc\"}", "expected Arc manifest contents, got \(content ?? "nil")")
    }

    private static func testDanglingSymlinkDoesNotShadowKnownNativeHostFallback() throws {
        let sb = try Sandbox("dangling-shadows-known-host")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        ImportSource.allCases = [chrome.source]
        try sb.writeImported(["chrome"])

        guard let fixedHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              !fixedHome.isEmpty,
              URL(fileURLWithPath: fixedHome).standardizedFileURL.path == URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path else {
            fatalError("testDanglingSymlinkDoesNotShadowKnownNativeHostFallback requires CFFIXED_USER_HOME == NSHomeDirectory()")
        }
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let helper = home.appendingPathComponent(".claude/chrome/chrome-native-host")
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helper, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let hostFile = KnownNativeHosts.claudeCode.fileName
        let missing = sb.root.appendingPathComponent("missing-claude-manifest.json")
        try fm.createSymbolicLink(at: chrome.hostsDir.appendingPathComponent(hostFile), withDestinationURL: missing)

        setLocalAgentsEnabled(true)
        NativeMessagingHosts.setProfileAccess(MCPProfileAccess())
        NativeMessagingHosts.link(into: sb.profile)

        let linked = sb.dest.appendingPathComponent(hostFile)
        let knownFile = sb.support.appendingPathComponent("KnownNativeHosts").appendingPathComponent(hostFile)
        expect(sb.isRegularTarget(at: linked), "dangling browser manifest must not shadow KnownNativeHosts fallback")
        let dest = try? fm.destinationOfSymbolicLink(atPath: linked.path)
        expect(dest == knownFile.path, "expected Claude Code link to KnownNativeHosts (\(knownFile.path)), got \(dest ?? "nil")")
        let data = try? Data(contentsOf: knownFile)
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        expect(json?["path"] as? String == helper.path, "KnownNativeHosts manifest should point at temp helper \(helper.path)")

        // Negative control: turning localAgents off removes both link and generated copy.
        setLocalAgentsEnabled(false)
        NativeMessagingHosts.link(into: sb.profile)
        expect(!sb.entryExists(at: linked), "Claude Code link should be removed when localAgents is off")
        expect(!sb.entryExists(at: knownFile), "KnownNativeHosts Claude Code copy should be removed when localAgents is off")
        setLocalAgentsEnabled(true)
    }

    private static func testValidSymlinkInEarlierBrowserStillWins() throws {
        let sb = try Sandbox("valid-symlink-first-wins")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        let arc = try sb.makeBrowser(id: "arc", kind: .arc)
        ImportSource.allCases = [chrome.source, arc.source]
        try sb.writeImported(["chrome", "arc"])

        let name = "com.cra-test.first-wins.json"
        let external = sb.root.appendingPathComponent("external-chrome.json")
        try sb.writeFile(external, "{\"source\":\"chrome-symlink\"}")
        let chromeLink = chrome.hostsDir.appendingPathComponent(name)
        try fm.createSymbolicLink(at: chromeLink, withDestinationURL: external)
        try sb.writeFile(arc.hostsDir.appendingPathComponent(name), "{\"source\":\"arc\"}")

        NativeMessagingHosts.link(into: sb.profile)

        let linked = sb.dest.appendingPathComponent(name)
        let dest = try? fm.destinationOfSymbolicLink(atPath: linked.path)
        expect(dest == chromeLink.path, "valid symlink in earlier browser should still win, got \(dest ?? "nil")")
        let content = try? String(contentsOf: linked, encoding: .utf8)
        expect(content == "{\"source\":\"chrome-symlink\"}", "expected content via earlier symlink, got \(content ?? "nil")")
    }

    private static func testPlainUserFileInDestIsPreserved() throws {
        let sb = try Sandbox("preserve-user-file")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        ImportSource.allCases = [chrome.source]
        try sb.writeImported(["chrome"])

        let name = "com.cra-test.user.json"
        let userFile = sb.dest.appendingPathComponent(name)
        try sb.writeFile(userFile, "{\"owner\":\"user\"}")
        try sb.writeFile(chrome.hostsDir.appendingPathComponent(name), "{\"owner\":\"chrome\"}")

        NativeMessagingHosts.link(into: sb.profile)

        expect(sb.entryExists(at: userFile) && !sb.isSymlink(at: userFile), "plain user file in dest must stay a regular file")
        let content = try? String(contentsOf: userFile, encoding: .utf8)
        expect(content == "{\"owner\":\"user\"}", "plain user file contents must be preserved, got \(content ?? "nil")")
    }

    private static func testPreExistingDanglingSymlinkInDestIsRemoved() throws {
        let sb = try Sandbox("remove-stale-dangling-dest")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        ImportSource.allCases = [chrome.source]
        try sb.writeImported(["chrome"])

        let name = "com.cra-test.stale.json"
        let staleLink = sb.dest.appendingPathComponent(name)
        try fm.createDirectory(at: sb.dest, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: staleLink, withDestinationURL: sb.root.appendingPathComponent("gone.json"))
        expect(sb.isSymlink(at: staleLink), "setup: stale dangling link should exist before link()")

        NativeMessagingHosts.link(into: sb.profile)

        expect(!sb.entryExists(at: staleLink), "pre-existing dangling symlink in dest should be removed on link()")
    }

    private static func testNonFileEntriesAndSymlinkCyclesAreSkipped() throws {
        let sb = try Sandbox("skip-non-files-and-cycles")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        let arc = try sb.makeBrowser(id: "arc", kind: .arc)
        ImportSource.allCases = [chrome.source, arc.source]
        try sb.writeImported(["chrome", "arc"])

        // Directory named *.json in earlier browser, valid manifest in later browser.
        try fm.createDirectory(at: chrome.hostsDir.appendingPathComponent("com.cra-test.dir.json", isDirectory: true), withIntermediateDirectories: true)
        let arcDirFallback = arc.hostsDir.appendingPathComponent("com.cra-test.dir.json")
        try sb.writeFile(arcDirFallback, "{\"source\":\"arc-after-dir\"}")

        // Symlink to a directory.
        let someDir = sb.root.appendingPathComponent("some-dir", isDirectory: true)
        try fm.createDirectory(at: someDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: chrome.hostsDir.appendingPathComponent("com.cra-test.dir-link.json"), withDestinationURL: someDir)

        // Two-node symlink cycle in earlier browser, valid manifest for loop-a in later browser.
        let loopA = chrome.hostsDir.appendingPathComponent("com.cra-test.loop-a.json")
        let loopB = chrome.hostsDir.appendingPathComponent("com.cra-test.loop-b.json")
        try fm.createSymbolicLink(atPath: loopA.path, withDestinationPath: loopB.path)
        try fm.createSymbolicLink(atPath: loopB.path, withDestinationPath: loopA.path)
        let arcLoopFallback = arc.hostsDir.appendingPathComponent("com.cra-test.loop-a.json")
        try sb.writeFile(arcLoopFallback, "{\"source\":\"arc-after-loop\"}")

        // Self-referencing symlink cycle.
        let selfLoop = chrome.hostsDir.appendingPathComponent("com.cra-test.self-loop.json")
        try fm.createSymbolicLink(atPath: selfLoop.path, withDestinationPath: selfLoop.path)

        // Regular file in earlier browser.
        let regular = chrome.hostsDir.appendingPathComponent("com.cra-test.regular.json")
        try sb.writeFile(regular, "{\"source\":\"chrome\"}")

        NativeMessagingHosts.link(into: sb.profile)

        expect((try? fm.destinationOfSymbolicLink(atPath: sb.dest.appendingPathComponent("com.cra-test.dir.json").path)) == arcDirFallback.path,
               "directory named *.json must be skipped and must not shadow later browser")
        expect(!sb.entryExists(at: sb.dest.appendingPathComponent("com.cra-test.dir-link.json")),
               "symlink to directory must be skipped")
        expect((try? fm.destinationOfSymbolicLink(atPath: sb.dest.appendingPathComponent("com.cra-test.loop-a.json").path)) == arcLoopFallback.path,
               "symlink cycle must be skipped and must not shadow later browser")
        expect(!sb.entryExists(at: sb.dest.appendingPathComponent("com.cra-test.loop-b.json")),
               "symlink cycle member without fallback must not be linked")
        expect(!sb.entryExists(at: sb.dest.appendingPathComponent("com.cra-test.self-loop.json")),
               "self-referencing symlink cycle must be skipped")
        expect((try? fm.destinationOfSymbolicLink(atPath: sb.dest.appendingPathComponent("com.cra-test.regular.json").path)) == regular.path,
               "regular manifest file should be linked")
    }

    private static func testLegacyLinkMigrationPreserved() throws {
        let sb = try Sandbox("legacy-migration")
        let chrome = try sb.makeBrowser(id: "chrome", kind: .chromium)
        ImportSource.allCases = [chrome.source]
        let manifest = chrome.hostsDir.appendingPathComponent("com.cra-test.legacy.json")
        try sb.writeFile(manifest, "{\"source\":\"legacy\"}")
        try fm.createDirectory(at: sb.dest, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: sb.dest.appendingPathComponent("com.cra-test.legacy.json"), withDestinationURL: manifest)

        NativeMessagingHosts.link(into: sb.profile)

        expect(NativeMessagingHosts.importedBrowsers().contains("chrome"),
               "legacy symlink into Chrome should migrate chrome into imported-browsers.json")
        expect(sb.isRegularTarget(at: sb.dest.appendingPathComponent("com.cra-test.legacy.json")),
               "migrated Chrome manifest should stay linked")
    }

    private final class StartGate: @unchecked Sendable {
        private let condition = NSCondition()
        private let expected: Int
        private var waiting = 0
        private var released = false

        init(expected: Int) { self.expected = expected }

        func arriveAndWait() {
            condition.lock()
            waiting += 1
            if waiting == expected { condition.broadcast() }
            while !released { condition.wait() }
            condition.unlock()
        }

        func waitUntilAllReadyAndRelease() {
            condition.lock()
            while waiting < expected { condition.wait() }
            released = true
            condition.broadcast()
            condition.unlock()
        }
    }

    private static func runBarrier(count: Int, _ body: @escaping @Sendable (Int) -> Void) {
        let gate = StartGate(expected: count)
        let group = DispatchGroup()
        for i in 0..<count {
            group.enter()
            Thread {
                gate.arriveAndWait()
                body(i)
                group.leave()
            }.start()
        }
        gate.waitUntilAllReadyAndRelease()
        group.wait()
    }

    private static func testConcurrentRecordImportSerializesWithoutLostUpdates() throws {
        let sb = try Sandbox("concurrent-record-import")
        try sb.writeImported([])

        let count = 10
        var sources: [ImportSource] = []
        for i in 0..<count {
            let b = try sb.makeBrowser(id: "browser-\(i)")
            try sb.writeFile(b.hostsDir.appendingPathComponent("com.cra-test.browser-\(i).json"), "{\"id\":\(i)}")
            sources.append(b.source)
        }
        ImportSource.allCases = sources

        let offQueueLabels = OSAllocatedUnfairLock(initialState: [String]())
        AppPaths.setFileAccessHook { name, label in
            guard name == "imported-browsers.json", label != relinkQueueLabel else { return }
            offQueueLabels.withLock { $0.append(label) }
        }

        let captured = sources
        let profile = sb.profile
        runBarrier(count: count) { i in
            NativeMessagingHosts.recordImport(from: captured[i], into: profile)
        }

        try drainRelinkQueue(in: sb, sentinelID: "sentinel-concurrent", offQueueLabels: offQueueLabels)
        let wrongLabels = offQueueLabels.withLock { $0 }

        let recorded = Set(NativeMessagingHosts.importedBrowsers().ids)
        let expected = Set((0..<count).map { "browser-\($0)" }).union(["sentinel-concurrent"])
        let missing = expected.subtracting(recorded).sorted()
        expect(missing.isEmpty, "concurrent recordImport lost browser IDs: \(missing)")
        expect(wrongLabels.isEmpty, "recordImport accessed imported-browsers.json off relinkQueue (queues: \(Set(wrongLabels).sorted()))")

        for i in 0..<count {
            let link = sb.dest.appendingPathComponent("com.cra-test.browser-\(i).json")
            expect(sb.isRegularTarget(at: link), "manifest for browser-\(i) should be linked after draining relinkQueue")
        }
    }

    @MainActor
    private static func testRecordImportAndRelinkSerialize() throws {
        let sb = try Sandbox("record-import-vs-relink")
        try sb.writeImported([])

        let count = 8
        var sources: [ImportSource] = []
        for i in 0..<count {
            let b = try sb.makeBrowser(id: "relink-b-\(i)")
            try sb.writeFile(b.hostsDir.appendingPathComponent("com.cra-test.relink-b-\(i).json"), "{\"id\":\(i)}")
            sources.append(b.source)
        }
        ImportSource.allCases = sources
        setLocalAgentsEnabled(true)
        NativeMessagingHosts.setProfileAccess(MCPProfileAccess())

        let offQueueLabels = OSAllocatedUnfairLock(initialState: [String]())
        AppPaths.setFileAccessHook { name, label in
            guard name == "imported-browsers.json", label != relinkQueueLabel else { return }
            offQueueLabels.withLock { $0.append(label) }
        }

        let captured = sources
        let profile = sb.profile
        let clock = ManualScheduler()
        let gate = StartGate(expected: count)
        let group = DispatchGroup()
        for i in 0..<count {
            group.enter()
            Thread {
                gate.arriveAndWait()
                NativeMessagingHosts.recordImport(from: captured[i], into: profile)
                group.leave()
            }.start()
        }
        gate.waitUntilAllReadyAndRelease()
        for _ in 0..<4 {
            NativeMessagingHosts.relink(into: profile, clock: clock)
        }
        group.wait()

        try drainRelinkQueue(in: sb, sentinelID: "sentinel-relink", offQueueLabels: offQueueLabels)
        let wrongLabels = offQueueLabels.withLock { $0 }

        let recorded = Set(NativeMessagingHosts.importedBrowsers().ids)
        let expected = Set((0..<count).map { "relink-b-\($0)" }).union(["sentinel-relink"])
        let missing = expected.subtracting(recorded).sorted()
        expect(missing.isEmpty, "recordImport racing with relink lost browser IDs: \(missing)")
        expect(wrongLabels.isEmpty, "recordImport vs relink accessed imported-browsers.json off relinkQueue (queues: \(Set(wrongLabels).sorted()))")

        for i in 0..<count {
            let link = sb.dest.appendingPathComponent("com.cra-test.relink-b-\(i).json")
            expect(sb.isRegularTarget(at: link), "manifest for relink-b-\(i) should be linked after draining relinkQueue")
        }
    }

    @MainActor
    static func main() {
        do {
            try testDanglingSymlinkDoesNotShadowLaterBrowser()
            try testDanglingSymlinkDoesNotShadowKnownNativeHostFallback()
            try testValidSymlinkInEarlierBrowserStillWins()
            try testPlainUserFileInDestIsPreserved()
            try testPreExistingDanglingSymlinkInDestIsRemoved()
            try testNonFileEntriesAndSymlinkCyclesAreSkipped()
            try testLegacyLinkMigrationPreserved()
            try testConcurrentRecordImportSerializesWithoutLostUpdates()
            try testRecordImportAndRelinkSerialize()
        } catch {
            failures.append("unexpected error: \(error)")
            FileHandle.standardError.write(Data("FAIL: unexpected error: \(error)\n".utf8))
        }

        if !failures.isEmpty {
            FileHandle.standardError.write(Data("NativeMessagingHosts: \(failures.count) of \(checks) checks failed\n".utf8))
            exit(1)
        }
        print("NativeMessagingHosts: \(checks) checks passed")
    }
}

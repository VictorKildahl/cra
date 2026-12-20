import CraCore
import Testing

struct MCPPeerCacheTests {
    private let baseFile = MCPPeerCache.FileIdentity(
        device: 16777234,
        inode: 42001,
        mtimeSec: 1_765_000_000,
        mtimeNsec: 123_456_789,
        size: 8192
    )

    private let approvedEntry = MCPPeerCache.LauncherEntry(
        signer: "team:ABCD123456",
        via: "Terminal",
        signingID: "com.example.agent",
        ancestorAgent: "Claude Code"
    )

    @Test func hitMatchesIdenticalProcessAndExecutable() {
        var cache = MCPPeerCache()
        let key = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000000.500", path: "/usr/local/bin/agent", file: baseFile)
        cache.store(approvedEntry, for: key)
        #expect(cache.launcher(for: key) == approvedEntry)
    }

    @Test func reusedPIDCannotInheritCachedApproval() {
        var cache = MCPPeerCache()
        let original = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000000.500", path: "/usr/local/bin/agent", file: baseFile)
        let reused = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000010.100", path: "/usr/local/bin/agent", file: baseFile)
        cache.store(approvedEntry, for: original)
        #expect(cache.launcher(for: reused) == nil)
    }

    @Test func differentExecutablePathInSamePIDCannotInheritCachedApproval() {
        var cache = MCPPeerCache()
        let original = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000000.500", path: "/usr/local/bin/agent", file: baseFile)
        let execd = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000000.500", path: "/tmp/other-binary", file: baseFile)
        cache.store(approvedEntry, for: original)
        #expect(cache.launcher(for: execd) == nil)
    }

    @Test func replacedExecutableAtSamePathCannotInheritCachedApproval() {
        var cache = MCPPeerCache()
        let original = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000000.500", path: "/usr/local/bin/agent", file: baseFile)
        cache.store(approvedEntry, for: original)

        let replacedFiles = [
            MCPPeerCache.FileIdentity(device: baseFile.device + 1, inode: baseFile.inode, mtimeSec: baseFile.mtimeSec, mtimeNsec: baseFile.mtimeNsec, size: baseFile.size),
            MCPPeerCache.FileIdentity(device: baseFile.device, inode: baseFile.inode + 1, mtimeSec: baseFile.mtimeSec, mtimeNsec: baseFile.mtimeNsec, size: baseFile.size),
            MCPPeerCache.FileIdentity(device: baseFile.device, inode: baseFile.inode, mtimeSec: baseFile.mtimeSec + 1, mtimeNsec: baseFile.mtimeNsec, size: baseFile.size),
            MCPPeerCache.FileIdentity(device: baseFile.device, inode: baseFile.inode, mtimeSec: baseFile.mtimeSec, mtimeNsec: baseFile.mtimeNsec + 1, size: baseFile.size),
            MCPPeerCache.FileIdentity(device: baseFile.device, inode: baseFile.inode, mtimeSec: baseFile.mtimeSec, mtimeNsec: baseFile.mtimeNsec, size: baseFile.size + 1),
        ]
        for mutated in replacedFiles {
            let key = MCPPeerCache.LauncherKey(pid: 512, startTime: "1765000000.500", path: "/usr/local/bin/agent", file: mutated)
            #expect(cache.launcher(for: key) == nil)
        }
    }

    @Test func shellChainOverridesCachedAncestorAgent() {
        let shellOverride = [MCPCommandLine.Process(path: "/bin/zsh", arguments: ["codex", "-c", "cra tabs_list"])]
        #expect(MCPPeerCache.agentName(shellChain: shellOverride, cached: approvedEntry) == "Codex")
        let plainShell = [MCPCommandLine.Process(path: "/bin/zsh", arguments: ["/bin/zsh", "-c", "cra tabs_list"])]
        #expect(MCPPeerCache.agentName(shellChain: plainShell, cached: approvedEntry) == "Claude Code")
    }

    @Test func boundedCacheEvictsPastCapacity() {
        var cache = MCPPeerCache(maxLaunchers: 2, maxAppNames: 2)
        for i in 0..<3 {
            let key = MCPPeerCache.LauncherKey(pid: Int32(100 + i), startTime: "1.0", path: "/bin/a\(i)", file: baseFile)
            cache.store(approvedEntry, for: key)
        }
        #expect(cache.launcherCount == 1)

        let plistA = MCPPeerCache.AppNameKey(bundlePath: "/Applications/A.app", infoPlist: baseFile)
        let plistB = MCPPeerCache.AppNameKey(bundlePath: "/Applications/B.app", infoPlist: baseFile)
        let plistC = MCPPeerCache.AppNameKey(bundlePath: "/Applications/C.app", infoPlist: baseFile)
        cache.storeAppName("A", for: plistA)
        cache.storeAppName("B", for: plistB)
        #expect(cache.appName(for: plistA) == "A")
        let replacedPlistA = MCPPeerCache.AppNameKey(
            bundlePath: "/Applications/A.app",
            infoPlist: MCPPeerCache.FileIdentity(device: baseFile.device, inode: baseFile.inode + 9, mtimeSec: baseFile.mtimeSec, mtimeNsec: baseFile.mtimeNsec, size: baseFile.size)
        )
        #expect(cache.appName(for: replacedPlistA) == nil)
        cache.storeAppName("C", for: plistC)
        #expect(cache.appNameCount == 1)
    }

    @Test func bridgeVerdictCacheKeysOnPathFileAndCDHashAndEvictsPastCapacity() {
        let hashA = "0123456789abcdef0123456789abcdef01234567"
        let hashB = "fedcba9876543210fedcba9876543210fedcba98"
        let otherFile = MCPPeerCache.FileIdentity(
            device: baseFile.device,
            inode: baseFile.inode + 1,
            mtimeSec: baseFile.mtimeSec,
            mtimeNsec: baseFile.mtimeNsec,
            size: baseFile.size
        )
        let entry = MCPPeerCache.BridgeEntry(
            classification: .ownBridge,
            identity: MCPPeerIdentity.CodeIdentity(teamID: "CRATEAM123", signingID: "app.cra.browser", cdhash: hashA, hardened: true)
        )
        var cache = MCPPeerCache(maxBridges: 2)
        let key = MCPPeerCache.BridgeKey(path: "/Applications/Cra.app/Contents/MacOS/Cra", file: baseFile, cdhash: hashA)
        cache.storeBridgeVerdict(entry, for: key)

        #expect(cache.bridgeVerdict(for: key) == entry)
        #expect(cache.bridgeVerdict(for: .init(path: "/tmp/Cra", file: baseFile, cdhash: hashA)) == nil)
        #expect(cache.bridgeVerdict(for: .init(path: key.path, file: otherFile, cdhash: hashA)) == nil)
        #expect(cache.bridgeVerdict(for: .init(path: key.path, file: baseFile, cdhash: hashB)) == nil)

        cache.storeBridgeVerdict(entry, for: .init(path: "/tmp/a", file: baseFile, cdhash: hashA))
        #expect(cache.bridgeCount == 2)
        cache.storeBridgeVerdict(entry, for: .init(path: "/tmp/b", file: baseFile, cdhash: hashB))
        #expect(cache.bridgeCount == 1)
    }
}

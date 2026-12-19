import Foundation

/// Bounded cache for `MCPPeer` launcher signing/ancestor lookups and `.app` display names.
/// Every launcher entry is keyed by `(pid, startTime, path, file)` so neither a reused PID
/// (different `startTime`), an `execve` to another binary (different `path`), nor a binary
/// replaced at the same path (different inode, mtime, or size) can inherit a cached approval.
public struct MCPPeerCache: Sendable {
    public struct FileIdentity: Hashable, Sendable {
        public let device: UInt64
        public let inode: UInt64
        public let mtimeSec: Int64
        public let mtimeNsec: Int64
        public let size: Int64

        public init(device: UInt64, inode: UInt64, mtimeSec: Int64, mtimeNsec: Int64, size: Int64) {
            self.device = device
            self.inode = inode
            self.mtimeSec = mtimeSec
            self.mtimeNsec = mtimeNsec
            self.size = size
        }
    }

    public struct LauncherKey: Hashable, Sendable {
        public let pid: Int32
        public let startTime: String
        public let path: String
        public let file: FileIdentity

        public init(pid: Int32, startTime: String, path: String, file: FileIdentity) {
            self.pid = pid
            self.startTime = startTime
            self.path = path
            self.file = file
        }
    }

    public struct LauncherEntry: Equatable, Sendable {
        public let signer: String
        public let via: String
        public let signingID: String?
        public let ancestorAgent: String?

        public init(signer: String, via: String, signingID: String?, ancestorAgent: String?) {
            self.signer = signer
            self.via = via
            self.signingID = signingID
            self.ancestorAgent = ancestorAgent
        }
    }

    public struct AppNameKey: Hashable, Sendable {
        public let bundlePath: String
        public let infoPlist: FileIdentity?

        public init(bundlePath: String, infoPlist: FileIdentity?) {
            self.bundlePath = bundlePath
            self.infoPlist = infoPlist
        }
    }

    public let maxLaunchers: Int
    public let maxAppNames: Int
    private var launchers: [LauncherKey: LauncherEntry] = [:]
    private var appNames: [AppNameKey: String] = [:]

    public init(maxLaunchers: Int = 64, maxAppNames: Int = 64) {
        self.maxLaunchers = max(1, maxLaunchers)
        self.maxAppNames = max(1, maxAppNames)
    }

    public var launcherCount: Int { launchers.count }
    public var appNameCount: Int { appNames.count }

    public func launcher(for key: LauncherKey) -> LauncherEntry? {
        launchers[key]
    }

    public mutating func store(_ entry: LauncherEntry, for key: LauncherKey) {
        if launchers[key] == nil, launchers.count >= maxLaunchers {
            launchers.removeAll(keepingCapacity: true)
        }
        launchers[key] = entry
    }

    /// Intermediate shells are still inspected per connection so argv[0] overrides
    /// (for example `exec -a codex /bin/zsh`) win over the cached ancestor agent name.
    public static func agentName(shellChain: [MCPCommandLine.Process], cached: LauncherEntry) -> String? {
        MCPCommandLine.agentName(shellChain) ?? cached.ancestorAgent
    }

    public func appName(for key: AppNameKey) -> String? {
        appNames[key]
    }

    public mutating func storeAppName(_ name: String, for key: AppNameKey) {
        if appNames[key] == nil, appNames.count >= maxAppNames {
            appNames.removeAll(keepingCapacity: true)
        }
        appNames[key] = name
    }
}

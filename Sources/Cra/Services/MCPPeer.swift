import AppKit
import Darwin
import Security

/// Who is on the other end of an MCP connection: the program that started the `Cra --mcp`
/// bridge (Claude Code, Cursor…), told apart by its code-signing team (or its path when it
/// isn't signed), and the app it runs in, for the approval prompt.
struct MCPPeer {
    /// Team ID of the launcher's signature, or its executable path.
    let signer: String
    /// The nearest app bundle above the bridge ("Visual Studio Code", "Terminal"), or "".
    let via: String
    /// Executable path of the launcher process, kept for display even when `signer` uses its team.
    let path: String?
    /// Code-signing identifier of the launcher process, when signed.
    let signingID: String?
    /// The launcher process as one run of it, "pid:start time": the agent whose `cra` commands share a kept session
    /// (MCPSessionKeeper). A pid used again later has another start time. "" when it can't be read.
    var launcher = ""
    /// The nearest known agent above the bridge (Claude Code, Codex…), for the pill of a `cra` command. Display only.
    var agent: String?

    @MainActor private static var cache = MCPPeerCache()

    /// The peer of an accepted Unix socket, from its process id (LOCAL_PEERPID).
    @MainActor
    static func of(socket fd: Int32) -> MCPPeer {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else {
            return MCPPeer(signer: "unknown", via: "", path: nil, signingID: nil)
        }
        // The bridge is Cra itself; what launched it is the agent. A shell between them (an agent running
        // `Cra --cli` through `zsh -c`) isn't the agent: its approval would cover every program that starts one.
        let directParent = procInfo(of: pid)
        var launcher = directParent?.ppid ?? pid
        var launcherInfo = procInfo(of: launcher)
        var shellChain: [MCPCommandLine.Process] = []
        var launcherPath = path(of: launcher)
        for _ in 0..<8 {
            guard let shell = launcherPath, MCPCommandLine.isShell(shell),
                  let above = launcherInfo?.ppid, above > 1 else { break }
            shellChain.append(MCPCommandLine.Process(path: shell, arguments: arguments(of: launcher)))
            launcher = above
            launcherInfo = procInfo(of: launcher)
            launcherPath = path(of: launcher)
        }
        let startTime = launcherInfo?.startTime
        let launcherToken = startTime.map { "\(launcher):\($0)" } ?? ""

        // Fast path: cache signing, containing app, and ancestor agent keyed by
        // (pid, startTime, path, fileIdentity). A reused pid changes startTime; execve to another binary
        // changes path; replacing the binary at the same path changes inode/mtime/size; an unlinked
        // executable fails stat and bypasses the cache. Intermediate shells are still inspected per
        // connection so argv[0] overrides (e.g. `exec -a codex /bin/zsh`) still show on the pill.
        if let startTime, let launcherPath, let file = fileIdentity(of: launcherPath) {
            let cacheKey = MCPPeerCache.LauncherKey(pid: launcher, startTime: startTime, path: launcherPath, file: file)
            if let cached = cache.launcher(for: cacheKey) {
                let agent = MCPPeerCache.agentName(shellChain: shellChain, cached: cached)
                return MCPPeer(signer: cached.signer, via: cached.via, path: launcherPath,
                               signingID: cached.signingID, launcher: launcherToken, agent: agent)
            }
            let signing = signingInfo(of: launcher)
            let signer = signing.teamID.map { "team:" + $0 } ?? ("path:" + launcherPath)
            let (via, ancestorAgent) = resolveAncestors(startingAt: launcher, firstPath: launcherPath, firstParent: launcherInfo?.ppid, maxSteps: max(0, 12 - shellChain.count))
            let entry = MCPPeerCache.LauncherEntry(signer: signer, via: via, signingID: signing.identifier, ancestorAgent: ancestorAgent)
            cache.store(entry, for: cacheKey)
            let agent = MCPPeerCache.agentName(shellChain: shellChain, cached: entry)
            return MCPPeer(signer: signer, via: via, path: launcherPath, signingID: signing.identifier,
                           launcher: launcherToken, agent: agent)
        }

        let signing = signingInfo(of: launcher)
        let signer = signing.teamID.map { "team:" + $0 } ?? launcherPath.map { "path:" + $0 } ?? "unknown"
        let (via, ancestorAgent) = resolveAncestors(startingAt: launcher, firstPath: launcherPath, firstParent: launcherInfo?.ppid, maxSteps: max(0, 12 - shellChain.count))
        let agent = MCPCommandLine.agentName(shellChain) ?? ancestorAgent
        return MCPPeer(signer: signer, via: via, path: launcherPath, signingID: signing.identifier,
                       launcher: launcherToken, agent: agent)
    }

    @MainActor
    private static func resolveAncestors(startingAt launcher: pid_t, firstPath: String?, firstParent: pid_t?, maxSteps: Int) -> (via: String, agent: String?) {
        var via = ""
        var chain: [MCPCommandLine.Process] = []
        var current: pid_t? = launcher
        for step in 0..<12 {
            guard let process = current, process > 1 else { break }
            let executable = step == 0 ? firstPath : path(of: process)
            if via.isEmpty, let name = appName(containing: executable) { via = name }
            if step < maxSteps, let executable {
                chain.append(MCPCommandLine.Process(path: executable, arguments: arguments(of: process)))
            }
            current = step == 0 ? firstParent : procInfo(of: process)?.ppid
        }
        return (via, MCPCommandLine.agentName(chain))
    }

    /// Parent pid and start time ("seconds.microseconds" since 1970) in a single sysctl.
    private static func procInfo(of pid: pid_t) -> (ppid: pid_t?, startTime: String?)? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let ppid = info.kp_eproc.e_ppid
        let start = info.kp_proc.p_un.__p_starttime
        let started = start.tv_sec > 0 ? "\(start.tv_sec).\(start.tv_usec)" : nil
        return (ppid > 0 ? ppid : nil, started)
    }

    private static func fileIdentity(of path: String) -> MCPPeerCache.FileIdentity? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return MCPPeerCache.FileIdentity(
            device: UInt64(st.st_dev),
            inode: UInt64(st.st_ino),
            mtimeSec: Int64(st.st_mtimespec.tv_sec),
            mtimeNsec: Int64(st.st_mtimespec.tv_nsec),
            size: Int64(st.st_size)
        )
    }

    /// A process's arguments (KERN_PROCARGS2: argc, the executable path, then argv), at most 4: enough for an
    /// interpreter's script.
    private static func arguments(of pid: pid_t) -> [String] {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }   // the executable path
        while index < size, buffer[index] == 0 { index += 1 }   // its padding
        var result: [String] = []
        while index < size, result.count < min(Int(argc), 4) {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            result.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return result
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func signingInfo(of pid: pid_t) -> (teamID: String?, identifier: String?) {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code else { return (nil, nil) }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return (nil, nil) }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return (nil, nil) }
        let teamID = (dictionary[kSecCodeInfoTeamIdentifier as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let identifier = (dictionary[kSecCodeInfoIdentifier as String] as? String).flatMap {
            ($0.isEmpty || $0 == "-") ? nil : $0
        }
        return (teamID, identifier)
    }

    /// The name of the outermost .app bundle around an executable path.
    @MainActor
    private static func appName(containing path: String?) -> String? {
        guard let path, let range = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<range.lowerBound]) + ".app"
        let key = MCPPeerCache.AppNameKey(bundlePath: bundle, infoPlist: fileIdentity(of: bundle + "/Contents/Info.plist"))
        if let cached = cache.appName(for: key) { return cached }
        let info = Bundle(path: bundle)?.infoDictionary
        let name = info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String
            ?? URL(fileURLWithPath: bundle).deletingPathExtension().lastPathComponent
        cache.storeAppName(name, for: key)
        return name
    }
}

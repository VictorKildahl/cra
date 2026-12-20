import Darwin
import Foundation
import Security

@_silgen_name("csops")
private func csops(_ pid: pid_t, _ ops: UInt32, _ useraddr: UnsafeMutableRawPointer?, _ usersize: Int) -> Int32

@_silgen_name("csops_audittoken")
private func csops_audittoken(
    _ pid: pid_t,
    _ ops: UInt32,
    _ useraddr: UnsafeMutableRawPointer?,
    _ usersize: Int,
    _ token: UnsafeMutablePointer<audit_token_t>
) -> Int32

/// Who is on the other end of an MCP connection: the program that started the `Cra --mcp`
/// bridge (Claude Code, Cursor…), told apart by its verified code-signing team (or its path when it
/// isn't signed), and the app it runs in, for the approval prompt.
struct MCPPeer {
    /// Team ID of the launcher's verified signature, or its executable path.
    let signer: String
    /// The nearest app bundle above the bridge ("Visual Studio Code", "Terminal"), or "".
    let via: String
    /// Executable path of the launcher process, kept for display even when `signer` uses its team.
    let path: String?
    /// Verified code-signing identifier of the launcher process, when signed.
    let signingID: String?
    /// The launcher process as one run of it, "pid:start time": the agent whose `cra` commands share a kept session
    /// (MCPSessionKeeper). A pid used again later has another start time. "" when it can't be read.
    var launcher = ""
    /// The nearest known agent above the bridge (Claude Code, Codex…), for the pill of a `cra` command. Display only.
    var agent: String?

    private static let unknown = MCPPeer(signer: "unknown", via: "", path: nil, signingID: nil)
    private static let csOpsStatus: UInt32 = 0
    private static let csOpsCDHash: UInt32 = 5
    private static let csOpsIdentity: UInt32 = 11
    private static let csOpsTeamID: UInt32 = 14
    private static let csValid: UInt32 = 0x0000_0001
    private static let csRuntime: UInt32 = 0x0001_0000

    private struct CodeInspection {
        let verified: MCPPeerIdentity.CodeIdentity
        let declaredTeamID: String?
        let declaredSigningID: String?
    }

    @MainActor private static var cache = MCPPeerCache()
    @MainActor private static var cachedSelfIdentity: MCPPeerIdentity.CodeIdentity?

    /// The peer of an accepted Unix socket, bound by the kernel's audit token (`LOCAL_PEERTOKEN`).
    @MainActor
    static func of(socket fd: Int32) -> MCPPeer {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == socklen_t(MemoryLayout<audit_token_t>.size) else {
            return unknown
        }
        // XNU audit_token_t layout: val.1 is euid, val.5 is pid (avoids linking libbsm).
        let euid = uid_t(token.val.1)
        let pid = pid_t(bitPattern: token.val.5)
        guard pid > 0, euid == getuid() else { return unknown }

        // Pin the kernel audit_token_t (including pidversion) across PID-based procInfo/path lookups so
        // an exited peer whose PID was reused can never be attributed to the replacement process.
        guard let directKernel = kernelSigning(for: token) else { return unknown }
        let directParent = procInfo(of: pid)
        let directPath = path(of: pid)
        guard auditTokenIsAlive(token) else { return unknown }

        let directFile = directPath.flatMap(fileIdentity(of:))
        let bridgeKey: MCPPeerCache.BridgeKey?
        if directKernel.isValid, let cdhash = directKernel.cdhash, let directPath, let directFile {
            bridgeKey = MCPPeerCache.BridgeKey(path: directPath, file: directFile, cdhash: cdhash)
        } else {
            bridgeKey = nil
        }

        let classification: MCPPeerIdentity.DirectPeerClass
        let directIdentity: MCPPeerIdentity.CodeIdentity
        if let bridgeKey, let cached = cache.bridgeVerdict(for: bridgeKey) {
            classification = cached.classification
            directIdentity = cached.identity
        } else {
            let selfIdentity = currentSelfIdentity()
            let (directCode, guestStatus) = code(for: token)
            let inspection: CodeInspection
            if let directCode {
                inspection = inspectCodeIdentity(of: directCode, fallbackPath: directPath, kernel: directKernel)
            } else if guestStatus == MCPPeerIdentity.noSuchCodeStatus, let directPath {
                inspection = inspectStaticCodeFallback(path: directPath, kernel: directKernel)
            } else {
                return unknown
            }
            let claim = MCPPeerIdentity.DirectPeerClaim(
                verified: inspection.verified,
                declaredTeamID: inspection.declaredTeamID,
                declaredSigningID: inspection.declaredSigningID,
                executablePath: directPath ?? inspection.verified.executablePath,
                executableFile: directFile ?? inspection.verified.executableFile
            )
            classification = MCPPeerIdentity.classifyDirectPeer(selfIdentity: selfIdentity, peer: claim)
            directIdentity = inspection.verified
            if selfIdentity.isValidated, classification != .unverifiedOwnBridge, let bridgeKey {
                cache.storeBridgeVerdict(
                    MCPPeerCache.BridgeEntry(classification: classification, identity: directIdentity),
                    for: bridgeKey
                )
            }
        }

        switch MCPPeerIdentity.directPeerResolution(classification: classification, parentPID: directParent?.ppid) {
        case .unknown:
            return unknown
        case .directPeer:
            // A non-bridge socket client speaks for itself; never walk up to its parent or shell chain.
            let launcherPath = directPath ?? directIdentity.executablePath
            return resolveLauncher(
                pid: pid,
                info: directParent,
                path: launcherPath,
                shellChain: [],
                precomputedIdentity: directIdentity
            )
        case .walkToParent(let parentPID):
            // The bridge is Cra itself; what launched it is the agent. A shell between them (an agent running
            // `Cra --cli` through `zsh -c`) isn't the agent: its approval would cover every program that starts one.
            var launcher = parentPID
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
            return resolveLauncher(
                pid: launcher,
                info: launcherInfo,
                path: launcherPath,
                shellChain: shellChain,
                precomputedIdentity: nil
            )
        }
    }

    @MainActor
    private static func resolveLauncher(
        pid launcher: pid_t,
        info launcherInfo: (ppid: pid_t?, startTime: String?)?,
        path launcherPath: String?,
        shellChain: [MCPCommandLine.Process],
        precomputedIdentity: MCPPeerIdentity.CodeIdentity?
    ) -> MCPPeer {
        let startTime = launcherInfo?.startTime
        let launcherToken = startTime.map { "\(launcher):\($0)" } ?? ""
        let maxAncestorSteps = max(0, 12 - shellChain.count)

        // Fast path: cache signing, containing app, and ancestor agent keyed by
        // (pid, startTime, path, fileIdentity). A reused pid changes startTime; execve to another binary
        // changes path; replacing the binary at the same path changes inode/mtime/size; an unlinked
        // executable fails stat and bypasses the cache. Intermediate shells are still inspected per
        // connection so argv[0] overrides (e.g. `exec -a codex /bin/zsh`) still show on the pill.
        if let startTime, let launcherPath, let file = fileIdentity(of: launcherPath) {
            let before = MCPPeerIdentity.LauncherSnapshot(startTime: startTime, path: launcherPath, file: file)
            let cacheKey = MCPPeerCache.LauncherKey(pid: launcher, startTime: startTime, path: launcherPath, file: file)
            if let cached = cache.launcher(for: cacheKey) {
                let agent = MCPPeerCache.agentName(shellChain: shellChain, cached: cached)
                return MCPPeer(signer: cached.signer, via: cached.via, path: launcherPath,
                               signingID: cached.signingID, launcher: launcherToken, agent: agent)
            }
            let identity = precomputedIdentity ?? signingInfo(of: launcher, fallbackPath: launcherPath)
            let signer = MCPPeerIdentity.verifiedSigner(teamID: identity.teamID, path: launcherPath)
            let (via, ancestorAgent) = resolveAncestors(
                startingAt: launcher,
                firstPath: launcherPath,
                firstParent: launcherInfo?.ppid,
                maxSteps: maxAncestorSteps
            )
            // Re-check the process snapshot after signing/ancestor inspection so a mid-lookup exit,
            // PID reuse, execve, or binary swap neither gets cached nor attributed to the old key.
            guard MCPPeerIdentity.launcherUnchanged(before: before, after: launcherSnapshot(of: launcher)) else {
                return unknown
            }
            let entry = MCPPeerCache.LauncherEntry(
                signer: signer,
                via: via,
                signingID: identity.signingID,
                ancestorAgent: ancestorAgent
            )
            cache.store(entry, for: cacheKey)
            let agent = MCPPeerCache.agentName(shellChain: shellChain, cached: entry)
            return MCPPeer(signer: signer, via: via, path: launcherPath, signingID: identity.signingID,
                           launcher: launcherToken, agent: agent)
        }

        if precomputedIdentity == nil, startTime == nil {
            return unknown
        }
        let identity = precomputedIdentity ?? signingInfo(of: launcher, fallbackPath: launcherPath)
        let signer = MCPPeerIdentity.verifiedSigner(teamID: identity.teamID, path: launcherPath)
        let (via, ancestorAgent) = resolveAncestors(
            startingAt: launcher,
            firstPath: launcherPath,
            firstParent: launcherInfo?.ppid,
            maxSteps: maxAncestorSteps
        )
        if precomputedIdentity == nil {
            guard procInfo(of: launcher)?.startTime == startTime else { return unknown }
        }
        let agent = MCPCommandLine.agentName(shellChain) ?? ancestorAgent
        return MCPPeer(signer: signer, via: via, path: launcherPath, signingID: identity.signingID,
                       launcher: launcherToken, agent: agent)
    }

    @MainActor
    private static func currentSelfIdentity() -> MCPPeerIdentity.CodeIdentity {
        if let cachedSelfIdentity { return cachedSelfIdentity }
        let fallbackPath = path(of: getpid()) ?? Bundle.main.executablePath
        let kernel = kernelSigning(ofPID: getpid())
        var selfCode: SecCode?
        let identity: MCPPeerIdentity.CodeIdentity
        let status = SecCodeCopySelf([], &selfCode)
        if status == errSecSuccess, let selfCode {
            identity = inspectCodeIdentity(of: selfCode, fallbackPath: fallbackPath, kernel: kernel).verified
        } else if status == MCPPeerIdentity.noSuchCodeStatus, let fallbackPath, let kernel {
            identity = inspectStaticCodeFallback(path: fallbackPath, kernel: kernel).verified
        } else {
            identity = MCPPeerIdentity.CodeIdentity(
                executablePath: fallbackPath,
                executableFile: fallbackPath.flatMap(fileIdentity(of:))
            )
        }
        // Never pin a failed/unvalidated self-identity for the lifetime of the process.
        if identity.isValidated {
            cachedSelfIdentity = identity
        }
        return identity
    }

    private static func launcherSnapshot(of pid: pid_t) -> MCPPeerIdentity.LauncherSnapshot? {
        guard let info = procInfo(of: pid), let startTime = info.startTime,
              let executablePath = path(of: pid), let file = fileIdentity(of: executablePath) else {
            return nil
        }
        return MCPPeerIdentity.LauncherSnapshot(startTime: startTime, path: executablePath, file: file)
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

    private static func auditTokenIsAlive(_ auditToken: audit_token_t) -> Bool {
        var token = auditToken
        var flags: UInt32 = 0
        let pid = pid_t(bitPattern: token.val.5)
        return withUnsafeMutableBytes(of: &flags) { raw in
            csops_audittoken(pid, csOpsStatus, raw.baseAddress, raw.count, &token)
        } == 0
    }

    private static func kernelSigning(for auditToken: audit_token_t) -> MCPPeerIdentity.KernelSigning? {
        kernelSigning(ofPID: pid_t(bitPattern: auditToken.val.5), auditToken: auditToken)
    }

    private static func kernelSigning(ofPID pid: pid_t) -> MCPPeerIdentity.KernelSigning? {
        kernelSigning(ofPID: pid, auditToken: nil)
    }

    private static func kernelSigning(ofPID pid: pid_t, auditToken: audit_token_t?) -> MCPPeerIdentity.KernelSigning? {
        func call(_ op: UInt32, _ ptr: UnsafeMutableRawPointer?, _ size: Int) -> Int32 {
            if var token = auditToken {
                return csops_audittoken(pid, op, ptr, size, &token)
            }
            return csops(pid, op, ptr, size)
        }
        var flags: UInt32 = 0
        let statusRC = withUnsafeMutableBytes(of: &flags) { raw in
            call(csOpsStatus, raw.baseAddress, raw.count)
        }
        guard statusRC == 0 else { return nil }

        var cdhashBytes = [UInt8](repeating: 0, count: 20)
        let cdhashRC = cdhashBytes.withUnsafeMutableBytes { raw in
            call(csOpsCDHash, raw.baseAddress, raw.count)
        }
        let cdhash = cdhashRC == 0 ? cdhashBytes.map { String(format: "%02x", $0) }.joined() : nil

        var identityBuf = [UInt8](repeating: 0, count: 512)
        let identityRC = identityBuf.withUnsafeMutableBytes { raw in
            call(csOpsIdentity, raw.baseAddress, raw.count)
        }
        let signingID = identityRC == 0 ? decodeCSOpsString(identityBuf) : nil

        var teamBuf = [UInt8](repeating: 0, count: 128)
        let teamRC = teamBuf.withUnsafeMutableBytes { raw in
            call(csOpsTeamID, raw.baseAddress, raw.count)
        }
        let teamID = teamRC == 0 ? decodeCSOpsString(teamBuf) : nil

        return MCPPeerIdentity.KernelSigning(
            isValid: (flags & csValid) != 0,
            teamID: teamID,
            signingID: signingID,
            cdhash: cdhash,
            hardened: (flags & csRuntime) != 0
        )
    }

    /// XNU CS_OPS_IDENTITY / CS_OPS_TEAMID return a big-endian `[type: u32, length: u32, utf8...]`.
    private static func decodeCSOpsString(_ buffer: [UInt8]) -> String? {
        guard buffer.count >= 8 else { return nil }
        let length = (Int(buffer[4]) << 24) | (Int(buffer[5]) << 16) | (Int(buffer[6]) << 8) | Int(buffer[7])
        guard length >= 8, length <= buffer.count else { return nil }
        var end = length
        while end > 8, buffer[end - 1] == 0 { end -= 1 }
        guard end > 8 else { return nil }
        let value = String(decoding: buffer[8..<end], as: UTF8.self)
        return value == "-" ? nil : value
    }

    private static func code(for auditToken: audit_token_t) -> (SecCode?, OSStatus) {
        var token = auditToken
        let data = withUnsafeBytes(of: &token) { Data($0) }
        var guest: SecCode?
        let status = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: data] as CFDictionary, [], &guest)
        guard status == errSecSuccess else {
            return (nil, status)
        }
        return (guest, status)
    }

    private static func signingInfo(of pid: pid_t, fallbackPath: String?) -> MCPPeerIdentity.CodeIdentity {
        let kernel = kernelSigning(ofPID: pid)
        var guest: SecCode?
        let status = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &guest)
        if status == errSecSuccess, let guest {
            return inspectCodeIdentity(of: guest, fallbackPath: fallbackPath, kernel: kernel).verified
        }
        if status == MCPPeerIdentity.noSuchCodeStatus, let fallbackPath, let kernel {
            return inspectStaticCodeFallback(path: fallbackPath, kernel: kernel).verified
        }
        return MCPPeerIdentity.CodeIdentity(
            executablePath: fallbackPath,
            executableFile: fallbackPath.flatMap(fileIdentity(of:))
        )
    }

    private static func inspectStaticCodeFallback(
        path: String,
        kernel: MCPPeerIdentity.KernelSigning
    ) -> CodeInspection {
        let file = fileIdentity(of: path)
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode,
              let dictionary = signingDictionary(of: staticCode) else {
            return CodeInspection(
                verified: MCPPeerIdentity.CodeIdentity(executablePath: path, executableFile: file),
                declaredTeamID: kernel.teamID,
                declaredSigningID: kernel.signingID
            )
        }
        let rawTeamID = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        let rawIdentifier = (dictionary[kSecCodeInfoIdentifier as String] as? String).flatMap {
            ($0.isEmpty || $0 == "-") ? nil : $0
        }
        let staticTeamValid = rawTeamID.flatMap(MCPPeerIdentity.teamRequirement(for:))
            .map { staticValidityMatches(staticCode, requirement: $0) } ?? false
        let recoveredTeam = MCPPeerIdentity.recoverUpdatedOnDiskTeam(
            dynamicValidityStatus: MCPPeerIdentity.noSuchCodeStatus,
            kernel: kernel,
            staticTeamID: rawTeamID,
            staticSigningID: rawIdentifier,
            staticTeamValid: staticTeamValid
        )
        let verified = MCPPeerIdentity.CodeIdentity(
            teamID: recoveredTeam,
            signingID: recoveredTeam != nil ? (kernel.signingID ?? rawIdentifier) : nil,
            cdhash: recoveredTeam != nil ? kernel.cdhash : nil,
            hardened: recoveredTeam != nil ? kernel.hardened : false,
            executablePath: path,
            executableFile: file
        )
        return CodeInspection(
            verified: verified,
            declaredTeamID: kernel.teamID ?? rawTeamID,
            declaredSigningID: kernel.signingID ?? rawIdentifier
        )
    }

    private static func signingDictionary(of staticCode: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    private static func inspectCodeIdentity(
        of code: SecCode,
        fallbackPath: String?,
        kernel: MCPPeerIdentity.KernelSigning?
    ) -> CodeInspection {
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode,
              let dictionary = signingDictionary(of: staticCode) else {
            return CodeInspection(
                verified: MCPPeerIdentity.CodeIdentity(
                    executablePath: fallbackPath,
                    executableFile: fallbackPath.flatMap(fileIdentity(of:))
                ),
                declaredTeamID: kernel?.teamID,
                declaredSigningID: kernel?.signingID
            )
        }

        let rawTeamID = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        let rawIdentifier = (dictionary[kSecCodeInfoIdentifier as String] as? String).flatMap {
            ($0.isEmpty || $0 == "-") ? nil : $0
        }
        var recoveredFromDisk = false
        let verifiedTeamID: String? = rawTeamID.flatMap { candidate in
            guard let requirement = MCPPeerIdentity.teamRequirement(for: candidate) else { return nil }
            let status = validityStatus(code, requirement: requirement)
            if status == errSecSuccess { return candidate }
            if let kernel,
               status == MCPPeerIdentity.staticCodeChangedStatus || status == MCPPeerIdentity.noSuchCodeStatus {
                let staticValid = staticValidityMatches(staticCode, requirement: requirement)
                if let recovered = MCPPeerIdentity.recoverUpdatedOnDiskTeam(
                    dynamicValidityStatus: status,
                    kernel: kernel,
                    staticTeamID: candidate,
                    staticSigningID: rawIdentifier,
                    staticTeamValid: staticValid
                ) {
                    recoveredFromDisk = true
                    return recovered
                }
            }
            return nil
        }

        let verifiedCDHash: String?
        if verifiedTeamID != nil {
            verifiedCDHash = kernel?.isValid == true ? kernel?.cdhash : nil
        } else {
            let rawCDHash = (dictionary[kSecCodeInfoUnique as String] as? Data).map { data in
                data.map { String(format: "%02x", $0) }.joined()
            }
            verifiedCDHash = rawCDHash.flatMap { candidate in
                guard let requirement = MCPPeerIdentity.cdhashRequirement(for: candidate),
                      validityStatus(code, requirement: requirement) == errSecSuccess else {
                    return nil
                }
                return candidate
            }
        }

        let flags = (dictionary[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let hardened = recoveredFromDisk ? (kernel?.hardened ?? false) : (flags & SecCodeSignatureFlags.runtime.rawValue) != 0

        let verifiedIdentifier: String?
        if recoveredFromDisk {
            verifiedIdentifier = kernel?.signingID ?? rawIdentifier
        } else {
            let trustedIdentifier = verifiedTeamID != nil
                || verifiedCDHash != nil
                || validityStatus(code, requirement: "anchor apple") == errSecSuccess
            verifiedIdentifier = trustedIdentifier ? rawIdentifier : nil
        }

        let executablePath = fallbackPath ?? (dictionary[kSecCodeInfoMainExecutable as String] as? URL)?.path
        let verified = MCPPeerIdentity.CodeIdentity(
            teamID: verifiedTeamID,
            signingID: verifiedIdentifier,
            cdhash: verifiedCDHash,
            hardened: hardened,
            executablePath: executablePath,
            executableFile: executablePath.flatMap(fileIdentity(of:))
        )
        return CodeInspection(
            verified: verified,
            declaredTeamID: kernel?.teamID ?? rawTeamID,
            declaredSigningID: kernel?.signingID ?? rawIdentifier
        )
    }

    private static func validityStatus(_ code: SecCode, requirement string: String) -> OSStatus {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(string as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            return errSecCSReqInvalid
        }
        return SecCodeCheckValidity(code, [], requirement)
    }

    private static func staticValidityMatches(_ staticCode: SecStaticCode, requirement string: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(string as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            return false
        }
        return SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess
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

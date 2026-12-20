import Foundation

/// Pure caller-identity decisions for `MCPPeer`: validates signing fields before building
/// `SecRequirement` strings, decides whether a direct Unix-socket peer is Cra's own bridge,
/// and verifies that a launcher snapshot stayed unchanged across signing and ancestor lookup.
public enum MCPPeerIdentity {
    public struct CodeIdentity: Equatable, Sendable {
        public let teamID: String?
        public let signingID: String?
        public let cdhash: String?
        public let hardened: Bool
        public let executablePath: String?
        public let executableFile: MCPPeerCache.FileIdentity?

        public var isValidated: Bool {
            teamID != nil || cdhash != nil
        }

        public init(
            teamID: String? = nil,
            signingID: String? = nil,
            cdhash: String? = nil,
            hardened: Bool = false,
            executablePath: String? = nil,
            executableFile: MCPPeerCache.FileIdentity? = nil
        ) {
            self.teamID = teamID
            self.signingID = signingID
            self.cdhash = cdhash
            self.hardened = hardened
            self.executablePath = executablePath
            self.executableFile = executableFile
        }
    }

    public struct LauncherSnapshot: Equatable, Sendable {
        public let startTime: String
        public let path: String
        public let file: MCPPeerCache.FileIdentity

        public init(startTime: String, path: String, file: MCPPeerCache.FileIdentity) {
            self.startTime = startTime
            self.path = path
            self.file = file
        }
    }

    public struct KernelSigning: Equatable, Sendable {
        public let isValid: Bool
        public let teamID: String?
        public let signingID: String?
        public let cdhash: String?
        public let hardened: Bool

        public init(
            isValid: Bool,
            teamID: String? = nil,
            signingID: String? = nil,
            cdhash: String? = nil,
            hardened: Bool = false
        ) {
            self.isValid = isValid
            self.teamID = teamID
            self.signingID = signingID
            self.cdhash = cdhash
            self.hardened = hardened
        }
    }

    public struct DirectPeerClaim: Equatable, Sendable {
        public let verified: CodeIdentity
        public let declaredTeamID: String?
        public let declaredSigningID: String?
        public let executablePath: String?
        public let executableFile: MCPPeerCache.FileIdentity?

        public init(
            verified: CodeIdentity,
            declaredTeamID: String? = nil,
            declaredSigningID: String? = nil,
            executablePath: String? = nil,
            executableFile: MCPPeerCache.FileIdentity? = nil
        ) {
            self.verified = verified
            self.declaredTeamID = declaredTeamID
            self.declaredSigningID = declaredSigningID
            self.executablePath = executablePath
            self.executableFile = executableFile
        }
    }

    public enum DirectPeerClass: Equatable, Sendable {
        case ownBridge
        case unverifiedOwnBridge
        case externalPeer
    }

    public enum DirectPeerResolution: Equatable, Sendable {
        case walkToParent(Int32)
        case unknown
        case directPeer
    }

    public static let staticCodeChangedStatus: Int32 = -67034 // errSecCSStaticCodeChanged
    public static let noSuchCodeStatus: Int32 = -67049 // errSecCSNoSuchCode

    /// Team IDs are interpolated into a `SecRequirement` literal; accept only ASCII alphanumerics.
    public static func isValidTeamID(_ teamID: String) -> Bool {
        guard !teamID.isEmpty, teamID.count <= 32 else { return false }
        return teamID.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
        }
    }

    /// CDHashes are interpolated into a `cdhash H"..."` requirement; accept only even-length hex.
    public static func isValidCDHash(_ hex: String) -> Bool {
        guard hex.count >= 40, hex.count <= 128, hex.count.isMultiple(of: 2) else { return false }
        return hex.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x46)
                || (byte >= 0x61 && byte <= 0x66)
        }
    }

    public static func teamRequirement(for teamID: String) -> String? {
        guard isValidTeamID(teamID) else { return nil }
        return "anchor apple generic and (certificate leaf[subject.OU] = \"\(teamID)\" or certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
    }

    public static func cdhashRequirement(for hex: String) -> String? {
        guard isValidCDHash(hex) else { return nil }
        return "cdhash H\"\(hex.lowercased())\""
    }

    public static func verifiedSigner(teamID: String?, path: String?) -> String {
        if let teamID, isValidTeamID(teamID) {
            return "team:" + teamID
        }
        if let path, !path.isEmpty {
            return "path:" + path
        }
        return "unknown"
    }

    /// Only Cra's own bridge is allowed to pass attribution up to its parent process.
    /// When Cra itself is team-signed, never fall back to matching path or file identity.
    public static func isOwnBridge(selfIdentity: CodeIdentity, peerIdentity: CodeIdentity) -> Bool {
        if let selfTeam = selfIdentity.teamID, isValidTeamID(selfTeam) {
            guard peerIdentity.teamID == selfTeam else { return false }
            if let selfID = selfIdentity.signingID {
                guard peerIdentity.signingID == selfID else { return false }
            }
            if selfIdentity.hardened {
                guard peerIdentity.hardened else { return false }
            }
            return true
        }
        if let selfHash = selfIdentity.cdhash, isValidCDHash(selfHash) {
            return peerIdentity.cdhash?.lowercased() == selfHash.lowercased()
        }
        if let selfPath = selfIdentity.executablePath, !selfPath.isEmpty,
           let selfFile = selfIdentity.executableFile {
            return peerIdentity.executablePath == selfPath && peerIdentity.executableFile == selfFile
        }
        return false
    }

    /// Recovers a team ID after an in-place update on disk when the kernel confirms the running
    /// process is still valid, its team (and signing ID when both exist) match the on-disk binary,
    /// and the on-disk static code satisfies the Apple-anchored team requirement.
    public static func recoverUpdatedOnDiskTeam(
        dynamicValidityStatus: Int32,
        kernel: KernelSigning,
        staticTeamID: String?,
        staticSigningID: String?,
        staticTeamValid: Bool
    ) -> String? {
        guard dynamicValidityStatus == staticCodeChangedStatus
            || dynamicValidityStatus == noSuchCodeStatus else {
            return nil
        }
        guard kernel.isValid,
              let team = staticTeamID,
              isValidTeamID(team),
              kernel.teamID == team,
              staticTeamValid else {
            return nil
        }
        if let kernelID = kernel.signingID, !kernelID.isEmpty,
           let staticID = staticSigningID, !staticID.isEmpty,
           kernelID != staticID {
            return nil
        }
        return team
    }

    /// True when any verified or declared attribute links a direct socket peer to Cra's own bridge,
    /// ensuring an unverified bridge never falls through to `.directPeer`.
    public static func looksLikeOwnBridge(selfIdentity: CodeIdentity, peer: DirectPeerClaim) -> Bool {
        if let selfTeam = selfIdentity.teamID, isValidTeamID(selfTeam),
           peer.verified.teamID == selfTeam || peer.declaredTeamID == selfTeam {
            return true
        }
        if let selfID = selfIdentity.signingID, !selfID.isEmpty,
           peer.verified.signingID == selfID || peer.declaredSigningID == selfID {
            return true
        }
        if let selfPath = selfIdentity.executablePath, !selfPath.isEmpty,
           peer.executablePath == selfPath {
            return true
        }
        if let selfFile = selfIdentity.executableFile,
           peer.executableFile == selfFile {
            return true
        }
        return false
    }

    public static func classifyDirectPeer(selfIdentity: CodeIdentity, peer: DirectPeerClaim) -> DirectPeerClass {
        if isOwnBridge(selfIdentity: selfIdentity, peerIdentity: peer.verified) {
            return .ownBridge
        }
        if looksLikeOwnBridge(selfIdentity: selfIdentity, peer: peer) {
            return .unverifiedOwnBridge
        }
        return .externalPeer
    }

    /// A verified bridge with no real parent (e.g. reparented to `launchd` PID 1) and any
    /// unverified bridge candidate fail closed so Cra's own bridge can never become an agent.
    public static func directPeerResolution(classification: DirectPeerClass, parentPID: Int32?) -> DirectPeerResolution {
        switch classification {
        case .ownBridge:
            guard let parentPID, parentPID > 1 else { return .unknown }
            return .walkToParent(parentPID)
        case .unverifiedOwnBridge:
            return .unknown
        case .externalPeer:
            return .directPeer
        }
    }

    /// Reject cached results if the launcher exited, changed start time, exec'd, or swapped binaries.
    public static func launcherUnchanged(before: LauncherSnapshot, after: LauncherSnapshot?) -> Bool {
        after == before
    }
}

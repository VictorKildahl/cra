import CraCore
import Testing

struct MCPPeerIdentityTests {
    private let fileA = MCPPeerCache.FileIdentity(
        device: 1,
        inode: 1001,
        mtimeSec: 1_765_000_000,
        mtimeNsec: 10,
        size: 4096
    )

    private let fileB = MCPPeerCache.FileIdentity(
        device: 1,
        inode: 1002,
        mtimeSec: 1_765_000_000,
        mtimeNsec: 10,
        size: 4096
    )

    private let validHash = "0123456789abcdef0123456789abcdef01234567"

    @Test func teamIDValidationRejectsEmptyOverlongAndSyntaxInjection() {
        let cases: [(String, Bool)] = [
            ("ABCD123456", true),
            ("a", true),
            (String(repeating: "Z", count: 32), true),
            ("", false),
            (String(repeating: "Z", count: 33), false),
            ("ABCD\" or true", false),
            ("ABCD-1234", false),
            ("ABCD 1234", false),
            ("ABCD\n1234", false),
            ("é123456", false),
        ]
        for (input, expected) in cases {
            #expect(MCPPeerIdentity.isValidTeamID(input) == expected, "\(input)")
            if expected {
                #expect(
                    MCPPeerIdentity.teamRequirement(for: input)
                        == "anchor apple generic and (certificate leaf[subject.OU] = \"\(input)\" or certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
                )
            } else {
                #expect(MCPPeerIdentity.teamRequirement(for: input) == nil)
            }
        }
    }

    @Test func cdhashValidationAcceptsOnlyEvenLengthASCIIHex() {
        let upper = validHash.uppercased()
        let maxHash = String(repeating: "a", count: 128)
        let cases: [(String, Bool)] = [
            (validHash, true),
            (upper, true),
            (maxHash, true),
            ("", false),
            (String(repeating: "a", count: 38), false),
            (String(repeating: "a", count: 41), false),
            (String(repeating: "a", count: 130), false),
            (String(repeating: "g", count: 40), false),
            (validHash + "\"", false),
        ]
        for (input, expected) in cases {
            #expect(MCPPeerIdentity.isValidCDHash(input) == expected, "\(input)")
            if expected {
                #expect(MCPPeerIdentity.cdhashRequirement(for: input) == "cdhash H\"\(input.lowercased())\"")
            } else {
                #expect(MCPPeerIdentity.cdhashRequirement(for: input) == nil)
            }
        }
    }

    @Test func verifiedSignerRequiresValidTeamBeforePathFallback() {
        #expect(MCPPeerIdentity.verifiedSigner(teamID: "ABCD123456", path: "/Applications/Foo") == "team:ABCD123456")
        #expect(MCPPeerIdentity.verifiedSigner(teamID: "BAD\"TEAM", path: "/Applications/Foo") == "path:/Applications/Foo")
        #expect(MCPPeerIdentity.verifiedSigner(teamID: nil, path: "/Applications/Foo") == "path:/Applications/Foo")
        #expect(MCPPeerIdentity.verifiedSigner(teamID: nil, path: "") == "unknown")
        #expect(MCPPeerIdentity.verifiedSigner(teamID: nil, path: nil) == "unknown")
    }

    @Test func ownBridgeTeamSignedRequiresExactTeamSigningIDAndHardened() {
        let selfTeam = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            cdhash: validHash,
            hardened: true,
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileA
        )

        #expect(MCPPeerIdentity.isOwnBridge(selfIdentity: selfTeam, peerIdentity: selfTeam))

        // Different cdhash is allowed when team, signingID, and hardened runtime all match (e.g. update).
        let updatedBridge = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            cdhash: "fedcba9876543210fedcba9876543210fedcba98",
            hardened: true,
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileB
        )
        #expect(MCPPeerIdentity.isOwnBridge(selfIdentity: selfTeam, peerIdentity: updatedBridge))

        // Team-signed self must never downgrade to matching path/file when team/id/hardened fail.
        let wrongTeamSameFile = MCPPeerIdentity.CodeIdentity(
            teamID: "EVILTEAM99",
            signingID: "app.cra.browser",
            cdhash: validHash,
            hardened: true,
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileA
        )
        let wrongSigningID = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "com.evil.helper",
            cdhash: validHash,
            hardened: true,
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileA
        )
        let unhardened = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            cdhash: validHash,
            hardened: false,
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileA
        )
        #expect(!MCPPeerIdentity.isOwnBridge(selfIdentity: selfTeam, peerIdentity: wrongTeamSameFile))
        #expect(!MCPPeerIdentity.isOwnBridge(selfIdentity: selfTeam, peerIdentity: wrongSigningID))
        #expect(!MCPPeerIdentity.isOwnBridge(selfIdentity: selfTeam, peerIdentity: unhardened))

        // Non-hardened team-signed self still matches non-hardened peer with same team and signingID.
        let selfNonHardened = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            hardened: false
        )
        let peerNonHardened = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            hardened: false
        )
        #expect(MCPPeerIdentity.isOwnBridge(selfIdentity: selfNonHardened, peerIdentity: peerNonHardened))
    }

    @Test func ownBridgeCDHashAndFileFallbackFailClosed() {
        let selfByHash = MCPPeerIdentity.CodeIdentity(cdhash: validHash, executablePath: "/tmp/cra", executableFile: fileA)
        #expect(MCPPeerIdentity.isOwnBridge(
            selfIdentity: selfByHash,
            peerIdentity: MCPPeerIdentity.CodeIdentity(cdhash: validHash.uppercased(), executablePath: "/other", executableFile: fileB)
        ))
        #expect(!MCPPeerIdentity.isOwnBridge(
            selfIdentity: selfByHash,
            peerIdentity: MCPPeerIdentity.CodeIdentity(cdhash: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", executablePath: "/tmp/cra", executableFile: fileA)
        ))

        let selfByFile = MCPPeerIdentity.CodeIdentity(executablePath: "/tmp/cra", executableFile: fileA)
        #expect(MCPPeerIdentity.isOwnBridge(
            selfIdentity: selfByFile,
            peerIdentity: MCPPeerIdentity.CodeIdentity(executablePath: "/tmp/cra", executableFile: fileA)
        ))
        #expect(!MCPPeerIdentity.isOwnBridge(
            selfIdentity: selfByFile,
            peerIdentity: MCPPeerIdentity.CodeIdentity(executablePath: "/tmp/cra", executableFile: fileB)
        ))
        #expect(!MCPPeerIdentity.isOwnBridge(
            selfIdentity: selfByFile,
            peerIdentity: MCPPeerIdentity.CodeIdentity(executablePath: "/tmp/other", executableFile: fileA)
        ))

        let emptySelf = MCPPeerIdentity.CodeIdentity()
        #expect(!MCPPeerIdentity.isOwnBridge(selfIdentity: emptySelf, peerIdentity: selfByFile))
        #expect(!MCPPeerIdentity.isOwnBridge(selfIdentity: emptySelf, peerIdentity: emptySelf))
    }

    @Test func directPeerResolutionHandlesBridgeOrphanUnverifiedAndNonBridge() {
        #expect(MCPPeerIdentity.directPeerResolution(classification: .ownBridge, parentPID: 4242) == .walkToParent(4242))
        #expect(MCPPeerIdentity.directPeerResolution(classification: .ownBridge, parentPID: 1) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .ownBridge, parentPID: 0) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .ownBridge, parentPID: nil) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .unverifiedOwnBridge, parentPID: 4242) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .unverifiedOwnBridge, parentPID: 1) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .unverifiedOwnBridge, parentPID: nil) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .externalPeer, parentPID: 4242) == .directPeer)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .externalPeer, parentPID: 1) == .directPeer)
        #expect(MCPPeerIdentity.directPeerResolution(classification: .externalPeer, parentPID: nil) == .directPeer)
    }

    @Test func codeIdentityIsValidatedOnlyWithVerifiedTeamOrCDHash() {
        #expect(!MCPPeerIdentity.CodeIdentity().isValidated)
        #expect(!MCPPeerIdentity.CodeIdentity(signingID: "app.cra.browser", executablePath: "/Applications/Cra.app/Contents/MacOS/Cra", executableFile: fileA).isValidated)
        #expect(MCPPeerIdentity.CodeIdentity(teamID: "CRATEAM123").isValidated)
        #expect(MCPPeerIdentity.CodeIdentity(cdhash: validHash).isValidated)
    }

    @Test func unverifiedOwnBridgeNeverClassifiesAsExternalPeer() {
        let selfIdentity = MCPPeerIdentity.CodeIdentity(
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            cdhash: validHash,
            hardened: true,
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileA
        )

        let verifiedPeer = MCPPeerIdentity.DirectPeerClaim(
            verified: selfIdentity,
            declaredTeamID: "CRATEAM123",
            declaredSigningID: "app.cra.browser",
            executablePath: "/Applications/Cra.app/Contents/MacOS/Cra",
            executableFile: fileA
        )
        #expect(MCPPeerIdentity.classifyDirectPeer(selfIdentity: selfIdentity, peer: verifiedPeer) == .ownBridge)

        let failedVerification = MCPPeerIdentity.CodeIdentity()
        let declaredMatches: [MCPPeerIdentity.DirectPeerClaim] = [
            .init(verified: failedVerification, declaredTeamID: "CRATEAM123"),
            .init(verified: failedVerification, declaredSigningID: "app.cra.browser"),
            .init(verified: failedVerification, executablePath: "/Applications/Cra.app/Contents/MacOS/Cra"),
            .init(verified: failedVerification, executableFile: fileA),
            .init(verified: MCPPeerIdentity.CodeIdentity(teamID: "CRATEAM123", signingID: "com.other.helper")),
        ]
        for claim in declaredMatches {
            #expect(MCPPeerIdentity.looksLikeOwnBridge(selfIdentity: selfIdentity, peer: claim))
            #expect(MCPPeerIdentity.classifyDirectPeer(selfIdentity: selfIdentity, peer: claim) == .unverifiedOwnBridge)
            #expect(MCPPeerIdentity.directPeerResolution(classification: .unverifiedOwnBridge, parentPID: 4242) == .unknown)
        }

        let external = MCPPeerIdentity.DirectPeerClaim(
            verified: MCPPeerIdentity.CodeIdentity(teamID: "OTHERTEAM1", signingID: "com.other.cli", hardened: true),
            declaredTeamID: "OTHERTEAM1",
            declaredSigningID: "com.other.cli",
            executablePath: "/usr/local/bin/other",
            executableFile: fileB
        )
        #expect(!MCPPeerIdentity.looksLikeOwnBridge(selfIdentity: selfIdentity, peer: external))
        #expect(MCPPeerIdentity.classifyDirectPeer(selfIdentity: selfIdentity, peer: external) == .externalPeer)
    }

    @Test func teamRequirementIncludesMacAppStoreOID() {
        let req = MCPPeerIdentity.teamRequirement(for: "4973256B67")
        #expect(req?.contains("certificate leaf[subject.OU] = \"4973256B67\"") == true)
        #expect(req?.contains("certificate leaf[field.1.2.840.113635.100.6.1.9] exists") == true)
    }

    @Test func recoverUpdatedOnDiskTeamRequiresMatchingKernelAndStaticTrust() {
        let validKernel = MCPPeerIdentity.KernelSigning(
            isValid: true,
            teamID: "CRATEAM123",
            signingID: "app.cra.browser",
            cdhash: validHash,
            hardened: true
        )
        let cases: [(status: Int32, kernel: MCPPeerIdentity.KernelSigning, staticTeam: String?, staticID: String?, staticValid: Bool, expected: String?)] = [
            (MCPPeerIdentity.staticCodeChangedStatus, validKernel, "CRATEAM123", "app.cra.browser", true, "CRATEAM123"),
            (MCPPeerIdentity.noSuchCodeStatus, validKernel, "CRATEAM123", "app.cra.browser", true, "CRATEAM123"),
            // Nil signingID on either side is allowed when team matches and static code is valid.
            (MCPPeerIdentity.staticCodeChangedStatus, .init(isValid: true, teamID: "CRATEAM123"), "CRATEAM123", "app.cra.browser", true, "CRATEAM123"),
            (MCPPeerIdentity.staticCodeChangedStatus, validKernel, "CRATEAM123", nil, true, "CRATEAM123"),
            // Reject when kernel is invalid.
            (MCPPeerIdentity.staticCodeChangedStatus, .init(isValid: false, teamID: "CRATEAM123", signingID: "app.cra.browser"), "CRATEAM123", "app.cra.browser", true, nil),
            // Reject mismatched or nil kernel teamID.
            (MCPPeerIdentity.staticCodeChangedStatus, .init(isValid: true, teamID: "EVILTEAM99", signingID: "app.cra.browser"), "CRATEAM123", "app.cra.browser", true, nil),
            (MCPPeerIdentity.staticCodeChangedStatus, .init(isValid: true, teamID: nil, signingID: "app.cra.browser"), "CRATEAM123", "app.cra.browser", true, nil),
            // Reject invalid static teamID.
            (MCPPeerIdentity.staticCodeChangedStatus, validKernel, "BAD\"TEAM", "app.cra.browser", true, nil),
            // Reject when Apple-anchored static check failed.
            (MCPPeerIdentity.staticCodeChangedStatus, validKernel, "CRATEAM123", "app.cra.browser", false, nil),
            // Reject mismatched signingID when both present.
            (MCPPeerIdentity.staticCodeChangedStatus, validKernel, "CRATEAM123", "com.evil.helper", true, nil),
            // Reject non-update error codes (-67050 errSecCSReqFailed, -67061 errSecCSSignatureFailed).
            (-67050, validKernel, "CRATEAM123", "app.cra.browser", true, nil),
            (-67061, validKernel, "CRATEAM123", "app.cra.browser", true, nil),
        ]
        for c in cases {
            let result = MCPPeerIdentity.recoverUpdatedOnDiskTeam(
                dynamicValidityStatus: c.status,
                kernel: c.kernel,
                staticTeamID: c.staticTeam,
                staticSigningID: c.staticID,
                staticTeamValid: c.staticValid
            )
            #expect(result == c.expected, "status=\(c.status) kernel=\(c.kernel) staticTeam=\(String(describing: c.staticTeam)) staticID=\(String(describing: c.staticID)) staticValid=\(c.staticValid)")
        }
    }

    @Test func launcherUnchangedDetectsExitReuseExecAndBinarySwap() {
        let before = MCPPeerIdentity.LauncherSnapshot(startTime: "1765000000.10", path: "/usr/local/bin/agent", file: fileA)
        let same = MCPPeerIdentity.LauncherSnapshot(startTime: "1765000000.10", path: "/usr/local/bin/agent", file: fileA)
        let reused = MCPPeerIdentity.LauncherSnapshot(startTime: "1765000001.20", path: "/usr/local/bin/agent", file: fileA)
        let execd = MCPPeerIdentity.LauncherSnapshot(startTime: "1765000000.10", path: "/tmp/other", file: fileA)
        let swapped = MCPPeerIdentity.LauncherSnapshot(startTime: "1765000000.10", path: "/usr/local/bin/agent", file: fileB)

        #expect(MCPPeerIdentity.launcherUnchanged(before: before, after: same))
        #expect(!MCPPeerIdentity.launcherUnchanged(before: before, after: reused))
        #expect(!MCPPeerIdentity.launcherUnchanged(before: before, after: execd))
        #expect(!MCPPeerIdentity.launcherUnchanged(before: before, after: swapped))
        #expect(!MCPPeerIdentity.launcherUnchanged(before: before, after: nil))
    }
}

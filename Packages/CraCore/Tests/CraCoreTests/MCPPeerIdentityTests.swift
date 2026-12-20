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
                        == "anchor apple generic and certificate leaf[subject.OU] = \"\(input)\""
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

    @Test func directPeerResolutionHandlesBridgeOrphanAndNonBridge() {
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: true, parentPID: 4242) == .walkToParent(4242))
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: true, parentPID: 1) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: true, parentPID: 0) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: true, parentPID: nil) == .unknown)
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: false, parentPID: 4242) == .directPeer)
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: false, parentPID: 1) == .directPeer)
        #expect(MCPPeerIdentity.directPeerResolution(isOwnBridge: false, parentPID: nil) == .directPeer)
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

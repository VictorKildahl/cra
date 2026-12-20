import CraCore
import Foundation
import Testing

/// `cra` commands are one connection each: a session they name is kept for a while after each one ends, so the next
/// command finds its windowless pages, split panes and console logs (Ardia's CLI keeps a daemon for the same reason).
@MainActor
struct MCPSessionKeeperTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    private func testKey(_ session: String, clientName: String = "Cra CLI",
                         signer: String = "team:Q6L2SF6YDW", launcher: String = "512:1733500000.25") -> MCPSessionKeeper.SessionKey {
        MCPSessionKeeper.key(clientName: clientName, signer: signer, launcher: launcher, session: session)!
    }

    @Test func aSessionWithoutANameEndsWithItsConnection() {
        var keeper = MCPSessionKeeper()
        let owner = keeper.open()
        let r1 = keeper.close(owner, stopped: false, now: start)
        #expect(r1 == .end)
        #expect(!keeper.isHolding)
    }

    @Test func aNamedSessionIsKeptForTheNextCommand() {
        var keeper = MCPSessionKeeper()
        let key = testKey("k")
        let first = keeper.open()
        let r2 = keeper.join(first, key: key, now: start).owner
        #expect(r2 == first)
        let r3 = keeper.close(first, stopped: false, now: start)
        #expect(r3 == .keep(until: start + MCPSessionKeeper.grace))
        #expect(keeper.isHolding && keeper.isKept(first))
        // The next command with the same key gets the same session back.
        let second = keeper.open()
        #expect(second != first)
        let r4 = keeper.join(second, key: key, now: start + 5).owner
        #expect(r4 == first)
        #expect(!keeper.isKept(first))
        // The first deadline passing now changes nothing: the session is open again.
        let r5 = keeper.expire(first, now: start + 31)
        #expect(!r5)
        let r6 = keeper.close(first, stopped: false, now: start + 40)
        #expect(r6 == .keep(until: start + 40 + MCPSessionKeeper.grace))
        let r7 = keeper.expire(first, now: start + 60)
        #expect(!r7)
        let r8 = keeper.expire(first, now: start + 70)
        #expect(r8)
        #expect(!keeper.isHolding)
        // Gone: the key starts a new session.
        let third = keeper.open()
        let r9 = keeper.join(third, key: key, now: start + 75).owner
        #expect(r9 == third)
    }

    @Test func otherKeysGetSessionsOfTheirOwn() {
        var keeper = MCPSessionKeeper()
        let a = keeper.open(), b = keeper.open()
        let r10 = keeper.join(a, key: testKey("default"), now: start).owner
        #expect(r10 == a)
        let r11 = keeper.join(b, key: testKey("research"), now: start).owner
        #expect(r11 == b)
        _ = keeper.close(a, stopped: false, now: start)
        let c = keeper.open()
        let r12 = keeper.join(c, key: testKey("research"), now: start + 1).owner
        #expect(r12 == b)
    }

    @Test func twoCommandsAtOnceShareTheSessionUntilBothEnd() {
        var keeper = MCPSessionKeeper()
        let key = testKey("k")
        let a = keeper.open()
        _ = keeper.join(a, key: key, now: start)
        let b = keeper.open()
        let r13 = keeper.join(b, key: key, now: start).owner
        #expect(r13 == a)
        let r14 = keeper.close(a, stopped: false, now: start)
        #expect(r14 == .stillOpen)
        let r15 = keeper.close(a, stopped: false, now: start)
        #expect(r15 == .keep(until: start + MCPSessionKeeper.grace))
    }

    @Test func stoppingEndsAKeptSession() {
        var keeper = MCPSessionKeeper()
        let key = testKey("k")
        let a = keeper.open()
        _ = keeper.join(a, key: key, now: start)
        // The pill's Stop while it runs: nothing is kept.
        let r16 = keeper.close(a, stopped: true, now: start)
        #expect(r16 == .end)
        let b = keeper.open()
        let r17 = keeper.join(b, key: key, now: start + 1).owner
        #expect(r17 == b)
        // Stop or Take Over between two commands.
        _ = keeper.close(b, stopped: false, now: start + 2)
        keeper.end(b)
        #expect(!keeper.isHolding && !keeper.expire(b, now: start + 100))
        let c = keeper.open()
        let r18 = keeper.join(c, key: key, now: start + 101).owner
        #expect(r18 == c)
        keeper.removeAll()
        #expect(!keeper.isHolding)
    }

    @Test func aStoppedSessionEndsWithItsLastConnection() {
        // Two commands at once in one session, and the user presses Stop: the session ends when the last of them
        // closes, not when the first does (the other would carry on in a session that had ended).
        var keeper = MCPSessionKeeper()
        let key = testKey("k")
        let a = keeper.open()
        _ = keeper.join(a, key: key, now: start)
        let b = keeper.open()
        _ = keeper.join(b, key: key, now: start)
        let first = keeper.close(a, stopped: true, now: start)
        #expect(first == .stillOpen)
        let last = keeper.close(a, stopped: true, now: start)
        #expect(last == .end)
        #expect(!keeper.isHolding)
    }

    @Test func keptSessionsAreCappedWithoutEvictingOtherCallers() {
        var keeper = MCPSessionKeeper()
        var keptOwners: [UUID] = []
        for index in 0..<MCPSessionKeeper.keptLimit {
            let owner = keeper.open()
            _ = keeper.join(owner, key: testKey("s", launcher: "\(1000 + index):1733500000.25"), now: start)
            let outcome = keeper.closeSession(owner, stopped: false, now: start)
            #expect(outcome.closing == .keep(until: start + MCPSessionKeeper.grace))
            #expect(outcome.evicted.isEmpty)
            keptOwners.append(owner)
        }
        let extra = keeper.open()
        _ = keeper.join(extra, key: testKey("s", launcher: "9999:1733500000.25"), now: start)
        let outcome = keeper.closeSession(extra, stopped: false, now: start)
        #expect(outcome.closing == .end)
        #expect(outcome.evicted.isEmpty)
        for owner in keptOwners { #expect(keeper.isKept(owner)) }
    }

    @Test func crossCallerIsolationAndPerCallerLRUEviction() {
        var keeper = MCPSessionKeeper()
        let agentA = keeper.open()
        _ = keeper.join(agentA, key: testKey("a1", signer: "team:AGENT_A", launcher: "101:1.0"), now: start)
        let aOut = keeper.closeSession(agentA, stopped: false, now: start, grace: 600)
        #expect(aOut.closing == .keep(until: start + 600))

        var agentBOwners: [UUID] = []
        for index in 0..<40 {
            let t = start.addingTimeInterval(Double(index + 1))
            let b = keeper.open()
            _ = keeper.join(b, key: testKey("b\(index)", signer: "team:AGENT_B", launcher: "202:1.0"), now: t)
            let outcome = keeper.closeSession(b, stopped: false, now: t, grace: 600)
            if case .keep = outcome.closing {} else { Issue.record("Expected Agent B session \(index) to keep") }
            if index < MCPSessionKeeper.perCallerKeptLimit {
                #expect(outcome.evicted.isEmpty)
            } else {
                #expect(outcome.evicted == [agentBOwners[index - MCPSessionKeeper.perCallerKeptLimit]])
            }
            agentBOwners.append(b)
            #expect(keeper.isKept(agentA))
        }
        for owner in agentBOwners.prefix(40 - MCPSessionKeeper.perCallerKeptLimit) { #expect(!keeper.isKept(owner)) }
        for owner in agentBOwners.suffix(MCPSessionKeeper.perCallerKeptLimit) { #expect(keeper.isKept(owner)) }

        // Agent A can still keep a second session under its own quota.
        let agentA2 = keeper.open()
        _ = keeper.join(agentA2, key: testKey("a2", signer: "team:AGENT_A", launcher: "101:1.0"), now: start + 50)
        let a2Out = keeper.closeSession(agentA2, stopped: false, now: start + 50, grace: 600)
        #expect(a2Out.closing == .keep(until: start + 650))
        #expect(keeper.isKept(agentA) && keeper.isKept(agentA2))
    }

    @Test func expiredSessionIsNotResurrectedBeforeTimerRuns() {
        var keeper = MCPSessionKeeper()
        let key = testKey("lease")
        let first = keeper.open()
        _ = keeper.join(first, key: key, now: start)
        let closeOut = keeper.closeSession(first, stopped: false, now: start, grace: 30)
        #expect(closeOut.closing == .keep(until: start + 30))

        // Before timer runs, a reconnect at or past `until` must expire `first` and issue a fresh owner.
        let second = keeper.open()
        let joinOut = keeper.join(second, key: key, now: start + 30)
        #expect(joinOut == MCPSessionKeeper.JoinOutcome(owner: second, expired: first))
        #expect(!keeper.isKept(first))
        let expiredAgain = keeper.expire(first, leaseID: closeOut.leaseID, now: start + 35)
        #expect(!expiredAgain)
    }

    @Test func staleLeaseIDAndWakeSweepAndClamping() {
        #expect(MCPSessionKeeper.clampedGrace(-5) == 0)
        #expect(MCPSessionKeeper.clampedGrace(9999) == MCPSessionKeeper.maxGrace)
        #expect(MCPSessionKeeper.clampedGrace(.nan) == MCPSessionKeeper.grace)

        var keeper = MCPSessionKeeper()
        let key = testKey("wake")
        let owner = keeper.open()
        _ = keeper.join(owner, key: key, now: start)
        let firstClose = keeper.closeSession(owner, stopped: false, now: start, grace: 100)
        let second = keeper.open()
        _ = keeper.join(second, key: key, now: start + 10)
        let secondClose = keeper.closeSession(owner, stopped: false, now: start + 10, grace: 100)
        let staleExp = keeper.expire(owner, leaseID: firstClose.leaseID, now: start + 120)
        let activeExp = keeper.expire(owner, leaseID: secondClose.leaseID, now: start + 120)
        #expect(!staleExp && activeExp)

        let sleepOwner = keeper.open()
        _ = keeper.join(sleepOwner, key: testKey("slept"), now: start)
        _ = keeper.closeSession(sleepOwner, stopped: false, now: start, grace: 60)
        let dueBefore = keeper.expireDue(now: start + 59)
        let dueAfter = keeper.expireDue(now: start + 60)
        #expect(dueBefore.isEmpty && dueAfter == [sleepOwner])
        #expect(!keeper.isHolding)
    }

    @Test func theKeyIsTheAgentsNotTheClientsWord() {
        // The client only names a session; who runs it comes from the socket's peer, so another program can't join it.
        let claude = MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: "")
        #expect(claude == MCPSessionKeeper.key(clientName: "cra cli", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: ""))
        #expect(claude != MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "513:1733500000.25", session: ""))
        #expect(claude != MCPSessionKeeper.key(clientName: "Cra CLI", signer: "path:/tmp/x", launcher: "512:1733500000.25", session: ""))
        #expect(claude != MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: "two"))
        #expect(MCPSessionKeeper.key(clientName: "Cra CLI", signer: "x", launcher: "", session: "") == nil)
        #expect(MCPSessionKeeper.key(clientName: "Cra CLI", signer: "x", launcher: "1:2", session: "../etc") == nil)
        #expect(MCPSessionKeeper.isValidName("research-2.b_c"))
        #expect(!MCPSessionKeeper.isValidName("-x") && !MCPSessionKeeper.isValidName(String(repeating: "a", count: 65)))
    }

    @Test func initializeCarriesTheSessionNameAndKeep() {
        let session = MCPSession()
        let line = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"Cra CLI","version":"1.0"},"_meta":{"craSession":"research","craSessionKeep":240}}}"#
        session.receive(Data(line.utf8), perform: { _, _, _ in }, completion: { _ in })
        #expect(session.sessionName == "research")
        #expect(session.sessionKeep == 240)
        let plain = MCPSession()
        plain.receive(Data(line.replacingOccurrences(of: #","_meta":{"craSession":"research","craSessionKeep":240}"#, with: "").utf8), perform: { _, _, _ in }, completion: { _ in })
        #expect(plain.sessionName == nil && plain.sessionKeep == nil)
        let boolKeep = MCPSession()
        boolKeep.receive(Data(line.replacingOccurrences(of: #""craSessionKeep":240"#, with: #""craSessionKeep":true"#).utf8), perform: { _, _, _ in }, completion: { _ in })
        #expect(boolKeep.sessionKeep == nil)
    }

    @Test func protectedSessionsAreSkippedAndNeverEvictedAtPerCallerCap() {
        var keeper = MCPSessionKeeper()
        var owners: [UUID] = []
        for index in 0..<MCPSessionKeeper.perCallerKeptLimit {
            let t = start.addingTimeInterval(Double(index))
            let owner = keeper.open()
            _ = keeper.join(owner, key: testKey("d\(index)", signer: "team:DL", launcher: "77:1.0"), now: t)
            let out = keeper.closeSession(owner, stopped: false, now: t, grace: 600)
            if case .keep = out.closing {} else { Issue.record("Expected session \(index) to keep") }
            owners.append(owner)
        }
        let protectedOldest = owners[0]
        let nextOldest = owners[1]
        let extra17 = keeper.open()
        _ = keeper.join(extra17, key: testKey("d16", signer: "team:DL", launcher: "77:1.0"), now: start + 30)
        let out17 = keeper.closeSession(extra17, stopped: false, now: start + 30, grace: 600, canEvict: { $0 != protectedOldest })
        if case .keep = out17.closing {} else { Issue.record("Expected 17th session to evict nextOldest") }
        #expect(out17.evicted == [nextOldest])
        #expect(keeper.isKept(protectedOldest) && !keeper.isKept(nextOldest) && keeper.isKept(extra17))

        // If every kept session is protected, the 17th session ends without evicting any protected session.
        let extraAllProtected = keeper.open()
        _ = keeper.join(extraAllProtected, key: testKey("d17", signer: "team:DL", launcher: "77:1.0"), now: start + 40)
        let outAllProtected = keeper.closeSession(extraAllProtected, stopped: false, now: start + 40, grace: 600, canEvict: { _ in false })
        #expect(outAllProtected.closing == .end && outAllProtected.evicted.isEmpty)
        #expect(keeper.isKept(protectedOldest) && keeper.isKept(extra17))
    }

    @Test func ownerScopedSessionControlRejectsExpiredAndCrossCallerAndNeverShortensKeepalive() {
        var keeper = MCPSessionKeeper()
        let a = keeper.open()
        _ = keeper.join(a, key: testKey("alpha", clientName: "Cra CLI", signer: "team:A", launcher: "10:1.0"), now: start)
        let initClose = keeper.closeSession(a, stopped: false, now: start, grace: 300)

        let b = keeper.open()
        _ = keeper.join(b, key: testKey("beta", clientName: "Cra CLI", signer: "team:B", launcher: "20:1.0"), now: start)

        // Owner scoping + case-insensitive clientName.
        let listA = keeper.listSessions(clientName: "cra cli", signer: "team:A", launcher: "10:1.0", now: start + 10)
        #expect(listA.count == 1 && listA[0].session == "alpha" && listA[0].state == "kept")
        #expect(keeper.listSessions(clientName: "Cra CLI", signer: "team:B", launcher: "10:1.0", now: start + 10).isEmpty)
        #expect(keeper.resolveOwned(clientName: "Cra CLI", signer: "team:B", launcher: "10:1.0", session: "alpha", now: start + 10) == nil)
        #expect(keeper.resolveOwned(clientName: "cra cli", signer: "team:A", launcher: "10:1.0", session: "alpha", now: start + 10) == a)

        // Calling keepalive with a shorter TTL must not shorten an existing 300s kept session.
        let shortKa = keeper.keepalive(a, now: start + 10, grace: 5)
        #expect(shortKa == .kept(until: start + 300, leaseID: initClose.leaseID!))
        let expNotShortened = keeper.expire(a, leaseID: initClose.leaseID, now: start + 20)
        #expect(!expNotShortened)

        // Cannot close an active connection; keepalive extends open & kept and clamps to maxGrace.
        let closeB = keeper.closeOwned(b, now: start + 10)
        #expect(closeB == .activeConnection)
        let kaB = keeper.keepalive(b, now: start + 10, grace: 9999)
        #expect(kaB == .open(grace: MCPSessionKeeper.maxGrace))
        let kaA = keeper.keepalive(a, now: start + 10, grace: 9999)
        if case .kept(let until, let leaseID) = kaA {
            #expect(until == start + 10 + MCPSessionKeeper.maxGrace)
            let expEarly = keeper.expire(a, leaseID: leaseID, now: start + 100)
            #expect(!expEarly)
        } else {
            Issue.record("Expected kept keepalive result")
        }

        // Expired kept session is rejected by all four control methods even before timer cleanup.
        let expiredTime = start + 10 + MCPSessionKeeper.maxGrace
        #expect(keeper.listSessions(clientName: "Cra CLI", signer: "team:A", launcher: "10:1.0", now: expiredTime).isEmpty)
        #expect(keeper.resolveOwned(clientName: "Cra CLI", signer: "team:A", launcher: "10:1.0", session: "alpha", now: expiredTime) == nil)
        let kaExpired = keeper.keepalive(a, now: expiredTime, grace: 60)
        let closeExpired = keeper.closeOwned(a, now: expiredTime)
        #expect(kaExpired == .notFound && closeExpired == .notFound)

        // Valid idle kept session closes cleanly.
        let closedA = keeper.closeOwned(a, now: start + 20)
        #expect(closedA == .closed && !keeper.isKept(a))
    }

    @Test func endAllEndsOnlyIdleKeptSessionsMatchingPredicate() {
        var keeper = MCPSessionKeeper()
        let keptA = keeper.open()
        _ = keeper.join(keptA, key: testKey("k1", clientName: "Cra CLI", signer: "team:A", launcher: "1:1.0"), now: start)
        _ = keeper.closeSession(keptA, stopped: false, now: start, grace: 60)

        let openA = keeper.open()
        _ = keeper.join(openA, key: testKey("k2", clientName: "Cra CLI", signer: "team:A", launcher: "1:1.0"), now: start)

        let keptB = keeper.open()
        _ = keeper.join(keptB, key: testKey("k3", clientName: "Cra CLI", signer: "team:B", launcher: "2:1.0"), now: start)
        _ = keeper.closeSession(keptB, stopped: false, now: start, grace: 60)

        let ended = keeper.endAll { $0.caller.signer == "team:A" }
        #expect(ended == [keptA])
        #expect(!keeper.isKept(keptA) && keeper.isKept(keptB))
    }

    @Test func privateControlWeakCaptureHasNoRetainCycle() {
        weak var weakSession: MCPSession?
        do {
            let session = MCPSession()
            weakSession = session
            session.privateControl = { [weak session] _, _, done in
                _ = session?.clientName
                done(["content": [["type": "text", "text": "ok"]]])
            }
        }
        #expect(weakSession == nil)
    }

    @Test func sessionNameReturnsNamedSessionAndNilForDefaultOrUnknown() {
        var keeper = MCPSessionKeeper()
        let named = keeper.open()
        _ = keeper.join(named, key: testKey("s2"), now: start)
        let unnamed = keeper.open()
        _ = keeper.join(unnamed, key: testKey(""), now: start)
        let unknown = UUID()

        #expect(keeper.sessionName(for: named) == "s2")
        #expect(keeper.sessionName(for: unnamed) == nil)
        #expect(keeper.sessionName(for: unknown) == nil)
    }

    @Test func evictIdleKeptExpiresDueRespectsAgeOrderLimitAndProtection() {
        var keeper = MCPSessionKeeper()

        // Already expired session (past `grace: 50` at `now = start + 100`, still live at `start + 41`
        // so `closeSession(tooFresh)` does not sweep it early) must be swept first even when canEvict returns false.
        let expired = keeper.open()
        _ = keeper.join(expired, key: testKey("expired"), now: start)
        _ = keeper.closeSession(expired, stopped: false, now: start, grace: 50)

        // Open (connected) session is never evicted.
        let open = keeper.open()
        _ = keeper.join(open, key: testKey("open"), now: start)

        // Protected old kept session is skipped.
        let protectedOld = keeper.open()
        _ = keeper.join(protectedOld, key: testKey("protected"), now: start + 1)
        _ = keeper.closeSession(protectedOld, stopped: false, now: start + 1, grace: 600)

        // Two eligible old kept sessions (oldest evicted first under limit).
        let oldest = keeper.open()
        _ = keeper.join(oldest, key: testKey("oldest"), now: start + 2)
        _ = keeper.closeSession(oldest, stopped: false, now: start + 2, grace: 600)

        let secondOldest = keeper.open()
        _ = keeper.join(secondOldest, key: testKey("second"), now: start + 3)
        _ = keeper.closeSession(secondOldest, stopped: false, now: start + 3, grace: 600)

        // Kept session right below olderThan boundary is spared.
        let tooFresh = keeper.open()
        _ = keeper.join(tooFresh, key: testKey("fresh"), now: start + 41)
        _ = keeper.closeSession(tooFresh, stopped: false, now: start + 41, grace: 600)

        // At now = start + 100, olderThan = 60: fresh idle is 59s (< 60s).
        let evicted = keeper.evictIdleKept(olderThan: 60, now: start + 100, limit: 1) { $0 != protectedOld && $0 != expired }
        #expect(evicted == [expired, oldest])
        #expect(!keeper.isKept(expired))
        #expect(!keeper.isKept(oldest))
        #expect(keeper.isKept(protectedOld))
        #expect(keeper.isKept(secondOldest))
        #expect(keeper.isKept(tooFresh))
        #expect(keeper.resolveOwned(clientName: "Cra CLI", signer: "team:Q6L2SF6YDW", launcher: "512:1733500000.25", session: "open", now: start + 100) == open)

        // Without limit, secondOldest is evicted while protectedOld and tooFresh remain.
        let next = keeper.evictIdleKept(olderThan: 60, now: start + 100) { $0 != protectedOld }
        #expect(next == [secondOldest])
        #expect(!keeper.isKept(secondOldest))
        #expect(keeper.isKept(protectedOld))
        #expect(keeper.isKept(tooFresh))

        // Identical lastUsed timestamps break ties deterministically by owner UUID ascending.
        let tie1 = keeper.open()
        _ = keeper.join(tie1, key: testKey("tie1"), now: start + 10)
        _ = keeper.closeSession(tie1, stopped: false, now: start + 10, grace: 600)

        let tie2 = keeper.open()
        _ = keeper.join(tie2, key: testKey("tie2"), now: start + 10)
        _ = keeper.closeSession(tie2, stopped: false, now: start + 10, grace: 600)

        let expectedTieOrder = [tie1, tie2].sorted { $0.uuidString < $1.uuidString }
        let tieEvicted = keeper.evictIdleKept(olderThan: 60, now: start + 100) { $0 == tie1 || $0 == tie2 }
        #expect(tieEvicted == expectedTieOrder)
        #expect(!keeper.isKept(tie1) && !keeper.isKept(tie2))
    }

    @Test func sessionKeyReturnsKeyForActiveAndKeptAndNilAfterEndOrUnknown() {
        var keeper = MCPSessionKeeper()
        let key = testKey("key-lookup")
        let owner = keeper.open()
        #expect(keeper.sessionKey(for: owner) == nil)
        #expect(keeper.sessionKey(for: UUID()) == nil)

        _ = keeper.join(owner, key: key, now: start)
        #expect(keeper.sessionKey(for: owner) == key)

        _ = keeper.closeSession(owner, stopped: false, now: start, grace: 60)
        #expect(keeper.sessionKey(for: owner) == key)

        keeper.end(owner)
        #expect(keeper.sessionKey(for: owner) == nil)
    }
}

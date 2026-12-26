import CraCore
import Foundation
import Testing

@Suite("MCPAgentTabReclaim")
struct MCPAgentTabReclaimTests {
    private let now = Date(timeIntervalSinceReferenceDate: 10_000)

    private func candidate(
        id: UUID = UUID(),
        owner: UUID = UUID(),
        idle: TimeInterval,
        kept: Bool = false,
        protection: MCPAgentTabReclaim.Protection = []
    ) -> MCPAgentTabReclaim.Candidate {
        MCPAgentTabReclaim.Candidate(
            id: id,
            owner: owner,
            lastActivityAt: now.addingTimeInterval(-idle),
            isKeptSession: kept,
            protection: protection
        )
    }

    @Test func onlyAReclaimedTabTakesTheWindowPill() {
        #expect(!MCPAgentTabReclaim.closeTakesWindowPill(reason: nil))
        for reason: MCPError.Reason in [.reclaimedIdle, .reclaimedMemoryPressure, .reclaimedRunaway] {
            #expect(MCPAgentTabReclaim.closeTakesWindowPill(reason: reason))
        }
    }

    @Test func protectionClassifiesHardAndSoftFlags() {
        #expect(!MCPAgentTabReclaim.Protection([]).isHardProtected)
        #expect(!MCPAgentTabReclaim.Protection.observing.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.busy.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.handoff.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.transfer.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.sessionStopping.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection([.observing, .transfer]).isHardProtected)
    }

    @Test func pressureSweepCooldownEscalationAndEnabledGate() {
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.normal, enabled: true, lastSweep: nil, lastLevel: nil, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.warning, enabled: false, lastSweep: nil, lastLevel: nil, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.critical, enabled: false, lastSweep: nil, lastLevel: nil, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.critical, enabled: false, lastSweep: now.addingTimeInterval(-1), lastLevel: .warning, now: now))
        #expect(MCPAgentTabReclaim.sweepsForPressure(.warning, enabled: true, lastSweep: nil, lastLevel: nil, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.warning, enabled: true, lastSweep: now.addingTimeInterval(-89), lastLevel: .warning, now: now))
        #expect(MCPAgentTabReclaim.sweepsForPressure(.warning, enabled: true, lastSweep: now.addingTimeInterval(-90), lastLevel: .warning, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.critical, enabled: true, lastSweep: now.addingTimeInterval(-29), lastLevel: .critical, now: now))
        #expect(MCPAgentTabReclaim.sweepsForPressure(.critical, enabled: true, lastSweep: now.addingTimeInterval(-30), lastLevel: .critical, now: now))
        // Escalation from warning to critical fires immediately without waiting for warning cooldown.
        #expect(MCPAgentTabReclaim.sweepsForPressure(.critical, enabled: true, lastSweep: now.addingTimeInterval(-1), lastLevel: .warning, now: now))
    }

    @Test func idleVictimsSkipsKeptAndHardProtectedOrdersObservingLastAndCaps() {
        let tooFresh = candidate(idle: MCPAgentTabReclaim.idleAfter - 1)
        let keptOld = candidate(idle: MCPAgentTabReclaim.idleAfter + 500, kept: true)
        let busy = candidate(idle: MCPAgentTabReclaim.idleAfter + 500, protection: .busy)
        let handoff = candidate(idle: MCPAgentTabReclaim.idleAfter + 500, protection: .handoff)
        let transfer = candidate(idle: MCPAgentTabReclaim.idleAfter + 500, protection: .transfer)
        let stopping = candidate(idle: MCPAgentTabReclaim.idleAfter + 500, protection: .sessionStopping)
        let observingOld = candidate(idle: MCPAgentTabReclaim.idleAfter + 1_000, protection: .observing)
        let idA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let idB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let tieB = candidate(id: idB, idle: MCPAgentTabReclaim.idleAfter)
        let tieA = candidate(id: idA, idle: MCPAgentTabReclaim.idleAfter)
        let olderPlain = candidate(idle: MCPAgentTabReclaim.idleAfter + 10)

        let victims = MCPAgentTabReclaim.idleVictims(
            from: [tooFresh, keptOld, busy, handoff, transfer, stopping, observingOld, tieB, tieA, olderPlain],
            now: now
        )
        #expect(victims == [olderPlain.id, idA, idB, observingOld.id])

        // Cap at idleLimit (8).
        let many = (0..<(MCPAgentTabReclaim.idleLimit + 4)).map { i in
            candidate(idle: MCPAgentTabReclaim.idleAfter + Double(i))
        }
        let capped = MCPAgentTabReclaim.idleVictims(from: many, now: now)
        #expect(capped.count == MCPAgentTabReclaim.idleLimit)
        #expect(capped.first == many.last!.id)
    }

    @Test func warningPressureVictimsUsesFiveMinuteThresholdSkipsObservingAndCaps() {
        #expect(MCPAgentTabReclaim.pressureIdleAfter == 5 * 60)
        #expect(MCPAgentTabReclaim.criticalKeptSessionIdleAfter == 5 * 60)

        let kept90s = candidate(idle: 90, kept: true)
        let keptTooFresh = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter - 1, kept: true)
        let keptPlain = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter, kept: true)
        let keptObserving = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 600, kept: true, protection: .observing)
        let connTooFresh = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter - 1)
        let connObserving = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 600, protection: .observing)
        let connHard = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 600, protection: .transfer)
        let connOld = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 10)
        let connTie = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter)
        let connOlderExtra = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 20)

        #expect(MCPAgentTabReclaim.pressureVictims(from: [keptPlain, connOld], pressure: .normal, now: now).isEmpty)

        let victims = MCPAgentTabReclaim.pressureVictims(
            from: [kept90s, keptTooFresh, keptObserving, keptPlain, connTooFresh, connObserving, connHard, connTie, connOld, connOlderExtra],
            pressure: .warning,
            now: now
        )
        // warningLimit is 3: oldest first, observing skipped for both kept and connected, 90s/299s spared.
        #expect(victims == [connOlderExtra.id, connOld.id, keptPlain.id])
    }

    @Test func criticalPressureVictimsUsesFiveMinuteThresholdOrdersObservingLastAndCaps() {
        let keptFresh = candidate(idle: 0, kept: true)
        let kept90s = candidate(idle: 90, kept: true)
        let keptTooFresh = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter - 1, kept: true)
        let keptHard = candidate(idle: 600, kept: true, protection: .handoff)
        let connTooFresh = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter - 1)
        let connObserving = candidate(idle: 900, protection: .observing)
        let keptObserving = candidate(idle: 900, kept: true, protection: .observing)
        let idA = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
        let idB = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
        let idZ = UUID(uuidString: "00000000-0000-0000-0000-00000000000F")!
        let connTieB = candidate(id: idB, idle: MCPAgentTabReclaim.pressureIdleAfter)
        let connTieA = candidate(id: idA, idle: MCPAgentTabReclaim.pressureIdleAfter)
        let keptTie = candidate(id: idZ, idle: MCPAgentTabReclaim.pressureIdleAfter, kept: true)
        let connOlder = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 60)

        let victims = MCPAgentTabReclaim.pressureVictims(
            from: [keptHard, keptFresh, kept90s, keptTooFresh, connTooFresh, connObserving, keptObserving, connTieB, connTieA, keptTie, connOlder],
            pressure: .critical,
            now: now
        )
        // Non-observing oldest first -> on tie kept beats connected -> UUID ascending -> observing last (kept beats connected on tie).
        #expect(victims == [connOlder.id, keptTie.id, idA, idB, keptObserving.id, connObserving.id])

        // Cap at criticalLimit (9).
        let many = (0..<(MCPAgentTabReclaim.criticalLimit + 5)).map { i in
            candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + Double(i))
        }
        let capped = MCPAgentTabReclaim.pressureVictims(from: many, pressure: .critical, now: now)
        #expect(capped.count == MCPAgentTabReclaim.criticalLimit)
        #expect(capped.first == many.last!.id)
    }

    @Test func runawayProtectionAndErrorMessages() {
        #expect(MCPAgentTabReclaim.canReclaimRunaway([]))
        #expect(MCPAgentTabReclaim.canReclaimRunaway(.observing))
        #expect(!MCPAgentTabReclaim.canReclaimRunaway(.busy))
        #expect(!MCPAgentTabReclaim.canReclaimRunaway(.handoff))
        #expect(!MCPAgentTabReclaim.canReclaimRunaway(.transfer))
        #expect(!MCPAgentTabReclaim.canReclaimRunaway(.sessionStopping))

        #expect(MCPAgentTabReclaim.errorMessage(for: .reclaimedIdle) == "This windowless tab was closed after being idle. Open a new tab with tab_open.")
        #expect(MCPAgentTabReclaim.errorMessage(for: .reclaimedMemoryPressure) == "This windowless tab was closed due to memory pressure. Open a new tab with tab_open.")
        #expect(MCPAgentTabReclaim.errorMessage(for: .reclaimedRunaway) == "This windowless tab was closed because its process exceeded the memory limit. Open a new tab with tab_open.")
        #expect(MCPAgentTabReclaim.errorMessage(for: .handedOff) == nil)
        #expect(MCPAgentTabReclaim.errorMessage(for: .handoffTerminal) == nil)
    }

    @Test func evictedTabRegistryBoundsEnforcesScopeIsolationAndCleansUp() {
        var registry = MCPAgentTabReclaim.EvictedTabRegistry()
        let ownerA = MCPAgentTabReclaim.Scope.owner(UUID())
        let ownerB = MCPAgentTabReclaim.Scope.owner(UUID())
        let keyA = MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:A", launcher: "1:1.0", session: "s1")!
        let keyB = MCPSessionKeeper.key(clientName: "Cra CLI", signer: "team:B", launcher: "1:1.0", session: "s1")!
        let sessionA = MCPAgentTabReclaim.Scope.session(keyA)
        let sessionB = MCPAgentTabReclaim.Scope.session(keyB)
        var tabs: [UUID] = []
        for i in 0..<(MCPAgentTabReclaim.EvictedTabRegistry.maxEntries + 3) {
            let id = UUID()
            tabs.append(id)
            registry.record(id, scope: ownerA, reason: i % 2 == 0 ? .reclaimedIdle : .reclaimedMemoryPressure)
        }
        // First 3 entries evicted by FIFO cap.
        #expect(registry.reason(for: tabs[0], scope: ownerA) == nil)
        #expect(registry.reason(for: tabs[1], scope: ownerA) == nil)
        #expect(registry.reason(for: tabs[2], scope: ownerA) == nil)
        #expect(registry.reason(for: tabs[3], scope: ownerA) == .reclaimedMemoryPressure)

        // Scope isolation: wrong owner or session scope sees nil.
        #expect(registry.reason(for: tabs.last!, scope: ownerB) == nil)
        #expect(registry.reason(for: tabs.last!, scope: sessionA) == nil)

        // Re-recording moves an entry to the back and updates reason.
        registry.record(tabs[3], scope: ownerA, reason: .reclaimedRunaway)
        let extra = UUID()
        registry.record(extra, scope: ownerB, reason: .reclaimedIdle)
        #expect(registry.reason(for: tabs[4], scope: ownerA) == nil)
        #expect(registry.reason(for: tabs[3], scope: ownerA) == .reclaimedRunaway)
        #expect(registry.reason(for: extra, scope: ownerB) == .reclaimedIdle)

        // Session-scoped reason survives across owners sharing the same SessionKey, isolated across callers.
        var keeper = MCPSessionKeeper()
        let oldOwner = keeper.open()
        _ = keeper.join(oldOwner, key: keyA, now: now)
        _ = keeper.closeSession(oldOwner, stopped: false, now: now, grace: 600)
        let savedKey = keeper.sessionKey(for: oldOwner)!
        _ = keeper.evictIdleKept(olderThan: MCPAgentTabReclaim.criticalKeptSessionIdleAfter,
                                 now: now.addingTimeInterval(MCPAgentTabReclaim.criticalKeptSessionIdleAfter)) { _ in true }
        let evictedTab = UUID()
        registry.record(evictedTab, scope: .session(savedKey), reason: .reclaimedMemoryPressure)

        // New connection with same SessionKey gets a fresh owner UUID but resolves the same scope.
        let newOwner = keeper.open()
        _ = keeper.join(newOwner, key: keyA, now: now.addingTimeInterval(MCPAgentTabReclaim.criticalKeptSessionIdleAfter + 1))
        let newScope = keeper.sessionKey(for: newOwner).map(MCPAgentTabReclaim.Scope.session) ?? .owner(newOwner)
        #expect(newOwner != oldOwner)
        #expect(registry.reason(for: evictedTab, scope: newScope) == .reclaimedMemoryPressure)
        #expect(registry.reason(for: evictedTab, scope: sessionB) == nil)
        #expect(registry.reason(for: evictedTab, scope: .owner(oldOwner)) == nil)

        registry.remove(tabs[3])
        #expect(registry.reason(for: tabs[3], scope: ownerA) == nil)

        registry.removeScope(ownerA)
        #expect(registry.reason(for: tabs.last!, scope: ownerA) == nil)
        #expect(registry.reason(for: extra, scope: ownerB) == .reclaimedIdle)
        #expect(registry.reason(for: evictedTab, scope: newScope) == .reclaimedMemoryPressure)

        registry.removeScope(sessionA)
        #expect(registry.reason(for: evictedTab, scope: newScope) == nil)

        registry.removeAll()
        #expect(registry.reason(for: extra, scope: ownerB) == nil)
    }

    @Test func handoffIsActiveTracksOnlyNonTerminalHandoffs() throws {
        var store = MCPHandoffStore()
        let owner = UUID()
        let tab = UUID()
        #expect(!store.isActive(tabID: tab))

        store.register(tabID: tab, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        #expect(!store.isActive(tabID: tab))

        try store.start(tabID: tab, owner: owner, handoffID: UUID(), reason: "Login", keptSession: false)
        #expect(store.isActive(tabID: tab))

        try store.userReturn(tabID: tab)
        #expect(store.isActive(tabID: tab))

        try store.agentCancel(tabID: tab, owner: owner)
        #expect(!store.isActive(tabID: tab))

        let promoted = UUID()
        store.register(tabID: promoted, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.userPromote(tabID: promoted)
        #expect(!store.isActive(tabID: promoted))

        let revoked = UUID()
        store.register(tabID: revoked, owner: owner, handoffCapable: true, clean: false, keptSession: false)
        store.revoke(tabID: revoked)
        #expect(!store.isActive(tabID: revoked))
    }

    @Test func protectionResolveMapsAllFlagsAndCombinations() {
        typealias P = MCPAgentTabReclaim.Protection
        let cases: [(
            isBusy: Bool,
            hasActiveReplRun: Bool,
            hasHandoff: Bool,
            hasTransfer: Bool,
            isSessionStopping: Bool,
            isObserving: Bool,
            hasHeaderRules: Bool,
            expected: P,
            expectedHard: Bool,
            expectedRunaway: Bool
        )] = [
            (false, false, false, false, false, false, false, [], false, true),
            (true,  false, false, false, false, false, false, .busy, true, false),
            (false, true,  false, false, false, false, false, .busy, true, false),
            (false, false, true,  false, false, false, false, .handoff, true, false),
            (false, false, false, true,  false, false, false, .transfer, true, false),
            (false, false, false, false, true,  false, false, .sessionStopping, true, false),
            (false, false, false, false, false, true,  false, .observing, false, true),
            (false, false, false, false, false, false, true,  .observing, false, true),
            (false, false, false, false, false, true,  true,  .observing, false, true),
            (false, true,  false, false, false, false, true,  [.busy, .observing], true, false),
            (true,  false, false, true,  false, true,  false, [.busy, .transfer, .observing], true, false),
            (true,  true,  true,  true,  true,  true,  true,  [.busy, .handoff, .transfer, .sessionStopping, .observing], true, false),
        ]

        #expect(P.resolve() == [])
        for c in cases {
            let actual = P.resolve(
                isBusy: c.isBusy,
                hasActiveReplRun: c.hasActiveReplRun,
                hasHandoff: c.hasHandoff,
                hasTransfer: c.hasTransfer,
                isSessionStopping: c.isSessionStopping,
                isObserving: c.isObserving,
                hasHeaderRules: c.hasHeaderRules
            )
            #expect(actual == c.expected)
            #expect(actual.isHardProtected == c.expectedHard)
            #expect(MCPAgentTabReclaim.canReclaimRunaway(actual) == c.expectedRunaway)
        }
    }

    @Test func activeReplRunAndHeaderRulesGovernReclaimPolicies() {
        typealias P = MCPAgentTabReclaim.Protection
        let replProtection = P.resolve(hasActiveReplRun: true)
        let headerProtection = P.resolve(hasHeaderRules: true)

        let connRepl = candidate(idle: MCPAgentTabReclaim.idleAfter + 600, protection: replProtection)
        let keptRepl = candidate(idle: MCPAgentTabReclaim.idleAfter + 600, kept: true, protection: replProtection)
        let connHeader = candidate(idle: MCPAgentTabReclaim.idleAfter + 600, protection: headerProtection)
        let keptHeader = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 600, kept: true, protection: headerProtection)
        let connPlain = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 10)
        let keptPlain = candidate(idle: MCPAgentTabReclaim.pressureIdleAfter + 5, kept: true)

        // Idle (30m): active REPL run excluded, header-rule tab ordered last after plain connected tab.
        let connPlainIdle = candidate(idle: MCPAgentTabReclaim.idleAfter + 10)
        let idle = MCPAgentTabReclaim.idleVictims(
            from: [connRepl, keptRepl, connHeader, keptHeader, connPlainIdle],
            now: now
        )
        #expect(idle == [connPlainIdle.id, connHeader.id])

        // Warning pressure (5m): active REPL run and header-rule tabs (both kept and connected) are all skipped.
        let warning = MCPAgentTabReclaim.pressureVictims(
            from: [connRepl, keptRepl, connHeader, keptHeader, connPlain, keptPlain],
            pressure: .warning,
            now: now
        )
        #expect(warning == [connPlain.id, keptPlain.id])

        // Critical pressure (5m): active REPL run stays protected; header-rule tabs are ordered last after plain tabs.
        let critical = MCPAgentTabReclaim.pressureVictims(
            from: [connRepl, keptRepl, connHeader, keptHeader, connPlain, keptPlain],
            pressure: .critical,
            now: now
        )
        #expect(critical == [connPlain.id, keptPlain.id, connHeader.id, keptHeader.id])

        // Runaway (8 GB): active REPL run cannot be reclaimed; header-rule-only tab remains reclaimable.
        #expect(!MCPAgentTabReclaim.canReclaimRunaway(replProtection))
        #expect(MCPAgentTabReclaim.canReclaimRunaway(headerProtection))
    }
}

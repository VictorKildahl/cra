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

    @Test func protectionClassifiesHardAndSoftFlags() {
        #expect(!MCPAgentTabReclaim.Protection([]).isHardProtected)
        #expect(!MCPAgentTabReclaim.Protection.observing.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.busy.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.handoff.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.transfer.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection.sessionStopping.isHardProtected)
        #expect(MCPAgentTabReclaim.Protection([.observing, .transfer]).isHardProtected)
    }

    @Test func pressureSweepCooldownAndEscalation() {
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.normal, lastSweep: nil, lastLevel: nil, now: now))
        #expect(MCPAgentTabReclaim.sweepsForPressure(.warning, lastSweep: nil, lastLevel: nil, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.warning, lastSweep: now.addingTimeInterval(-89), lastLevel: .warning, now: now))
        #expect(MCPAgentTabReclaim.sweepsForPressure(.warning, lastSweep: now.addingTimeInterval(-90), lastLevel: .warning, now: now))
        #expect(!MCPAgentTabReclaim.sweepsForPressure(.critical, lastSweep: now.addingTimeInterval(-29), lastLevel: .critical, now: now))
        #expect(MCPAgentTabReclaim.sweepsForPressure(.critical, lastSweep: now.addingTimeInterval(-30), lastLevel: .critical, now: now))
        // Escalation from warning to critical fires immediately without waiting for warning cooldown.
        #expect(MCPAgentTabReclaim.sweepsForPressure(.critical, lastSweep: now.addingTimeInterval(-1), lastLevel: .warning, now: now))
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

    @Test func warningPressureVictimsPrioritizesKeptSkipsConnectedObservingAndCaps() {
        let keptTooFresh = candidate(idle: MCPAgentTabReclaim.warningKeptIdleAfter - 1, kept: true)
        let keptPlain = candidate(idle: MCPAgentTabReclaim.warningKeptIdleAfter, kept: true)
        let keptObserving = candidate(idle: MCPAgentTabReclaim.warningKeptIdleAfter + 600, kept: true, protection: .observing)
        let connTooFresh = candidate(idle: MCPAgentTabReclaim.warningConnectedIdleAfter - 1)
        let connObserving = candidate(idle: MCPAgentTabReclaim.warningConnectedIdleAfter + 600, protection: .observing)
        let connHard = candidate(idle: MCPAgentTabReclaim.warningConnectedIdleAfter + 600, protection: .transfer)
        let connOld = candidate(idle: MCPAgentTabReclaim.warningConnectedIdleAfter + 10)
        let connNewer = candidate(idle: MCPAgentTabReclaim.warningConnectedIdleAfter)

        #expect(MCPAgentTabReclaim.pressureVictims(from: [keptPlain, connOld], pressure: .normal, now: now).isEmpty)

        let victims = MCPAgentTabReclaim.pressureVictims(
            from: [keptTooFresh, keptObserving, keptPlain, connTooFresh, connObserving, connHard, connNewer, connOld],
            pressure: .warning,
            now: now
        )
        // warningLimit is 3: kept plain, kept observing (disconnected), oldest connected non-observing.
        #expect(victims == [keptPlain.id, keptObserving.id, connOld.id])
    }

    @Test func criticalPressureVictimsUsesZeroKeptThresholdAllowsObservingLastAndCaps() {
        let keptFresh = candidate(idle: 0, kept: true)
        let keptHard = candidate(idle: 600, kept: true, protection: .handoff)
        let connTooFresh = candidate(idle: MCPAgentTabReclaim.criticalConnectedIdleAfter - 1)
        let connObserving = candidate(idle: 900, protection: .observing)
        let connPlain = candidate(idle: MCPAgentTabReclaim.criticalConnectedIdleAfter)
        let idA = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
        let idB = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
        let tieB = candidate(id: idB, idle: 120)
        let tieA = candidate(id: idA, idle: 120)

        let victims = MCPAgentTabReclaim.pressureVictims(
            from: [keptHard, connTooFresh, connObserving, connPlain, tieB, tieA, keptFresh],
            pressure: .critical,
            now: now
        )
        #expect(victims == [keptFresh.id, idA, idB, connPlain.id, connObserving.id])

        // Cap at criticalLimit (9).
        let many = (0..<(MCPAgentTabReclaim.criticalLimit + 5)).map { i in
            candidate(idle: MCPAgentTabReclaim.criticalConnectedIdleAfter + Double(i))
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

    @Test func evictedTabRegistryBoundsEnforcesOwnerAndCleansUp() {
        var registry = MCPAgentTabReclaim.EvictedTabRegistry()
        let ownerA = UUID()
        let ownerB = UUID()
        var tabs: [UUID] = []
        for i in 0..<(MCPAgentTabReclaim.EvictedTabRegistry.maxEntries + 3) {
            let id = UUID()
            tabs.append(id)
            registry.record(id, owner: ownerA, reason: i % 2 == 0 ? .reclaimedIdle : .reclaimedMemoryPressure)
        }
        // First 3 entries evicted by FIFO cap.
        #expect(registry.reason(for: tabs[0], owner: ownerA) == nil)
        #expect(registry.reason(for: tabs[1], owner: ownerA) == nil)
        #expect(registry.reason(for: tabs[2], owner: ownerA) == nil)
        #expect(registry.reason(for: tabs[3], owner: ownerA) == .reclaimedMemoryPressure)

        // Owner isolation: wrong owner sees nil.
        #expect(registry.reason(for: tabs.last!, owner: ownerB) == nil)

        // Re-recording moves an entry to the back and updates reason.
        registry.record(tabs[3], owner: ownerA, reason: .reclaimedRunaway)
        let extra = UUID()
        registry.record(extra, owner: ownerB, reason: .reclaimedIdle)
        #expect(registry.reason(for: tabs[4], owner: ownerA) == nil)
        #expect(registry.reason(for: tabs[3], owner: ownerA) == .reclaimedRunaway)
        #expect(registry.reason(for: extra, owner: ownerB) == .reclaimedIdle)

        registry.remove(tabs[3])
        #expect(registry.reason(for: tabs[3], owner: ownerA) == nil)

        registry.removeSession(ownerA)
        #expect(registry.reason(for: tabs.last!, owner: ownerA) == nil)
        #expect(registry.reason(for: extra, owner: ownerB) == .reclaimedIdle)

        registry.removeAll()
        #expect(registry.reason(for: extra, owner: ownerB) == nil)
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
}

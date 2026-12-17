import CraCore
import Foundation
import Testing

struct MCPAgentWorkingTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    /// An ephemeral MCP client that connects once per call must keep the tab's face, sidebar card,
    /// and Space Dock agent name steady across natural disconnects until `linger` expires (#1833).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1833"))
    func ephemeralPerCallDisconnectsLingerFaceCardAndNameWithoutBlinking() {
        var state = MCPAgentWorking()
        let tab = UUID()
        let s1 = UUID(), s2 = UUID(), s3 = UUID()
        let agentID = "claude-code|team:ABC"

        // Call 1: click -> card + working + name.
        state.noteWorking(tab: tab, session: s1, name: "Claude Code", agentID: agentID, until: t0.addingTimeInterval(10))
        state.setCard(MCPAgentPresence.AgentCard(tab: tab, agent: "Claude Code", text: "Claude Code is clicking “Go”", at: t0), session: s1)
        // Natural disconnect of s1 must NOT clear working, card, or name for the regular tab.
        state.endSession(s1, stopped: false, destroyedWindowlessTabs: [], isLive: { _ in false })
        #expect(state.faceTabs(windowless: []) == [tab])
        #expect(state.cards[tab]?.text == "Claude Code is clicking “Go”")
        #expect(state.namesByTab == [tab: "Claude Code"])
        #expect(state.sessions(matchingAgentID: agentID) == [s1])

        // Call 2 (0.5 s later): read-only page_screenshot on a fresh connection extends linger cleanly.
        let t1 = t0.addingTimeInterval(0.5)
        state.noteWorking(tab: tab, session: s2, name: "Claude Code", agentID: agentID, until: t1.addingTimeInterval(10))
        state.endSession(s2, stopped: false, destroyedWindowlessTabs: [], isLive: { _ in false })
        #expect(state.faceTabs(windowless: []) == [tab])
        #expect(state.namesByTab == [tab: "Claude Code"])

        // At t0 + 10.2 s, s1 has expired while s2 still keeps the tab and name alive.
        state.sweep(now: t0.addingTimeInterval(10.2), isLive: { _ in false })
        #expect(state.faceTabs(windowless: []) == [tab])
        #expect(state.namesByTab == [tab: "Claude Code"])
        #expect(state.cards.isEmpty)

        // Call 3: another step extends again; expires cleanly at t2 + 10 s.
        let t2 = t0.addingTimeInterval(10.3)
        state.noteWorking(tab: tab, session: s3, name: "Claude Code", agentID: agentID, until: t2.addingTimeInterval(10))
        state.endSession(s3, stopped: false, destroyedWindowlessTabs: [], isLive: { _ in false })
        state.sweep(now: t2.addingTimeInterval(9.9), isLive: { _ in false })
        #expect(state.faceTabs(windowless: []) == [tab])
        state.sweep(now: t2.addingTimeInterval(10.0), isLive: { _ in false })
        #expect(state.isEmpty && state.cards.isEmpty && state.namesByTab.isEmpty)
        #expect(state.sessions(matchingAgentID: agentID).isEmpty)
    }

    /// Natural disconnect destroys windowless tabs immediately: they must be cleared from working
    /// and cards right away so dead windowless IDs never leak into sidebar face tabs.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1833"))
    func naturalDisconnectImmediatelyClearsDestroyedWindowlessTabs() {
        var state = MCPAgentWorking()
        let windowless = UUID(), regular = UUID()
        let session = UUID()

        state.noteWorking(tab: windowless, session: session, name: "Claude Code", agentID: "claude-code|team:ABC", until: t0.addingTimeInterval(10))
        state.setCard(MCPAgentPresence.AgentCard(tab: windowless, agent: "Claude Code", text: "Claude Code is downloading", at: t0), session: session)
        state.noteWorking(tab: regular, session: session, name: "Claude Code", agentID: "claude-code|team:ABC", until: t0.addingTimeInterval(10))
        state.setCard(MCPAgentPresence.AgentCard(tab: regular, agent: "Claude Code", text: "Claude Code is clicking", at: t0), session: session)

        state.endSession(session, stopped: false, destroyedWindowlessTabs: [windowless], isLive: { _ in false })
        #expect(!state.contains(tab: windowless))
        #expect(state.cards[windowless] == nil)
        #expect(state.faceTabs(windowless: []) == [regular])
        #expect(state.cards[regular] != nil)
    }

    /// Explicit stops (Take Over / ⌘., Forget / Permission Denied, stoppedSessions) clear faces,
    /// cards, and agent names at once, even after the ephemeral connection already closed or a later
    /// ephemeral read call (`page_screenshot`) refreshed the same tab.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1833"))
    func explicitTakeOverAndForgetClearLingeringEphemeralSessionsImmediately() {
        var state = MCPAgentWorking()
        let tab = UUID()
        let clickSession = UUID(), readSession = UUID()
        let bystanderLiveSession = UUID()
        let agentID = "cra-agent|path:/usr/bin/python3"

        // Ephemeral click followed by ephemeral page_screenshot, plus an unrelated live bystander session on no tab.
        state.recordAgent(session: bystanderLiveSession, name: "cra-agent", agentID: agentID)
        state.noteWorking(tab: tab, session: clickSession, name: "cra-agent", agentID: agentID, until: t0.addingTimeInterval(10))
        state.setCard(MCPAgentPresence.AgentCard(tab: tab, agent: "cra-agent", text: "cra-agent is clicking", at: t0), session: clickSession)
        state.endSession(clickSession, stopped: false, destroyedWindowlessTabs: [], isLive: { $0 == bystanderLiveSession })

        state.noteWorking(tab: tab, session: readSession, name: "cra-agent", agentID: agentID, until: t0.addingTimeInterval(10.5))
        state.endSession(readSession, stopped: false, destroyedWindowlessTabs: [], isLive: { $0 == bystanderLiveSession })

        // Take Over on the pill (bound to clickSession) must clear both clickSession and the disconnected
        // readSession of the same agent on that tab, while leaving the live bystander session alone.
        let clearedByPill = state.stopFromPill(session: clickSession, tab: tab, isLive: { $0 == bystanderLiveSession })
        #expect(clearedByPill == [tab])
        #expect(state.isEmpty && state.cards.isEmpty && state.namesByTab.isEmpty)
        #expect(state.agentName(for: bystanderLiveSession) == "cra-agent")

        // Forget / Permission Denied clears lingering ephemeral sessions across all tabs for that agentID.
        let otherTab = UUID()
        let s4 = UUID()
        state.noteWorking(tab: otherTab, session: s4, name: "cra-agent", agentID: agentID, until: t0.addingTimeInterval(10))
        state.endSession(s4, stopped: false, destroyedWindowlessTabs: [], isLive: { _ in false })
        let clearedByForget = state.stopAgent(agentID: agentID, isLive: { _ in false })
        #expect(clearedByForget == [otherTab])
        #expect(state.isEmpty && state.namesByTab.isEmpty)

        // Stopped-session disconnect (e.g. stoppedSessions) never lingers.
        let s5 = UUID()
        state.noteWorking(tab: tab, session: s5, name: "cra-agent", agentID: agentID, until: t0.addingTimeInterval(10))
        state.endSession(s5, stopped: true, destroyedWindowlessTabs: [], isLive: { _ in false })
        #expect(state.isEmpty && state.namesByTab.isEmpty)
    }

    /// Two agents working on the same tab keep independent marks, and invalid/closed tabs or
    /// waiting handoffs are handled deterministically on sweep.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1833"))
    func multiAgentSameTabIsolationAndSweepPruning() {
        var state = MCPAgentWorking()
        let sharedTab = UUID(), closedTab = UUID(), handoffTab = UUID()
        let claude = UUID(), codex = UUID(), handoff = UUID()

        state.noteWorking(tab: sharedTab, session: claude, name: "Claude Code", agentID: "claude-code|team:A", until: t0.addingTimeInterval(10))
        state.noteWorking(tab: sharedTab, session: codex, name: "Codex", agentID: "codex|team:B", until: t0.addingTimeInterval(10))
        state.setCard(MCPAgentPresence.AgentCard(tab: sharedTab, agent: "Codex", text: "Codex is typing", at: t0), session: codex)

        // Stopping Claude leaves Codex's face, card, and name intact on the shared tab.
        let removedClaude = state.stopFromPill(session: claude, tab: sharedTab, isLive: { $0 == codex })
        #expect(removedClaude.isEmpty)
        #expect(state.faceTabs(windowless: []) == [sharedTab])
        #expect(state.namesByTab[sharedTab] == "Codex")
        #expect(state.cards[sharedTab]?.agent == "Codex")

        // Closed tab is pruned immediately even before its deadline; waiting handoff stays past deadline.
        state.noteWorking(tab: closedTab, session: codex, name: "Codex", until: t0.addingTimeInterval(10))
        state.noteWorking(tab: handoffTab, session: handoff, name: "Claude Code", until: .distantFuture)
        let swept = state.sweep(
            now: t0.addingTimeInterval(20),
            isTabValid: { $0 != closedTab },
            isWaitingHandoff: { $0 == handoffTab },
            isLive: { _ in false }
        )
        #expect(swept == [sharedTab, closedTab])
        #expect(state.tabIDs == [handoffTab])

        // Polling tab_handoff(status) while waiting for the user must never shorten .distantFuture to now + linger.
        state.noteWorking(tab: handoffTab, session: handoff, name: "Claude Code", until: t0.addingTimeInterval(30))
        #expect(state.nextDeadline == nil)
    }
}

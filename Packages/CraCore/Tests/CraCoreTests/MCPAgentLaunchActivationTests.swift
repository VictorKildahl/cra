import CraCore
import Testing

struct MCPAgentLaunchActivationTests {
    /// A Cra an agent's bridge opened hidden doesn't come to the front, which unhid its window (#1570).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1570")) func agentLaunchStaysHidden() {
        #expect(!MCPAgentLaunch.activatesAtLaunch(environment: [MCPAgentLaunch.environmentKey: "1"], measured: false, autoUpdate: false))
        #expect(MCPAgentLaunch.activatesAtLaunch(environment: [:], measured: false, autoUpdate: false))
        #expect(MCPAgentLaunch.activatesAtLaunch(environment: [MCPAgentLaunch.environmentKey: "0"], measured: false, autoUpdate: false))
    }

    @Test func measuredAndUpdateLaunchesStayBehind() {
        #expect(!MCPAgentLaunch.activatesAtLaunch(environment: [:], measured: true, autoUpdate: false))
        #expect(!MCPAgentLaunch.activatesAtLaunch(environment: [:], measured: false, autoUpdate: true))
    }

    /// Cra restarting itself (an update, an import that needs Chromium started again) is the user's Cra by then: a copy an
    /// agent opened on its own data folder comes back without the agent's mark, so it isn't hidden nor quit with no agent.
    @Test func aRelaunchIsNoLongerTheAgents() {
        let env = [MCPAgentLaunch.environmentKey: "1", "CRA_DATA_DIR": "/tmp/agent-cra", "PATH": "/usr/bin"]
        let next = MCPAgentLaunch.relaunchEnvironment(env)
        #expect(next[MCPAgentLaunch.environmentKey] == nil)
        #expect(next["CRA_DATA_DIR"] == "/tmp/agent-cra" && next["PATH"] == "/usr/bin", "the rest kept, the data folder too")
        #expect(MCPAgentLaunch.activatesAtLaunch(environment: next, measured: false, autoUpdate: false))
    }
}

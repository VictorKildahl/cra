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
}

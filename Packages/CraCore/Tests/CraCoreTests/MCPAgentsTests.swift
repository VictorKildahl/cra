import CraCore
import Foundation
import Testing

struct MCPAgentsTests {
    @Test func oneIdentityPerClientAndLauncher() {
        let team = MCPAgents.identity(clientName: "Claude-Code", signer: "team:Q6L2SF6YDW")
        #expect(team == MCPAgents.identity(clientName: "claude-code", signer: "team:Q6L2SF6YDW"))
        #expect(team != MCPAgents.identity(clientName: "claude-code", signer: "path:/opt/homebrew/bin/node"))
        #expect(team != MCPAgents.identity(clientName: "cursor", signer: "team:Q6L2SF6YDW"))
    }

    @Test func answersAreRememberedAndReplaced() {
        let id = MCPAgents.identity(clientName: "claude-code", signer: "team:T")
        var agents: [MCPAgent] = []
        #expect(MCPAgents.decision(for: id, in: agents) == nil)
        agents = MCPAgents.recording(MCPAgent(id: id, name: "Claude Code", via: "Terminal", allowed: true, decided: Date()), in: agents)
        #expect(MCPAgents.decision(for: id, in: agents) == true)
        agents = MCPAgents.recording(MCPAgent(id: id, name: "Claude Code", via: "Terminal", allowed: false, decided: Date()), in: agents)
        #expect(agents.count == 1 && MCPAgents.decision(for: id, in: agents) == false)
        #expect(MCPAgents.decision(for: "other|team:T", in: agents) == nil)
    }

    @Test func displayNames() {
        #expect(MCPAgents.displayName("claude-code") == "Claude Code")
        #expect(MCPAgents.displayName("Cursor") == "Cursor")
        #expect(MCPAgents.displayName("my-tool") == "my-tool")
        #expect(MCPAgents.displayName("  ") == "An agent")
        #expect(MCPAgents.displayName(String(repeating: "x", count: 200)).count == 60)
    }

    @Test func settingsFileRoundTripsAndDefaultsToNothingAllowed() {
        #expect(MCPSettings.decode(nil) == MCPSettings())
        #expect(MCPSettings.decode(Data("not json".utf8)).agents.isEmpty)
        #expect(!MCPSettings.decode(Data("{}".utf8)).allowsScripts)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = MCPSettings(allowsScripts: true, agents: [MCPAgent(id: "a|team:T", name: "A", via: "", allowed: true, decided: date)])
        #expect(MCPSettings.decode(settings.encoded()) == settings)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/862"))
    func howLongTheAgentStaysIsKeptInMCPJSON() throws {
        // mcp.json from before the setting keeps its answers and gets the standard.
        let older = Data(#"{"agents":[],"allowsHistory":true,"allowsScripts":false}"#.utf8)
        let loaded = MCPSettings.decode(older)
        #expect(loaded.allowsHistory && loaded.linger == .standard)
        // A choice round-trips as seconds; a number that isn't a choice doesn't lose the rest.
        let chosen = MCPSettings(allowsHistory: true, linger: .thirty)
        #expect(MCPSettings.decode(chosen.encoded()) == chosen)
        let object = try #require(try JSONSerialization.jsonObject(with: chosen.encoded()) as? [String: Any])
        #expect(object["lingerSeconds"] as? Int == 30)
        let odd = MCPSettings.decode(Data(#"{"allowsHistory":true,"lingerSeconds":"soon"}"#.utf8))
        #expect(odd.allowsHistory && odd.linger == .standard)
    }

    @Test func approvesAgentsRoundTripsAndDefaultsOffInOlderMCPJSON() throws {
        #expect(!MCPSettings().approvesAgents)
        let older = Data(#"{"agents":[],"allowsHistory":true,"allowsScripts":false}"#.utf8)
        let loaded = MCPSettings.decode(older)
        #expect(loaded.allowsHistory && !loaded.allowsScripts && !loaded.approvesAgents)
        let enabled = MCPSettings(allowsScripts: true, approvesAgents: true)
        #expect(MCPSettings.decode(enabled.encoded()) == enabled)
        let object = try #require(try JSONSerialization.jsonObject(with: enabled.encoded()) as? [String: Any])
        #expect(object["approvesAgents"] as? Bool == true)
    }

    @Test func autoApproveAllowsUnknownAgentsButRespectsExplicitRefusal() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let allowedID = MCPAgents.identity(clientName: "claude-code", signer: "team:TEAM1")
        let refusedID = MCPAgents.identity(clientName: "untrusted-cli", signer: "path:/usr/local/bin/untrusted")
        let unknownID = MCPAgents.identity(clientName: "python-cli", signer: "path:/opt/python/3.15/bin/python3")
        let agents = [
            MCPAgent(id: allowedID, name: "Claude Code", via: "", allowed: true, decided: now),
            MCPAgent(id: refusedID, name: "untrusted-cli", via: "", allowed: false, decided: now),
        ]
        #expect(MCPAgents.access(for: allowedID, in: agents, approvesAgents: false) == .allow)
        #expect(MCPAgents.access(for: refusedID, in: agents, approvesAgents: false) == .deny)
        #expect(MCPAgents.access(for: unknownID, in: agents, approvesAgents: false) == .ask)
        #expect(MCPAgents.access(for: allowedID, in: agents, approvesAgents: true) == .allow)
        #expect(MCPAgents.access(for: refusedID, in: agents, approvesAgents: true) == .deny)
        #expect(MCPAgents.access(for: unknownID, in: agents, approvesAgents: true) == .allow)
        let afterForget = agents.filter { $0.id != refusedID }
        #expect(MCPAgents.access(for: refusedID, in: afterForget, approvesAgents: true) == .allow)
    }

    @Test func theGlowSwitchIsOffUntilTurnedOnAndKeptInMCPJSON() throws {
        // A new profile, and mcp.json from before the switch: off, so Cra is as it was.
        #expect(!MCPSettings().pageGlow)
        #expect(!MCPSettings.decode(nil).pageGlow)
        let older = MCPSettings.decode(Data(#"{"agents":[],"allowsHistory":true,"lingerSeconds":30}"#.utf8))
        #expect(!older.pageGlow && older.allowsHistory && older.linger == .thirty)
        // Turned on, it stays on; a value that isn't true or false is off and doesn't lose the rest.
        let on = MCPSettings(allowsHistory: true, linger: .minute, pageGlow: true)
        #expect(MCPSettings.decode(on.encoded()) == on)
        let object = try #require(try JSONSerialization.jsonObject(with: on.encoded()) as? [String: Any])
        #expect(object["pageGlow"] as? Bool == true)
        let odd = MCPSettings.decode(Data(#"{"allowsHistory":true,"pageGlow":"yes"}"#.utf8))
        #expect(!odd.pageGlow && odd.allowsHistory)
    }
}

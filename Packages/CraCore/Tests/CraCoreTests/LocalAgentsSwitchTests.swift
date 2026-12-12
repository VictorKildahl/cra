import CraCore
import Foundation
import Testing

/// Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra: the switch, the saved setting and Claude Code's native
/// messaging host agree, whether Cra's MCP listener starts or fails.
struct LocalAgentsSwitchTests {
    static let home = "/Users/someone"
    static let claudeHost = "/Users/someone/.claude/chrome/chrome-native-host"
    static let claudeManifest = "com.anthropic.claude_code_browser_extension.json"
    /// Cra's children: a renderer in /, and Claude Code's helper in the folder of its script.
    static let children: [(pid: Int32, folder: String)] = [(101, "/"), (105, "/Users/someone/.claude/chrome")]

    static func linksClaudeCode(_ setting: LocalAgentsSwitch) -> Bool {
        KnownNativeHosts.manifests(linked: [], exists: { $0 == claudeHost }, localAgents: setting.saved, home: home)
            .map(\.file) == [claudeManifest]
    }

    /// The switch turned on and the listener failed (a socket path that's too long): Cra saved the setting on before the
    /// listener started and linked Claude Code's host from it, while the switch showed off and a click only tried to
    /// start the listener again. Now nothing is saved on, and with nothing changed Cra doesn't link again; the next click
    /// asks for on from off.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/920"))
    func aListenerThatFailsToStartSavesNothingAndLinksNoClaudeCode() {
        let failed = LocalAgentsSwitch.after(asked: true, listening: false, wasSaved: false)
        #expect(!failed.saved)
        #expect(!failed.relinks)
        #expect(!Self.linksClaudeCode(failed))
    }

    /// Cra launched with the setting saved on, so the link at launch, before Chromium starts, wrote Claude Code's host;
    /// then the listener failed. The setting goes off, which links again: Claude Code's host goes, and its helper ends.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/920"))
    func aListenerThatFailsAtLaunchTurnsTheSettingOffAndTakesClaudeCodesAccessAway() {
        let launch = LocalAgentsSwitch.after(asked: true, listening: false, wasSaved: true)
        #expect(!launch.saved)
        #expect(launch.relinks)
        #expect(!Self.linksClaudeCode(launch))
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: [], localAgents: launch.saved, home: Self.home) == [105])
    }

    /// The listener starts: the setting is saved on and Claude Code's host is linked. Turned on from off, that links again;
    /// at launch with the setting already on, the link at launch already wrote it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/920"))
    func aListenerThatStartsSavesTheSettingOnAndLinksClaudeCode() {
        let turnedOn = LocalAgentsSwitch.after(asked: true, listening: true, wasSaved: false)
        #expect(turnedOn.saved && turnedOn.relinks)
        #expect(Self.linksClaudeCode(turnedOn))
        let launch = LocalAgentsSwitch.after(asked: true, listening: true, wasSaved: true)
        #expect(launch.saved && !launch.relinks)
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: [], localAgents: launch.saved, home: Self.home).isEmpty)
    }

    /// Turned off, the setting is saved off and Cra links again, so Claude Code's host goes and its helper ends; off at
    /// launch, nothing changes. Off is off whatever the listener did.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/920"))
    func turnedOffSavesTheSettingOffAndEndsClaudeCodesHelper() {
        let turnedOff = LocalAgentsSwitch.after(asked: false, listening: false, wasSaved: true)
        #expect(!turnedOff.saved && turnedOff.relinks)
        #expect(!Self.linksClaudeCode(turnedOff))
        #expect(KnownNativeHosts.helpersToEnd(children: Self.children, linked: [], localAgents: turnedOff.saved, home: Self.home) == [105])
        let launch = LocalAgentsSwitch.after(asked: false, listening: false, wasSaved: false)
        #expect(!launch.saved && !launch.relinks)
        #expect(!LocalAgentsSwitch.after(asked: false, listening: true, wasSaved: true).saved)
    }

    /// A copy with a data folder of its own (CRA_DATA_DIR: a scenario, another session's build) shares the installed
    /// Cra's saved settings but not its listener. Its listener failed (a socket path over macOS's 104 bytes), it saved the
    /// setting off, and the installed Cra, still listening, came back with agents off at its next launch, usually an
    /// update (4 Dec 2026). Such a copy, like one started with -mcpEnabled, keeps the switch to that run.
    @Test func aCopyWithADataFolderOfItsOwnKeepsTheSwitchToThatRun() {
        #expect(LocalAgentsSwitch.keepsToThisRun(commandLine: false, dataFolder: "/tmp/cra-scenario.x"))
        #expect(LocalAgentsSwitch.keepsToThisRun(commandLine: true, dataFolder: nil))
        #expect(LocalAgentsSwitch.keepsToThisRun(commandLine: true, dataFolder: "/tmp/cra-scenario.x"))
        // The installed Cra saves it.
        #expect(!LocalAgentsSwitch.keepsToThisRun(commandLine: false, dataFolder: nil))
    }
}

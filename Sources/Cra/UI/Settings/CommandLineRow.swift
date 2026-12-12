import SwiftUI

/// Settings ▸ AI ▸ Agents ▸ Command line: `cra` in ~/.local/bin and its skill in each agent's skills folder
/// (MCPCommandLineSetup), for agents and companies that run commands but not MCP servers. Ardia offers its `ardia`
/// command the same way. Installing turns Allow local agents to control Cra on, as an agent's tile does.
struct CommandLineRow: View {
    let server: MCPServer
    @State private var state = MCPCommandLineSetup.state()
    @State private var report: MCPCommandLineSetup.Report?

    var body: some View {
        SettingsPlainRow("The cra command",
                         detail: "For agents that run commands but not MCP servers: cra tab_open url=… opens a tab. Cra puts cra in ~/.local/bin and a skill where Claude Code, Codex and Cursor find it.") {
            Button(word) { install() }
                .disabled(state == .current)
        } below: {
            if let report {
                Text(report.message)
                    .font(.system(size: 11))
                    .foregroundStyle(report.ok ? Color.secondary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .onAppear { state = MCPCommandLineSetup.state() }
    }

    private var word: String {
        switch state {
        case .current: return "Installed"
        case .outdated: return "Update"
        case .absent, .unreadable: return "Install"
        }
    }

    private func install() {
        var result = MCPCommandLineSetup.install()
        if result.ok, !server.enabled {
            server.setEnabled(true)
            if server.enabled { result.message += " Allow local agents to control Cra is on now." }
        }
        report = result
        state = MCPCommandLineSetup.state()
    }
}

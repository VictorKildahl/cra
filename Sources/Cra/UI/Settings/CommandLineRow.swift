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
                         detail: "Lets agents without MCP drive Cra from the shell.") {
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
        case .current: return L10n.tr("Installed")
        case .outdated: return L10n.tr("Update")
        case .absent, .unreadable: return L10n.tr("Install")
        }
    }

    private func install() {
        var result = MCPCommandLineSetup.install()
        if result.ok, !server.enabled {
            server.setEnabled(true)
            if server.enabled { result.message = L10n.tr("\(result.message) Allow local agents to control Cra is on now.") }
        }
        report = result
        state = MCPCommandLineSetup.state()
    }
}

import AppKit
import SwiftUI

/// Settings ▸ AI ▸ Agents: one click adds Cra to an agent's MCP settings, like the "connect your agent"
/// screens of apps that work inside agents, and turns Allow local agents to control Cra on. The six
/// agents most people use are tiles; the rest are in Other, and Copy MCP Configuration covers anything else.
struct MCPAgentTiles: View {
    private let installer = MCPAgentInstaller.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(MCPAgentSetup.agents.filter(\.popular)) { MCPAgentCard(agent: $0, installer: installer) }
            }
            HStack(spacing: 8) {
                Menu(L10n.tr("Other Agent")) {
                    ForEach(MCPAgentSetup.agents.filter { !$0.popular }) { agent in
                        let state = installer.state(agent)
                        Button {
                            installer.connect(agent)
                        } label: {
                            if state == .current { Label(agent.name, systemImage: "checkmark") } else { Text(agent.name) }
                        }
                        .disabled(!installer.isInstalled(agent))
                    }
                }
                .fixedSize()
                Button(L10n.tr("Copy MCP Configuration")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MCPServer.shared.configuration, forType: .string)
                }
            }
            .controlSize(.small)
            if !installer.message.isEmpty {
                Text(installer.message)
                    .font(.system(size: 11))
                    .foregroundStyle(installer.messageIsError ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .onAppear { installer.refresh() }
    }
}

/// The tooltip of an agent's card: what a click does, or why it can't.
private func tileHelp(_ agent: MCPAgentApp, _ state: MCPEntryState, installed: Bool) -> String {
    if !installed { return L10n.tr("Cra didn’t find \(agent.name) on this Mac.") }
    switch state {
    case .current: return L10n.tr("Cra is in \(agent.name)’s MCP settings.")
    case .outdated: return L10n.tr("\(agent.name) has Cra at another location. Click to point it at this Cra.")
    case .unreadable: return L10n.tr("\(agent.name)’s settings file isn’t one Cra can change safely. Copy the configuration and add it by hand.")
    case .absent: return L10n.tr("Add Cra to \(agent.name)’s MCP settings.")
    }
}

/// An agent's app icon, or a terminal for a CLI with no app.
struct MCPAgentIcon: View {
    let agent: MCPAgentApp
    let installer: MCPAgentInstaller
    var body: some View {
        if let image = installer.icon(agent) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: g.size.width * 0.22, style: .continuous).fill(Color.primary.opacity(0.85))
                    .overlay(Image(systemName: "terminal").font(.system(size: g.size.width * 0.42, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor)))
                    .padding(g.size.width * 0.08)
            }
        }
    }
}

/// What a tile's state says in a word: Added, Update, Add, Not on this Mac.
private func tileWord(_ state: MCPEntryState, installed: Bool) -> (String, Color) {
    switch state {
    case .current: return (L10n.tr("Added"), .green)
    case .outdated: return (L10n.tr("Update"), .accentColor)
    case .unreadable: return (L10n.tr("Can’t edit"), .red)
    case .absent: return (installed ? L10n.tr("Add") : L10n.tr("Not on this Mac"), .secondary)
    }
}

/// A big card: the icon on top, the name and its state under it, a check in the corner once Cra is in it.
private struct MCPAgentCard: View {
    let agent: MCPAgentApp
    let installer: MCPAgentInstaller
    @State private var hovering = false

    var body: some View {
        let state = installer.state(agent)
        let installed = installer.isInstalled(agent)
        let (word, color) = tileWord(state, installed: installed)
        Button { installer.connect(agent) } label: {
            VStack(spacing: 6) {
                MCPAgentIcon(agent: agent, installer: installer).frame(width: 44, height: 44)
                Text(agent.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Text(word).font(.system(size: 10.5, weight: state == .current ? .semibold : .regular)).foregroundStyle(color)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(state == .current ? Color.green.opacity(0.15) : Color.primary.opacity(installed ? 0.07 : 0)))
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hovering && installed ? 0.08 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(state == .current ? Color.green.opacity(0.7) : Color.primary.opacity(0.1), lineWidth: state == .current ? 1.5 : 1))
            .overlay(alignment: .topTrailing) {
                if state == .current {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .green).padding(7)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!installed)
        .opacity(installed ? 1 : 0.45)
        .onHover { hovering = $0 }
        .help(tileHelp(agent, state, installed: installed))
        .contextMenu {
            if state == .current || state == .outdated { Button(L10n.tr("Remove Cra from \(agent.name)")) { installer.remove(agent) } }
            Button(L10n.tr("Show Settings File in Finder")) { installer.reveal(agent) }
        }
        .accessibilityLabel(agent.name)
        .accessibilityValue(tileHelp(agent, state, installed: installed))
    }
}

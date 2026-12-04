import SwiftUI

/// Settings ▸ Agents, Cra's own tab (Arc has no agents), beside Max: AI agents on this Mac use Cra's tabs through MCP.
/// It was a section at the foot of Advanced, under import and export, and its "Add Cra to an agent" tiles showed only
/// once its switch was on, so people didn't find it (Victor, 1 Dec 2026). Now a band like Max's heads it, a card says
/// whether agents can use Cra and holds the switch, and the agents' cards always show: a click adds Cra to that agent
/// and turns the switch on (MCPAgentInstaller.connect). What agents may do and the agents that asked follow. Victor
/// picked this design from four on 2 Dec 2026.
struct AgentsPane: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    private var server: MCPServer { MCPServer.shared }

    var body: some View {
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 0) {
                AgentsBanner()
                VStack(alignment: .leading, spacing: 0) {
                    SettingsBlurb("Let the AI agents you already use, like Claude, Codex and Cursor, work in Cra: they open tabs, read pages and act in them, signed in as you. Pick yours and Cra adds itself to it.")
                        .padding(.top, 20)
                    statusCard.padding(.top, 16)
                    SettingsHeader("Profiles agents can access").padding(.top, 20)
                    profiles
                    SettingsHeader("Connect an agent").padding(.top, 20)
                    SettingsCard { MCPAgentTiles() }
                    SettingsHeader("What agents may do").padding(.top, 20)
                    access
                    answered
                    guide
                }
                .padding(.horizontal, SettingsMetrics.paneInset)
                .padding(.bottom, SettingsMetrics.paneBottom)
            }
        }
    }

    /// Allow local agents to control Cra, as a card that says whether agents can use Cra and which ones asked, with
    /// a big switch.
    private var statusCard: some View {
        let on = server.enabled
        let allowed = server.agents.filter(\.allowed)
        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                Circle().fill(on ? Color.green.opacity(0.18) : Color.primary.opacity(0.07)).frame(width: 64, height: 64)
                ArtAgentFace(size: 34, fill: on ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color.gray, rim: .white)
                    .offset(x: 2, y: 1)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(on ? "Agents can use Cra" : "Agents can’t use Cra yet").font(.system(size: 17, weight: .semibold))
                if server.status.hasPrefix("Could not start") {
                    // The server's own words when it couldn't listen, as the switch row used to show them.
                    Text(server.status).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(on ? ((allowed.isEmpty && !server.approvesAgents) ? "Pick your agent below, then ask it to do something in Cra." : "Last tool: \(server.lastTool.isEmpty ? "none yet" : server.lastTool)")
                            : "Pick your agent below and Cra turns this on.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if !allowed.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(allowed.prefix(4)) { agent in
                            HStack(spacing: 4) {
                                ArtAgentFace(size: 10, rim: nil)
                                Text(agent.name).font(.system(size: 11, weight: .medium))
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                    }
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 8)
            Toggle("Allow local agents to control Cra", isOn: Binding(get: { server.enabled }, set: { server.setEnabled($0) }))
                .toggleStyle(.arcSwitch).labelsHidden().scaleEffect(1.35).padding(.trailing, 6)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(on ? Color.green.opacity(0.06) : Color(nsColor: SettingsPalette.card)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(on ? Color.green.opacity(0.35) : Color.settingsHairline, lineWidth: 1))
    }

    /// Profiles agents can access (Discussion #1183, wenb): All profiles, as always, or only the checked ones, the boxes
    /// of Extensions ▸ Share across Profiles. While All profiles is checked each profile shows checked and can't change.
    @ViewBuilder private var profiles: some View {
        let access = server.profileAccess
        let all: [UUID?] = [nil] + store.profiles.map(\.id)
        SettingsCard {
            SettingsCardRow {
                Toggle(isOn: Binding(get: { !access.isLimited }, set: { server.setAllProfiles($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("All profiles").font(.system(size: 13))
                        Text("Profiles you add later too.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            } trailing: { EmptyView() }
            ForEach(all, id: \.self) { id in
                SettingsCardDivider()
                SettingsCardRow {
                    Toggle(isOn: Binding(get: { access.allows(id) }, set: { server.setProfile(id, allowed: $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.profileName(id)).font(.system(size: 13))
                            Text(spaces(of: id)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(!access.isLimited)
                } trailing: { EmptyView() }
            }
        }
        if access.isLimited && !access.allowsAny(of: all) {
            SettingsFootnote("Agents can’t use any profile until you check one.")
        } else if access.isLimited {
            SettingsFootnote("Agents can’t see or use the tabs, history and site notes of an unchecked profile. Claude in Chrome is paused until All profiles is checked again; agents connected to Cra keep working.")
        } else {
            SettingsFootnote("Uncheck All profiles to keep agents to some of them, like your Work profile.")
        }
    }

    /// The spaces on a profile, for telling apart profiles with like names.
    private func spaces(of id: UUID?) -> String {
        let names = store.spaces(usingProfile: id).filter { !store.isIncognito(space: $0.id) }.map(\.title)
        return names.isEmpty ? "No spaces" : names.joined(separator: ", ")
    }

    /// JavaScript, history, auto-approval, how long an agent stays on screen and the glow on its page, each with its
    /// picture. They wait for the switch.
    @ViewBuilder private var access: some View {
        let on = server.enabled
        SettingsFeatureCard {
            SettingsSwitchRow("Let agents run JavaScript in pages",
                              detail: "A script can read anything a page holds, including passwords Cra fills in.",
                              isOn: Binding(get: { server.allowsScripts }, set: { server.allowsScripts = $0 }), enabled: on) {
                AgentsArt.scripts
            }
            SettingsCardDivider()
            SettingsSwitchRow("Let agents read your history",
                              detail: "Agents can search the pages you visited in the profiles they can access, not only the tabs that are open.",
                              isOn: Binding(get: { server.allowsHistory }, set: { server.allowsHistory = $0 }), enabled: on) {
                AgentsArt.history
            }
            SettingsCardDivider()
            SettingsSwitchRow("Approve local agents without asking",
                              detail: "Any program on this Mac can use Cra right away, without asking you first.",
                              isOn: Binding(get: { server.approvesAgents }, set: { server.approvesAgents = $0 }), enabled: on) {
                AgentsArt.approvesAgents
            }
            SettingsCardDivider()
            // Discussion #862: agents think for seconds between steps.
            SettingsFeatureRow("Keep an agent on screen for",
                               detail: "How long the agent’s pill, cursor and face stay after its last step, so they don’t come and go while it thinks.",
                               picture: { AgentsArt.linger }) {
                Picker("Keep an agent on screen for", selection: Binding(get: { server.linger }, set: { server.linger = $0 })) {
                    ForEach(MCPAgentPresence.Linger.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize().disabled(!on)
            }
            SettingsCardDivider()
            // Arc never had an agent, so this is off until turned on (MCPAgentPresence.PageGlow).
            SettingsSwitchRow("Glow on the page an agent controls",
                              detail: "The page an agent works in glows softly at its edges while the agent works.",
                              isOn: Binding(get: { server.pageGlow }, set: { server.pageGlow = $0 }), enabled: on) {
                AgentsArt.glow
            }
            // Discussion #1123's marks (Toni Biočić), each its own setting, off until turned on: with them off, as before.
            SettingsCardDivider()
            SettingsSwitchRow("Show the pill only on pages the agent works in",
                              detail: "Each page an agent works in gets its own pill. Other pages show nothing, not even the agent’s face.",
                              isOn: Binding(get: { server.pillPerPage }, set: { server.pillPerPage = $0 }), enabled: on) {
                AgentsArt.pillPerPage
            }
            SettingsCardDivider()
            SettingsSwitchRow("Agent card in the sidebar",
                              detail: "A card at the bottom of the sidebar says what the agent does while its page isn’t in front. Click it to go there.",
                              isOn: Binding(get: { server.agentCard }, set: { server.agentCard = $0 }), enabled: on) {
                AgentsArt.agentCard
            }
            SettingsCardDivider()
            SettingsFeatureRow("Mark in the sidebar",
                               detail: "How the sidebar marks the tabs an agent works in, besides its face.",
                               picture: { AgentsArt.sidebarMark }) {
                Picker("Mark in the sidebar", selection: Binding(get: { server.sidebarMark }, set: { server.sidebarMark = $0 })) {
                    ForEach(MCPAgentPresence.SidebarMark.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize().disabled(!on)
            }
        }
    }

    @ViewBuilder private var answered: some View {
        if !server.agents.isEmpty {
            SettingsHeader("Agents that asked").padding(.top, 20)
            SettingsCard {
                ForEach(Array(server.agents.enumerated()), id: \.element.id) { index, agent in
                    if index > 0 { SettingsCardDivider() }
                    AnsweredAgentRow(agent: agent) { server.forget(agent) }
                }
            }
            SettingsFootnote(server.approvesAgents
                             ? "Forgetting an agent clears its saved answer; while auto-approval is on, it can use Cra right away."
                             : "An agent you forget asks again the next time it wants to use Cra.")
        }
    }

    private var guide: some View {
        HStack {
            Spacer()
            Button("How agents use Cra") { actions.openURL(AgentsPane.guide) }
                .buttonStyle(.link)
                .font(.system(size: 11))
        }
        .padding(.top, 14)
    }

    /// The tools agents get and what each may reach (docs/mcp.md).
    static let guide = "https://github.com/VictorKildahl/cra/blob/main/docs/mcp.md"
}

